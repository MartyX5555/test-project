-- Real missiles against a flying target that drops flares or chaff
local DB = { log = ACETest.log }
local shots = {}

local tr = util.TraceLine({ start = Vector(0, 0, 0), endpos = Vector(0, 0, -20000), mask = MASK_SOLID_BRUSHONLY })
local origin = Vector(0, 0, tr.HitPos.z + 2500)

local bot
for _, p in ipairs(player.GetBots()) do if p:Nick() == "zz_decoy" then bot = p end end
bot = bot or player.CreateNextBot("zz_decoy")
bot.CheckLimit = function() return true end

local safe = {}
ACETest.damage = ACETest.damage or ACE.Damage
ACE.Damage = function(ent, ...)
	if safe[ent] or (not ent.Launched and safe[ent.Launcher]) then return { Damage = 0, Overkill = 0, Loss = 0, Kill = false } end
	return ACETest.damage(ent, ...)
end

local function wait(t)
	local stop = CurTime() + t
	while CurTime() < stop do coroutine.yield() end
end

local function drop(kind, gun, pos, vel)
	local len = ACE.Weapons.Guns["40mmFGL"].round.maxlength
	local round = ACE.RoundTypes[kind]
	local data = round.convert(nil, { RoundGunClass = "40mmFGL", RoundType = kind, PropLength = 1, ProjLength = len, FillerVol = 1000000, Tracer = 0, TwoPiece = 0 })
	data.Pos = pos - Vector(0, 0, 40)
	data.Flight = Vector(0, 0, -1) * data.MuzzleVel * 39.37 + vel
	round.create(gun, data)
end

local function shot(s)
	local side = s.side
	local start = origin + Vector(s.range, -1500 * side, 0)
	local vel = Vector(0, s.speed * side, 0)
	if s.aspect then
		start = origin + Vector(s.range, 0, 0)
		vel = Vector(s.speed * (s.aspect == "tail" and 1 or -1), 0, 0)
	end

	local target = ents.Create("prop_physics")
	target:SetModel("models/hunter/blocks/cube1x1x1.mdl")
	target:SetPos(start)
	target:Spawn()
	ACE.SetEntityOwner(target, bot)
	local phys = target:GetPhysicsObject()
	phys:EnableGravity(false)
	phys:EnableDrag(false)
	phys:SetDamping(0, 0)

	local rack = MakeACE_Rack(bot, origin, Angle(), ACE.Weapons.Guns[s.id].rack or "1xRK")
	rack:GetPhysicsObject():EnableMotion(false)
	local crate = MakeACE_Ammo(bot, origin + Vector(-200, 0, 0), Angle(), Vector(200, 70, 70), { RoundData = { RoundGunClass = s.id, RoundType = "HE", PropLength = 60, ProjLength = 60, FillerVol = 1000000, Tracer = 0, TwoPiece = 0, Guidance = s.guidance, Fuse = "Contact:AD=0" } })
	crate:GetPhysicsObject():EnableMotion(false)
	safe = { [target] = true, [rack] = true, [crate] = true }

	local function fly()
		if IsValid(phys) then phys:Wake() phys:SetVelocity(vel) phys:SetAngleVelocity(vector_origin) end
	end
	hook.Add("Tick", "zz_decoy_fly", fly)

	rack:Link(crate)

	if s.heat then target.Heat = s.heat end
	if s.emitter then
		ACE.AddECMPod(target) -- a moving prop that emits is enough for a seeker
		target.Active = true
	end

	local radar
	if s.radar then
		radar = MakeACE_TrackingRadar(bot, origin + Vector(-100, 200, 0), Angle(), "Large-TRACK")
		radar:GetPhysicsObject():EnableMotion(false)
		radar:SetActive(true)
		safe[radar] = true
		rack:Link(radar)
	end

	-- What the player keeps doing while the missile flies
	local function aim()
		local dir = (target:GetPos() - origin):Angle()
		if radar then radar:SetAngles(dir) end
		if s.steer then rack:SetAngles(dir) end
		if s.command then rack:TriggerInput("Target Pos", target:GetPos()) end
	end
	crate.Load = true
	rack:TriggerInput("Reload", 1)

	local m
	local deadline = CurTime() + 8
	while CurTime() < deadline do
		m = rack.MissilePorts[1].Missile
		if IsValid(m) then rack.ReloadProgress = 1 end
		if IsValid(m) and not rack.Reloading and rack.Ready then break end
		coroutine.yield()
	end

	local result = { locked = false, decoyed = false, min = math.huge }
	if IsValid(m) then
		-- restart the target so loading time does not move it out of reach
		target:SetPos(start)
		rack:SetAngles((start - origin):Angle())
		rack:TriggerInput("Activate Guidance", 1)
		deadline = CurTime() + 3
		while CurTime() < deadline and rack.Outputs.AcquiredTarget.Value ~= 1 do
			rack.TargetPos = target:GetPos()
			aim()
			coroutine.yield()
		end
		result.locked = rack.Outputs.AcquiredTarget.Value == 1
		rack:SetAngles((target:GetPos() - origin):Angle())
		rack:TriggerInput("Fire", 1)

		local fired = CurTime()
		local dropped, nextDrop = 0, fired + s.first
		local lastPos, lastTarget
		while CurTime() - fired < 12 do
			if s.kind and dropped < s.count and CurTime() >= nextDrop then
				local n = s.interval == 0 and s.count or 1
				for i = 1, n do drop(s.kind, target, target:GetPos() + vel:GetNormalized() * (i * -15), vel) end
				dropped, nextDrop = dropped + n, CurTime() + s.interval
			end
			if not IsValid(m) or m.MissileDetonated then break end
			aim()
			result.peak = math.max(result.peak or 0, (m.CurPos or m:GetPos()).z - origin.z)
			local g = m.Guidance and m.Guidance.Target
			if IsValid(g) and (g:GetClass() == "ace_flare" or g.IsChaff) then result.decoyed = true end
			result.endTarget = IsValid(g) and (g == target and "target" or g:GetClass()) or "none"
			if m.Launched then
				local pos, tpos = m.CurPos or m:GetPos(), target:GetPos()
				result.launched = true
				-- closest approach inside the tick, the two move too fast to compare only at the ends
				if lastPos then
					local a, b = lastPos - lastTarget, pos - tpos
					local d = b - a
					local f = math.Clamp(-a:Dot(d) / math.max(d:LengthSqr(), 0.001), 0, 1)
					result.min = math.min(result.min, (a + d * f):Length())
				end
				lastPos, lastTarget = pos, tpos
			end
			coroutine.yield()
		end
		if IsValid(m) and m.MissileDetonated and lastPos then result.min = math.min(result.min, m:GetPos():Distance(target:GetPos())) end
		result.time = CurTime() - fired
	end

	local verdict = "INFO"
	if not s.kind and not s.report then
		verdict = result.min < (s.tolerance or 150) and "PASS" or "FAIL"
	elseif s.id == "AIM-9 AAM" then
		-- a single flare may or may not work, depending on range and heat
		verdict = s.count == 1 and "INFO" or result.decoyed and "PASS" or "FAIL"
	end
	DB.log[#DB.log + 1] = verdict .. " " .. string.format("%s | %s | side=%d lock=%s launched=%s decoyed=%s end=%s miss=%s t=%.1f", s.id, s.name, side,
		tostring(result.locked), tostring(result.launched or false), tostring(result.decoyed), tostring(result.endTarget),
		result.min == math.huge and "?" or tostring(math.Round(result.min)), result.time or 0) .. (s.heat and (" peak=" .. math.Round(result.peak or 0)) or "")

	hook.Remove("Tick", "zz_decoy_fly")
	ACE.RemoveECMPod(target)
	for _, e in ipairs({ target, rack, crate, radar }) do if IsValid(e) then e:Remove() end end
	if IsValid(m) then m:Remove() end
	for _, class in ipairs({ "ace_flare", "ace_chaff" }) do for _, e in ipairs(ents.FindByClass(class)) do if e:GetOwner() == target then e:Remove() end end end
	wait(1.5)
