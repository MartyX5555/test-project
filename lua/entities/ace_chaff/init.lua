AddCSLuaFile("cl_init.lua")
AddCSLuaFile("shared.lua")

include("shared.lua")

DEFINE_BASECLASS("ace_flare")

function ENT:Initialize()
	self.Heat		= 0 -- Chaff has no thermal signature
	self.RadarSig	= self.RadarSig or 1

	BaseClass.Initialize(self)
end

-- 0 when released, 1 once fully spread
local function Spread(self)
	return math.Clamp((CurTime() - self.SpawnTime) / ACE.ChaffBloomTime, 0, 1)
end

function ENT:GetCloudRadius()
	return Lerp(Spread(self), ACE.ChaffStartRadius, ACE.ChaffEndRadius)
end

-- The strips reflect less the further apart they drift
function ENT:GetRadarSignature()
	return self.RadarSig * Lerp(Spread(self), 1, ACE.ChaffEndSignature)
end

function ENT:Think()
	if self:WaterLevel() == 3 then
		self.RadarSig = 0
		return false
	end

	self:NextThink( CurTime() + 0.1 )
	return true
end

-- Metal strips do not set anything on fire
function ENT:PhysicsCollide() end
