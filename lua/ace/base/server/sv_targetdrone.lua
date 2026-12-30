-- Practice target for missile testing: a drone that orbits, turns side on to a missile coming
-- for it and drops chaff and flares. Superadmin commands:
--   ace_drone [speed] [evade 0/1] [countermeasures 0/1] [heat, 0 = only air friction]
--   ace_drone_remove

local Config = {
	Model        = "models/xqm/jetbody3.mdl",
	Speed        = 700,		-- units per second
	Distance     = 8000,	-- orbit centre, ahead of whoever spawns it
	Height       = 2500,	-- and above them
	OrbitRadius  = 3000,
	TurnRate     = 60,		-- degrees per second
	ClimbRate    = 200,		-- units per second, back to the orbit height
	Heat         = 500,		-- engine temperature IR seekers read, about that of a turbine
	ThreatRange  = 15000,	-- missiles closer than this and pointing at the drone are noticed
	ThreatCone   = 30,		-- degrees off the missile's nose
	ReactionTime = 0.5,		-- seconds before the drone starts to evade
	Launcher     = "40mmFGL", -- the countermeasure rounds it drops
	DropInterval = 0.25,
	Load         = 30,		-- drops before it has to reload
	ReloadTime   = 30,
	LookAhead    = 2000,	-- turns back when the world is this close in front
	RespawnDelay = 5		-- seconds until a shot down drone is replaced
}

local Drones = {}
local Generation = 0 -- bumped on removal, so pending respawns are dropped

local function Tell(ply, text)
	if IsValid(ply) then
		ply:ChatPrint("[Drone] " .. text)
	else
		print("[Drone] " .. text)
	end
end

local function Flat(vec)
	return Vector(vec.x, vec.y, 0):GetNormalized()
end

local function CountermeasureData(kind)
	local len = ACE.Weapons.Guns[Config.Launcher].round.maxlength

	return ACE.RoundTypes[kind].convert(nil, { RoundGunClass = Config.Launcher, RoundType = kind, PropLength = 1, ProjLength = len, FillerVol = 1000000, Tracer = 0, TwoPiece = 0 })
end

local function DropCountermeasures(drone, state)
	local pos = drone:GetPos() - state.Dir * 100 - Vector(0, 0, 40)

	for _, data in ipairs(state.Rounds) do
		data.Pos = pos
		data.Flight = Vector(0, 0, -1) * data.MuzzleVel * 39.37 + state.Dir * state.Speed
		ACE.RoundTypes[data.Type].create(drone, data)
	end
end

-- Closest approach of every launched missile, returns the nearest one that is coming for the drone
local function WatchMissiles(drone, state)
	local pos = drone:GetPos()
	local coneCos = math.cos(math.rad(Config.ThreatCone))
	local threat, threatDist = nil, Config.ThreatRange

	for missile in pairs(ACE.Missiles or {}) do
		if not IsValid(missile) or not missile.Launched then continue end

		local mpos = missile:GetPos()
		local rel = mpos - pos
		local track = state.Tracks[missile]
		local dist = rel:Length()

		if dist < threatDist and missile:GetForward():Dot((-rel):GetNormalized()) > coneCos then
			threat, threatDist = missile, dist

			if not track then
				track = { min = dist, rel = rel }
				state.Tracks[missile] = track
			end
		end

		if track then
			-- missiles move far between ticks, so measure along the segment they covered
			local step = rel - track.rel
			local frac = math.Clamp(-track.rel:Dot(step) / math.max(step:LengthSqr(), 1), 0, 1)
			track.min = math.min(track.min, (track.rel + step * frac):Length())
			track.rel = rel
		end
	end

	for missile, track in pairs(state.Tracks) do
		if not IsValid(missile) or missile.MissileDetonated then
			Tell(state.Owner, "missile passed " .. math.Round(track.min) .. " units away")
			state.Tracks[missile] = nil
		end
	end

	return threat
end

