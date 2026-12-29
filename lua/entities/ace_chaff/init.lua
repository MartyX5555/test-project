AddCSLuaFile("cl_init.lua")
AddCSLuaFile("shared.lua")

include("shared.lua")

DEFINE_BASECLASS("ace_flare")

function ENT:Initialize()
	self.Heat		= 0 -- Chaff has no thermal signature
	self.RadarSig	= self.RadarSig or 1

	BaseClass.Initialize(self)
	-- the client draws the cloud from its age
	self:SetNWFloat("ACE_SpawnTime", self.SpawnTime)
	self:SetNWFloat("ACE_Life", self.Life)

	-- Strips pass through players and props, but still land on the world
	self:SetCollisionGroup(COLLISION_GROUP_WORLD)
	self:DrawShadow(false)

	-- The fall is driven by hand in Think, physics drag alone lets them drop like stones
	local phys = self:GetPhysicsObject()
	if IsValid(phys) then
		phys:EnableGravity(false)
		phys:EnableDrag(false)
	end
end

-- 0 when released, 1 once fully spread
local function Spread(self)
	return math.Clamp((CurTime() - self.SpawnTime) / ACE.ChaffBloomTime, 0, 1)
end

function ENT:GetCloudRadius()
	return Lerp(Spread(self), ACE.ChaffStartRadius, ACE.ChaffEndRadius)
end

-- The strips reflect less the further apart they drift, down to nothing when they are gone
function ENT:GetRadarSignature()
	return self.RadarSig * math.Clamp(1 - (CurTime() - self.SpawnTime) / self.Life, 0, 1)
end

function ENT:Think()
	if self:WaterLevel() == 3 then
		self.RadarSig = 0
		return false
	end

	local phys = self:GetPhysicsObject()
	if IsValid(phys) and phys:IsMotionEnabled() then
		local settled = Vector(0, 0, -ACE.ChaffFallSpeed)
		phys:SetVelocity(LerpVector(math.min(ACE.ChaffBrake * 0.1, 1), phys:GetVelocity(), settled))
		phys:Wake()
	end

	self:NextThink( CurTime() + 0.1 )
	return true
end

-- Metal strips do not set anything on fire
function ENT:PhysicsCollide() end
