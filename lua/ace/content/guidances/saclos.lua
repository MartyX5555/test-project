local ACE = ACE or {}
local Guidance = {}

Guidance.Name = "SACLOS"
Guidance.desc = "This guidance package steers by radio towards the Target Pos of the launcher. The launcher must see the missile, and jamming cuts the signal."

-- Callback values
Guidance.ViewCone = 30 -- Cone to retain the target point within.

function Guidance:Init()
end

function Guidance:Configure(missile)
	self.ViewCone = ACE.GetGunValue(missile.BulletData, "viewcone") or Guidance.ViewCone
	self.ViewConeCos = math.cos(math.rad(self.ViewCone))
end

function Guidance:GetGuidance(missile)
	local launcher = missile.Launcher
	if not IsValid(launcher) or ACE.GetJamStrength(missile) > 0 then return {} end

	local targetPos = launcher.TargetPos
	if not isvector(targetPos) or targetPos == vector_origin then return {} end

	local missilePos = missile:GetPos()
	if (targetPos - missilePos):GetNormalized():Dot(missile:GetForward()) < self.ViewConeCos then return {} end
	if not ACE.GuidanceLib.HasWorldLOS(launcher:GetPos(), missilePos) then return {} end

	self.TargetPos = targetPos

	return { TargetPos = targetPos, ViewCone = self.ViewCone }
end

function Guidance:GetDisplayConfig(Type)
	local viewCone = ACE.Weapons.Guns[Type].viewcone or Guidance.ViewCone

	return { ["Tracking"] = math.Round(viewCone * 2, 1) .. " deg" }
end

ACE.RegisterGuidance(Guidance.Name, Guidance)
