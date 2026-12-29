local ACE = ACE or {}
local Guidance = {}

Guidance.Name = "AntiRadiation"
Guidance.desc = "This guidance package homes on whatever is emitting: tracking radars, missile radars or jammers. Fire and forget, but it loses a source that stops emitting."
Guidance.SeekDelay = 0.25

-- Callback values
Guidance.ViewCone = 25 -- Cone to acquire and retain targets within.
Guidance.MinimumDistance = 393.7 -- ~10m

local function IsEmitting(ent)
	return IsValid(ent) and ent.Active == true and not ent.OutOfEnergy
end

function Guidance:Init()
	ACE.GuidanceLib.StartSeeker(self)
end

function Guidance:Configure(missile)
	self.ViewCone = ACE.GetGunValue(missile.BulletData, "viewcone") or Guidance.ViewCone
	self.ViewConeCos = math.cos(math.rad(self.ViewCone))
	self.SeekerWarmup = math.max(ACE.GetGunValue(missile.BulletData, "seekerwarmup") or ACE.MissileSeekerWarmup, 0)
end

function Guidance:GetGuidance(missile)
	self:CheckTarget(missile)

	local target = self.Target
	if not IsValid(target) then return {} end

	-- A silent source is remembered but cannot be seen: the missile is left to its inertia
	if not IsEmitting(target) then
		self.LastTrackTime = nil
		return {}
	end

	local targetPos = target:WorldSpaceCenter()

	if (targetPos - missile:GetPos()):GetNormalized():Dot(missile:GetForward()) < self.ViewConeCos then
		ACE.GuidanceLib.DropLock(self)
		return {}
	end

	ACE.GuidanceLib.TrackTarget(self, missile, targetPos)

	return { TargetPos = ACE.GuidanceLib.LeadTarget(self, missile, targetPos), ViewCone = self.ViewCone }
end

function Guidance:CheckTarget(missile)
	if IsValid(self.Target) then return end
	if self.LastSeek + self.SeekDelay > CurTime() then return end

	self.LastSeek = CurTime()
	self.Target = self:AcquireLock(missile)
	self.LockProgress = self.Target and 1 or 0
end

-- The emitter closest to the designated point, or to the nose without one
function Guidance:AcquireLock(missile)
	local Lib = ACE.GuidanceLib
	local missilePos = missile:GetPos()
	local forward = missile:GetForward()
	local refDir = missile.SlavePos and (missile.SlavePos - missilePos):GetNormalized() or forward
	local best, bestAng = nil, math.huge

	for _, emitter in ipairs(ACE.GetEmitters()) do
		if not IsEmitting(emitter) then continue end

		local pos = emitter:WorldSpaceCenter()
		if pos:Distance(missilePos) < self.MinimumDistance then continue end

		local dir = (pos - missilePos):GetNormalized()
		if Lib.AngleBetween(forward, dir) > self.ViewCone then continue end

		local ang = Lib.AngleBetween(refDir, dir)
		if ang < bestAng and Lib.HasWorldLOS(missilePos, pos) then
			best, bestAng = emitter, ang
		end
	end

	return best
end

function Guidance:GetDisplayConfig(Type)
	local viewCone = ACE.Weapons.Guns[Type].viewcone or Guidance.ViewCone

	return { ["Seeking"] = math.Round(viewCone * 2, 1) .. " deg" }
end

ACE.RegisterGuidance(Guidance.Name, Guidance)
