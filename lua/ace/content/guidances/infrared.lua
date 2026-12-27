local ACE = ACE or {}
local Guidance = {}

Guidance.Name = "Infrared"
Guidance.desc = "This guidance package detects hot targets infront of itself, and guides the munition towards it."
Guidance.SeekDelay = 0.5 -- Re-seek drastically reduced cost so we can re-seek

-- Callback values
Guidance.Target = nil --Currently acquired target.
Guidance.SeekCone = 20 -- Cone to acquire targets within.
Guidance.ViewCone = 25 -- Cone to retain targets within.
Guidance.MinimumDistance = 200 -- Minimum distance for a target to be considered. ~5m
Guidance.MaximumDistance = 20000 -- -- Maximum distance for a target to be considered.
Guidance.SeekSensitivity = 1 --Sensitivity of the IR Seeker, higher sensitivity is for aircraft
Guidance.HeatAboveAmbient = 5 --Defines how many degrees are required above the ambient one to consider a target

function Guidance:Init()
	ACE.GuidanceLib.StartSeeker(self)
end

function Guidance:Configure(missile)

	self.ViewCone			= (ACE.GetGunValue(missile.BulletData, "viewcone") or Guidance.ViewCone) * 1.2
	self.ViewConeCos		= math.cos(math.rad(self.ViewCone))
	self.SeekCone			= (ACE.GetGunValue(missile.BulletData, "seekcone") or Guidance.SeekCone) * 1.2
	self.SeekSensitivity	= ACE.GetGunValue(missile.BulletData, "seeksensitivity") or Guidance.SeekSensitivity
	self.IRCCM				= math.Clamp(ACE.GetGunValue(missile.BulletData, "irccm") or 0, 0, 1)
	self.SeekReduction		= ACE.GetGunValue(missile.BulletData, "seekreduction") or ACE.MissileTrackGateMul
	self.LockTime			= math.max(ACE.GetGunValue(missile.BulletData, "locktime") or ACE.MissileLockTime, 0)
	self.SeekerWarmup		= math.max(ACE.GetGunValue(missile.BulletData, "seekerwarmup") or ACE.MissileSeekerWarmup, 0)

end

--TODO: still a bit messy, refactor this so we can check if a flare exits the viewcone too.
function Guidance:GetGuidance(missile)

	self:CheckTarget(missile)

	if not IsValid(self.Target) then
		return {}
	end

	local missilePos = missile:GetPos()
	local targetPos = self.Target:GetClass() == "ace_flare" and self.Target:WorldSpaceCenter() or (self.Target:GetPos() + Vector(0, 0, 25))

	local mfo	= missile:GetForward()
	local mdir	= (targetPos - missilePos):GetNormalized()
	local dot	= mfo:Dot(mdir)

	if dot < self.ViewConeCos then
		ACE.GuidanceLib.DropLock(self)
		return {}
	end

	-- The jump between two targets, such as from a plane to a flare, is not a velocity
	if self.TrackedEnt ~= self.Target then
		self.TrackedEnt = self.Target
		self.LastTrackTime = nil
	end

	ACE.GuidanceLib.TrackTarget(self, missile, targetPos)

	return {TargetPos = targetPos, ViewCone = self.ViewCone * 1.3}

end

function Guidance:CheckTarget(missile)

	local cand = self:AcquireLock(missile)
	if cand == false then return end

	local dt = ACE.GuidanceLib.SeekElapsed(self)

	-- With a lock, the best thing seen takes it over at once
	if IsValid(self.Target) then
		if IsValid(cand) then self.Target = cand end
		return
	end

	ACE.GuidanceLib.AdvanceLock(self, cand, dt)
end

function Guidance:GetWhitelistedEntsInCone(missile)

	local ScanArray = ACE.GlobalEntities
	if not next(ScanArray) then return {} end

	local missilePos       = missile:GetPos()
	local WhitelistEnts    = {}

	for scanEnt, _ in pairs(ScanArray) do

		-- skip any invalid entity
		if not IsValid(scanEnt) then continue end
		if not scanEnt.Heat and ACE.HasParent(scanEnt) then continue end

		local entpos = scanEnt:GetPos()
		local dist = (entpos - missilePos):Length()

		-- skip any ent outside of minimun distance
		if dist < self.MinimumDistance then continue end

		-- skip any ent far than maximum distance
		if dist > self.MaximumDistance then continue end

		if ACE.GuidanceLib.HasWorldLOS(missilePos, entpos) then
			table.insert(WhitelistEnts, scanEnt)
		end

	end

	return WhitelistEnts
