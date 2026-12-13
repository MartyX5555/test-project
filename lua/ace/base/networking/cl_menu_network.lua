local ACE = ACE

do
	--[[
		The functions below are used to network data from the client to the server
		Note: I hate how networking works.
		________________________________________________________________________________________________________________________________________
		| TOOL SPAWNING NETWORK / CLIENT FUNCTIONS:
		|
		| ACE.MenuSendValue( group, name, value):
		| - Sends a value to the server, which can be retrieved with one of the functions above.
		| - You can send numbers, strings, vectors and angles.
		|
		| ACE.MenuSendTableValue( group, table, name, value):
		| - Sends a value to the server. Once on the server, will be stored in a table with the specified name.
		| - You can send numbers, strings, vectors and angles.
		|
		| ACE.MenuFlush():
		| - Sends every queued value right now, without waiting for ACE.MenuSendDelay.
		|
		| ACE.MenuDeleteValue(group, name)
		| - Delete a value previously sent to the server. This will remove the group if all of their values were removed.
		|
		| ACE.MenuDestroy():
		| - Destroys all the networked data you have sent. Useful when the menu needs to be reseted.
		|
		| Values are not sent immediately: they are queued and sent together after ACE.MenuSendDelay seconds.
		| If the same value changes several times in that window, only the last one is sent.
		|________________________________________________________________________________________________________________________________________
	]]

	-- Queued values, in the order they were first queued. PendingIndex maps a value key to its position.
	local Pending = {}
	local PendingIndex = {}

	local TimerName = "ACE_MenuNetworkFlush"

	-- Extra bytes counted per entry, for the type ids, numbers, vectors and string terminators.
	local EntryOverhead = 32

	local function getTruetype(value)
		if IsColor(value) then return "Color" end
		return type(value)
	end

	local function ClearQueue()
		Pending = {}
		PendingIndex = {}
		timer.Remove( TimerName )
	end

	local function EstimateSize( Entry )
		local Size = EntryOverhead + #Entry.Group
		if Entry.Table then Size = Size + #Entry.Table end
		if isstring(Entry.Name) then Size = Size + #Entry.Name end
		if isstring(Entry.Value) then Size = Size + #Entry.Value end
		return Size
	end

	local function SendBatch( Entries, First, Last )
		net.Start("ACE_Network_Edit")
			net.WriteUInt( Last - First + 1, 8 )

			for i = First, Last do
				local Entry = Entries[i]

				net.WriteString( Entry.Group )
				net.WriteBool( Entry.Table ~= nil )
				if Entry.Table then net.WriteString( Entry.Table ) end
				net.WriteType( Entry.Name )
				net.WriteType( Entry.Value )
			end
		net.SendToServer()
	end

	function ACE.MenuFlush()
		local Entries = Pending
		ClearQueue()

		local First = 1
		local Size = 0

		-- Split the queue so no message exceeds what the server accepts
		for i, Entry in ipairs(Entries) do
			local EntrySize = EstimateSize( Entry )

			if i > First and (Size + EntrySize > ACE.MenuMaxMessageSize or i - First >= ACE.MenuMaxBatch) then
				SendBatch( Entries, First, i - 1 )
				First = i
				Size = 0
			end

			Size = Size + EntrySize
		end

		if Entries[First] then
			SendBatch( Entries, First, #Entries )
		end
	end

	local function Queue( group, tablename, name, value )
		if value == nil then return end

		local Key = group .. "\0" .. (tablename or "") .. "\0" .. type(name) .. "\0" .. name
		local Index = PendingIndex[Key]

		if not Index then
			Index = #Pending + 1
			PendingIndex[Key] = Index
		end

		Pending[Index] = { Group = group, Table = tablename, Name = name, Value = value }

		if not timer.Exists( TimerName ) then
			timer.Create( TimerName, ACE.MenuSendDelay, 1, ACE.MenuFlush )
		end
	end

	-- The tool can only be fired once the menus are closed, so the server must have the latest values by then.
	hook.Add( "OnSpawnMenuClose", "ACE_MenuNetworkFlush", ACE.MenuFlush )
	hook.Add( "OnContextMenuClose", "ACE_MenuNetworkFlush", ACE.MenuFlush )

	function ACE.MenuSendValue( group, name, value)
		if not isstring(group) then
			error("The network only accepts strings as type (Got a " .. getTruetype(group) .. " instead)")
		end
		if not (isnumber(name) or isstring(name)) then
			error("The network only accepts strings or numbers as a valid Name! (Got a " .. getTruetype(name) .. " instead)")
		end
		if istable(value) and not IsColor(value) then
			error("The Network rejects tables as value in this method. To send tables, use ACE.MenuSendTableValue() instead!")
		end

		Queue( group, nil, name, value )
	end

	function ACE.MenuSendTableValue(group, table, name, value)
		if not isstring(group) then
			error("The network only accepts strings as type (Got a " .. getTruetype(group) .. " instead)")
		end
		if not isstring(table) then
			error("The network only accepts strings as a table name! (Got a " .. getTruetype(table) .. " instead)")
		end
		if not (isnumber(name) or isstring(name)) then
			error("The network only accepts strings or numbers as a valid Name! (Got a " .. getTruetype(name) .. " instead)")
		end
		if istable(value) and not IsColor(value) then
			error("Sorry, but you cannot send tables inside of this table ATM.")
		end

		Queue( group, table, name, value )
	end

	function ACE.MenuDestroy()
		ClearQueue() -- Queued values would be destroyed anyway

		net.Start("ACE_Network_Removal")
		net.SendToServer()
	end

	function ACE.MenuDeleteValue(group, name)
		if not isstring(group) then
			error("The network only accepts strings as type (Got a " .. getTruetype(group) .. " instead)")
		end
		if not (isnumber(name) or isstring(name)) then
			error("The network only accepts strings or numbers as a valid Name! (Got a " .. getTruetype(name) .. " instead)")
		end

		ACE.MenuFlush() -- Keeps the order between queued values and this removal

		net.Start("ACE_Network_Removal")
			net.WriteString("remove_value")
			net.WriteString(getTruetype(name))
			net.WriteString(group)

			if isnumber(name) then
				net.WriteFloat(name)
			elseif isstring(name) then
				net.WriteString(name)
			end
		net.SendToServer()
	end
	--[[
	function ACE.MenuDeleteTableValue(group, name)
		net.Start("ACE_Network_Removal")
		net.SendToServer()
	end
	]]

end
