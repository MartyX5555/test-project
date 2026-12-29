AddCSLuaFile("cl_init.lua")
AddCSLuaFile("shared.lua")

include("shared.lua")

DEFINE_BASECLASS("ace_base")

local ACE = ACE or {}


function ENT:Initialize()

	self.ThinkDelay			= 0.1
	self.StatusUpdateDelay	= 0.5
	self.LastStatusUpdate	= CurTime()
	self.Active				= false

	self.Heat				= 21
	self.IsJammed			= 0

	self.NextLegalCheck		= ACE.CurTime + math.random(ACE.Legal.Min, ACE.Legal.Max) -- give any spawning issues time to iron themselves out
	self.Legal				= true
	self.LegalIssues			= ""

	self.MinViewCone = 3
	self.MaxViewCone = 45

	self.ClosestToBeam		= -1
	self.TrackedTargets		= {}
	self.LastSARHGuideTime	= 0

	self.Inputs = self:SetWireInputs({ "Active", "Cone" } )
	self.Outputs = self:SetWireOutputs({"Detected", "Owner [ARRAY]", "Position [ARRAY]", "Velocity [ARRAY]", "ClosestToBeam","IsJammed", "JamDirection [VECTOR]"} )
	self.OutputData = {
		Detected        = 0,
		Owner           = {},
		Position        = {},
		Velocity        = {},
		ClosestToBeam   = -1,
		IsJammed        = 0
	}

end

function ENT:InitializeOnCollector()
	ACE.AddRadarEmitter(self)
end

function ENT:OnRemoveCollectorData()
	ACE.RemoveRadarEmitter(self)
end

local function SetConeParameters( Radar )

	Radar.InaccuracyMul          = (0.035 * (Radar.Cone / 15) ^ 2) * 0.2
	Radar.DPLRFAC                = 65 - (Radar.Cone / 2)
	Radar.ConeInducedGCTRSize    = Radar.Cone * 10

end

function MakeACE_TrackingRadar(Owner, Pos, Angle, Id)

	if not Owner:CheckLimit("_ace_radar") then return false end

	Id = Id or "Large-TRACK"

	local radar = ACE.Weapons.Radars[Id]

	if not radar then return false end

	local Radar = ents.Create("ace_trackingradar")
	if not IsValid(Radar) then return false end

	Radar:SetAngles(Angle)
	Radar:SetPos(Pos)

	Radar.Model    = radar.model
	Radar.Weight   = radar.weight
	Radar.ACEName  = radar.name
	Radar.ICone    = radar.viewcone	--Note: intentional. --Recorded initial cone
	Radar.Cone     = Radar.ICone

	SetConeParameters( Radar )

	Radar.Id					= Id
	Radar.Class				= radar.class

	Radar:Spawn()

	ACE.SetEntityOwner(Radar, Owner)

	Radar.Burnthrough = radar.burnthrough or 0
	Radar.ChaffResistance = radar.chaffresistance or 0
	Radar:SetModelEasy(radar.model)

	Radar:SetNW2String( "WireName", Radar.ACEName )

	Radar:UpdateOverlayText()

	Owner:AddCount( "_ace_radar", Radar )
	Owner:AddCleanup( "acemenu", Radar )

	return Radar

end

duplicator.RegisterEntityClass("ace_trackingradar", MakeACE_TrackingRadar, "Pos", "Angle", "Id", "Data" )

function ENT:SetModelEasy(mdl)

	local Rack = self

	Rack:SetModel( mdl )
	Rack.Model = mdl

	Rack:PhysicsInit( SOLID_VPHYSICS )
	Rack:SetMoveType( MOVETYPE_VPHYSICS )
	Rack:SetSolid( SOLID_VPHYSICS )

	local phys = Rack:GetPhysicsObject()
	if (phys:IsValid()) then
		phys:SetMass(Rack.Weight)
	end

end

function ENT:TriggerInput( inp, value )
	if inp == "Active" then
		self:SetActive((value ~= 0) and self.Legal)
	elseif inp == "Cone" then
		if value > 0 then

			self.Cone = math.Clamp(value / 2, self.MinViewCone ,self.MaxViewCone )

			SetConeParameters( self )

			local curTime = CurTime()
			self:NextThink(curTime + 10) --You are not going from a wide to narrow beam in half a second deal with it.
		else
			self.Cone = self.ICone
		end

		self:UpdateOverlayText()
	end
