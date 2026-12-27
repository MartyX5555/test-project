--[[
	Single registry of radars and ECM pods, and the state of who is being jammed.
]]--

ACE = ACE or {}

ACE.radarEntities = ACE.radarEntities or {} -- [radar] = EntIndex
ACE.radarIDs      = ACE.radarIDs or {}      -- [radar] = ID, as reported by RWRs
ACE.ECMPods       = ACE.ECMPods or {}       -- [pod] = true
ACE.LastRadarID   = ACE.LastRadarID or 0

-- IDs are never reused, so a wired ID cannot end up pointing at another radar
function ACE.AddRadarEmitter(radar)
	ACE.radarEntities[radar] = radar:EntIndex()

	if not ACE.radarIDs[radar] then
		ACE.LastRadarID = ACE.LastRadarID + 1
		ACE.radarIDs[radar] = ACE.LastRadarID
	end
end

function ACE.RemoveRadarEmitter(radar)
	ACE.radarEntities[radar] = nil
	ACE.radarIDs[radar] = nil
end

function ACE.GetRadarByID(id)
	for radar, radarID in pairs(ACE.radarIDs) do
		if radarID == id and IsValid(radar) then return radar end
	end
end

function ACE.AddECMPod(pod)
	ACE.ECMPods[pod] = true
end

function ACE.RemoveECMPod(pod)
	ACE.ECMPods[pod] = nil
end

function ACE.GetActiveECMs()
	local pods = {}

	for pod in pairs(ACE.ECMPods) do
		if IsValid(pod) and pod.Active then pods[#pods + 1] = pod end
	end

	return pods
end

-- Everything a radar warning receiver can pick up, active or not
function ACE.GetEmitters()
	local emitters = {}

	for radar in pairs(ACE.radarEntities) do
		emitters[#emitters + 1] = radar
	end

	for pod in pairs(ACE.ECMPods) do
		emitters[#emitters + 1] = pod
	end

	return emitters
end

--[[
	Jamming lasts for a short time and has to be reapplied, so a jammer that stops,
	dies or looks away needs no cleanup. The strongest one in effect counts.
]]--
function ACE.Jam(target, strength, duration, dir)
	local now = CurTime()

	if now < (target.JamUntil or 0) and strength < target.JamStrength then return end

	target.JamStrength = strength
	target.JamUntil = now + duration
	target.JamDir = dir or vector_origin -- towards the jammer
end

-- 0 when not jammed
function ACE.GetJamStrength(target)
	return CurTime() < (target.JamUntil or 0) and target.JamStrength or 0
end
