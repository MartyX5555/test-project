local ACE = ACE or {}
local Guidance = {}

Guidance.Name = "Top_Attack_IR"
Guidance.desc = "This guidance package seeks heat like Infrared, but climbs and comes down on the target from above. Flares can defeat it."
Guidance.SeekDelay = 0.5

-- Callback values
Guidance.SeekCone = 20 -- Cone to acquire targets within.
Guidance.ViewCone = 25 -- Cone to retain targets within.
Guidance.MinimumDistance = 200 -- ~5m
Guidance.MaximumDistance = 20000
Guidance.SeekSensitivity = 1
Guidance.HeatAboveAmbient = 5

Guidance.LoftHeight = 0.15 -- Height aimed above the target, as a fraction of the launch distance
Guidance.DiveStart = 0.3 -- The dive starts at this fraction of the launch distance
Guidance.MinDiveDistance = 3000

function Guidance:Init()
	ACE.GuidanceLib.StartSeeker(self)
	self.DiveDistance = nil
	self.Climb = nil
end

function Guidance:Configure(missile)
	self.ViewCone			= ACE.GetGunValue(missile.BulletData, "viewcone") or Guidance.ViewCone
	self.ViewConeCos		= math.cos(math.rad(self.ViewCone))
	self.SeekCone			= (ACE.GetGunValue(missile.BulletData, "seekcone") or Guidance.SeekCone) * 1.2
	self.SeekSensitivity	= ACE.GetGunValue(missile.BulletData, "seeksensitivity") or Guidance.SeekSensitivity
	self.IRCCM				= math.Clamp(ACE.GetGunValue(missile.BulletData, "irccm") or 0, 0, 1)
	self.SeekReduction		= ACE.GetGunValue(missile.BulletData, "seekreduction") or ACE.MissileTrackGateMul
	self.LockTime			= math.max(ACE.GetGunValue(missile.BulletData, "locktime") or ACE.MissileLockTime, 0)
	self.SeekerWarmup		= math.max(ACE.GetGunValue(missile.BulletData, "seekerwarmup") or ACE.MissileSeekerWarmup, 0)
end

function Guidance:GetGuidance(missile)
	self:CheckTarget(missile)

	if not IsValid(self.Target) then return {} end

	local Lib = ACE.GuidanceLib
	local missilePos = missile:GetPos()
	local targetPos = self.Target:GetClass() == "ace_flare" and self.Target:WorldSpaceCenter() or (self.Target:GetPos() + Vector(0, 0, 25))

	if (targetPos - missilePos):GetNormalized():Dot(missile:GetForward()) < self.ViewConeCos then
		Lib.DropLock(self)
		return {}
	end

	if self.TrackedEnt ~= self.Target then
		self.TrackedEnt = self.Target
		self.LastTrackTime = nil
	end

	Lib.TrackTarget(self, missile, targetPos)

	local leadPos = Lib.LeadTarget(self, missile, targetPos)
	local aimPos = leadPos

	-- The profile is set by the distance at launch, so a seeker still on the rail aims straight
	if missile.Launched then
		local flat = (targetPos - missilePos):Length2D()

		if not self.DiveDistance then
			self.DiveDistance = math.max(flat * self.DiveStart, self.MinDiveDistance)
			self.Climb = flat * self.LoftHeight
		end

		if flat > self.DiveDistance then
			aimPos = leadPos + Vector(0, 0, self.Climb)
		end
	end

	return { TargetPos = aimPos, ViewCone = self.ViewCone }
end

function Guidance:CheckTarget(missile)
	local cand = self:AcquireLock(missile)
	if cand == false then return end

	local dt = ACE.GuidanceLib.SeekElapsed(self)

	if IsValid(self.Target) then
		if IsValid(cand) then
			self.Target = cand
			self.LostTime = 0
		else
			ACE.GuidanceLib.HoldLock(self, missile, dt)
		end

		return
	end

	ACE.GuidanceLib.AdvanceLock(self, cand, dt)
end

-- false when throttled by SeekDelay
function Guidance:AcquireLock(missile)
	if self.LastSeek + self.SeekDelay > CurTime() then return false end
	self.LastSeek = CurTime()

	return (ACE.GuidanceLib.BestHeatTarget(self, missile, ACE.GuidanceLib.HeatSources(self, missile)))
end

function Guidance:GetDisplayConfig(Type)
	local gun = ACE.Weapons.Guns[Type]

	return {
		["Seeking"] = math.Round((gun.seekcone or Guidance.SeekCone) * 2, 1) .. " deg",
		["Tracking"] = math.Round((gun.viewcone or Guidance.ViewCone) * 2, 1) .. " deg"
	}
end

ACE.RegisterGuidance(Guidance.Name, Guidance)
