AddCSLuaFile("cl_init.lua")
AddCSLuaFile("shared.lua")

include("shared.lua")

DEFINE_BASECLASS("ace_flare")

function ENT:Initialize()
	self.Heat		= 0 -- Chaff has no thermal signature
	self.RadarSig	= self.RadarSig or 1

	BaseClass.Initialize(self)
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
