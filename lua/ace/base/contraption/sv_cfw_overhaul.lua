local ACE = ACE or {}

-------------------------- CFW overhaul branch --------------------------
-- CFW keeps the masses up to date by itself on this branch, so they are only read

-- This class only exists on the overhaul branch. CFW isn't loaded yet, but its files are mounted
if not file.Exists("cfw/classes/base_sv.lua", "LUA") then return end

-------------------------- CFW functions --------------------------
do

	local ErrorMsg = "Contraption Framework (CFW) is not installed on the Server. Check ACE meets the required dependencies before using! Aborting..."

	function ACE.GetContraption( ent )
		if not CFW then ErrorNoHaltWithStack(ErrorMsg) return end
		if not IsEntity(ent) or not IsValid(ent) then return end
		return ent:CFW_GetContraption()
	end

	function ACE.GetContraptionTotalMass( con )
		if not CFW then ErrorNoHaltWithStack(ErrorMsg) return 0 end
		if not con then return 0 end
		return con.totalMass
	end

	function ACE.GetContraptionPhysicalMass( con )
		if not CFW then ErrorNoHaltWithStack(ErrorMsg) return 0 end
		if not con then return 0 end
		return con.physicalMass
	end

	function ACE.GetContraptionParentMass( con )
		if not CFW then ErrorNoHaltWithStack(ErrorMsg) return 0 end
		if not con then return 0 end
		return con.parentedMass
	end

	function ACE.GetContraptionMassRatio( con )
		if not CFW then ErrorNoHaltWithStack(ErrorMsg) return 0 end
		if not con or con.totalMass <= 0 then return 0 end
		return math.min(con.physicalMass / con.totalMass, 1)
	end
end