end

-- Clean shots must hit and flares must draw the AIM-9 off. Chaff rows are reported for balance only,
-- as is the AIM-120 at 6000: that range is under its minimum
for _, w in ipairs({ { "AIM-9 AAM", "Infrared", "FLR" }, { "AIM-120 AAM", "Radar", "CHF" } }) do
	for _, p in ipairs({ { "clean r=6000", 6000, 0 }, { "clean r=12000", 12000, 0 }, { "cm1 r=12000", 12000, 1 }, { "cm2 r=12000", 12000, 2 }, { "cm5 r=12000", 12000, 5 }, { "clean tail r=10000", 10000, 0, "tail" }, { "cm15 tail r=10000", 10000, 15, "tail" } }) do
		shots[#shots + 1] = { id = w[1], guidance = w[2], kind = p[3] > 0 and w[3] or nil, name = p[1], aspect = p[4], side = 1, range = p[2], speed = 700, first = 0.2, interval = 0, count = p[3], report = w[1] == "AIM-120 AAM" and p[2] == 6000 }
	end
end

-- The guidances ported from ArmoredCombatExtended, against a slow target
for _, g in ipairs({
	{ "AGM-45 ASM", "AntiRadiation", 12000, { emitter = true, speed = 250 } }, -- slow motor, made for emitters that barely move
	{ "9M311 SAM", "SACLOS", 10000, { command = true } },
	{ "9M311 SAM", "Semiactive", 10000, { radar = true, tolerance = 300 } }, -- the radar track carries random error
	{ "Ataka ASM", "Beam_Riding", 8000, { steer = true } },
	{ "AT-3 ASM", "Beam_Riding", 5000, { steer = true } },
	{ "FGM-148 ASM", "Top_Attack_IR", 12000, { heat = 800 } },
}) do
	local s = { id = g[1], guidance = g[2], name = g[2], side = 1, range = g[3], speed = 500, first = 0.2, interval = 0, count = 0 }
	table.Merge(s, g[4])
	shots[#shots + 1] = s
end

local co = coroutine.create(function()
	for _, s in ipairs(shots) do shot(s) end
end)

local function finish()
	timer.Remove("zz_decoy")
	hook.Remove("Tick", "zz_decoy_fly")
	ACE.Damage, ACETest.damage = ACETest.damage, nil
	if IsValid(bot) then bot:Kick("test done") end
	ACETest.done = true
end

timer.Create("zz_decoy", 0.015, 0, function()
	local ok, err = coroutine.resume(co)
	if not ok then DB.log[#DB.log + 1] = "ERR " .. tostring(err) .. " " .. debug.traceback(co) end
	if not ok or coroutine.status(co) == "dead" then finish() end
end)
