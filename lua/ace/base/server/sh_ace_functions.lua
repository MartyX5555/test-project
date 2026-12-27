
local Clamp = math.Clamp

--Calculates a position along a catmull-rom spline (as defined on https://www.mvps.org/directx/articles/catmull/)
--This is used for calculating engine torque curves
function ACE.CalcCurve(Points, Pos)
	local Count = #Points

	if Count < 3 then return 0 end

	if Pos <= 0 then
		return Points[1]
	elseif Pos >= 1 then
		return Points[Count]
	end

	local T	= (Pos * (Count - 1)) % 1
	local Current = math.floor(Pos * (Count - 1) + 1)
	local P0	= Points[Clamp(Current - 1, 1, Count - 2)]
	local P1	= Points[Clamp(Current, 1, Count - 1)]
	local P2	= Points[Clamp(Current + 1, 2, Count)]
	local P3	= Points[Clamp(Current + 2, 3, Count)]

	return 0.5 * ((2 * P1) +
		(P2 - P0) * T +
		(2 * P0 - 5 * P1 + 4 * P2 - P3) * T ^ 2 +
		(3 * P1 - P0 - 3 * P2 + P3) * T ^ 3)
end

--Calculates the performance characteristics of an engine, given a torque curve, max torque (in nm), idle, and redline rpm
function ACE.CalcEnginePerformanceData(curve, maxTq, idle, redline)
	local peakTq = 0
	local peakTqRPM
	local peakPower = 0
	local powerTable = {} --Power at each point on the curve for use in powerband calc
	local res = 32 --Iterations for use in calculating the curve, higher is more accurate

	--Calculate peak torque/power RPM
	for i = 0, res do
		local rpm = i / res * redline
		local perc = math.Remap(rpm, idle, redline, 0, 1)
		local curTq = ACE.CalcCurve(curve, perc)
		local power = maxTq * curTq * rpm / 9548.8

		powerTable[i] = power

		if power > peakPower then
			peakPower = power
			peakPowerRPM = rpm
		end

		if Clamp(curTq, 0, 1) > peakTq then
			peakTq = curTq
			peakTqRPM = rpm
		end
	end

	--Find the bounds of the powerband (within 10% of its peak)
	local powerbandMinRPM
	local powerbandMaxRPM

	for i = 0, res do
		local powerFrac = powerTable[i] / peakPower
		local rpm = i / res * redline

		if powerFrac > 0.9 and not powerbandMinRPM then
			powerbandMinRPM = rpm
		end

		if (powerbandMinRPM and powerFrac < 0.9 and not powerbandMaxRPM) or (i == res and not powerbandMaxRPM) then
			powerbandMaxRPM = rpm
		end
	end

	return {
		peakTqRPM = peakTqRPM,
		peakPower = peakPower,
		peakPowerRPM = peakPowerRPM,
		powerbandMinRPM = powerbandMinRPM,
		powerbandMaxRPM = powerbandMaxRPM
	}
end

-- Returns a random direction around a original direction within a specified total cone.
-- To replace the spalling/gun spread calculations with a more unified logic.
-- cone: half of the total spread in degrees
local PI = math.pi
function ACE.GetCircularSpread(initialdir, cone)
	if cone <= 0 then return initialdir:GetNormalized() end

	local baseAng = initialdir:Angle()

	-- 1. Radio angular máximo a escala en el plano tangente.
	-- Limited to 89.9 degrees to avoid infinite tangent values.
	local maxRadius = math.tan(math.rad(math.min(cone, 89.9)))

	-- 2. Muestreo polar con distribución uniforme en el disco (sqrt)
	local randomAngle = math.Rand(0, PI * 2)
	local randomRadius = maxRadius * math.sqrt(math.Rand(0, 1))

	-- 3. Offset cartesiano sobre la base ortonormal local
	local offsetX = math.cos(randomAngle) * randomRadius
	local offsetY = math.sin(randomAngle) * randomRadius

	local spreadDir = baseAng:Forward() + (baseAng:Right() * offsetX) + (baseAng:Up() * offsetY)
	spreadDir:Normalize()

	return spreadDir
end

-- A cheap way to check if the distance between 2 points is within a target distance.
function ACE.InDist( Pos1, Pos2, Distance )
	return (Pos2 - Pos1):LengthSqr() < Distance ^ 2
end

local INCHES_PER_S2_PER_G = 386.22

-- Calculates the G-force experienced by an entity in its local space.
-- @param ent Entity: Target entity to track.
-- @param smoothingRate number (optional, default 10): Exponential smoothing factor. Pass 0 to disable smoothing.
-- @param includeGravity boolean (optional, default true): Whether resting state includes 1G upward felt acceleration.
-- @return number gMag: Total G-force magnitude (~1G at rest when includeGravity is true).
-- @return Vector gVec: Local-space G-force vector.
-- @return number gExcess: Excess G-force magnitude over the resting baseline.
function ACE.CalculateGForce(ent, smoothingRate, includeGravity)
	if not IsValid(ent) then
		return 1, Vector(0, 0, 1), 0
	end

	smoothingRate = smoothingRate or 10
	if includeGravity == nil then includeGravity = true end

	local baseVec = includeGravity and Vector(0, 0, 1) or Vector(0, 0, 0)
	local baseMag = includeGravity and 1 or 0

	local st = ent.ACE_GForceState
	if not st then
		st = {
			LastTime = CurTime(),
			LastPos  = ent:GetPos(),
			LastVel  = Vector(0, 0, 0),
			GVec     = Vector(baseVec.x, baseVec.y, baseVec.z),
			GMag     = baseMag,
		}
		ent.ACE_GForceState = st
		ent.CurrentGForce = baseMag
		ent.GForceVector = st.GVec
		ent.CurrentGForceExcess = 0
		return baseMag, st.GVec, 0
	end

	local now = CurTime()
	local dt = now - st.LastTime

	if dt <= 0 then
		local excess = (st.GVec - baseVec):Length()
		return st.GMag, st.GVec, excess
	end

	if dt > 0.5 then
		st.LastTime = now
		st.LastPos  = ent:GetPos()
		st.LastVel  = Vector(0, 0, 0)
		st.GVec     = Vector(baseVec.x, baseVec.y, baseVec.z)
		st.GMag     = baseMag
		ent.CurrentGForce = baseMag
		ent.GForceVector = st.GVec
		ent.CurrentGForceExcess = 0
		return baseMag, st.GVec, 0
	end

	local pos = ent:GetPos()
	local vel = (pos - st.LastPos) / dt
	local accelWorld = (vel - st.LastVel) / dt

	local accelLocal = ent:WorldToLocal(pos + accelWorld) - ent:WorldToLocal(pos)

	if includeGravity then
		accelLocal.z = accelLocal.z + INCHES_PER_S2_PER_G
	end

	local gVec = accelLocal / INCHES_PER_S2_PER_G
	local gMag = gVec:Length()

	if smoothingRate > 0 then
		local alpha = 1 - math.exp(-dt * smoothingRate)
		st.GVec = st.GVec + (gVec - st.GVec) * alpha
		st.GMag = st.GMag + (gMag - st.GMag) * alpha
	else
		st.GVec = gVec
		st.GMag = gMag
	end

	if includeGravity and math.abs(st.GMag - 1) < 0.05 and vel:Length() < 5 then
		st.GMag = 1
		st.GVec = Vector(0, 0, 1)
	end

	st.LastTime = now
	st.LastPos  = pos
	st.LastVel  = vel

	local gExcess = (st.GVec - baseVec):Length()
	ent.CurrentGForce = st.GMag
	ent.GForceVector = st.GVec
	ent.CurrentGForceExcess = gExcess

	return st.GMag, st.GVec, gExcess
end

	-- Material Enum
	-- 65 ANTLION
	-- 66 BLOODYFLESH
	-- 67 CONCRETE / NODRAW
	-- 68 DIRT
	-- 70 FLESH
	-- 71 GRATE
	-- 72 ALIENFLESH
	-- 73 CLIP
	-- 76 PLASTIC
	-- 77 METAL
	-- 78 SAND
	-- 79 FOLIAGE
	-- 80 COMPUTER
	-- 83 SLOSH
	-- 84 TILE
	-- 86 VENT
	-- 87 WOOD
	-- 89 GLASS

function ACE.GetMaterialName( Mat )
	--concrete
	local GroundMat = "Concrete"

	-- Dirt
	if Mat == 68 or Mat == 79 or Mat == 85 then
		GroundMat = "Dirt"
	-- Sand
	elseif Mat == 78 then
		GroundMat = "Sand"
	-- Glass
	elseif Mat == 89 then
		GroundMat = "Glass"
	elseif Mat == 77 or Mat == 86 or Mat == 80 then
		GroundMat = "Metal"
	end

	return GroundMat
end

-- changes here will be automatically reflected in the armor properties tool
function ACE.CalcArmor( Area, Ductility, Mass )

	return ( Mass * 1000 / Area / 0.78 ) / ( 1 + Ductility ) ^ 0.5 * ACE.ArmorMod

end

function ACE.MuzzleVelocity( Propellant, Mass )

	local PEnergy	= ACE.PBase * ((1 + Propellant) ^ ACE.PScale-1)
	local Speed	= ((PEnergy * 2000 / Mass) ^ ACE.MVScale)
	local Final	= Speed -- - Speed * math.Clamp(Speed/2000,0,0.5)

	return Final
end

function ACE.Kinetic( Speed , Mass, LimitVel )

	LimitVel = LimitVel or 99999
	Speed = Speed / 39.37

	local Energy = {}
		Energy.Kinetic = (Mass * (Speed ^ 2)) / 2000 --Energy in KiloJoules
		Energy.Momentum = Speed * Mass

		local KE = (Mass * (Speed ^ ACE.KinFudgeFactor)) / 2000 + Energy.Momentum
		Energy.Penetration = math.max(KE - (math.max(Speed - LimitVel, 0) ^ 2) / (LimitVel * 5) * (KE / 200) ^ 0.95, KE * 0.1)

	return Energy
end

do

	-- Global Ratio Setting Function
	function ACE.CalcMassRatio( obj )
		if not IsValid(obj) then return end
		local power		= 0
		local fuel		= 0
		local Compositions = {}
		local MatSums = {}
		local PercentMat = {}

		-- get all the entities of the vehicle.... but only those connected you sneaky bastards
		local con = ACE.GetContraption( obj )
		if con then
			local AllEnts = con.ents
			for v, _ in pairs( AllEnts ) do
				if not ACE.Check( v ) then continue end

				if v:GetClass() == "ace_engine" then
					local driverboost = v.HasDriver and ACE.DriverTorqueBoost or 1
					power = power + (v.peakkw * 1.34 * driverboost)

				elseif v:GetClass() == "ace_fueltank" then
					fuel = math.max(fuel,1)
				end

				local PhysObj = v:GetPhysicsObject()
				if IsValid(PhysObj) then

					local material = ACE.VerifyMaterial(v.ACE.Material)
					Compositions[material]  = Compositions[material] or {}

					table.insert(Compositions[material], PhysObj:GetMass() )
				end
			end

			--Get mass Material composition here
			for material, tablemass in pairs(Compositions) do

				MatSums[material] = 0

				for _, mass in pairs(tablemass) do
					MatSums[material] = MatSums[material] + mass
				end

				--Gets the actual material percent of the contraption
				PercentMat[material] = ( MatSums[material] / ACE.GetContraptionTotalMass(con) ) or 0
			end

			return { Power = power, Fuel = fuel, MaterialPercent = PercentMat, MaterialMass = MatSums }
		end
	end
end

local function OnhttpSucess(contents)
		--maybe not the best way to get git but well......
		str = tostring("String:" .. contents)
		i,k = string.find(str,"ACE.Version =")

		local rev = tonumber((string.match(str, "ACE%.Version%s*=%s*(%d+)")) or 0)

		if rev and ACE.Version == rev  and rev ~= 0 then

			print("[ACE | INFO]- You are using the latest version! Current version: " .. rev)

		elseif rev and ACE.Version > rev and rev ~= 0 then

			print("[ACE | INFO]- You are using an experimental version! Your version: " .. ACE.Version .. ". Main version: " .. rev)
		elseif rev == 0 then

			print("[ACE | ERROR]- Unable to find the latest version! Failed to connect to GitHub.")

		else

			print("[ACE | INFO]- A new version of ACE is available! Your version: " .. ACE.Version .. ". New version: " .. rev)
			if CLIENT then chat.AddText( Color( 255, 0, 0 ), "A newer version of ACE is available!" ) end

		end
		ACE.CurrentVersion = rev
end

local function OnhttpFail()
	print("[ACE | ERROR]- Unable to connect to GitHub. Returning to offline mode.")
	ACE.CurrentVersion = 0
end

--Checks if theres new versions for ACE
function ACE.UpdateChecking( )
	http.Fetch("https://raw.githubusercontent.com/MartyX5555/test-project/refs/heads/main/lua/autorun/ace_loader.lua",OnhttpSucess, OnhttpFail)
end


--Creates & updates ACE dupes.
--[[
-- USAGE:
	To Add a dupe, you have to put inside of your_addon_name/scripts/vehicles/>HERE< with the following naming:

	acedupe_[folder name]_[your dupe name].txt

	Note:
	- folder name must be ONE word (acecool, myaddon, tankpack, etc). It cannot have spaces!!!
	- your dupe name can have spaces, however, they must be '_' for the file. The loader will automatically change that symbol to spaces.

	Correct way examples:

	- acedupe_tanks_bmp2.txt
	- acedupe_cars_my_cool_car.txt
	- acedupe_thebest_the_best_of_the_best.txt
]]



timer.Simple(1, function()
ACE.UpdateChecking()
end )

local default_material = "RHA"
function ACE.VerifyMaterial(mattype)
	if ACE.CheckMaterial( mattype ) then return mattype end
	local BackCompMat = ACE.BackCompMat[tonumber(mattype)]
	if BackCompMat then return BackCompMat end
	return default_material
end

--TODO: Use a universal function
function ACE.CheckMaterial( MatId )
	local matdata = ACE.ArmorMaterials[ MatId ]
	if not matdata then return false end
	return true
end

--Dedicated function to get the material due to old numeric ids must be passed to the new string indexing now. Could change in a future.
function ACE.GetMaterialData( mattype )
	mattype = ACE.VerifyMaterial(mattype)
	local MatData = ACE.ArmorMaterials[mattype]
	return MatData
end

function ACE.CheckRound( id )
	local rounddata = ACE.RoundTypes[ id ]
	if not rounddata then return false end
	return true
end

function ACE.CheckGun( gunid )
	local gundata = ACE.Weapons.Guns[ gunid ]
	if not gundata then return false end
	return true
end

function ACE.CheckRack( rackid )
	local rackdata = ACE.Weapons.Racks[ rackid ]
	if not rackdata then return false end
	return true
end

function ACE.CheckAmmo( ammoid )
	local Ammodata = ACE.Weapons.Ammo[ ammoid ]
	if not Ammodata then return false end
	return true
end

function ACE.CheckEngine( engineid )
	local enginedata = ACE.Weapons.Engines[ engineid ]
	if not enginedata then return false end
	return true
end

function ACE.CheckGearbox( gearid )
	local geardata = ACE.Weapons.Gearboxes[ gearid ]
	if not geardata then return false end
	return true
end

function ACE.CheckFuelTank( fueltankid )
	local fueltankid = ACE.Weapons.FuelTanksSize[ fueltankid ]
	if not fueltankid then return false end
	return true
end

---------------------------------- Sound Utilities ----------------------------------
do
	local IsValidCache = {}

	-- Helper to strip Source engine sound flags and optional leading sound/ prefix for filesystem checks
	local function CleanSoundPath( path )
		local str = tostring( path or "" )
		local flags, rest = string.match( str, "^([%^%)%*%#%@%>%<%?%!%$%~%+%(]*)(.*)$" )
		rest = rest or str
		flags = flags or ""

		local soundPrefix = ""
		local lowRest = string.lower( rest )
		if string.sub( lowRest, 1, 6 ) == "sound/" or string.sub( lowRest, 1, 6 ) == "sound\\" then
			soundPrefix = string.sub( rest, 1, 6 )
			rest = string.sub( rest, 7 )
		end

		return rest, flags, soundPrefix
	end

	-- Returns whether or not a sound actually exists, fixes client timeout issues
	function ACE.IsValidSound( path )
		if not path or path == "" then return false end
		if IsValidCache[path] == nil then
			local clean = CleanSoundPath( path )
			IsValidCache[path] = file.Exists( "sound/" .. clean, "GAME" ) and true or false
		end
		return IsValidCache[path]
	end

	-- Returns the sound with the correct sound extension
	-- This is useful if the original sound had an extension change (e.g. .wav to .mp3).
	-- Preserves Source engine sound flags and optional sound/ prefix.
	function ACE.GetFixedSound( rawsoundpath )
		if not isstring( rawsoundpath ) or rawsoundpath == "" then return rawsoundpath end

		if ACE.IsValidSound( rawsoundpath ) then
			return rawsoundpath
		end

		local clean, flags, soundPrefix = CleanSoundPath( rawsoundpath )
		local cleanNoExt = string.StripExtension( clean )

		local checkpath = cleanNoExt .. ".mp3"
		if ACE.IsValidSound( checkpath ) then
			return flags .. soundPrefix .. checkpath
		end

		checkpath = cleanNoExt .. ".wav"
		if ACE.IsValidSound( checkpath ) then
			return flags .. soundPrefix .. checkpath
		end

		return rawsoundpath
	end
end

if SERVER then
	function ACE.SendMsg(ply, ...)
		net.Start("ACE_SendMessage")
		net.WriteBool(false)
		net.WriteTable({...})
		net.Send(ply)
	end

	function ACE.SendNotification(ply, hint, duration)
		net.Start("ACE_SendMessage")
		net.WriteBool(true)
		net.WriteString(hint)
		net.WriteUInt(duration or 7, 8)
		net.Send(ply)
	end

	function ACE.BroadcastMsg(...)
		net.Start("ACE_SendMessage")
		net.WriteBool(false)
		net.WriteTable({...})
		net.Broadcast()
	end
else
	net.Receive("ACE_SendMessage", function()
		local isHint = net.ReadBool()

		if isHint then
			local hint = net.ReadString()
			local duration = net.ReadUInt(8)

			notification.AddLegacy(hint, NOTIFY_GENERIC, duration)
		else
			local msg = net.ReadTable()

			for k, v in pairs(msg) do
				if type(v) == "table" and #v == 4 then -- For some reason, color objects are sometimes converted to tables during networking?
					msg[k] = Color(v[1], v[2], v[3], v[4])
				end
			end

			chat.AddText(unpack(msg))
		end
	end)
end

if SERVER then

	function ACE.SendDPStatus()
		local Cvar = GetConVar("ace_enable_dp"):GetInt()
		local bool = tobool(Cvar)

		net.Start("ACE_DPStatus")
			net.WriteBool(bool)
		net.Broadcast()
	end

	function ACE.SendNotify( ply, success, msg )
		net.Start( "ACE_Notify" )

			net.WriteUInt( 0, 2 )
			net.WriteBool( success )
			net.WriteString( msg or "" )
		net.Send( ply )
	end

	function ACE.PrintChatMessage( ply, success, msg )
		net.Start( "ACE_Notify" )
			net.WriteUInt( 1, 2 )
			net.WriteBool( success )
			net.WriteString( msg or "" )
		net.Send( ply )
	end
else

	function ACE.SendNotify( success, msg )
		local Type = success and NOTIFY_GENERIC or NOTIFY_ERROR
		GAMEMODE:AddNotify( msg, Type, 7 )
	end

	function ACE.PrintChatMessage( success, msg )
		local color = success and Color(0,255,0) or Color(255,0,0)
		chat.AddText( color, "[ACE]  ", Color( 255, 255, 255 ), msg )
	end

	local function ReceiveNotify()
		local msgType = net.ReadUInt( 2 )

		if msgType == 0 then
			ACE.SendNotify( net.ReadBool(), net.ReadString() )
		elseif msgType == 1 then
			ACE.PrintChatMessage( net.ReadBool(), net.ReadString() )
		end
	end
	net.Receive( "ACE_Notify", ReceiveNotify )
end

if CLIENT then
	ACE.Wind = Vector(math.Rand(-1, 1), math.Rand(-1, 1), 0):GetNormalized()

	net.Receive("ACE_Wind", function()
		ACE.Wind = Vector(net.ReadFloat(), net.ReadFloat(), 0)
	end)
else
	local curveFactor = 2.5
	local reset_timer = 60
	ACE.Wind = Vector()
	timer.Create("ACE_Wind", reset_timer, 0, function()
		local smokeDir = Vector(math.Rand(-1, 1), math.Rand(-1, 1), 0):GetNormalized()
		ACE.Wind = (math.random() ^ curveFactor) * smokeDir * GetConVar("ace_wind"):GetFloat()
		net.Start("ACE_Wind")
			net.WriteFloat(ACE.Wind.x)
			net.WriteFloat(ACE.Wind.y)
		net.Broadcast()
	end)
end

timer.Simple( 0, function()
	for _, Table in pairs(ACE.Classes["GunClass"]) do
		PrecacheParticleSystem(Table["muzzleflash"])
	end
end)

--Stupid workaround red added to precache timescaling.
ACE.CurTime = CurTime()
ACE.SysTime = SysTime()
hook.Add( "Think", "Update ACE Internal Clock", function()
	ACE.CurTime = CurTime()
	ACE.SysTime = SysTime()
end )

-- Get and cache the world bounds
function ACE.GetWorldBounds()
	if not ACE.WorldBounds then
		local min, max = game.GetWorld():GetModelBounds()
		ACE.WorldBounds = {min = min, max = max}
	end
	return ACE.WorldBounds
end

hook.Add( "InitPostEntity", "ACE.CacheWorldBounds", function()
	ACE.GetWorldBounds()
end )