local ACE = ACE or {}
local Guidance = {}

Guidance.Name = "Radar"
Guidance.desc = "This guidance package detects a target-position infront of itself, and guides the munition towards it."
Guidance.SeekDelay = 0.5 -- Guidance instance must wait this long between target seeks.

-- Callback values
Guidance.SeekCone = 20 -- Cone to acquire targets within.
Guidance.ViewCone = 25 -- Cone to retain targets within.
Guidance.MinimumDistance = 393.7 -- Minimum distance for a target to be considered. around 10m

--Currently acquired target.
--Guidance.Target = nil

local function AngleBetweenDirs(a, b)
	return math.deg(math.acos(math.Clamp(a:Dot(b), -1, 1)))
end

local function ComputeSeekGate(self, missile, missilePos)
	local forward = missile:GetForward()

	if IsValid(self.Target) then
		return (self.Target:WorldSpaceCenter() - missilePos):GetNormalized(), self.SeekCone * self.SeekReduction
	elseif missile.IOGTargetPos then
		return (missile.IOGTargetPos - missilePos):GetNormalized(), self.SeekCone * self.SeekReduction
	elseif missile.SlavePos then
		local desiredDir = (missile.SlavePos - missilePos):GetNormalized()
		local ang = AngleBetweenDirs(forward, desiredDir)
		if ang > self.ViewCone then
			local axis = forward:Cross(desiredDir)
			if axis:LengthSqr() > 0.0001 then
				local dirAng = forward:Angle()
				dirAng:RotateAroundAxis(axis:GetNormalized(), self.ViewCone)
				return dirAng:Forward(), self.SeekCone
			end
			return forward, self.SeekCone
		end
		return desiredDir, self.SeekCone
	end

	return forward, self.SeekCone
end