local function Fly(drone, state, dt)
	local phys = drone:GetPhysicsObject()
	if not IsValid(phys) then return end

	local pos = drone:GetPos()
	local threat = WatchMissiles(drone, state)
	local now = CurTime()

	state.ThreatSince = threat and (state.ThreatSince or now) or nil
	local reacting = threat and now - state.ThreatSince >= Config.ReactionTime

	local toCentre = state.Centre - pos
	local inward = Flat(toCentre)
	local desired

	if reacting and state.Evade then
		-- side on to the missile, on whichever side needs the smaller turn
		local los = Flat(pos - threat:GetPos())
		desired = Vector(-los.y, los.x, 0)
		if desired:Dot(state.Dir) < 0 then desired = -desired end
	else
		local tangent = Vector(-inward.y, inward.x, 0)
		local off = Vector(toCentre.x, toCentre.y, 0):Length() - Config.OrbitRadius
		desired = (tangent + inward * math.Clamp(off / Config.OrbitRadius, -1, 1)):GetNormalized()
	end

	if util.TraceLine({ start = pos, endpos = pos + state.Dir * Config.LookAhead, mask = MASK_SOLID_BRUSHONLY }).Hit then
		desired = inward
	end

	local yaw = math.ApproachAngle(state.Dir:Angle().y, desired:Angle().y, Config.TurnRate * dt)
	state.Dir = Angle(0, yaw, 0):Forward()

	phys:Wake()
	phys:SetAngles(state.Dir:Angle())
	phys:SetAngleVelocity(vector_origin)
	phys:SetVelocity(state.Dir * state.Speed + Vector(0, 0, math.Clamp(toCentre.z, -Config.ClimbRate, Config.ClimbRate)))

	if not (reacting and state.Countermeasures) or now < state.NextDrop then return end

	DropCountermeasures(drone, state)
	state.Left = state.Left - 1
	state.NextDrop = now + Config.DropInterval

	if state.Left <= 0 then
		state.Left = Config.Load
		state.NextDrop = now + Config.ReloadTime
		Tell(state.Owner, "out of countermeasures, reloading")
	end
end

local function RemoveDrones()
	Generation = Generation + 1

	for drone in pairs(Drones) do
		Drones[drone] = nil
		SafeRemoveEntity(drone)
	end

	hook.Remove("Tick", "ACE_TargetDrone")
end

local Launch -- forward declared, a shot down drone launches its replacement

local function Think()
	for drone, state in pairs(Drones) do
		if IsValid(drone) then
			Fly(drone, state, engine.TickInterval())
		else
			Drones[drone] = nil
			Tell(state.Owner, "shot down, a new one in " .. Config.RespawnDelay .. " s")

			local generation = Generation
			timer.Simple(Config.RespawnDelay, function()
				if generation == Generation then Launch(state.Setup) end
			end)
		end
	end

	if not next(Drones) then hook.Remove("Tick", "ACE_TargetDrone") end
end

function Launch(setup)
	local forward, centre = setup.Forward, setup.Centre
	local start = centre + Vector(-forward.y, forward.x, 0) * Config.OrbitRadius

	if not util.IsInWorld(start) then return nil end

	local drone = ents.Create("prop_physics")
	drone:SetModel(Config.Model)
	drone:SetPos(start)
	drone:Spawn()

	local phys = drone:GetPhysicsObject()
	if not IsValid(phys) then
		drone:Remove()
		return nil
	end

	phys:EnableGravity(false)
	phys:EnableDrag(false)
	phys:SetDamping(0, 0)

	if IsValid(setup.Owner) then ACE.SetEntityOwner(drone, setup.Owner) end
	ACE.AddEntityToCollector(drone, true)
	drone.Heat = setup.Heat > 0 and setup.Heat or nil

	Drones[drone] = {
		Setup = setup,
		Owner = setup.Owner,
		Centre = centre,
		Dir = -forward,
		Speed = setup.Speed,
		Evade = setup.Evade,
		Countermeasures = setup.Countermeasures,
		Rounds = { CountermeasureData("CHF"), CountermeasureData("FLR") },
		Left = Config.Load,
		NextDrop = 0,
		Tracks = {}
	}

	hook.Add("Tick", "ACE_TargetDrone", Think)

	return drone
end

-- owner may be nil when spawned from the server console
function ACE.SpawnTargetDrone(owner, speed, evade, countermeasures, heat)
	local origin = IsValid(owner) and owner:GetPos() or vector_origin
	local forward = IsValid(owner) and Flat(owner:GetAimVector()) or Vector(1, 0, 0)

	return Launch({
		Owner = owner,
		Forward = forward,
		Centre = origin + forward * Config.Distance + Vector(0, 0, Config.Height),
		Speed = math.Clamp(speed or Config.Speed, 200, 3000),
		Evade = evade ~= false,
		Countermeasures = countermeasures ~= false,
		Heat = math.max(heat or Config.Heat, 0)
	})
end

local function Allowed(ply)
	return not IsValid(ply) or ply:IsSuperAdmin()
end

concommand.Add("ace_drone", function(ply, _, args)
	if not Allowed(ply) then return end

	local drone = ACE.SpawnTargetDrone(ply, tonumber(args[1]), args[2] ~= "0", args[3] ~= "0", tonumber(args[4]))
	Tell(ply, drone and "drone launched, ace_drone_remove takes it away" or "no room for the drone there, look across open ground")
end)

concommand.Add("ace_drone_remove", function(ply)
	if not Allowed(ply) then return end

	RemoveDrones()
	Tell(ply, "drones removed")
end)
