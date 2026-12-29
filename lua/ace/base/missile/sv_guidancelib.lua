--[[
	Shared calculations for missile guidances.

	This is a library, not a base class: each guidance is a complete file that decides
	when to lock, when to let go and what to do with the result, and calls in here only
	for what it does not want to write again. "self" is the guidance instance.
]]--

ACE = ACE or {}
ACE.GuidanceLib = ACE.GuidanceLib or {}

local Lib = ACE.GuidanceLib

function Lib.AngleBetween(a, b)
	return math.deg(math.acos(math.Clamp(a:Dot(b), -1, 1)))
end

-- True when the map does not stand between the two points
function Lib.HasWorldLOS(from, to)
	return not util.TraceLine({
		start = from,
		endpos = to,
		collisiongroup = COLLISION_GROUP_WORLD,
		filter = function(ent) if ent:GetClass() ~= "worldspawn" then return false end end
	}).Hit
end

-- 4 for a candidate on the reference direction, down to 1 at the edge of the seek cone
function Lib.GateAlignment(gateAng, seekCone)
	return 1 + 3 * (1 - math.Clamp(gateAng / math.max(seekCone, 0.001), 0, 1))
end

--[[
	Where the seeker is looking and how wide: narrowed around a locked or predicted target,
	towards the rack's designation when there is one, off the nose otherwise.
	Uses self.SeekCone, self.ViewCone and self.SeekReduction.
]]--
function Lib.ComputeSeekGate(self, missile, missilePos)
	local forward = missile:GetForward()

	if IsValid(self.Target) then
		return (self.Target:WorldSpaceCenter() - missilePos):GetNormalized(), self.SeekCone * self.SeekReduction
	elseif missile.IOGTargetPos then
		return (missile.IOGTargetPos - missilePos):GetNormalized(), self.SeekCone * self.SeekReduction
	elseif missile.SlavePos then
		local desiredDir = (missile.SlavePos - missilePos):GetNormalized()

		if Lib.AngleBetween(forward, desiredDir) > self.ViewCone then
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

-- State every seeker starts with, ready to look at once
function Lib.StartSeeker(self)
	self.LastSeek = CurTime() - self.SeekDelay - 0.000001
	self.LastSeekTime = nil
	self.PendingTarget = nil
	self.LockProgress = 0
	self.LostTime = 0
	self.LastTrackTime = nil
	self.LastTargetPos = nil
end

function Lib.DropLock(self)
	self.Target = nil
	self.PendingTarget = nil
	self.LockProgress = 0
	self.LostTime = 0
	self.LastTargetPos = nil
	self.LastTrackTime = nil
end

-- Time since the seeker last looked. Marks this moment as a look
function Lib.SeekElapsed(self)
	local now = CurTime()
	local elapsed = self.LastSeekTime and math.max(now - self.LastSeekTime, 0) or self.SeekDelay
	self.LastSeekTime = now

	return elapsed
end

--[[
	Builds or decays the lock of a seeker without a target, taking self.LockTime to complete.
	cand is what the seeker sees now, if anything.
]]--
function Lib.AdvanceLock(self, cand, dt)
	if not IsValid(cand) then
		self.LockProgress = math.max((self.LockProgress or 0) - (2 * dt / math.max(self.LockTime, 0.001)), 0)

		if self.LockProgress <= 0 then
			self.PendingTarget = nil
		end

		return
	end

	if self.PendingTarget ~= cand then
		self.PendingTarget = cand
		self.LockProgress = 0
		dt = 0 -- nothing has been tracked yet
	end

	dt = math.min(dt, self.SeekDelay) -- time spent not looking does not count

	if self.LockTime <= 0 then
		self.LockProgress = 1
	else
		self.LockProgress = math.min(self.LockProgress + dt / self.LockTime, 1)
	end

	if self.LockProgress >= 1 then
		self.Target = cand
	end
end

--[[
	Records where the target is, for velocity and inertial guidance.
	The velocity is taken from knownVel, or else from the previous position.
]]--
function Lib.TrackTarget(self, missile, targetPos, knownVel)
	local now = CurTime()

	if knownVel then
		missile.TargetVelocity = knownVel
	elseif self.LastTargetPos and self.LastTrackTime and now > self.LastTrackTime then
		missile.TargetVelocity = (targetPos - self.LastTargetPos) / (now - self.LastTrackTime)
	end

	self.LastTargetPos = targetPos
	self.LastTrackTime = now
	missile.LastTargetPos = targetPos
	self.TargetPos = targetPos
end

--[[
	Aims ahead of a moving target, by its velocity times the time the missile needs to close in.
	Only for ordnance on the ported flight model, and not while it is still on the rack.
]]--
function Lib.LeadTarget(self, missile, targetPos)
	local state = missile.FlightState
	if not state or not missile.Launched then return targetPos end

	local dist = targetPos:Distance(missile:GetPos())
	local closing = (dist - (self.LeadDist or 0)) / engine.TickInterval()
	self.LeadDist = dist

	local time

	if closing < 0 then
		time = math.Clamp(math.abs(dist / closing), 0, 5)
	else
		time = dist / math.max(state.Velocity:Length(), 1) / 39.37
	end

	return targetPos + (missile.TargetVelocity or vector_origin) * time
end

