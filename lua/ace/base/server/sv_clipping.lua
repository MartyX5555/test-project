-- Physical clipping (Improved Clipping tool).
--
-- ACE entities can't be clipped, since their stats come from their full size.
-- Any other prop keeps its armor thickness when clipped: the mass follows the new
-- surface area, the same as applying the armor properties again after each clip.

local ACE = ACE or {}

-- Time to wait after a clip change, so the dupe modifiers and the rebuilt physics are in place.
local RecalcDelay = 0.1

-- Dupe modifier with the surface area the saved mass belongs to.
local AreaModifier = "ace_cliparea"

local function HasClips(Entity)
	local State = Entity.ImprovedClipping
	return State ~= nil and State.Clips[1] ~= nil
end

-- Remembers the mass and area the prop has before the clips change.
local function StoreReference(Entity)
	if Entity.ACE_ClipPending then return end -- the reference of the first change is still valid
	if not ACE.Check(Entity) then return end

	local Area = Entity.ACE.Area
	local Mass = Entity:GetPhysicsObject():GetMass()

	-- A dupe being pasted is not clipped yet, but its saved mass belongs to the clipped area
	local Mods = Entity.EntityMods
	if not HasClips(Entity) and Mods and Mods[AreaModifier] then
		Area = Mods[AreaModifier].Area
		Mass = Mods.mass and Mods.mass.Mass or Mass
	end

	Entity.ACE_ClipReference = { Area = Area, Mass = Mass }
end

local function ReapplyArmor(Entity)
	Entity.ACE_ClipPending = nil

	local Reference = Entity.ACE_ClipReference
	local PhysObj = Entity:GetPhysicsObject()
	if not Reference or not IsValid(PhysObj) or not Entity.ACE then return end

	-- Measure the clipped shape
	Entity.ACE.Area = nil
	ACE.Activate(Entity, true)

	local Area = Entity.ACE.Area
	local Mass = math.Clamp(Reference.Mass * Area / Reference.Area, 0.1, 50000)

	PhysObj:SetMass(Mass)
	duplicator.StoreEntityModifier(Entity, "mass", { Mass = Mass })

	if HasClips(Entity) then
		duplicator.StoreEntityModifier(Entity, AreaModifier, { Area = Area })
	else
		duplicator.ClearEntityModifier(Entity, AreaModifier)
	end

	ACE.Activate(Entity, true) -- keeps the health percentage
end

hook.Add("ImprovedClipping_CanClip", "ACE_Clipping", function(Entity, Clips)
	if string.StartsWith(Entity:GetClass(), "ace_") then
		if Clips[1] then return false end -- removing old clips is still allowed
		return
	end

	StoreReference(Entity)
end)

hook.Add("ImprovedClipping_ClipsChanged", "ACE_Clipping", function(Entity)
	if not Entity.ACE_ClipReference then return end

	Entity.ACE_ClipPending = true

	timer.Create("ACE_Clipping_" .. Entity:EntIndex(), RecalcDelay, 1, function()
		if IsValid(Entity) then ReapplyArmor(Entity) end
	end)
end)
