-- Real flare and chaff rounds: heat decay, lifetime and blast filtering
local RT = ACETest.log
local heats, processed = {}, 0
local bot = player.CreateNextBot("zz_test")
local len = ACE.Weapons.Guns["40mmFGL"].round.maxlength
local gun = ents.Create("prop_physics")
gun:SetModel("models/props_junk/popcan01a.mdl")
gun:SetPos(Vector(-4000, 0, 1500))
gun:Spawn()
gun:GetPhysicsObject():EnableMotion(false)
ACE.SetEntityOwner(gun, bot)

local function launch(kind, count)
	local data = ACE.RoundTypes[kind].convert(nil, { RoundGunClass = "40mmFGL", RoundType = kind, PropLength = 1, ProjLength = len, FillerVol = 1000000, Tracer = 0, TwoPiece = 0 })
	for i = 1, count do
		data.Pos, data.Flight = Vector(-4000, 100 + i * 10, 1500), Vector(0, 0, 1)
		ACE.RoundTypes[kind].create(gun, data)
	end
end

local function list(class)
	local t = {}
	for _, e in ipairs(ents.FindByClass(class)) do if e:GetOwner() == gun then t[#t + 1] = e end end
	return t
end

timer.Simple(0.5, function()
	launch("FLR", 5)
	launch("CHF", 5)
	local flares, chaff = list("ace_flare"), list("ace_chaff")
	RT[#RT + 1] = "flares=" .. #flares .. " chaff=" .. #chaff
	if chaff[1] then RT[#RT + 1] = "chaff heat=" .. chaff[1].Heat .. " sig=" .. math.Round(chaff[1].RadarSig, 2) .. " life=" .. math.Round(chaff[1].Life, 1) .. " flare life=" .. math.Round(flares[1].Life, 1) end
	timer.Simple(0.3, function()
		ACE.HE(Vector(-4000, 130, 1530), vector_up, 5, 5, game.GetWorld(), {}, game.GetWorld())
	end)
	for _, t in ipairs({ 0.6, 1.5, 2.2, 2.8, 3.4 }) do
		timer.Simple(t, function()
			local n, sum, c, damaged = 0, 0, 0, 0
			for _, f in ipairs(flares) do if IsValid(f) then n, sum = n + 1, sum + f.Heat if f.ACE and f.ACE.Health then damaged = damaged + 1 end end end
			for _, f in ipairs(chaff) do if IsValid(f) then c = c + 1 if f.ACE and f.ACE.Health then damaged = damaged + 1 end end end
			heats[t], processed = sum, processed + damaged
			RT[#RT + 1] = "t=" .. t .. " flares=" .. n .. " heat=" .. math.Round(sum) .. " chaff=" .. c .. " processedByHE=" .. damaged
		end)
	end
end)
timer.Simple(12, function()
	RT[#RT + 1] = "left flares=" .. #list("ace_flare") .. " chaff=" .. #list("ace_chaff")
	if IsValid(gun) then gun:Remove() end
	if IsValid(bot) then bot:Kick("test done") end
	local ok = heats[0.6] > 0 and heats[2.8] < heats[1.5] and heats[1.5] < heats[0.6] and heats[3.4] == 0
	RT[#RT + 1] = (ok and "PASS" or "FAIL") .. " flare heat fades to nothing"
	RT[#RT + 1] = (processed == 0 and "PASS" or "FAIL") .. " blasts skip flares and chaff"
	ACETest.done = true
end)