--[[
	Joins chaff strips into clouds, closest first. Clouds join when their centres are within
	ACE.ChaffMergeDistance, so wide strips that only touch at the edges stay apart.
	Each cloud has pos (weighted by signature), sig (the sum), radius (of its widest strip) and ents.
]]--
function Lib.ChaffClouds(strips)
	local clouds = {}

	for _, ent in ipairs(strips) do
		local sig = ent:GetRadarSignature()

		if sig > 0 then
			clouds[#clouds + 1] = { pos = ent:WorldSpaceCenter(), sig = sig, radius = ent:GetCloudRadius(), ents = { ent } }
		end
	end

	while true do
		local bestA, bestB, bestDist = nil, nil, math.huge

		for a = 1, #clouds do
			for b = a + 1, #clouds do
				local dist = clouds[a].pos:Distance(clouds[b].pos)

				if dist < bestDist and dist <= ACE.ChaffMergeDistance then
					bestA, bestB, bestDist = a, b, dist
				end
			end
		end

		if not bestA then return clouds end

		local cloud, other = clouds[bestA], table.remove(clouds, bestB)
		local total = cloud.sig + other.sig

		cloud.pos = (cloud.pos * cloud.sig + other.pos * other.sig) / total
		cloud.sig = total
		cloud.radius = math.max(cloud.radius, other.radius)
		table.Add(cloud.ents, other.ents)
	end
end

--[[
	Groups entities that sit within radius of each other, such as a cloud of countermeasures.
	weigh returns how much an entity counts; those at zero or below are left out.
	Each cloud has pos (weighted centre), weight and ents, the first being the one that started it.
]]--
-- Flying across an observer's line of sight hides the target among the clutter
function Lib.IsNotching(target, observerPos)
	local vel = target:GetVelocity()
	local speed = vel:Length()
	if speed < ACE.ChaffNotchMinSpeed then return false end

	local los = (target:GetPos() - observerPos):GetNormalized()

	return math.abs(vel:Dot(los)) < speed * ACE.ChaffNotchRatio
end

--[[
	The chaff cloud that drags a radar contact away from a notching target, and how far it
	drags it, 0..1. resistance 0..1 is the share of the cloud's signature the radar filters out.
]]
function Lib.ChaffDrag(clouds, target, radarPos, resistance)
	if not clouds[1] or not Lib.IsNotching(target, radarPos) then return end

	local pos = target:WorldSpaceCenter()
	local best, bestSig = nil, ACE.ChaffMinSignature

	for _, cloud in ipairs(clouds) do
		local sig = cloud.sig * (1 - resistance)

		if sig >= bestSig and cloud.pos:Distance(pos) <= ACE.RadarChaffRange then
			best, bestSig = cloud, sig
		end
	end

	if not best then return end

	return best, math.min(bestSig / ACE.RadarChaffFullSignature, 1)
end

function Lib.Cluster(entities, radius, weigh)
	local radiusSqr = radius * radius
	local clusters = {}

	for _, ent in ipairs(entities) do
		local weight = weigh(ent)
		if weight <= 0 then continue end

		local pos = ent:WorldSpaceCenter()
		local matched = nil

		for _, cluster in ipairs(clusters) do
			if cluster.pos:DistToSqr(pos) <= radiusSqr then
				matched = cluster
				break
			end
		end

		if matched then
			local total = matched.weight + weight
			matched.pos = (matched.pos * matched.weight + pos * weight) / total
			matched.weight = total
			matched.ents[#matched.ents + 1] = ent
		else
			clusters[#clusters + 1] = { pos = pos, weight = weight, ents = { ent } }
		end
	end

	return clusters
end

--[[
	Everything with line of sight that could hold heat, within the seeker's distance limits.
	Uses self.MinimumDistance and self.MaximumDistance.
]]--
function Lib.HeatSources(self, missile)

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

-- Heat the seeker reads from an entity, or nil for what it cannot track
function Lib.HeatOf(self, ent, dist)
	if ent.Heat then return self.SeekSensitivity * ent.Heat end

	-- Otherwise friction heat, skipping immovable physics props
	local phys = ent:GetPhysicsObject()
	if IsValid(phys) and not phys:IsMoveable() then return end

	return ACE.InfraredHeatFromProp(self, ent, dist)
end

--[[
	For a locked seeker that sees nothing new. Drops the lock once the target has been out of sight,
	or too cold, for ACE.MissileLockLossTime. dt is the time since the seeker last looked.
]]--
function Lib.HoldLock(self, missile, dt)
	local target = self.Target
	local from, to = missile:GetPos(), target:GetPos()
	local heat = Lib.HeatOf(self, target, math.max(from:Distance(to), 1))

	if heat and heat > ACE.AmbientTemp + self.HeatAboveAmbient and Lib.HasWorldLOS(from, to) then
		self.LostTime = 0
		return
	end

	self.LostTime = (self.LostTime or 0) + dt

	if self.LostTime >= ACE.MissileLockLossTime then
		Lib.DropLock(self)
	end
end

--[[
	The entity or flare cloud an infrared seeker prefers among found, and its score (NULL if none).
	Heat is read with self.SeekSensitivity against self.HeatAboveAmbient, clouds are discounted
	by self.IRCCM and everything must be inside self.ViewCone and the seek gate.
]]--
function Lib.BestHeatTarget(self, missile, found)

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
	local refDir, effSeekCone = Lib.ComputeSeekGate(self, missile, missilePos)
	local heatThreshold = ACE.AmbientTemp + self.HeatAboveAmbient

	local bestScore = -math.huge
	local bestEnt = NULL

	-- Evaluate non-flare entities
	for _, classifyent in ipairs(nonFlares) do
		local entpos = classifyent:WorldSpaceCenter()
		local difpos = entpos - missilePos
		local dist = difpos:Length()
		local heat = Lib.HeatOf(self, classifyent, dist)
		if not heat then continue end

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