end

function ENT:SetActive(active)

	self.Active = active

	if active  then
		local sequence = self:LookupSequence("active") or 0
		self:ResetSequence(sequence)
		self.AutomaticFrameAdvance = true
		self.Heat = 21 + 40
	else
		local sequence = self:LookupSequence("idle") or 0
		self:ResetSequence(sequence)
		self.AutomaticFrameAdvance = false

		self:TriggerWireOutput("Detected", 0 )
		self:TriggerWireOutput("Owner", {} )
		self:TriggerWireOutput("Position", {} )
		self:TriggerWireOutput("Velocity", {} )
		self:TriggerWireOutput("ClosestToBeam", -1 )
		self:TriggerWireOutput("IsJammed", 0 )

		self.OutputData.Detected = 0
		self.OutputData.Owner = {}
		self.OutputData.Position = {}
		self.OutputData.Velocity = {}
		self.OutputData.ClosestToBeam = -1
		self.OutputData.IsJammed = 0
		self.TrackedTargets = {}

		self.Heat = 21
	end

end

function ENT:Think()

	local curTime = CurTime()
	self:NextThink(curTime + self.ThinkDelay)

	if ACE.CurTime > self.NextLegalCheck then

		self.Legal, self.LegalIssues = ACE.CheckLegal(self, self.Model, math.Round(self.Weight,2), nil, true, true)
		self.NextLegalCheck = ACE.Legal.NextCheck(self.legal)

		if not self.Legal then
			self.Active = false
			self:SetActive(false)
		end

	end

	if self.Active and self.Legal then

		local jam = ACE.GetJamStrength(self)
		self.IsJammed = jam > 0 and 1 or 0

		self:TriggerWireOutput("IsJammed", self.IsJammed )
		self:TriggerWireOutput("JamDirection", jam > 0 and self.JamDir or vector_origin )
		self.OutputData.IsJammed = self.IsJammed

		-- A jammed radar still sees what is close enough to burn through. Narrow cones reach further
		local burnReach = math.huge
		if jam > 0 then
			local coneFactor = 1 / (1 + (math.max(self.Cone - 5, 0) / math.max(self.ICone - 5, 1)) * 2)
			burnReach = (self.Burnthrough or 0) * coneFactor / jam * 39.37
		end

		--Get all ents collected by contraptionScan
		local ScanArray = ACE.GlobalEntities

		local thisPos	= self:GetPos()
		--local thisforward	= self:GetForward()
		local randinac	= Vector(math.Rand(-1,1),math.Rand(-1,1),math.Rand(-1,1))	--Using the same accuracy var for inaccuracy, what could possibly go wrong?
		local randinac2	= Vector(math.Rand(-1,1),math.Rand(-1,1),math.Rand(-1,1))	--Using one inaccuracy was boring

		local ownArray	= {}
		local posArray	= {}
		local velArray	= {}
		local trackedTargets = {}

		self.ClosestToBeam  = -1
		local besterr = math.huge --Hugh mungus number

		local strips = {}
		for ent in pairs(ScanArray) do
			if IsValid(ent) and ent.IsChaff then strips[#strips + 1] = ent end
		end
		local chaffClouds = ACE.GuidanceLib.ChaffClouds(strips)


		for scanEnt, _ in pairs(ScanArray) do

			--check if ent is valid
			if not IsValid(scanEnt) then continue end
			if ACE.HasParent(scanEnt) then continue end

			--skip any flare from vision
			if scanEnt:GetClass() == "ace_flare" or scanEnt.IsChaff then continue end

			--skip the tracking itself
			if scanEnt == self then continue end

			if scanEnt:WorldSpaceCenter():Distance(thisPos) > burnReach then continue end

			local entvel       = scanEnt:GetVelocity()
			local velLength    = entvel:Length()
			local entpos       = scanEnt:WorldSpaceCenter()

			local difpos       = (entpos - thisPos)
			local ang          = self:WorldToLocalAngles(difpos:Angle())	--Used for testing if inrange
			local absang       = Angle(math.abs(ang.p),math.abs(ang.y),0)  --Since I like ABS so much

			--Doesn't want to see through peripheral vison since its easier to focus a radar on a target front and center of an array
			local errorFromAng = Vector(0.05 * (absang.y / self.Cone) ^ 2, 0.02 * (absang.y / self.Cone) ^ 2, 0.02 * (absang.p / self.Cone) ^ 2)

			--Entity is within radar cone
			if (absang.p < self.Cone and absang.y < self.Cone) then

				local LOStr = util.TraceLine( {

					start = thisPos ,endpos = entpos,
					collisiongroup = COLLISION_GROUP_WORLD,
					filter = function( ent ) if ( ent:GetClass() ~= "worldspawn" ) then return false end end,

				}) --Hits anything in the world.

				--Trace did not hit world
				if not LOStr.Hit then

					local DPLR
					local Espeed = entvel:Length()

					if Espeed > 0.5 then
						DPLR = self:WorldToLocal(thisPos + entvel * 2)
					else
						Espeed = 0
						DPLR = Vector(0.001,0.001,0.001)
					end

					--print(Espeed)

					local Dopplertest = math.min(math.abs(Espeed / math.abs(DPLR.Y)) * 100, 10000)
					local Dopplertest2 = math.min(math.abs(Espeed / math.abs(DPLR.Z)) * 100, 10000)

					--Also objects not coming directly towards the radar create more error.
					local DopplerERR = (((math.abs(DPLR.y) ^ 2 + math.abs(DPLR.z) ^ 2) ^ 0.5) / velLength / 2) * 0.1

					local GCtr = util.TraceHull( {

						start = entpos,
						endpos = entpos + difpos:GetNormalized() * 2000,
						collisiongroup  = COLLISION_GROUP_DEBRIS,
						filter = function( ent ) if ( ent:GetClass() ~= "worldspawn" ) then return false end end,
						mins = Vector( -self.ConeInducedGCTRSize, -self.ConeInducedGCTRSize, -self.ConeInducedGCTRSize ),
						maxs = Vector( self.ConeInducedGCTRSize, self.ConeInducedGCTRSize, self.ConeInducedGCTRSize )

					}) --Hits anything in the world.

					--returns amount of ground clutter
					if not GCtr.HitSky then
						GCdis = (1-GCtr.Fraction)
						GCFr = GCtr.Fraction
					else
						--returns amount of ground clutter
						GCdis = 0
						GCFr = 1
					end

					--print(GCdis)
					--if GCdis <= 0.5 then --Get canceled by ground clutter

					--Qualifies as radar target, if a target is moving towards the radar at 30 mph the radar will also classify the target
					if ( (Dopplertest < self.DPLRFAC) or (Dopplertest2 < self.DPLRFAC) or (math.abs(DPLR.X) > 880) ) and ( (math.abs(DPLR.X / (Espeed + 0.0001)) > 0.3) or (GCFr >= 0.4) ) then
						--1000 u = ~57 mph

						--Could do pythagorean stuff but meh, works 98% of time
						local err = absang.p + absang.y

						--Sorts targets as closest to being directly in front of radar
						if err < besterr then
							self.ClosestToBeam = #ownArray + 1
							besterr = err
						end

						--For Owner table
						local Owner = ACE.GetEntityOwner(scanEnt)
						local NickName = IsValid(Owner) and Owner:GetName() or ""

						table.insert(ownArray , NickName)
						local offset = randinac * errorFromAng * 2000 + randinac * ((entpos - thisPos):Length() * (self.InaccuracyMul * 0.8 + GCdis * 0.1 ))
						local detectedPos = entpos + offset * (1 + jam / 2)

						--IDK if this is more intensive than length
						local finalvel = Vector(0,0,0)

						if Espeed > 0 then
							finalvel = entvel + velLength * ( randinac * errorFromAng + randinac2 * (DopplerERR + GCFr * 0.03) )
							finalvel = Vector(math.Clamp(finalvel.x,-7000,7000),math.Clamp(finalvel.y,-7000,7000),math.Clamp(finalvel.z,-7000,7000))
						end

						-- chaff near a notching target drags the contact towards the cloud, which barely moves
						local cloud, drag = ACE.GuidanceLib.ChaffDrag(chaffClouds, scanEnt, thisPos, self.ChaffResistance or 0)
						if cloud then
							detectedPos = LerpVector(drag, detectedPos, cloud.pos)
							finalvel = finalvel * (1 - drag)
						end

						table.insert(posArray, detectedPos) --3
						table.insert(velArray,finalvel)
						trackedTargets[scanEnt] = { Pos = detectedPos, Vel = finalvel, LastDetection = curTime }

					end
				end
			end


		end

		--self.Outputs = self:SetWireOutputs({"Detected", "Owner [ARRAY]", "Position [ARRAY]", "Velocity [ARRAY]", "ClosestToBeam"} )

		self.TrackedTargets = trackedTargets

		--Some entity passed the test to be valid
		if self.ClosestToBeam ~= -1 then

			self:TriggerWireOutput("Detected", 1 )
			self:TriggerWireOutput("Owner", ownArray )
			self:TriggerWireOutput("Position", posArray )
			self:TriggerWireOutput("Velocity", velArray )
			self:TriggerWireOutput("ClosestToBeam", self.ClosestToBeam )

			self.OutputData.Detected = 1
			self.OutputData.Owner = ownArray
			self.OutputData.Position = posArray
			self.OutputData.Velocity = velArray
			self.OutputData.ClosestToBeam = self.ClosestToBeam

		else --Nothing detected
			self:TriggerWireOutput("Detected", 0 )
			self:TriggerWireOutput("Owner", {} )
			self:TriggerWireOutput("Position", {} )
			self:TriggerWireOutput("Velocity", {} )
			self:TriggerWireOutput("ClosestToBeam", -1 )

			self.OutputData.Detected = 0
			self.OutputData.Owner = {}
			self.OutputData.Position = {}
			self.OutputData.Velocity = {}
			self.OutputData.ClosestToBeam = -1
		end
	else
		self.TrackedTargets = {}
	end

	if (self.LastStatusUpdate + self.StatusUpdateDelay < curTime) then
		self:UpdateStatus()
		self.LastStatusUpdate = curTime
	end

	self:UpdateOverlayText()

end

function ENT:GetTrackedTargets()
	if not (self.Active and self.Legal) then
		return {}
	end

	return self.TrackedTargets or {}
end

function ENT:GetClosestTrackedTarget(refPos)
	local tracked = self:GetTrackedTargets()
	local now = CurTime()
	local maxAge = ACE.SARHMaxDetectionAge
	local useRefPos = refPos and refPos ~= vector_origin
	local radarPos = self:GetPos()
	local radarForward = self:GetForward()

	local bestEnt = nil
	local bestEntry = nil
	local bestScore = math.huge

	for ent, entry in pairs(tracked) do
		if not IsValid(ent) then continue end
		if not entry or (now - (entry.LastDetection or 0)) > maxAge then continue end

		local score
		if useRefPos then
			score = entry.Pos:DistToSqr(refPos)
		else
			local dir = (entry.Pos - radarPos):GetNormalized()
			score = math.deg(math.acos(math.Clamp(radarForward:Dot(dir), -1, 1)))
		end

		if score < bestScore then
			bestScore = score
			bestEnt = ent
			bestEntry = entry
		end
	end

	return bestEnt, bestEntry
end

function ENT:UpdateStatus()
		self.Status = self.Active and "On" or "Off"
end

function ENT:UpdateOverlayText()

	local cone	= self.Cone
	local status	= self.Status or "Off"
	local detected  = status ~= "Off" and self.ClosestToBeam ~= -1 or false
	local Jammed	= self.IsJammed

	local txt = "Status: " .. status

	txt = txt .. "\n\nView Cone: " .. math.Round(cone * 2, 2) .. " deg"

	--txt = txt .. "\nMax Range: " .. (isnumber(range) and math.Round(range / 39.37 , 2) .. " m" or "Unlimited" )

	if detected then
		txt = txt .. "\n\nTarget Detected!"
	end

	if Jammed > 0 then
		txt = txt .. "\n\nWarning: Jammed"
	end

	if not self.Legal then
	txt = txt .. "\n\nNot legal, disabled for " .. math.ceil(self.NextLegalCheck - ACE.CurTime) .. "s\nIssues: " .. self.LegalIssues
	end

	self:SetWireOverlayText(txt)

end