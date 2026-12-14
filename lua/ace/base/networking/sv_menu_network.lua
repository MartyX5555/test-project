

util.AddNetworkString("ACE_Network_Edit")
util.AddNetworkString("ACE_Network_Removal")

local ACE = ACE
ACE.Network = ACE.Network or {}

do
	--[[
		The functions below are used to network data from the client to the server
		Note: I hate how networking works.
		__________________________________________________________________________________________________________________________________________
		| TOOL SPAWNING NETWORK / SERVER FUNCTIONS:
		|
		| ACE.GetPlayerData(ply):
		| - Gets the whole Data table networked by this user
		|
		| ACE.GetPlayerTable(ply, type):
		| - Gets a specific data type of a user.
		|
		| ACE.GetPlayerValue(ply, type, value):
		| - Gets a specific value, according to the defined type and user.
		|__________________________________________________________________________________________________________________________________________
	]]

	-- Every value received here comes from the client, so it must be treated as untrusted.
	-- Accepted value formats: finite numbers, short strings, vectors and angles.
	-- The limits are defined in ace_loader.lua
	--
	-- Every incoming message goes through these steps:
	-- 1. CanReceive: valid player, message size and rate limit. Nothing is read if it fails.
	-- 2. StoreValue: known group, valid name and value, and free space for this player.

	--=====================[ VALIDATION ]=====================--

	local Whitelist = {
		number = true,
		string = true,
		Vector = true,
		Angle = true,
		--Color = true, -- not exactly tables, but colors. See code below and https://wiki.facepunch.com/gmod/Global.type
	}

	local function getTruetype(value)
		if IsColor(value) then return "Color" end
		return type(value)
	end

	local function IsFinite( number )
		return number > -math.huge and number < math.huge -- NaN fails both comparisons
	end

	local function IsValidValue( value )
		local Type = getTruetype(value)
		if not Whitelist[Type] then return false end

		if Type == "number" then return IsFinite(value) end
		if Type == "string" then return #value <= ACE.MenuMaxStringLength end
		if Type == "Vector" then return IsFinite(value.x) and IsFinite(value.y) and IsFinite(value.z) end

		return IsFinite(value.p) and IsFinite(value.y) and IsFinite(value.r)
	end

	local function IsValidName( name )
		if isnumber(name) then return IsFinite(name) end
		return isstring(name) and #name <= ACE.MenuMaxStringLength
	end

	--=====================[ PLAYER DATA ]=====================--

	local Buckets = {} -- Rate limit state per player
	local Warned = {} -- Players whose rejected values were already reported

	local function CreateNetworkContainer( ply )
		ACE.Network[ply] = ACE.Network[ply] or {}
		return ACE.Network[ply]
	end

	local function GetNetworkContainer( ply )
		return ACE.Network[ply]
	end

	local function ClearNetworkContainer( ply )
		ACE.Network[ply] = {}
	end

	local function RemoveNetworkContainer( ply )
		ACE.Network[ply] = nil
		Buckets[ply] = nil
		Warned[ply] = nil
	end

	--=====================[ RATE LIMIT ]=====================--

	-- Token bucket: allows short bursts while limiting the sustained amount of messages.
	local function TakeToken( ply )
		local Now = SysTime()
		local Bucket = Buckets[ply]

		if not Bucket then
			Bucket = { Tokens = ACE.MenuMessageBurst, Time = Now }
			Buckets[ply] = Bucket
		end

		Bucket.Tokens = math.min(Bucket.Tokens + (Now - Bucket.Time) * ACE.MenuMessageRate, ACE.MenuMessageBurst)
		Bucket.Time = Now

		if Bucket.Tokens < 1 then return false end

		Bucket.Tokens = Bucket.Tokens - 1

		return true
	end

	-- Checks made before reading anything from the message
	local function CanReceive( len, ply )
		if not IsValid(ply) then return false end
		if len > ACE.MenuMaxMessageSize * 8 then return false end
		return TakeToken(ply)
	end

	--=====================[ STORAGE ]=====================--

	local function CountEntries( Network )
		local Count = 0

		for _, Group in pairs(Network) do
			for _, value in pairs(Group) do
				if istable(value) then
					Count = Count + table.Count(value) + 1
				else
					Count = Count + 1
				end
			end
		end

		return Count
	end

	-- Stores one value. Returns false if it was rejected.
	local function StoreValue( Network, group, tablename, name, value )
		if not ACE.MenuGroups[group] then return false end
		if tablename and not IsValidName(tablename) then return false end
		if not IsValidName(name) or not IsValidValue(value) then return false end

		local Target = Network[group]
		local SubTable = tablename and Target and Target[tablename]

		-- A table cannot replace a value, and a value cannot replace a table
		if SubTable ~= nil and not istable(SubTable) then return false end
		if tablename then Target = SubTable end

		local Current
		if Target then Current = Target[name] end
		if istable(Current) then return false end
		if Current == nil and CountEntries(Network) >= ACE.MenuMaxEntries then return false end

		Network[group] = Network[group] or {}

		if tablename then
			Network[group][tablename] = Network[group][tablename] or {}
			Network[group][tablename][name] = value
		else
			Network[group][name] = value
		end

		return true
	end

	--=====================[ RECEIVERS ]=====================--

	net.Receive( "ACE_Network_Edit", function(len, ply)
		if not CanReceive(len, ply) then return end

		local Network = CreateNetworkContainer( ply )
		local Count = math.min(net.ReadUInt(8), ACE.MenuMaxBatch)
		local Rejected = false

		for _ = 1, Count do
			local group = net.ReadString()
			local tablename = net.ReadBool() and net.ReadString() or nil
			local name = net.ReadType()
			local value = net.ReadType()

			if not StoreValue( Network, group, tablename, name, value ) then
				Rejected = true
			end
		end

		-- Reported only once per player, so a malicious client cannot flood the console
		if Rejected and not Warned[ply] then
			Warned[ply] = true
			ErrorNoHaltWithStack("A networked variable from " .. tostring(ply) .. " didnt pass the test. Please ensure its not sending restricted value types!")
		end
	end)

	net.Receive( "ACE_Network_Removal", function(len, ply)
		if not CanReceive(len, ply) then return end

		local Mode = net.ReadString()

		if Mode == "remove_value" then
			local nametype = net.ReadString()
			local group = net.ReadString()
			local name

			if nametype == "number" then
				name = net.ReadFloat()
			elseif nametype == "string" then
				name = net.ReadString()
			end

			if name == nil then return end

			local NetworkData = GetNetworkContainer( ply )
			if NetworkData and NetworkData[group] and NetworkData[group][name] then
				NetworkData[group][name] = nil
				NetworkData[group] = next(NetworkData[group]) and NetworkData[group] or nil
			end
		else
			ClearNetworkContainer( ply )
		end
		--print("table result")
		--PrintTable(GetNetworkContainer( ply ))
	end)

	--=====================[ GETTERS ]=====================--

	-- Returns all the data associated this player has created via menus, networked to the server.
	function ACE.GetPlayerData(ply)
		local NetworkData = GetNetworkContainer( ply )
		return istable(NetworkData) and NetworkData or {}
	end

	-- Returns a table of info associated with this player.
	function ACE.GetPlayerTable(ply, type)
		local NetworkData = ACE.GetPlayerData(ply)
		local NetworkInfo = NetworkData[type]
		return istable(NetworkInfo) and NetworkInfo or {}
	end

	-- Having the table/type, this returns a specific value of the player.
	function ACE.GetPlayerValue(ply, type, value)
		local NetworkInfo = ACE.GetPlayerTable(ply, type)
		local NetworkValue = NetworkInfo[value]
		return NetworkValue
	end

	-- Creates the table
	hook.Add( "PlayerInitialSpawn", "ACE_PlayerSpawn_Network", function( ply )
		CreateNetworkContainer( ply )
	end )
	-- Deletes the table
	hook.Add( "PlayerDisconnected", "ACE_PlayerLeave_Network", function(ply)
		RemoveNetworkContainer( ply )
	end )
end

