-- Destroying a rack that holds a real loaded missile
local CO = ACETest.log
local bot = player.CreateNextBot("zz_test")
bot.CheckLimit = function() return true end
local pos = Vector(-4000, 0, 1500)
local rack = MakeACE_Rack(bot, pos, Angle(), "1xRK")
rack:GetPhysicsObject():EnableMotion(false)
local data = { RoundData = { RoundGunClass = "AIM-9 AAM", RoundType = "HE", PropLength = 60, ProjLength = 60, FillerVol = 1000000, Tracer = 0, TwoPiece = 0, Guidance = "Infrared", Fuse = "Contact:AD=0" } }
local crate = MakeACE_Ammo(bot, pos + Vector(0, 200, 0), Angle(), Vector(200, 70, 70), data)
crate:GetPhysicsObject():EnableMotion(false)
rack:Link(crate)
crate.Load = true
rack:TriggerInput("Reload", 1)
timer.Create("zz_cook", 1, 60, function()
	local m = IsValid(rack) and rack.MissilePorts[1].Missile
	if not IsValid(m) or rack.Reloading then return end
	timer.Remove("zz_cook")
	CO[#CO + 1] = "loaded launched=" .. tostring(m.Launched)
	local original = ACE.PropDamage
	ACE.PropDamage = function() return { Kill = true, Damage = 1, Overkill = 1, Loss = 0 } end
	local ok, err = xpcall(function() rack:ACE_OnDamage(rack, {}, 1, 0, bot) end, debug.traceback)
	ACE.PropDamage = original
	CO[#CO + 1] = "chain ok=" .. tostring(ok) .. " " .. (ok and "" or tostring(err)) .. " detonated=" .. tostring(m.MissileDetonated)
	timer.Simple(3, function()
		CO[#CO + 1] = "missile removed=" .. tostring(not IsValid(m))
		CO[#CO + 1] = (ok and not IsValid(m) and "PASS" or "FAIL") .. " a loaded missile cooks off with its rack"
		if IsValid(rack) then rack:Remove() end
		if IsValid(crate) then crate:Remove() end
		if IsValid(bot) then bot:Kick("test done") end
		ACETest.done = true
	end)
end)
