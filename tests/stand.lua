-- Paste the test stand, load everything and fire each station with its own button
local FR = { log = ACETest.log }
local bot = player.CreateNextBot("zz_test")
bot.CheckLimit = function() return true end

local ok, dupe = AdvDupe2.Decode(file.Read("ace_tests/stand_dupe.txt", "DATA"))
local canModel = WireLib.CanModel
WireLib.CanModel = function(ply, ...) if ply == bot then return true end return canModel(ply, ...) end
FR.ents = AdvDupe2.duplicator.Paste(bot, table.Copy(dupe.Entities), table.Copy(dupe.Constraints), Vector(-3000, 0, 1500), Angle(), vector_origin, true)
WireLib.CanModel = canModel

-- keep the stand alive: its own blasts must not break it
local stand = {}
for _, e in pairs(FR.ents) do stand[e] = true end
ACETest.damage = ACETest.damage or ACE.Damage
ACE.Damage = function(ent, ...)
	if stand[ent] or (not ent.Launched and stand[ent.Launcher]) then return { Damage = 0, Overkill = 0, Loss = 0, Kill = false } end
	return ACETest.damage(ent, ...)
end

timer.Simple(3, function()
	local stations, globals = {}, {}
	for _, e in pairs(FR.ents) do
		if not IsValid(e) then continue end
		if e:GetClass() == "ace_rack" then
			local crate = e.AmmoLink[1]
			stations[#stations + 1] = { rack = e, fire = e.Inputs.Fire.Src, id = IsValid(crate) and crate.BulletData.Id or "?" }
			if IsValid(crate) then globals[crate.Inputs.Active.Src] = true end
			if e.Inputs["Activate Guidance"] and IsValid(e.Inputs["Activate Guidance"].Src) then globals[e.Inputs["Activate Guidance"].Src] = true end
		elseif e:GetClass() == "ace_trackingradar" and IsValid(e.Inputs.Active.Src) then
			globals[e.Inputs.Active.Src] = true
		end
	end
	table.sort(stations, function(a, b) return a.id < b.id end)
	FR.log[#FR.log + 1] = "ok=" .. tostring(ok) .. " stations=" .. #stations .. " globals=" .. table.Count(globals)
	for b in pairs(globals) do WireLib.TriggerOutput(b, "Out", 1) end

	local fired, pending = 0, {}
	for i, s in ipairs(stations) do pending[i] = s end

	-- reload times reach a bit over two minutes, so keep trying until every station has launched
	local started = CurTime()
	timer.Create("zz_fire", 2, 0, function()
		for i, s in pairs(pending) do
			local k = s.rack
			if not IsValid(k) then pending[i] = nil FR.log[#FR.log + 1] = "rack gone: " .. s.id continue end
			local loaded = {}
			for _, port in ipairs(k.MissilePorts) do if IsValid(port.Missile) then loaded[#loaded + 1] = port.Missile end end
			if k.Reloading or #loaded == 0 or not k.Ready then continue end
			pending[i] = nil
			WireLib.TriggerOutput(s.fire, "Out", 1)
			timer.Simple(0.1, function() WireLib.TriggerOutput(s.fire, "Out", 0) end)
			timer.Simple(0.8, function()
				for _, m in ipairs(loaded) do
					if not IsValid(m) or m.Launched then fired = fired + 1 return end
				end
				FR.log[#FR.log + 1] = "did not launch: " .. s.id
			end)
		end
		if table.IsEmpty(pending) or CurTime() - started > 200 then
			timer.Remove("zz_fire")
			timer.Simple(20, function()
				for _, s in pairs(pending) do FR.log[#FR.log + 1] = "never ready: " .. s.id end
				local alive = 0
				for _, m in ipairs(ents.FindByClass("ace_missile")) do if m.Launched and not m.MissileDetonated then alive = alive + 1 end end
				FR.log[#FR.log + 1] = "launched=" .. fired .. "/" .. #stations .. " stillFlying=" .. alive .. " seconds=" .. math.Round(CurTime() - started)
				ACE.Damage, ACETest.damage = ACETest.damage, nil
				for e in pairs(stand) do if IsValid(e) then e:Remove() end end
				if IsValid(bot) then bot:Kick("test done") end
				FR.log[#FR.log + 1] = (fired == #stations and "PASS" or "FAIL") .. " stand"
				ACETest.done = true
			end)
		end
	end)
end)
