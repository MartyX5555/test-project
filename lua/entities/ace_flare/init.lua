AddCSLuaFile("cl_init.lua")
AddCSLuaFile("shared.lua")

include("shared.lua")

function ENT:Initialize()

	self:SetModel( "models/Items/AR2_Grenade.mdl" )
	self:SetMoveType(MOVETYPE_VPHYSICS)
	self:PhysicsInit(SOLID_VPHYSICS)
	self:SetSolid(SOLID_VPHYSICS)
	self:SetGravity( 0.01 )

	self.Heat		= self.Heat or 1
	self.Life		= math.max(self.Life or 0.1, 0.1) -- an empty round must not divide by zero
	self.SpawnTime	= CurTime()

	local phys = self:GetPhysicsObject()
	if IsValid( phys ) then
		phys:SetMass(3)
		phys:EnableDrag( true )
		phys:SetDragCoefficient( 50 )
		phys:SetBuoyancyRatio( 2 )
		phys:Wake()
	end

	ACE.AddEntityToCollector(self, true)

	timer.Simple(self.Life, function()
		if IsValid(self) then
			self:Remove()
		end
	end)
end

function ENT:Think()

	if self:WaterLevel() == 3 then
		self.Heat = 0
		self.BaseHeat = 0
		self:StopParticles()

		return false
	end

	self:DecayHeat()

	self:NextThink( CurTime() + 0.1 )
	return true
end

-- Full heat for the first part of its life, then a linear fade until it burns out
function ENT:DecayHeat()
	-- The round sets Heat after spawning, so the starting value is captured here
	self.BaseHeat = self.BaseHeat or self.Heat

	local age = (CurTime() - self.SpawnTime) / self.Life
	local full = ACE.FlareFullHeatFraction
	local mul = age <= full and 1 or math.Clamp((1 - age) / (1 - full), 0, 1)

	self.Heat = self.BaseHeat * mul
end

function ENT:PhysicsCollide( Table )

	local HitEnt = Table.HitEntity

	if not IsValid(HitEnt) then return end

	if HitEnt:IsNPC() or (HitEnt:IsPlayer() and not HitEnt:HasGodMode()) then
		if vFireInstalled then
			CreateVFireEntFires(HitEnt, 3)
		else
			HitEnt:Ignite( self.Heat, 1 )
		end
	end
end

function ENT:CanTool()
	return false
end