end

-- Return the best entity and score within the seek gate, or false when throttled by SeekDelay.
function Guidance:AcquireLock(missile)

	local curTime = CurTime()

	if self.LastSeek + self.SeekDelay > curTime then return false, 0 end
	self.LastSeek = curTime

	-- Part 1: get all ents with line of sight
	local found = self:GetWhitelistedEntsInCone(missile)

	-- Part 2: separate non-flares and flares
	if not next(found) then return NULL, 0 end

	local nonFlares = {}
	local flares = {}

	for _, classifyent in ipairs(found) do
		if classifyent:GetClass() == "ace_flare" then
			table.insert(flares, classifyent)
		else
			table.insert(nonFlares, classifyent)
		end
	end

	local missilePos = missile:GetPos()
	local forward = missile:GetForward()
	local Lib = ACE.GuidanceLib
	local refDir, effSeekCone = Lib.ComputeSeekGate(self, missile, missilePos)
	local heatThreshold = ACE.AmbientTemp + self.HeatAboveAmbient

	local bestScore = -math.huge
	local bestEnt = NULL

	-- Evaluate non-flare entities
	for _, classifyent in ipairs(nonFlares) do
		local entpos = classifyent:WorldSpaceCenter()
		local difpos = entpos - missilePos
		local dist = difpos:Length()
		local heat

		-- If the target is a heat emitter, track its heat
		if classifyent.Heat then
			heat = self.SeekSensitivity * classifyent.Heat
		else
			-- Otherwise track friction heat, skipping immovable physics props
			local physEnt = classifyent:GetPhysicsObject()
			if IsValid(physEnt) and not physEnt:IsMoveable() then continue end

			heat = ACE.InfraredHeatFromProp(self, classifyent, dist)
		end

		-- Skip if not hotter than AmbientTemp in deg C
		if heat <= heatThreshold then continue end

		local candDir = difpos:GetNormalized()
		if Lib.AngleBetween(forward, candDir) > self.ViewCone then continue end

		local gateAng = Lib.AngleBetween(refDir, candDir)
		if gateAng > effSeekCone then continue end

		local alignMul = Lib.GateAlignment(gateAng, effSeekCone)
		local score = heat * alignMul
		if score > bestScore then
			bestScore = score
			bestEnt = classifyent
		end
	end

	-- Evaluate flare thermal clusters (skipped entirely if IRCCM >= 1)
	if self.IRCCM < 1 and next(flares) then
		-- A cloud weighs the heat the seeker reads from it
		local clusters = Lib.Cluster(flares, ACE.FlareClusterRadius, function(flare)
			return self.SeekSensitivity * (flare.Heat or 0)
		end)

		for _, cluster in ipairs(clusters) do
			local scaledHeat = cluster.weight * (1 - self.IRCCM)
			if scaledHeat <= heatThreshold then continue end

			local bestDistSqr = math.huge
			local repEnt = nil
			for _, flare in ipairs(cluster.ents) do
				local dSqr = flare:WorldSpaceCenter():DistToSqr(cluster.pos)
				if dSqr < bestDistSqr then
					bestDistSqr = dSqr
					repEnt = flare
				end
			end

			if not IsValid(repEnt) then continue end

			local candDir = (cluster.pos - missilePos):GetNormalized()
			if Lib.AngleBetween(forward, candDir) > self.ViewCone then continue end

			local gateAng = Lib.AngleBetween(refDir, candDir)
			if gateAng > effSeekCone then continue end

			local alignMul = Lib.GateAlignment(gateAng, effSeekCone)
			local score = scaledHeat * alignMul
			if score > bestScore then
				bestScore = score
				bestEnt = repEnt
			end
		end
	end

	return bestEnt, bestScore
end

--Another Stupid Workaround. Since guidance degrees are not loaded when ammo is created
function Guidance:GetDisplayConfig(Type)

	local seekCone =  (ACE.Weapons.Guns[Type].seekcone or 0 ) * 2
	local ViewCone = (ACE.Weapons.Guns[Type].viewcone or 0 ) * 2

	return
	{
		["Seeking"] = math.Round(seekCone, 1) .. " deg",
		["Tracking"] = math.Round(ViewCone, 1) .. " deg"
	}
end

ACE.RegisterGuidance( Guidance.Name, Guidance )
