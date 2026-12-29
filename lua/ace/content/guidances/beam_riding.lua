local ACE = ACE or {}
local Guidance = {}

Guidance.Name = "Beam_Riding"
Guidance.desc = "This guidance package flies along the line the launcher is facing, or that of an optical computer you own nearby. Cheap, and jamming breaks it."

-- Callback values
Guidance.ViewCone = 30
Guidance.ComputerRange = 90000 -- How far from the launcher an optical computer can be
Guidance.LeadDistance = 300 -- The missile aims this far ahead of itself along the beam, ~8m. Longer lags a moving beam

function Guidance:Init()
end

function Guidance:Configure(missile)
	self.ViewCone = ACE.GetGunValue(missile.BulletData, "viewcone") or Guidance.ViewCone

	local launcher = missile.Launcher
	self.Source = IsValid(launcher) and launcher or missile

	if not IsValid(launcher) then return end

	for computer in pairs(ACE.Opticals or {}) do
		if IsValid(computer)
			and computer:GetPos():DistToSqr(launcher:GetPos()) < self.ComputerRange ^ 2
			and ACE.GetEntityOwner(computer) == ACE.GetEntityOwner(launcher) then
			self.Source = computer
			break
		end
	end
end

function Guidance:GetGuidance(missile)
	local source = self.Source
	if not IsValid(source) or source == missile or ACE.GetJamStrength(missile) > 0 then return {} end

	local origin = source:GetPos()
	local targetPos = origin + source:GetForward() * (origin:Distance(missile:GetPos()) + self.LeadDistance)
	self.TargetPos = targetPos

	return { TargetPos = targetPos, ViewCone = self.ViewCone }
end

function Guidance:GetDisplayConfig(Type)
	local viewCone = ACE.Weapons.Guns[Type].viewcone or Guidance.ViewCone

	return { ["Tracking"] = math.Round(viewCone * 2, 1) .. " deg" }
end

ACE.RegisterGuidance(Guidance.Name, Guidance)
