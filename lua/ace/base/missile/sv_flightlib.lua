--[[
	Missile flight model ported from ArmoredCombatExtended dev. Used by the ordnance that
	defines round.flight; one without it falls back to the old flight in ace_missile.

	Kept as in dev on purpose, known quirks included, so the two can be compared and fixed one by one.
	Velocity is in m/s, positions in units, the nose is an Angle.
]]--

ACE.FlightLib = ACE.FlightLib or {}

local Lib = ACE.FlightLib

local UnitsPerMeter = 39.37

local function ClampAngle(ang, pitchMin, pitchMax, yawMin, yawMax)
	return Angle(math.Clamp(ang.p, pitchMin, pitchMax), math.Clamp(ang.y, yawMin, yawMax), 0)
end

local function ToWorld(base, localAng)
	local _, worldAng = LocalToWorld(vector_origin, localAng, vector_origin, base)
	return worldAng
end

local function ToLocal(base, worldAng)
	local _, localAng = WorldToLocal(vector_origin, worldAng, vector_origin, base)
	return localAng
end

-- Flips the sign of an error past half a turn, as dev does
local function FlipWrapped(value)
	if value > 180 or value < -180 then return -value end
	return value
end

--[[
	data: the round.flight table. thrustRatio: share of the full propellant load, scales the burn times.
	ignitionDelay: seconds the fuse holds the motor back.
]]--
function Lib.NewState(data, angle, velocity, now, thrustRatio, ignitionDelay)
	return {
		Data = data,
		Angle = Angle(angle.p, angle.y, 0),
		Velocity = Vector(velocity),
		Activation = now,
		IgnitionDelay = ignitionDelay or 0,
		BoostTime = (data.boostertime or 0) * thrustRatio,
		BurnTime = (data.burntime or 0) * thrustRatio,
		StraightTime = data.predictiondelay or 0,
		Kicked = false,
		P = Angle(), I = Angle(), D = Angle(),
	}
end

-- Seconds from launch until the last motor stage burns out
function Lib.MotorEndTime(state)
	local data = state.Data
	local boost = state.BoostTime > 0 and math.max(state.IgnitionDelay, data.boostdelay or 0) + state.BoostTime or state.IgnitionDelay

	return boost + (data.startdelay or 0) + state.BurnTime
end

local function ApplyMotor(state, dt, now, drowned)
	local data = state.Data
	local forward = state.Angle:Forward()

	if not state.Kicked then
		state.Kicked = true
		state.Velocity = state.Velocity + forward * (data.launchkick or 0)
	end

	if now <= state.Activation + state.IgnitionDelay then return end

	if state.BoostTime > 0 then
		if now > state.Activation + (data.boostdelay or 0) then
			if not drowned then
				state.Velocity = state.Velocity + forward * (data.boostacceleration or 0) * dt
			end

			state.BoostTime = state.BoostTime - dt

			-- The sustainer's delay and the scuttle time count from booster burnout
			if state.BoostTime <= 0 then
				state.Activation = now
			end
		end

		return
	end

	local elapsed = now - state.Activation - (data.startdelay or 0)

	if elapsed > 0 and elapsed < state.BurnTime and not drowned then
		state.Velocity = state.Velocity + forward * (data.thrust or 0) * dt
	end
end

-- PID on the angle between the line to the target and the flight path
local function PIDAim(state, targetAng, flightAng, dt)
	local gains = state.Data.pid or ACE.MissilePID

	local err = targetAng - flightAng
	err = ClampAngle(Angle(FlipWrapped(err.p), FlipWrapped(err.y), 0), -90, 90, -90, 90)

	local lastP = state.P
	state.P = err * gains.P
	state.I = ClampAngle(state.I + state.P * (dt * gains.IAccumulate), -10, 10, -10, 10)
	state.D = ClampAngle((state.P - lastP) * (1 / (dt + 0.001)), -100, 100, -100, 100)

	return ClampAngle(state.P + state.I * gains.I + state.D * gains.D, -90, 90, -90, 90)
end

local function Steer(state, pos, target, dt, now, speed, aoa, weathervane)
	local nose = state.Angle

	if not target then
		state.Angle = ToWorld(nose, Angle(math.Clamp(weathervane.p, 0, 100) * 2 * dt, 0, 0))
		return
	end

	local data = state.Data
	local offsetTarget = target + VectorRand():GetNormalized() * ACE.MissileAimNoise
	local heading = (offsetTarget - pos):Angle()
	local aim

	if state.StraightTime <= 0 then
		local correction = PIDAim(state, heading, state.Velocity:Angle(), dt)
		aim = ToLocal(nose, nose + correction)
	else
		state.P, state.I, state.D = Angle(), Angle(), Angle()
		aim = ToLocal(nose, heading)
	end

	local rate = (data.turnrate or 0) * dt * (speed ^ 2 / 10000) * math.cos(aoa) + (data.thrusterturnrate or 0) * dt
	local turned = ToWorld(nose, ClampAngle(aim, -rate, rate, -rate, rate))
	local rotate = now > state.Activation + ACE.MissileWeathervaneDelay and 1 or 0

	state.Angle = Angle(turned.p, turned.y, 0) + ClampAngle(weathervane, 0, 100, -100, 100) * (2 * dt * rotate)
end

--[[
	Advances one step and returns the displacement in units. target is the point to fly to, or nil.
	The nose ends up in state.Angle and the new velocity in state.Velocity.
]]--
function Lib.Step(state, pos, target, dt, now, drowned)
	local data = state.Data
	local speed = state.Velocity:Length()
	local flightDir = state.Velocity:GetNormalized()
	local facing = state.Angle:Forward()
	local aoa = math.min(math.abs(math.acos(math.Clamp(flightDir:Dot(facing), -1, 1))), ACE.MissileMaxLiftAngle)

	local weathervane = flightDir:Angle() - facing:Angle()
	weathervane = Angle(math.NormalizeAngle(weathervane.p), math.NormalizeAngle(weathervane.y), 0)

	if state.StraightTime > 0 then
		state.StraightTime = state.StraightTime - dt
	end

	ApplyMotor(state, dt, now, drowned)
	Steer(state, pos, target, dt, now, speed, aoa, weathervane)

	state.Velocity = state.Velocity - Vector(0, 0, ACE.MissileGravity * dt)

	local displacement = state.Velocity * (UnitsPerMeter * dt)

	-- Fins: moves part of the speed from the flight path to where the nose points
	local turn = (state.Angle:Forward() - flightDir) * (speed ^ 2 / 25 * math.cos(aoa))
	state.Velocity = state.Velocity + turn * (dt * (data.finefficiency or 0))

	local drag = (data.dragcoef or 0) * state.Velocity:LengthSqr() * (drowned and ACE.MissileWaterDragMul or 1)
	state.Velocity = state.Velocity - state.Velocity:GetNormalized() * (drag * dt)

	return displacement
end

-- True once the missile has outlived its fuse time, counted like dev from booster burnout
function Lib.Expired(state, now)
	local life = state.Data.fusetime

	return life ~= nil and now > state.Activation + life
end
