local ACE = ACE or {}

-------------------------- CFW main branch --------------------------
-- Self-contained: delete this file once overhaul is released

-- This class only exists on the overhaul branch. CFW isn't loaded yet, but its files are mounted
if file.Exists("cfw/classes/base_sv.lua", "LUA") then return end

-------------------------- Contraption data --------------------------
-- CFW main doesn't track physical and parented masses, so ACE keeps them on each contraption and family.
-- They are always updated before the ace.cfw hooks run.
local InitData, UpdateEntity
do

	function InitData( obj )
		obj.ace_physicalents = {}
		obj.ace_parentedents = {}
		obj.ace_entmass      = {} -- Mass each entity was counted with
		obj.ace_physicalmass = 0
		obj.ace_parentedmass = 0
		obj.ace_totalmass    = 0
		obj.ace_massratio    = 0
	end

	-- Adds, updates or removes an entity, depending on whether it still belongs to obj
	function UpdateEntity( obj, ent )
		if not obj then return end
		if not obj.ace_entmass then InitData(obj) end

		local OldMass = obj.ace_entmass[ent]

		if OldMass then
			if obj.ace_physicalents[ent] then
				obj.ace_physicalmass = obj.ace_physicalmass - OldMass
			else
				obj.ace_parentedmass = obj.ace_parentedmass - OldMass
			end

			obj.ace_entmass[ent]      = nil
			obj.ace_physicalents[ent] = nil
			obj.ace_parentedents[ent] = nil
		end

		if obj.ents[ent] and IsValid(ent) then
			local phys = ent:GetPhysicsObject()
			local Mass = IsValid(phys) and phys:GetMass() or 0

			obj.ace_entmass[ent] = Mass

			if IsValid(ent:GetParent()) then
				obj.ace_parentedents[ent] = true
				obj.ace_parentedmass = obj.ace_parentedmass + Mass
			else
				obj.ace_physicalents[ent] = true
				obj.ace_physicalmass = obj.ace_physicalmass + Mass
			end
		end

		obj.ace_totalmass = obj.ace_physicalmass + obj.ace_parentedmass
		obj.ace_massratio = obj.ace_totalmass > 0 and math.min(obj.ace_physicalmass / obj.ace_totalmass, 1) or 0
	end

	-- CFW main doesn't tell when a mass changes. Its own SetMass wrapper takes the entity as second argument
	local function DetourSetMass()
		local PhysMeta = FindMetaTable("PhysObj")
		if PhysMeta.ACE_SetMassDetoured then return end
		PhysMeta.ACE_SetMassDetoured = true

		local SetMass = PhysMeta.SetMass

		function PhysMeta:SetMass( mass, ent, ... )
			SetMass(self, mass, ent, ...)

			ent = ent or self:GetEntity()
			if not IsValid(ent) then return end

			UpdateEntity(ent:CFW_GetContraption(), ent)
			UpdateEntity(ent._family, ent)
		end
	end

	hook.Add("cfw.contraption.created", "ACE.PropGroups", function( con )
		DetourSetMass()
		InitData(con)
		hook.Run("ace.cfw.Init", con)
	end)

	hook.Add("cfw.family.created", "ACE.PropGroups", function( family )
		InitData(family)
		hook.Run("ace.cfw.Init", family)
	end)

end

-------------------------- Parent overrides constraints --------------------------
-- The overhaul branch doesn't allow an entity to be parented and constrained at once.
-- To behave the same way here, a parented entity loses its constraints.
do

	-- Constraints CFW main treats as connections. Pulleys use Ent4 as their second entity
	local PhysicalConstraints = {
		phys_hinge = true,
		phys_lengthconstraint = true,
		phys_constraint = true,
		phys_ballsocket = true,
		phys_spring = true,
		phys_pulleyconstraint = true,
		phys_slideconstraint = true,
		phys_ragdollconstraint = true
	}

	local function IsParented( ent )
		if not IsValid(ent) then return false end

		local Parent = ent:GetParent()

		return IsValid(Parent) and not (Parent:IsPlayer() or Parent:IsNPC() or Parent:IsNextBot())
	end

	-- An entity was parented: all of its constraints go away
	hook.Add("cfw.family.added", "ACE.ParentOverConstraint", function( _, ent )
		timer.Simple(0, function()
			if not IsParented(ent) or ent:CreatedByMap() then return end

			constraint.RemoveAll(ent)
		end)
	end)

	-- A constraint was made on an already parented entity: that constraint goes away
	hook.Add("OnEntityCreated", "ACE.ParentOverConstraint", function( con )
		if not PhysicalConstraints[con:GetClass()] then return end

		-- The constraint library fills its data after creation
		timer.Simple(0, function()
			if not IsValid(con) or con:IsMarkedForDeletion() then return end
			if con.onlyrotation and con.onlyrotation ~= 0 then return end -- Ignored by overhaul too

			local Ent1, Ent2 = con.Ent1, con.Ent2 or con.Ent4
			if not IsValid(Ent1) or not IsValid(Ent2) or Ent1 == Ent2 then return end
			if Ent1:CreatedByMap() or Ent2:CreatedByMap() then return end

			if IsParented(Ent1) or IsParented(Ent2) then
				con:Remove()
			end
		end)
	end)

end

-------------------------- CFW membership hooks --------------------------
do

	local function OnContraptionChange( Hook )
		return function( con, ent )
			UpdateEntity(con, ent)
			hook.Run(Hook, con, ent)
		end
	end

	-- Families change when an entity is parented or unparented, which also changes its contraption
	local function OnFamilyChange( Hook )
		return function( family, ent )
			UpdateEntity(family, ent)
			UpdateEntity(ent:CFW_GetContraption(), ent)
			hook.Run(Hook, family, ent)
		end
	end

	hook.Add("cfw.contraption.entityAdded", "ACE.PropGroups", OnContraptionChange("ace.cfw.EntityAdded"))
	hook.Add("cfw.contraption.entityRemoved", "ACE.PropGroups", OnContraptionChange("ace.cfw.EntityRemoved"))
	hook.Add("cfw.family.added", "ACE.PropGroups", OnFamilyChange("ace.cfw.EntityAdded"))
	hook.Add("cfw.family.subbed", "ACE.PropGroups", OnFamilyChange("ace.cfw.EntityRemoved"))

end

-------------------------- CFW functions --------------------------
do

	local ErrorMsg = "Contraption Framework (CFW) is not installed on the Server. Check ACE meets the required dependencies before using! Aborting..."

	function ACE.GetContraption( ent )
		if not CFW then ErrorNoHaltWithStack(ErrorMsg) return end
		if not IsEntity(ent) or not IsValid(ent) then return end
		return ent:CFW_GetContraption()
	end

	-- Returns total, physical and parented mass
	local function GetMassData( con )
		if not CFW then ErrorNoHaltWithStack(ErrorMsg) return 0, 0, 0 end
		if not con or not con.ace_totalmass then return 0, 0, 0 end

		return con.ace_totalmass, con.ace_physicalmass, con.ace_parentedmass
	end

	function ACE.GetContraptionTotalMass( con )
		local Total = GetMassData(con)
		return Total
	end

	function ACE.GetContraptionPhysicalMass( con )
		local _, Physical = GetMassData(con)
		return Physical
	end

	function ACE.GetContraptionParentMass( con )
		local _, _, Parented = GetMassData(con)
		return Parented
	end

	-- Physical mass divided by total mass, from 0 to 1
	function ACE.GetContraptionMassRatio( con )
		return con and con.ace_massratio or 0
	end

end
