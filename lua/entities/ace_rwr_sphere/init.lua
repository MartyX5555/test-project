AddCSLuaFile("cl_init.lua")
AddCSLuaFile("shared.lua")

include("shared.lua")

function ENT:SpawnFunction( _, trace )

	if not trace.Hit then return end

	local SPos = (trace.HitPos + Vector(0,0,1))

	local ent = ents.Create( "ace_rwr_sphere" )
	ent:SetPos( SPos )
	ent:Spawn()
	ent:Activate()

	return ent
end

function ENT:Initialize()

	self.ThinkDelay = 0.1

	self.Active = false

	self:SetModel( "models/maxofs2d/hover_basic.mdl" )
	self:PhysicsInit(SOLID_VPHYSICS)

	self:GetPhysicsObject():SetMass(65)

	self.Inputs = self:SetWireInputs({ "Active" } )
	self.Outputs = self:SetWireOutputs({"Detected", "LaunchWarning"} )

	self:SetActive(false)

	self.LegalTick = 0
	self.checkLegalIn = 50 + math.random(0,50) --Random checks every 5-10 seconds
	self.IsLegal = true
end

--ATGMs tracked
function ENT:isLegal()

	if self:GetPhysicsObject():GetMass() < 65 then return false end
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
		self:TriggerWireOutput("LaunchWarning", 0 )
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


		for _, scanEnt in ipairs(ScanArray) do

			if IsValid(scanEnt) then

				local entpos = scanEnt:GetPos()
				local difpos = (thisPos - entpos)
				local radActive = scanEnt.Active

				if radActive then

					local ang = scanEnt:WorldToLocalAngles(difpos:Angle())	--Used for testing if inrange
					local absang = Angle(math.abs(ang.p),math.abs(ang.y),0) --Since I like ABS so much

					local cone = scanEnt.Cone or (scanEnt.Class == "DIR-AM" and scanEnt.ConeDegs) or 360

					if (absang.p < cone and absang.y < cone) then --Entity is within radar cone

						local LOStr = util.TraceLine( {
							start = thisPos,
							endpos = entpos,
							collisiongroup = COLLISION_GROUP_WORLD,
							filter = function( ent ) if ( ent:GetClass() ~= "worldspawn" ) then return false end end, --Hits anything in the world.
							mins = Vector(0,0,0),
							maxs = Vector(0,0,0)
							} )

						if not LOStr.Hit then --Trace did not hit world
							detected = 1

							if scanEnt:GetClass() == "ace_trackingradar" and (curTime - (scanEnt.LastSARHGuideTime or 0)) <= ACE.SARHMaxDetectionAge then
								launchWarning = 1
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
					end
				end
			end
		end

		self:TriggerWireOutput("Detected", detected )
		self:TriggerWireOutput("LaunchWarning", launchWarning )
	end
end
