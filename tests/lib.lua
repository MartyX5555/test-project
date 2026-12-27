-- Shared by every suite: results, completion flag and capture of Lua errors raised while it runs
ACETest = { log = {}, done = false, damage = ACETest and ACETest.damage }

function ACETest.report(line)
	ACETest.log[#ACETest.log + 1] = line
end

hook.Add("OnLuaError", "ace_test", function(err)
	if err:find("ace-2", 1, true) or err:find("RunString", 1, true) then ACETest.report("ERR " .. err) end
end)