-- Groups nearby chaff and returns the strongest cloud inside the seek gate with its score
local function FindBestChaff(self, missile, missilePos, refDir, effSeekCone)
	if self.IRCCM >= 1 then return nil, 0 end

	local forward = missile:GetForward()
	local radiusSqr = ACE.FlareClusterRadius * ACE.FlareClusterRadius
	local now = CurTime()
	local clusters = {}

	for ent in pairs(ACE.GlobalEntities) do
		if not (IsValid(ent) and ent.IsChaff) then continue end

		local sig = ent.RadarSig * math.max(1 - (now - ent.SpawnTime) / ent.Life, 0)
		if sig <= 0 then continue end

		local pos = ent:WorldSpaceCenter()
		local matched = nil

		for _, cluster in ipairs(clusters) do
			if cluster.pos:DistToSqr(pos) <= radiusSqr then
				matched = cluster
				break
			end
		end

		if matched then
			local total = matched.sig + sig
			matched.pos = (matched.pos * matched.sig + pos * sig) / total
			matched.sig = total
		else
			clusters[#clusters + 1] = { pos = pos, sig = sig, ent = ent }
		end
	end

	local bestEnt, bestScore = nil, 0

	for _, cluster in ipairs(clusters) do
		local scaled = cluster.sig * (1 - self.IRCCM)
		if scaled < ACE.ChaffMinSignature then continue end

		local dir = (cluster.pos - missilePos):GetNormalized()
		if AngleBetweenDirs(forward, dir) > self.ViewCone then continue end

		local gateAng = AngleBetweenDirs(refDir, dir)
		if gateAng > effSeekCone then continue end

		if util.TraceLine({ start = missilePos, endpos = cluster.pos, mask = MASK_SOLID_BRUSHONLY }).Hit then continue end

		local score = scaled * (1 + 3 * (1 - math.Clamp(gateAng / math.max(effSeekCone, 0.001), 0, 1)))
		if score > bestScore then
			bestEnt, bestScore = cluster.ent, score
		end
	end

	return bestEnt, bestScore
end

-- A real target has a signature of 1, so a locked seeker only leaves it for a stronger chaff cloud
local function CheckChaffSeduction(self, missile)
	if self.Target.IsChaff or self.LastSeek + self.SeekDelay > CurTime() then return end
	self.LastSeek = CurTime()

	local missilePos = missile:GetPos()
	local refDir, effSeekCone = ComputeSeekGate(self, missile, missilePos)
	local chaff, score = FindBestChaff(self, missile, missilePos, refDir, effSeekCone)

	-- The reference direction points at the locked target, so it scores the full alignment bonus
	if chaff and score > 4 then
		self.Target = chaff
		self.LastTargetPos = nil
	end
end

function Guidance:Init()
	self.LastSeek = CurTime() - self.SeekDelay - 0.000001
	self.LastSeekTime = nil
	self.PendingTarget = nil
	self.LockProgress = 0
	self.LastTrackTime = nil
	self.LastTargetPos = nil
	self.IsPitbull = false
end

function Guidance:Configure(missile)

	self.ViewCone = ACE.GetGunValue(missile.BulletData, "viewcone") or Guidance.ViewCone
	self.ViewConeCos = math.cos(math.rad(self.ViewCone))
	self.SeekCone = ACE.GetGunValue(missile.BulletData, "seekcone") or Guidance.SeekCone
	self.SeekReduction = ACE.GetGunValue(missile.BulletData, "seekreduction") or ACE.MissileTrackGateMul
	self.LockTime = math.max(ACE.GetGunValue(missile.BulletData, "locktime") or ACE.MissileLockTime, 0)
	self.SeekerWarmup = math.max(ACE.GetGunValue(missile.BulletData, "seekerwarmup") or ACE.MissileSeekerWarmup, 0)
	self.PitbullRange = ACE.GetGunValue(missile.BulletData, "pitbullrange") or ACE.MissilePitbullRange
	self.IsPitbull = false
	self.IRCCM = math.Clamp(ACE.GetGunValue(missile.BulletData, "irccm") or 0, 0, 1)

end

-- Switches the missile to its own seeker
local function GoPitbull(self, missile)
	self.IsPitbull = true

	if missile.Launched then
		ACE.ActiveRadarMissiles[missile] = true
	end
end

--TODO: still a bit messy, refactor this so we can check if a flare exits the viewcone too.
function Guidance:GetGuidance(missile)

	local now = CurTime()

	-- Mid-course datalink phase via linked tracking radar before pitbull transition
	local radar = missile.LinkedRadar

	if not self.IsPitbull then
		local targetEnt = nil
		local targetEntry = nil

		if IsValid(radar) and radar.GetTrackedTargets then
			local tracked = radar:GetTrackedTargets()

			if IsValid(self.Target) then
				local entry = tracked[self.Target]
				if entry and (now - (entry.LastDetection or 0)) <= ACE.SARHMaxDetectionAge then
					targetEnt = self.Target
					targetEntry = entry
				end
			end

			if not targetEnt then
				targetEnt, targetEntry = radar:GetClosestTrackedTarget(missile.SlavePos)
			end
		end

		if IsValid(targetEnt) and targetEntry then
			self.Datalink = true

			if missile:GetPos():Distance(targetEntry.Pos) > self.PitbullRange then
				self.Target = targetEnt
				self.LockProgress = 1
				missile.LastTargetPos = targetEntry.Pos
				missile.TargetVelocity = targetEntry.Vel or vector_origin
				self.TargetPos = targetEntry.Pos
				return { TargetPos = targetEntry.Pos, ViewCone = self.ViewCone }
			end

			-- Hand the track over: the seeker must see the target itself, but needs no new lock time
			self.Target = nil
			self.PendingTarget = targetEnt
			self.LockProgress = 1
			GoPitbull(self, missile)
		else
			if self.Datalink then
				-- What the radar was tracking is not something the seeker has seen
				self.Target = nil
				self.LockProgress = 0

				-- Too far for the seeker: coast on the last prediction, the radar may find it again
				if missile.LastTargetPos and missile:GetPos():Distance(missile.LastTargetPos) > self.PitbullRange then
					return {}
				end
			end

			if missile.Launched then
				GoPitbull(self, missile)
			end
		end
	end

	self:CheckTarget(missile)

	if not IsValid(self.Target) then
		return {}
	end

	local missilePos = missile:GetPos()
	local targetPos = self.Target:GetPos() + Vector(0,0,25)

	local mfo	= missile:GetForward()
	local mdir	= (targetPos - missilePos):GetNormalized()
	local dot	= mfo:Dot(mdir)

	if dot < self.ViewConeCos then
		self.Target = nil
		self.PendingTarget = nil
		self.LockProgress = 0
		self.LastTargetPos = nil
		self.LastTrackTime = nil
		return {}
	end

	if self.LastTargetPos and self.LastTrackTime and now > self.LastTrackTime then
		missile.TargetVelocity = (targetPos - self.LastTargetPos) / (now - self.LastTrackTime)
	end
	self.LastTargetPos = targetPos
	self.LastTrackTime = now
	missile.LastTargetPos = targetPos

	self.TargetPos = targetPos
	return {TargetPos = targetPos, ViewCone = self.ViewCone}

end

function Guidance:CheckTarget(missile)

	if IsValid(self.Target) then
		CheckChaffSeduction(self, missile)
	else
		local curTime = CurTime()
		local prevSeekTime = self.LastSeekTime
		local cand = self:AcquireLock(missile)

		if cand == false then return end

		local dt = prevSeekTime and math.max(curTime - prevSeekTime, 0) or self.SeekDelay
		self.LastSeekTime = curTime

		if IsValid(cand) then
			if self.PendingTarget ~= cand then
				self.PendingTarget = cand
				self.LockProgress = 0
				dt = 0 -- nothing has been tracked yet
			end

			dt = math.min(dt, self.SeekDelay) -- time spent not looking does not count

			if self.LockTime <= 0 then
				self.LockProgress = 1
				self.Target = cand
			else
				local step = dt / self.LockTime
				self.LockProgress = math.min(self.LockProgress + step, 1)
				if self.LockProgress >= 1 then
					self.Target = cand
				end
			end
		else
			self.LockProgress = math.max((self.LockProgress or 0) - (2 * dt / math.max(self.LockTime, 0.001)), 0)
			if self.LockProgress <= 0 then
				self.PendingTarget = nil
			end
		end
	end

end

--Gets all valid targets, does not check angle
function Guidance:GetWhitelistedEntsInCone(missile)

	local missilePos = missile:GetPos()
	local foundAnim = {}

	-- Home-On-Jam: when jammed, home onto active ECM pods with world LOS
	if missile.IsJammed and missile.IsJammed ~= 0 then
		local ecmPods = ACE.ECMPods
		if ecmPods then
			for _, scanEnt in pairs(ecmPods) do
				if not IsValid(scanEnt) or not scanEnt.Active then continue end

				local entpos = scanEnt:GetPos()
				local dist = (entpos - missilePos):Length()
				if dist < self.MinimumDistance then continue end

				local LOStr = util.TraceLine({
					start = missilePos,
					endpos = entpos,
					collisiongroup = COLLISION_GROUP_WORLD,
					filter = function(ent) if ent:GetClass() ~= "worldspawn" then return false end end
				})

				if not LOStr.Hit then
					table.insert(foundAnim, scanEnt)
				end
			end
		end

		return foundAnim
	end

	local DPLRFAC = 65 - (self.SeekCone / 2)

	local ScanArray = ACE.GlobalEntities

	for scanEnt, _ in pairs(ScanArray) do

		-- skip any invalid entity
		if not IsValid(scanEnt) then continue end
		if ACE.HasParent(scanEnt) then continue end

		-- skip any flare from vision.
		if scanEnt:GetClass() == "ace_flare" or scanEnt.IsChaff then continue end

		local entpos = scanEnt:GetPos()
		local difpos = entpos - missilePos
		local dist = difpos:Length()

		-- skip any ent outside of minimun distance
		if dist < self.MinimumDistance then continue end

			local LOSdata = {}
			LOSdata.start			= missilePos
			LOSdata.endpos			= entpos
			LOSdata.collisiongroup	= COLLISION_GROUP_WORLD
			LOSdata.filter			= function( ent ) if ( ent:GetClass() ~= "worldspawn" ) then return false end end --Hits anything world related.
			LOSdata.mins			= Vector(0,0,0)
			LOSdata.maxs			= Vector(0,0,0)
			local LOStr = util.TraceHull( LOSdata )

			--Trace did not hit world
			if not LOStr.Hit then

				local ConeInducedGCTRSize = dist / 100 --2 meter wide tracehull for every 100m distance
				local GCtr = util.TraceHull( {
					start = entpos,
					endpos = entpos + difpos:GetNormalized() * 2000 ,
					collisiongroup  = COLLISION_GROUP_WORLD,
					mins = Vector( -ConeInducedGCTRSize, -ConeInducedGCTRSize, -ConeInducedGCTRSize ),
					maxs = Vector( ConeInducedGCTRSize, ConeInducedGCTRSize, ConeInducedGCTRSize ),
					filter = function( ent ) if ( ent:GetClass() ~= "worldspawn" ) then return false end end
				}) --Hits anything in the world.

				--Doppler testing fun
				local entvel = scanEnt:GetVelocity()

				local DPLR = missile:WorldToLocal(missilePos + entvel * 2)
				local Dopplertest = math.min(math.abs(entvel:Length() / math.max(math.abs(DPLR.Y), 0.01)) * 100, 10000)
				local Dopplertest2 = math.min(math.abs(entvel:Length() / math.max(math.abs(DPLR.Z), 0.01)) * 100, 10000)

				--Qualifies as radar target, if a target is moving towards the radar at 30 mph the radar will also classify the target.
				if (Dopplertest < DPLRFAC or Dopplertest2 < DPLRFAC or (math.abs(DPLR.X) > 880)) and ((math.abs(DPLR.X / entvel:Length()) > 0.3) or (not GCtr.Hit)) then
					--print("PassesDoppler")
					--Valid target
					--print(scanEnt)
					table.insert(foundAnim, scanEnt)
				end

			end


	end

	return foundAnim

end

-- Return the entity within the seek gate closest to the reference direction, or false when throttled by SeekDelay.
function Guidance:AcquireLock(missile)

	local curTime = CurTime()

	-- We make sure that it is seeking between the defined delay
	if self.LastSeek + self.SeekDelay > curTime then return false end

	self.LastSeek = curTime

	-- Part 1: get all whitelisted entities
	local found = self:GetWhitelistedEntsInCone(missile)

	-- Part 2: get a good seek target inside the ViewCone and Track Gate
	local missilePos = missile:GetPos()
	local forward = missile:GetForward()
	local refDir, effSeekCone = ComputeSeekGate(self, missile, missilePos)

	local bestent, bestScore = FindBestChaff(self, missile, missilePos, refDir, effSeekCone)

	for _, classifyent in pairs(found) do
		local entpos = classifyent:WorldSpaceCenter()
		local candDir = (entpos - missilePos):GetNormalized()

		if AngleBetweenDirs(forward, candDir) > self.ViewCone then continue end

		local gateAng = AngleBetweenDirs(refDir, candDir)
		if gateAng <= effSeekCone then
			debugoverlay.Sphere(entpos, 100, 5, Color(255, 100, 0, 255))

			local score = 1 + 3 * (1 - math.Clamp(gateAng / math.max(effSeekCone, 0.001), 0, 1))
			if score > bestScore then
				bestScore = score
				bestent = classifyent
			end
		end
	end

	if not bestent then return nil end

	return bestent
end

--Another Stupid Workaround. Since guidance degrees are not loaded when ammo is created
function Guidance:GetDisplayConfig(Type)

	local seekCone = ACE.Weapons.Guns[Type].seekcone * 2 or 0
	local ViewCone = ACE.Weapons.Guns[Type].viewcone * 2 or 0

	return
	{
		["Seeking"] = math.Round(seekCone, 1) .. " deg",
		["Tracking"] = math.Round(ViewCone, 1) .. " deg"
	}
end

ACE.RegisterGuidance( Guidance.Name, Guidance )
