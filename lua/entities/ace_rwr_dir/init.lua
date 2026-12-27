AddCSLuaFile("cl_init.lua")
AddCSLuaFile("shared.lua")

include("shared.lua")

function ENT:SpawnFunction( _, trace )

	if not trace.Hit then return end

	local SPos = (trace.HitPos + Vector(0,0,1))

	local ent = ents.Create( "ace_rwr_dir" )
	ent:SetPos( SPos )
	ent:Spawn()
	ent:Activate()

	return ent
end

function ENT:Initialize()

	self.ThinkDelay = 0.1

	self.Active = false
	curTime = 0

	self:SetModel( "models/missiles/radar_sml.mdl" )
	self:PhysicsInit(SOLID_VPHYSICS)

	self:GetPhysicsObject():SetMass(165)

	self.Inputs = self:SetWireInputs({ "Active" } )
	self.Outputs = self:SetWireOutputs({"Detected", "Radar ID [ARRAY]", "Angle [ARRAY]", "LaunchWarning", "LaunchAngle [ARRAY]"} )

	self:SetActive(false)

	self.Cone = 45

	self.LegalTick = 0
	self.checkLegalIn = 50 + math.random(0,50) --Random checks every 5-10 seconds
	self.IsLegal = true
end

--ATGMs tracked
function ENT:isLegal()

	if self:GetPhysicsObject():GetMass() < 165 then return false end
	if not self:IsSolid() then return false end

ACE.GetPhysicalParent(self)

	self.IsLegal = self.acephysparent:IsSolid()

	return self.IsLegal

end



function ENT:TriggerInput( inp, value )
	if inp == "Active" then
		self:SetActive((value ~= 0) and self:isLegal())
	end
end

function ENT:SetActive(active)

	self.Active = active

	if active  then
		local sequence = self:LookupSequence("active") or 0
		self:ResetSequence(sequence)
		self.AutomaticFrameAdvance = true
	else
		local sequence = self:LookupSequence("idle") or 0
		self:ResetSequence(sequence)
		self.AutomaticFrameAdvance = false

		self:TriggerWireOutput("Detected", 0 )
		self:TriggerWireOutput("Angle", {} )
		self:TriggerWireOutput("Radar ID", {} )
		self:TriggerWireOutput("LaunchWarning", 0 )
		self:TriggerWireOutput("LaunchAngle", {} )
	end

end

function ENT:Think()

	local curTime = CurTime()
	self:NextThink(curTime + self.ThinkDelay)

	self.LegalTick = (self.LegalTick or 0) + 1

	if	self.LegalTick >= (self.checkLegalIn or 0) then

		self.LegalTick = 0
		self.checkLegalIn = 50 + math.random(0,50) --Random checks every 5-10 seconds
		self:isLegal()
	end

	if self.Active and self.IsLegal then

		local ScanArray = ACE.GetEmitters()

		local thisPos = self:GetPos()
		local detected = 0
		local launchWarning = 0
		local radIDs = {}
		local detAngs = {}
		local launchAngs = {}
		local randinac = Angle(1 + math.Rand(-0.15,0.15),1 + math.Rand(-0.05,0.05),0)

		for _, scanEnt in ipairs(ScanArray) do

			if IsValid(scanEnt) then
				local entpos = scanEnt:GetPos()
				local difpos = (thisPos - entpos)
				local radActive = scanEnt.Active

				if radActive then
					-- Jammers and spherical radars have no cone: they are heard from any side of them
					local cone = scanEnt.Cone or (scanEnt.Class == "DIR-AM" and scanEnt.ConeDegs) or 360

					local nonlocang = (-difpos):Angle()
					local ang = scanEnt:WorldToLocalAngles(difpos:Angle())	--Used for testing if inrange
					local ang2 = self:WorldToLocalAngles(nonlocang)
					local absang = Angle(math.abs(ang.p),math.abs(ang.y),0) --Since I like ABS so much
					local absang2 = Angle(math.abs(ang2.p),math.abs(ang2.y),0) --Since I like ABS so much


					if absang.p < (cone + 8)  and absang.y < (cone + 8) and absang2.p < self.Cone and absang2.y < self.Cone then --Entity is within radar cone

						local LOStr = util.TraceLine( {
							start = thisPos ,
							endpos = entpos,collisiongroup = COLLISION_GROUP_WORLD,
							filter = function( ent ) if ( ent:GetClass() ~= "worldspawn" ) then return false end end, --Hits anything in the world.
							mins = Vector(0,0,0),
							maxs = Vector(0,0,0)
							} )

						if not LOStr.Hit then --Trace did not hit world

							detected = 1

							local noisyAng = Angle(nonlocang.p * randinac.p, nonlocang.y * randinac.y, nonlocang.r * randinac.r)
							table.insert(radIDs,ACE.radarIDs[scanEnt] or 0) -- jammers have no ID
							table.insert(detAngs, noisyAng ) --3

							if scanEnt:GetClass() == "ace_trackingradar" and (curTime - (scanEnt.LastSARHGuideTime or 0)) <= ACE.SARHMaxDetectionAge then
								launchWarning = 1
								table.insert(launchAngs, noisyAng)
							end
						end
					end
				end
			end
		end

		if ACE.ActiveRadarMissiles then
			for missile, _ in pairs(ACE.ActiveRadarMissiles) do
				if not IsValid(missile) then continue end

				local entpos = missile:GetPos()
				local difpos = (thisPos - entpos)
				local nonlocang = (-difpos):Angle()
				local ang2 = self:WorldToLocalAngles(nonlocang)
				local absang2 = Angle(math.abs(ang2.p), math.abs(ang2.y), 0)

				if absang2.p < self.Cone and absang2.y < self.Cone then
					local missileCone = (missile.Guidance and missile.Guidance.ViewCone) or 70
					local missileDir = missile:GetForward()
					local toRwr = difpos:GetNormalized()
					local missileAng = math.deg(math.acos(math.Clamp(missileDir:Dot(toRwr), -1, 1)))

					if missileAng <= missileCone then
						local LOStr = util.TraceLine({
							start = thisPos,
							endpos = entpos,
							collisiongroup = COLLISION_GROUP_WORLD,
							filter = function(ent) if ent:GetClass() ~= "worldspawn" then return false end end
						})

						if not LOStr.Hit then
							detected = 1
							launchWarning = 1

							local noisyAng = Angle(nonlocang.p * randinac.p, nonlocang.y * randinac.y, nonlocang.r * randinac.r)
							table.insert(detAngs, noisyAng)
							table.insert(launchAngs, noisyAng)
						end
					end
				end
			end
		end

		self:TriggerWireOutput("Detected", detected )
		self:TriggerWireOutput("Radar ID", radIDs )
		self:TriggerWireOutput("Angle", detAngs )
		self:TriggerWireOutput("LaunchWarning", launchWarning )
		self:TriggerWireOutput("LaunchAngle", launchAngs )

	end
end
