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

-- True when any strip of the cloud reaches into the gate
local function CloudInGate(cloud, missilePos, refDir, sine, cosine)
	for _, strip in ipairs(cloud.ents) do
		if util.IsSphereIntersectingCone(strip:WorldSpaceCenter(), strip:GetCloudRadius(), missilePos, refDir, sine, cosine) then return true end
	end

	return false
end

-- The strip closest to the middle of the cloud, which is what the missile flies at
local function CentralStrip(cloud)
	local best, bestDistSqr = nil, math.huge

	for _, strip in ipairs(cloud.ents) do
		local distSqr = strip:WorldSpaceCenter():DistToSqr(cloud.pos)

		if distSqr < bestDistSqr then
			best, bestDistSqr = strip, distSqr
		end
	end

	return best
end

-- Returns the chaff cloud that reads strongest in the seek gate, as one of its strips, with its score
local function FindBestChaff(self, missile, missilePos, refDir, effSeekCone)
	if self.IRCCM >= 1 then return nil, 0 end

	local Lib = ACE.GuidanceLib
	local forward = missile:GetForward()
	local sine, cosine = math.sin(math.rad(effSeekCone)), math.cos(math.rad(effSeekCone))
	local strips = {}

	for ent in pairs(ACE.GlobalEntities) do
		if IsValid(ent) and ent.IsChaff then strips[#strips + 1] = ent end
	end

	local bestEnt, bestScore = nil, 0

	for _, cloud in ipairs(Lib.ChaffClouds(strips)) do
		local scaled = cloud.sig * (1 - self.IRCCM)
		if scaled < ACE.ChaffMinSignature then continue end

		local offset = cloud.pos - missilePos
		local dir = offset:GetNormalized()
		if Lib.AngleBetween(forward, dir) > self.ViewCone then continue end

		if not CloudInGate(cloud, missilePos, refDir, sine, cosine) then continue end
		if util.TraceLine({ start = missilePos, endpos = cloud.pos, mask = MASK_SOLID_BRUSHONLY }).Hit then continue end

		-- A wide cloud still counts for something with its centre outside the gate
		local angRadius = math.deg(math.asin(math.min(cloud.radius / math.max(offset:Length(), 1), 1)))
		local score = scaled * Lib.GateAlignment(Lib.AngleBetween(refDir, dir), effSeekCone + angRadius)

		if score > bestScore then
			bestEnt, bestScore = CentralStrip(cloud), score
		end
	end

	return bestEnt, bestScore
end

-- Flying across the seeker's line of sight hides the target among the clutter
local function IsNotching(target, missilePos)
	local vel = target:GetVelocity()
	local speed = vel:Length()
	if speed < ACE.ChaffNotchMinSpeed then return false end

	local los = (target:GetPos() - missilePos):GetNormalized()

	return math.abs(vel:Dot(los)) < speed * ACE.ChaffNotchRatio
end

-- A real target has a signature of 1, so a locked seeker only leaves it for a stronger chaff cloud
local function CheckChaffSeduction(self, missile)
	if self.Target.IsChaff or self.LastSeek + self.SeekDelay > CurTime() then return end
	self.LastSeek = CurTime()

	local missilePos = missile:GetPos()
	local refDir, effSeekCone = ACE.GuidanceLib.ComputeSeekGate(self, missile, missilePos)
	local chaff, score = FindBestChaff(self, missile, missilePos, refDir, effSeekCone)

	-- The reference direction points at the locked target, so it scores the full alignment bonus
	local needed = IsNotching(self.Target, missilePos) and ACE.ChaffNotchScore or ACE.ChaffScore

	if chaff and score > needed then
		self.Target = chaff
		self.LastTargetPos = nil
	end
end

function Guidance:Init()
	ACE.GuidanceLib.StartSeeker(self)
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
	local jammed = ACE.GetJamStrength(missile) > 0 -- no datalink through jamming

	if not self.IsPitbull then
		local targetEnt = nil
		local targetEntry = nil

		if not jammed and IsValid(radar) and radar.GetTrackedTargets then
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
				if not jammed and missile.LastTargetPos and missile:GetPos():Distance(missile.LastTargetPos) > self.PitbullRange then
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
		ACE.GuidanceLib.DropLock(self)
		return {}
	end

	ACE.GuidanceLib.TrackTarget(self, missile, targetPos)

	return {TargetPos = targetPos, ViewCone = self.ViewCone}

end

function Guidance:CheckTarget(missile)

	if IsValid(self.Target) then
		-- A jammed seeker leaves its target for a jammer it can see (home on jam)
		if ACE.GetJamStrength(missile) > 0 and self.Target:GetClass() ~= "ace_ecm" then
			local lastSeek = self.LastSeek
			local pod = self:AcquireLock(missile, true)
			if IsValid(pod) then
				self.Target = pod
				return
			end

			-- no jammer in view, so chaff gets its usual check on this same pass
			if pod == nil then self.LastSeek = lastSeek end
		end

		CheckChaffSeduction(self, missile)
		return
	end

	local cand = self:AcquireLock(missile)
	if cand == false then return end

	ACE.GuidanceLib.AdvanceLock(self, cand, ACE.GuidanceLib.SeekElapsed(self))

end

--Gets all valid targets, does not check angle
function Guidance:GetWhitelistedEntsInCone(missile)

	local missilePos = missile:GetPos()
	local foundAnim = {}

	-- Home-On-Jam: when jammed, home onto active ECM pods with world LOS
	if ACE.GetJamStrength(missile) > 0 then
		for _, pod in ipairs(ACE.GetActiveECMs()) do
			local entpos = pod:GetPos()

			if entpos:Distance(missilePos) >= self.MinimumDistance and ACE.GuidanceLib.HasWorldLOS(missilePos, entpos) then
				table.insert(foundAnim, pod)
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

			if ACE.GuidanceLib.HasWorldLOS(missilePos, entpos) then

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
-- ignoreChaff: home on jam only goes for emitters, chaff has to seduce the seeker as usual
function Guidance:AcquireLock(missile, ignoreChaff)

	local curTime = CurTime()

	-- We make sure that it is seeking between the defined delay
	if self.LastSeek + self.SeekDelay > curTime then return false end

	self.LastSeek = curTime

	-- Part 1: get all whitelisted entities
	local found = self:GetWhitelistedEntsInCone(missile)

	-- Part 2: get a good seek target inside the ViewCone and Track Gate
	local missilePos = missile:GetPos()
	local forward = missile:GetForward()
	local refDir, effSeekCone = ACE.GuidanceLib.ComputeSeekGate(self, missile, missilePos)

	local bestent, bestScore = nil, 0
	if not ignoreChaff then
		bestent, bestScore = FindBestChaff(self, missile, missilePos, refDir, effSeekCone)
	end

	for _, classifyent in pairs(found) do
		local entpos = classifyent:WorldSpaceCenter()
		local candDir = (entpos - missilePos):GetNormalized()

		if ACE.GuidanceLib.AngleBetween(forward, candDir) > self.ViewCone then continue end

		local gateAng = ACE.GuidanceLib.AngleBetween(refDir, candDir)
		if gateAng <= effSeekCone then
			debugoverlay.Sphere(entpos, 100, 5, Color(255, 100, 0, 255))

			local score = ACE.GuidanceLib.GateAlignment(gateAng, effSeekCone)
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
