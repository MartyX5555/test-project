local ACE = ACE or {}
local Guidance = {}

Guidance.Name = "Semiactive"
Guidance.desc = "This guidance package homes in on a target illuminated by a linked tracking radar."
Guidance.SeekDelay = 0.5 -- Guidance instance must wait this long between target seeks.

-- Callback values
Guidance.SeekCone = 20 -- Cone to acquire targets within.
Guidance.ViewCone = 25 -- Cone to retain targets within.

function Guidance:Init()
	ACE.GuidanceLib.StartSeeker(self)
end

function Guidance:Configure(missile)
	self.ViewCone = ACE.GetGunValue(missile.BulletData, "viewcone") or Guidance.ViewCone
	self.ViewConeCos = math.cos(math.rad(self.ViewCone))
	self.SeekCone = ACE.GetGunValue(missile.BulletData, "seekcone") or Guidance.SeekCone
	self.LockTime = math.max(ACE.GetGunValue(missile.BulletData, "locktime") or ACE.MissileLockTime, 0)
	self.SeekerWarmup = math.max(ACE.GetGunValue(missile.BulletData, "seekerwarmup") or ACE.MissileSeekerWarmup, 0)
end

function Guidance:GetGuidance(missile)
	local radar = missile.LinkedRadar
	if not (IsValid(radar) and radar.GetTrackedTargets) then
		ACE.GuidanceLib.DropLock(self)
		return {}
	end

	local now = CurTime()
	local maxAge = ACE.SARHMaxDetectionAge
	local tracked = radar:GetTrackedTargets()

	if not IsValid(self.Target) then
		self:CheckTarget(missile, radar)
	end

	if not IsValid(self.Target) then
		return {}
	end

	local entry = tracked[self.Target]
	if not entry or (now - (entry.LastDetection or 0)) > maxAge then
		ACE.GuidanceLib.DropLock(self)
		return {}
	end

	local missilePos = missile:GetPos()
	local targetPos = entry.Pos
	local mfo = missile:GetForward()
	local mdir = (targetPos - missilePos):GetNormalized()
	local dot = mfo:Dot(mdir)

	if dot < self.ViewConeCos then
		ACE.GuidanceLib.DropLock(self)
		return {}
	end

	ACE.GuidanceLib.TrackTarget(self, missile, targetPos, entry.Vel)

	if missile.Launched then
		radar.LastSARHGuideTime = now
	end

	return { TargetPos = targetPos, ViewCone = self.ViewCone }
end

function Guidance:CheckTarget(missile, radar)
	if IsValid(self.Target) then return end

	local curTime = CurTime()
	if self.LastSeek + self.SeekDelay > curTime then return end

	self.LastSeek = curTime

	local dt = ACE.GuidanceLib.SeekElapsed(self)

	local cand, entry = radar:GetClosestTrackedTarget(missile.SlavePos)
	if IsValid(cand) and entry then
		local missilePos = missile:GetPos()
		local mfo = missile:GetForward()
		local mdir = (entry.Pos - missilePos):GetNormalized()
		-- The seek cone looks where the rack points the seeker, or off the nose without a designation
		local seekDir = missile.SlavePos and (missile.SlavePos - missilePos):GetNormalized() or mfo
		if mfo:Dot(mdir) < self.ViewConeCos or seekDir:Dot(mdir) < math.cos(math.rad(self.SeekCone)) then
			cand = nil
		end
	end

	ACE.GuidanceLib.AdvanceLock(self, cand, dt)
end

function Guidance:GetDisplayConfig(Type)
	local gun = ACE.Weapons.Guns[Type]
	local seekCone = (gun and gun.seekcone and gun.seekcone * 2) or (Guidance.SeekCone * 2)
	local viewCone = (gun and gun.viewcone and gun.viewcone * 2) or (Guidance.ViewCone * 2)

	return {
		["Seeking"] = math.Round(seekCone, 1) .. " deg",
		["Tracking"] = math.Round(viewCone, 1) .. " deg"
	}
end

ACE.RegisterGuidance(Guidance.Name, Guidance)
