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
	self.LastTrackTime = nil
	self.LastTargetPos = nil
end

function Lib.DropLock(self)
	self.Target = nil
	self.PendingTarget = nil
	self.LockProgress = 0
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
	Groups entities that sit within radius of each other, such as a cloud of countermeasures.
	weigh returns how much an entity counts; those at zero or below are left out.
	Each cloud has pos (weighted centre), weight and ents, the first being the one that started it.
]]--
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
