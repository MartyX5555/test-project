-- Guidance, rack and chaff suites. Results go to ACETest
local made = {}
local base = Vector(0, 0, 600)
local log = ACETest.report

local function spawn(class, pos, ang)
	local ent = ents.Create(class)
	ent:SetPos(pos or base)
	ent:SetAngles(ang or angle_zero)
	ent:Spawn()
	made[#made + 1] = ent
	return ent
end

local total = 0
local function check(cond, label)
	if not cond then error(label, 2) end
	total = total + 1
end

local function suite(name, fn)
	total = 0
	local ok, err = pcall(fn)
	log((ok and "PASS " or "FAIL ") .. name .. " checks=" .. total .. (ok and "" or " " .. tostring(err)))
end

local function missile(id, pos)
	local m = spawn("ace_missile", pos)
	m:InitializePhysics(ACE.Weapons.Guns[id].round.model)
	m.BulletData = { Id = id, Caliber = 12.7, Type = "HE" }
	return m
end

local function hotProp(pos, heat)
	local p = ents.Create("prop_physics")
	p:SetModel("models/hunter/blocks/cube025x025x025.mdl")
	p:SetPos(pos)
	p:Spawn()
	p.Heat = heat
	made[#made + 1] = p
	return p
end

local function flare(pos, heat)
	local f = ents.Create("ace_flare")
	f:SetPos(pos)
	f.Heat = heat
	made[#made + 1] = f
	return f
end

local function around(dist, yaw)
	return base + Angle(0, yaw, 0):Forward() * dist
end

local bot = player.CreateNextBot("zz_test")

local function rack()
	local r = MakeACE_Rack(bot, base, angle_zero, "1xRK")
	made[#made + 1] = r
	return r
end

local function load(r, m)
	r.MissilePorts[1].Missile = m
	m.Launcher, m.PortId = r, 1
end

suite("rail_seeker", function()
	local r = rack()
	check(r.Inputs["Activate Guidance"], "input")
	for _, name in ipairs({ "AcquiredTarget", "LockProgress", "TargetDirection", "Current Missile", "Missile Info" }) do check(r.Outputs[name], "output " .. name) end
	local m = missile("AIM-9 AAM")
	local polls = 0
	m.Guidance = { Name = "Stub", SeekerWarmup = 0.5, LockProgress = 1, GetGuidance = function() polls = polls + 1 return { TargetPos = base + Vector(1000, 0, 0) } end }
	load(r, m)
	r.TargetPos = base + Vector(500, 50, 0)
	r:TriggerInput("Activate Guidance", 1)
	r:Think()
	check(polls == 0, "warmup")
	r.SeekerReadyTime, r.NextRailSeek = 0, 0
	r:Think()
	check(polls == 1 and m.SlavePos == r.TargetPos, "poll with SlavePos")
	check(r.Outputs.AcquiredTarget.Value == 1 and r.Outputs.LockProgress.Value == 1, "acquired")
	r:TriggerInput("Activate Guidance", 0)
	check(r.Outputs.AcquiredTarget.Value == 0 and not m.SlavePos, "reset")
end)

suite("gate_irccm_iog", function()
	local m = missile("AIM-9 AAM")
	local ir = table.Copy(ACE.Guidance.Infrared)
	ir:Init()
	ir:Configure(m)
	check(math.abs(ir.SeekCone - 21) < 0.01 and ir.IRCCM == 0.8 and ir.SeekReduction == 0.3, "AIM-9 values")
	local list = {}
	ir.GetWhitelistedEntsInCone = function() return list end
	local function lock() ir.LastSeek = 0 return (ir:AcquireLock(m)) end
	local target = hotProp(around(3000, 0), 500)
	local lateral = hotProp(around(3000, 8), 5000)
	list = { target, lateral }
	check(lock() == lateral, "hotter lateral wins before lock")
	ir.Target = target
	check(lock() == target, "gate rejects lateral once locked")
	ir.IRCCM = 0
	list = { target, flare(around(3000, 2), 300) }
	check(lock() == target, "single flare loses")
	list[#list + 1] = flare(around(3000, 2.1), 300)
	list[#list + 1] = flare(around(3000, 1.9), 300)
	check(lock():GetClass() == "ace_flare", "cluster wins")
	ir.IRCCM = 0.5
	check(lock() == target, "irccm attenuates")
	ir.IRCCM = 1
	list[#list + 1] = flare(around(3000, 2), 900)
	check(lock() == target, "irccm 1 ignores")
	ir.Target, ir.PendingTarget, ir.LockProgress, ir.LockTime, ir.IRCCM = nil, nil, 0, 1, 0
	list = { target }
	local function seek() ir.LastSeek, ir.LastSeekTime = 0, CurTime() - 0.5 ir:CheckTarget(m) end
	seek()
	check(ir.LockProgress == 0, "first look earns nothing")
	seek()
	check(not IsValid(ir.Target) and ir.LockProgress == 0.5, "lock builds")
	seek()
	check(ir.Target == target, "lock completes")

	local g = missile("AIM-9 AAM", base + Vector(0, 0, 400))
	g.Guidance = { Name = "Stub", GetGuidance = function() return {} end }
	g.Fuse = { GetDetonate = function() return false end, IsArmed = function() return false end }
	g.Launched, g.InRack, g.CanTrack, g.Filter = true, false, true, { g }
	g.CurPos, g.CurDir, g.LastVel = base + Vector(0, 0, 400), Vector(1, 0, 0), Vector(10, 0, 0)
	g.Gravity, g.ForceTdelay, g.TrackDelay, g.Motor, g.CutoutTime, g.FlightTime = 600, 0, 0, 0, 0, 0
	g.GhostPeriod = CurTime() + 100
	g.FlightState = ACE.FlightLib.NewState(ACE.Weapons.Guns["AIM-9 AAM"].round.flight, Angle(), Vector(), CurTime(), 1, 0)
	local last = base + Vector(2000, 0, 0)
	g.LastTargetPos, g.TargetVelocity, g.IOGEndTime = last, Vector(100, 0, 0), CurTime() + 1
	g:PerformFlight(0.1)
	check(g.IOGTargetPos and g.IOGTargetPos:Distance(last + Vector(10, 0, 0)) < 0.1, "iog extrapolates")
	g.IOGEndTime = CurTime() - 1
	g:PerformFlight(0.1)
	check(not g.IOGTargetPos and not g.LastTargetPos, "iog expires")
	g.Guidance.ViewCone = 30
	g.CurPos, g.CurDir, g.LastVel = base + Vector(0, 0, 400), Vector(1, 0, 0), Vector(10, 0, 0)
	g.FlightState.Angle, g.FlightState.Velocity = Angle(), Vector()
	g.LastTargetPos, g.IOGEndTime = base + Vector(0, 2000, 400), CurTime() + 1
	g:PerformFlight(0.1)
	check(not g.IOGTargetPos and not g.LastTargetPos, "iog stops outside the view cone")
end)

suite("radar_sarh_arh_rwr", function()
	local r = rack()
	local radar = spawn("ace_trackingradar", base + Vector(0, 100, 0))
	radar.Active, radar.Legal, radar.IsJammed = true, true, 0
	check(r:Link(radar) and r.LinkedRadar == radar, "link")
	check(not r:Link(radar), "duplicate link")
	r:PreEntityCopy()
	check(r.EntityMods.ACFRadarLink.entity == radar:EntIndex(), "dupe stores link")
	check(r:Unlink(radar) and not IsValid(r.LinkedRadar), "unlink")
	r:PostEntityPaste(bot, r, { [radar:EntIndex()] = radar })
	check(r.LinkedRadar == radar, "paste restores link")
	local target = hotProp(base + Vector(2000, 0, 0), 500)
	local function track(pos, age) radar.TrackedTargets = { [target] = { Pos = pos, Vel = Vector(), LastDetection = CurTime() - (age or 0) } } end
	local m = missile("AIM-9 AAM")
	local sarh = table.Copy(ACE.Guidance.Semiactive)
	sarh:Init()
	sarh:Configure(m)
	sarh.LockTime = 0
	local function ask() sarh.LastSeek = 0 return sarh:GetGuidance(m) end
	track(target:GetPos())
	check(not ask().TargetPos, "needs radar")
	m.LinkedRadar, m.Launched = radar, true
	check(ask().TargetPos, "guides on fresh track")
	track(target:GetPos(), ACE.SARHMaxDetectionAge + 1)
	check(not ask().TargetPos, "drops stale track")
	local a = missile("AIM-120 AAM", base + Vector(0, -100, 0))
	a.LinkedRadar, a.Launched = radar, true
	local arh = table.Copy(ACE.Guidance.Radar)
	arh:Init()
	arh:Configure(a)
	a.Guidance = arh
	track(a:GetPos() + Vector(arh.PitbullRange + 2000, 0, 0))
	check(arh:GetGuidance(a).TargetPos and not arh.IsPitbull, "datalink")
	track(a:GetPos() + Vector(2000, 0, 0))
	arh:GetGuidance(a)
	check(arh.IsPitbull and ACE.ActiveRadarMissiles[a], "pitbull")
	radar:SetPos(base)
	radar.LastSARHGuideTime = CurTime()
	for _, class in ipairs({ "ace_rwr_dir", "ace_rwr_sphere" }) do
		local rwr = spawn(class, base + Vector(1000, 0, 0), Angle(0, 180, 0))
		rwr:SetActive(true)
		rwr.IsLegal, rwr.LegalTick, rwr.checkLegalIn = true, 0, 1000
		rwr:Think()
		check(rwr.Outputs.LaunchWarning.Value == 1, class .. " raises")
		radar.LastSARHGuideTime = 0
		local saved = ACE.ActiveRadarMissiles
		ACE.ActiveRadarMissiles = {}
		rwr:Think()
		check(rwr.Outputs.LaunchWarning.Value == 0, class .. " clears")
		ACE.ActiveRadarMissiles = saved
		radar.LastSARHGuideTime = CurTime()
	end
	a:Dismount()
	check(not ACE.ActiveRadarMissiles[a], "dismount clears list")
end)

suite("rack_destroy_repair", function()
	local r = rack()
	r:SetPortDamaged(1, true)
	r:ACE_OnRepair()
	check(not r.MissilePorts[1].IsDamaged and not r.IsRackDamaged, "repair")
	local dismounts, detonations = 0, 0
	local m = missile("AIM-9 AAM")
	m.Dismount = function() dismounts = dismounts + 1 end
	m.Detonate = function() detonations = detonations + 1 end
	load(r, m)
	r.MissilePorts[1].OccupiedBy = m
	r:OnRemove()
	check(dismounts == 1 and detonations == 0, "OnRemove dismounts")
	local original = ACE.PropDamage
	ACE.PropDamage = function() return { Kill = true, Damage = 1, Overkill = 1, Loss = 0 } end
	local ok, err = pcall(function() r:ACE_OnDamage(r, {}, 1, 0, bot) r:ACE_OnDamage(r, {}, 1, 0, bot) end)
	ACE.PropDamage = original
	check(ok, "lethal damage " .. tostring(err))
	check(detonations == 1 and r.RackDestroying, "detonates once")
end)

suite("chaff", function()
	base = Vector(-4000, 0, 1500)
	local function chaff(pos, sig, age)
		local c = ents.Create("ace_chaff")
		c.Life, c.RadarSig = 10, sig
		c:SetPos(pos)
		c:Spawn()
		c:GetPhysicsObject():EnableMotion(false)
		c.SpawnTime = CurTime() - (age or 0)
		made[#made + 1] = c
		return c
	end
	local m = missile("AIM-120 AAM")
	local g = table.Copy(ACE.Guidance.Radar)
	g:Init()
	g:Configure(m)
	check(g.IRCCM == 0.7 and g.ViewCone == 60, "AIM-120 values")
	local target = hotProp(around(3000, 0), 0)
	local function seduce(irccm)
		g.Target, g.IRCCM, g.LastSeek = target, irccm, 0
		g:CheckTarget(m)
		return g.Target
	end
	local first = chaff(around(3000, 1), 2)
	check(first.Heat == 0 and first:GetClass() == "ace_chaff" and first.IsChaff, "chaff entity")
	check(seduce(0).IsChaff, "strong chaff takes the lock")
	check(seduce(1) == target, "irccm 1 ignores chaff")
	first.RadarSig = 1
	check(seduce(0.7) == target, "weak chaff loses at irccm 0.7")
	for i = 1, 5 do chaff(around(3000, 1 + i * 0.05), 1.2) end
	check(seduce(0.7).IsChaff, "cloud of chaff wins at irccm 0.7")
	for _, e in ipairs(made) do if IsValid(e) and e.IsChaff then e.SpawnTime = CurTime() - 9.5 end end
	check(seduce(0.7) == target, "aged chaff loses")
end)

suite("chaff_cloud", function()
	base = Vector(4000, 4000, 6000) -- clear of the other suites
	local function chaff(pos, sig, age)
		local c = ents.Create("ace_chaff")
		c.Life, c.RadarSig = 10, sig
		c:SetPos(pos)
		c:Spawn()
		c:GetPhysicsObject():EnableMotion(false)
		c.SpawnTime = CurTime() - (age or 0)
		made[#made + 1] = c
		return c
	end
	local Lib = ACE.GuidanceLib
	local fresh = chaff(base, 2)
	check(math.abs(fresh:GetCloudRadius() - 50) < 1 and math.abs(fresh:GetRadarSignature() - 2) < 0.02, "released small and strong")
	local old = chaff(base, 2, ACE.ChaffBloomTime)
	check(math.abs(old:GetCloudRadius() - 400) < 1 and math.abs(old:GetRadarSignature() - 1.4) < 0.02, "spread wide and weaker")
	check(chaff(base, 2, 10):GetRadarSignature() < 0.01, "nothing left at the end of its life")

	local function pair(dist, age) return #Lib.ChaffClouds({ chaff(base, 1, age), chaff(base + Vector(dist, 0, 0), 1, age) }) end
	check(pair(180) == 1 and pair(220) == 2, "fresh strips of a burst join")
	check(pair(180, 3) == 1 and pair(300, 3) == 2, "spread strips that barely touch stay apart")
	local cloud = Lib.ChaffClouds({ chaff(base, 1), chaff(base + Vector(20, 0, 0), 3) })[1]
	check(math.abs(cloud.sig - 4) < 0.05 and math.abs(cloud.pos.x - base.x - 15) < 1, "signature adds, centre leans to the stronger")

	local axis = Vector(1, 0, 0)
	local sine, cosine = math.sin(math.rad(4.5)), math.cos(math.rad(4.5))
	local function touches(side, radius) return util.IsSphereIntersectingCone(base + Vector(5000, side, 0), radius, base, axis, sine, cosine) end
	check(touches(600, 400) and not touches(600, 50), "a wide cloud reaches into the gate")
end)


suite("chaff_notch", function()
	base = Vector(4000, 4000, 3000) -- clear of the other suites
	local m = missile("AIM-120 AAM")
	local g = table.Copy(ACE.Guidance.Radar)
	g:Init()
	g:Configure(m)
	-- an entity's velocity cannot be faked, so the locked target is a stand in
	local vel = Vector()
	local pos = around(3000, 0)
	local target = {
		IsValid = function() return true end,
		GetPos = function() return pos end,
		WorldSpaceCenter = function() return pos end,
		GetVelocity = function() return vel end,
		GetClass = function() return "prop_physics" end,
	}
	local function seduced(v)
		vel = v
		g.Target, g.LastSeek = target, 0
		g:CheckTarget(m)
		return g.Target ~= target
	end
	check(not seduced(Vector(0, 900, 0)), "notching without chaff keeps the lock")
	local c = ents.Create("ace_chaff")
	c.Life, c.RadarSig = 10, 2.4
	c:SetPos(around(3000, 1))
	c:Spawn()
	c:GetPhysicsObject():EnableMotion(false)
	made[#made + 1] = c
	check(not seduced(Vector(900, 0, 0)), "one strip fails against a closing target")
	check(not seduced(Vector(0, ACE.ChaffNotchMinSpeed - 100, 0)), "or a slow one")
	check(seduced(Vector(0, 900, 0)), "one strip is enough against a beaming target")
	check(not seduced(Vector(600, 600, 0)), "a diagonal is not beaming")
	m.JamUntil, m.JamStrength = CurTime() + 10, 1
	check(not seduced(Vector(900, 0, 0)), "jamming does not let one strip skip the threshold")
	check(seduced(Vector(0, 900, 0)), "a jammed seeker still falls for chaff when the target beams")
end)

suite("radar_chaff", function()
	base = Vector(4000, -4000, 3000) -- clear of the other suites
	local radar = MakeACE_TrackingRadar(bot, base, angle_zero, "Large-TRACK")
	made[#made + 1] = radar
	radar.NextLegalCheck, radar.Legal = math.huge, true
	radar:SetActive(true)
	radar.InaccuracyMul = 0
	check(radar.ChaffResistance == 0.7, "the radar takes its resistance from its definition")

	local target = hotProp(base + Vector(3000, 0, 0), 0)
	local phys = target:GetPhysicsObject()
	phys:EnableGravity(false)
	ACE.AddEntityToCollector(target, true)
	local function contact(vel)
		phys:SetVelocity(vel)
		radar:Think()
		local entry = radar.TrackedTargets[target]
		return entry and entry.Pos:Distance(target:WorldSpaceCenter()) or -1, entry and entry.Vel:Length() or -1
	end
	local beam, closing = Vector(0, 900, 0), Vector(-900, 0, 0)
	check(contact(beam) < 50, "a beaming target without chaff is tracked where it is")

	local function strip(offset)
		local c = ents.Create("ace_chaff")
		c.Life, c.RadarSig = 10, 6
		c:SetPos(base + Vector(3000, 0, 0) + offset)
		c:Spawn()
		c:GetPhysicsObject():EnableMotion(false)
		made[#made + 1] = c
		return c
	end
	local far = strip(Vector(0, -1500, 0))
	check(contact(beam) < 50, "a distant cloud does nothing")
	far:Remove()

	local near = strip(Vector(0, -300, 0))
	local moved, speed = contact(beam)
	check(moved > 250 and speed < 100, "a near cloud drags the contact " .. moved .. " " .. speed)
	check(contact(closing) < 50, "a closing target is filtered by its speed")
	radar.ChaffResistance = 0.95
	check(contact(beam) < 50, "a radar that resists enough ignores it")
end)

suite("emitters", function()
	base = Vector(-4000, 0, 1500)
	local a, b = spawn("ace_trackingradar", base), spawn("ace_trackingradar", base + Vector(0, 300, 0))
	ACE.AddRadarEmitter(a)
	ACE.AddRadarEmitter(b)
	local ida, idb = ACE.radarIDs[a], ACE.radarIDs[b]
	check(ida and idb and ida ~= idb and ACE.GetRadarByID(idb) == b, "radars get their own ids")
	ACE.AddRadarEmitter(a)
	check(ACE.radarIDs[a] == ida, "id survives registering again")

	local pod = spawn("ace_ecm", base + Vector(3000, 0, 0))
	ACE.AddECMPod(pod)
	pod.Active = true
	a.Active, a.Legal, a.Cone, a.ICone, a.NextLegalCheck = true, true, 10, 10, math.huge
	a:Think()
	check(a.IsJammed == 0, "a pod that does nothing jams nothing")
	ACE.Jam(a, 0.5, 1)
	a:Think()
	check(a.IsJammed == 1, "jammed radar knows it")

	ACE.Jam(a, 0.2, 1)
	check(ACE.GetJamStrength(a) == 0.5, "the strongest jammer counts")
	a.JamUntil = CurTime() - 1
	check(ACE.GetJamStrength(a) == 0, "jamming runs out")

	local m = missile("AIM-120 AAM")
	local g = table.Copy(ACE.Guidance.Radar)
	g:Init()
	g:Configure(m)
	ACE.Jam(m, 1, 1)
	check(table.HasValue(g:GetWhitelistedEntsInCone(m), pod), "jammed missile homes on the pod")
end)

suite("jamming", function()
	base = Vector(-4000, 4000, 1500)
	local radar = MakeACE_TrackingRadar(bot, base, angle_zero, "Large-TRACK")
	made[#made + 1] = radar
	radar.NextLegalCheck, radar.Legal = math.huge, true
	ACE.AddRadarEmitter(radar) -- the collector only runs next tick
	radar:SetActive(true)
	radar.Burnthrough = 100 -- 3937 units, so both ranges fit in the map
	radar.Cone = 5
	radar.ICone = 5
	radar.InaccuracyMul, radar.DPLRFAC, radar.ConeInducedGCTRSize = 0, 62, 50

	local near, far = hotProp(base + Vector(2000, 0, 0), 0), hotProp(base + Vector(6000, 0, 0), 0)
	for _, p in ipairs({ near, far }) do
		p:GetPhysicsObject():EnableMotion(false)
		ACE.AddEntityToCollector(p, true)
	end
	radar:Think()
	check(radar.TrackedTargets[near] and radar.TrackedTargets[far], "a clear radar sees both")

	local pod = spawn("ace_ecm", base + Vector(9000, 0, 0))
	ACE.AddECMPod(pod)
	pod:TriggerInput("JamPos", radar:GetPos())
	pod.IsLegal = true
	pod:SetActive(true)
	pod:Think()
	check(pod.CurrentlyJamming == 0, "the pod warms up first")
	pod.ReadyAt, pod.LastThink = 0, CurTime() - 1
	local energy = pod.JamEnergy
	pod:Think()
	check(math.abs(energy - pod.JamEnergy - 10) < 0.5, "battery drains 10 per second")
	check(pod.CurrentlyJamming >= 1 and ACE.GetJamStrength(radar) > 0.8, "radar in the beam is jammed")
	check(radar.JamDir:Dot(Vector(1, 0, 0)) > 0.99, "and knows where from")

	radar:Think()
	check(radar.TrackedTargets[near] and not radar.TrackedTargets[far], "burns through only up close")
	check(next(radar:GetTrackedTargets()) ~= nil, "burnthrough tracks can be used")

	radar.JamUntil = 0
	pod:TriggerInput("JamDirection", Vector(0, 1, 0))
	pod:Think()
	check(ACE.GetJamStrength(radar) == 0, "a beam looking away does nothing")

	local m = missile("AIM-120 AAM", base + Vector(3000, 0, 0))
	m.Launched = true
	ACE.Missiles[m] = true
	pod:TriggerInput("JamPos", m:GetPos())
	pod:Think()
	check(ACE.GetJamStrength(m) > 0.5, "flying missiles get jammed")
	ACE.Missiles[m] = nil

	m:SetAngles(angle_zero)
	local g = table.Copy(ACE.Guidance.Radar)
	g:Init()
	g:Configure(m)
	g.IsPitbull = true
	g.Target = far -- ahead of the missile
	g.LastSeek = 0
	pod:SetPos(m:GetPos() + Vector(3000, 100, 0))
	g:CheckTarget(m)
	check(g.Target == pod, "a locked seeker goes for the jammer")

	local semi = table.Copy(ACE.Guidance.Semiactive)
	semi:Init()
	semi:Configure(m)
	local out = semi:GetGuidance(m)
	check(semi.Target == pod and out.TargetPos, "SARH homes on jam without a radar")
	m.JamUntil = 0
	check(semi:GetGuidance(m).TargetPos, "and keeps the jammer afterwards")

	local gps = table.Copy(ACE.Guidance.GPS)
	gps.GetWireTarget = function() return Vector(100, 0, 0) end
	gps.FirstGuidance = true
	check(gps:GetGuidance(m).TargetPos, "gps has its point")
	ACE.Jam(m, 1, 1)
	check(not gps:GetGuidance(m).TargetPos, "jammed gps loses it")

	for _, class in ipairs({ "ace_rwr_dir", "ace_rwr_sphere" }) do
		local rwr = spawn(class, pod:GetPos() + Vector(-500, 0, 0))
		rwr.Active, rwr.IsLegal, rwr.Legal, rwr.Cone, rwr.NextLegalCheck = true, true, true, 90, math.huge
		rwr:Think()
		check(rwr.Outputs.Detected.Value == 1, class .. " hears the jammer")
	end
end)

suite("new_guidances", function()
	base = Vector(-4000, -4000, 1500)
	local function guid(name, m)
		local g = table.Copy(ACE.Guidance[name])
		g:Init()
		g:Configure(m)
		return g
	end

	for name, weapon in pairs({ AntiRadiation = "AGM-45 ASM", SACLOS = "9M311 SAM", Beam_Riding = "AT-3 ASM", Top_Attack_IR = "FGM-148 ASM", Semiactive = "9M311 SAM" }) do
		check(table.HasValue(ACE.Weapons.Guns[weapon].guidance, name), weapon .. " offers " .. name)
		check(ACE.Guidance[name]:GetDisplayConfig(weapon), name .. " display")
		check(ACEM.CreateConfigurable(name, ACE.Guidance, { Id = weapon }, "guidance"), name .. " can be loaded")
	end

	local r = rack()
	local m = missile("AGM-45 ASM")
	m:SetAngles(angle_zero)
	m.Launcher = r

	local arm = guid("AntiRadiation", m)
	local radar = spawn("ace_trackingradar", base + Vector(3000, 0, 0))
	ACE.AddRadarEmitter(radar)
	radar.Active = false
	check(not arm:GetGuidance(m).TargetPos, "a silent radar is not seen")
	radar.Active, arm.LastSeek = true, 0
	check(arm:GetGuidance(m).TargetPos and arm.Target == radar, "locks an emitting radar")
	radar.Active = false
	check(not arm:GetGuidance(m).TargetPos and arm.Target == radar, "loses it while silent")
	radar.Active = true
	check(arm:GetGuidance(m).TargetPos, "and picks it up again")

	local saclos = guid("SACLOS", m)
	r:SetPos(base)
	r.TargetPos = vector_origin
	check(not saclos:GetGuidance(m).TargetPos, "no point, no command")
	r.TargetPos = base + Vector(2000, 100, 0)
	check(saclos:GetGuidance(m).TargetPos == r.TargetPos, "flies to the launcher's point")
	ACE.Jam(m, 1, 1)
	check(not saclos:GetGuidance(m).TargetPos, "jamming cuts the command")

	local beam = guid("Beam_Riding", m)
	check(not beam:GetGuidance(m).TargetPos, "jamming breaks the beam")
	m.JamUntil = 0
	m:SetPos(base + Vector(1000, 200, 0))
	local out = beam:GetGuidance(m).TargetPos
	local origin, dir = r:GetPos(), r:GetForward()
	check(out and (out - origin):GetNormalized():Dot(dir) > 0.999 and out:Distance(origin) > m:GetPos():Distance(origin), "aims down the beam, ahead")

	m:SetPos(base)
	local top = guid("Top_Attack_IR", m)
	local hot = hotProp(base + Vector(5000, 0, 0), 800)
	top.Target = hot
	top.CheckTarget = function() end
	check(math.abs(top:GetGuidance(m).TargetPos.z - (hot:GetPos().z + 25)) < 1, "straight on the rail")
	m.Launched = true
	check(top:GetGuidance(m).TargetPos.z > hot:GetPos().z + 500, "climbs when far")
	m:SetPos(base + Vector(4000, 0, 0))
	check(math.abs(top:GetGuidance(m).TargetPos.z - (hot:GetPos().z + 25)) < 1, "dives when close")
end)

suite("irccm_flares", function()
	base = Vector(4000, -4000, 1500)
	local m = missile("AIM-9 AAM")
	local ir = table.Copy(ACE.Guidance.Infrared)
	ir:Init()
	ir:Configure(m)
	check(ir.IRCCM == 0.8, "AIM-9 irccm")
	local list = {}
	ir.GetWhitelistedEntsInCone = function() return list end
	local function lock() ir.LastSeek = 0 return (ir:AcquireLock(m)) end
	local target = hotProp(around(3000, 0), 500)
	list = { target, flare(around(3000, 2), 1800) }
	check(lock() == target, "a weak flare does not beat a hot target")
	list[2] = flare(around(3000, 2), 9000)
	check(lock():GetClass() == "ace_flare", "a single strong flare can")
end)

suite("lock_loss", function()
	base = Vector(-4000, -4000, 1500)
	local m = missile("AIM-9 AAM")
	local ir = table.Copy(ACE.Guidance.Infrared)
	ir:Init()
	ir:Configure(m)
	local target = hotProp(around(3000, 0), 500)
	ir.Target = target
	ACE.GuidanceLib.HoldLock(ir, m, 5)
	check(ir.Target == target, "a visible hot target is kept")
	target.Heat = 0
	ACE.GuidanceLib.HoldLock(ir, m, ACE.MissileLockLossTime / 2)
	check(ir.Target == target, "kept for a moment once cold")
	ACE.GuidanceLib.HoldLock(ir, m, ACE.MissileLockLossTime / 2)
	check(not IsValid(ir.Target), "then dropped")
	target.Heat = 500
	ir.Target = target
	target:SetPos(Vector(base.x, base.y, -12900))
	ACE.GuidanceLib.HoldLock(ir, m, ACE.MissileLockLossTime)
	check(not IsValid(ir.Target), "dropped when the world hides it")
end)

suite("review_fixes", function()
	base = Vector(-4000, 0, 1500)
	local t = list.Get("SPECSRoundTypes")
	check(t.CHF and t.CHF.name == "[CHF] - Chaff" and t.FLR.name == "[FLR] - Flare", "chaff and flare in the menu")

	for _, name in ipairs({ "Infrared", "Radar", "Semiactive" }) do
		local m = missile("AIM-9 AAM")
		local g = table.Copy(ACE.Guidance[name])
		g:Init()
		g:Configure(m)
		local t2 = hotProp(base + Vector(3000, 0, 0), 500)
		local radar = { GetClosestTrackedTarget = function() return t2, { Pos = t2:GetPos() } end }
		g.GetWhitelistedEntsInCone = function() return { t2 } end
		if name == "Radar" then g.AcquireLock = function() return t2 end end
		local function look() g.LastSeek, g.LastSeekTime = 0, CurTime() - 20 g:CheckTarget(m, radar) return g.LockProgress end
		check(look() == 0, name .. " first look earns nothing")
		check(math.abs(look() - 0.625) < 0.01, name .. " a long pause counts as one look")
	end

	local m = missile("AIM-120 AAM")
	local g = table.Copy(ACE.Guidance.Radar)
	g:Init()
	g:Configure(m)
	local far = hotProp(base + Vector(12000, 0, 0), 0)
	local tracked = {}
	local radar = hotProp(base + Vector(0, 100, 0), 0)
	radar.GetTrackedTargets = function() return tracked end
	radar.GetClosestTrackedTarget = function() local e, v = next(tracked) return e, v end
	m.LinkedRadar, m.Launched = radar, true
	g.PitbullRange = 6000
	g.AcquireLock = function() return NULL end
	local function track(pos) tracked = { [far] = { Pos = pos, Vel = Vector(), LastDetection = CurTime() } } end
	local function ask() g.LastSeek = 0 return g:GetGuidance(m) end
	track(far:GetPos())
	check(ask().TargetPos, "datalink guides")
	tracked = {}
	check(not ask().TargetPos and not IsValid(g.Target) and not g.IsPitbull, "lost datalink drops the target")
	track(far:GetPos())
	check(ask().TargetPos, "datalink recovers")
	track(base + Vector(3000, 0, 0))
	g.AcquireLock = function() return far end
	ask()
	check(g.IsPitbull and g.Target == far, "handover locks at once")
	ACE.ActiveRadarMissiles[m] = nil

	local c = spawn("ace_chaff", base)
	check(c.Life >= 0.1, "empty countermeasure has a life")

	local sm = missile("AIM-9 AAM")
	local sarh = table.Copy(ACE.Guidance.Semiactive)
	sarh:Init()
	sarh:Configure(sm)
	local function try(ang, slave)
		local pos = base + Angle(0, ang, 0):Forward() * 3000
		local p = hotProp(pos, 0)
		sarh.Target, sarh.PendingTarget, sarh.LockProgress, sarh.LockTime, sarh.LastSeek = nil, nil, 0, 0, 0
		sm.SlavePos = slave and pos or nil
		sarh:CheckTarget(sm, { GetClosestTrackedTarget = function() return p, { Pos = pos } end })
		return sarh.Target == p
	end
	check(try(sarh.SeekCone - 3), "sarh inside seek cone")
	check(not try(sarh.SeekCone + 10), "sarh outside seek cone")
	check(try(sarh.SeekCone + 10, true), "sarh designated off the nose")
	check(not try(sarh.ViewCone + 10, true), "sarh beyond view cone")

	local im = missile("AIM-9 AAM")
	local ir = table.Copy(ACE.Guidance.Infrared)
	ir:Init()
	ir:Configure(im)
	ir.CheckTarget = function() end
	ir.Target = hotProp(base + Vector(3000, 0, 0), 500)
	ir:GetGuidance(im)
	im.TargetVelocity = Vector(700, 0, 0)
	ir.Target = hotProp(base + Vector(3000, 200, 0), 500)
	ir.LastTrackTime = CurTime() - 0.1
	ir:GetGuidance(im)
	check(im.TargetVelocity == Vector(700, 0, 0), "switching target keeps the velocity")
end)

suite("rack_refill_reload", function()
	local r = rack()
	r:GetPhysicsObject():EnableMotion(false)
	local function crate(offset, roundData)
		local c = MakeACE_Ammo(bot, base + offset, angle_zero, Vector(200, 70, 70), { RoundData = roundData })
		c:GetPhysicsObject():EnableMotion(false)
		c.Load = true
		made[#made + 1] = c
		return c
	end
	r:Link(crate(Vector(0, 200, 0), { RoundGunClass = "AIM-9 AAM", RoundType = "HE", PropLength = 60, ProjLength = 60, FillerVol = 1000000, Tracer = 0, TwoPiece = 0, Guidance = "Infrared", Fuse = "Contact:AD=0" }))
	r.Reloading = true
	r:LoadMissile()
	made[#made + 1] = r.MissilePorts[1].Missile
	local slow = r.ReloadTime
	local function think() r.TimeDelay = 0 r:Think() end
	local function left() return r.ReloadEndTime - CurTime() end

	local supply = crate(Vector(0, -100, 0), { RoundGunClass = "7.62mmMG", RoundType = "Refill" })
	think()
	check(r.ReloadTime < slow, "a supply crate shortens the reload in progress")
	local fast = r.ReloadTime
	r.ReloadLastThink = CurTime() - fast / 2
	think()
	check(math.abs(r.ReloadProgress - 0.5) < 0.05, "half loaded")
	supply.Load = false
	think()
	check(math.abs(r.ReloadTime - slow) < 0.01, "losing the crate slows it again")
	check(math.abs(left() - slow * (1 - r.ReloadProgress)) < 0.1, "the loaded part is kept")
	r.ReloadLastThink = CurTime() - slow
	think()
	check(not r.Reloading, "finished")
end)

for _, ent in ipairs(made) do
	if IsValid(ent) then ent:Remove() end
end
if IsValid(bot) then bot:Kick("test done") end
ACETest.done = true
