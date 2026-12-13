
local Round = {}

Round.type  = "Ammo"											-- Tells the spawn menu what entity to spawn
Round.name  = "[APHECBC] - " .. ACETranslation.ShellAPHECBC[1]	-- Human readable name
Round.model = "models/munitions/round_100mm_shot.mdl"		-- Shell flight model
Round.desc  = ACETranslation.ShellAPHECBC[2]
Round.netid = 21												-- Unique ammotype ID for network transmission

Round.Type  = "APHECBC"

function Round.create( _, BulletData )
	ACE.CreateBullet( BulletData )
end

-- Function to convert the player's slider data into the complete round data
function Round.convert( _, PlayerData )

	local Data		= {}
	local ServerData	= {}
	local GUIData	= {}

	PlayerData.PropLength	=  PlayerData.PropLength	or 0
	PlayerData.ProjLength	=  PlayerData.ProjLength	or 0
	PlayerData.Tracer	=  PlayerData.Tracer		or 0
	PlayerData.TwoPiece	=  PlayerData.TwoPiece	or 0
	PlayerData.FillerVol = math.max(PlayerData.FillerVol or 0, 0)
	if not PlayerData.FuseDelay then PlayerData.FuseDelay = 0 end

	PlayerData, Data, ServerData, GUIData = ACE.RoundBaseGunpowder( PlayerData, Data, ServerData, GUIData )

	--Shell sturdiness calcs
	Data.ProjMass		= math.max(GUIData.ProjVolume-PlayerData.FillerVol,0) * 7.9 / 1000 + math.min(PlayerData.FillerVol,GUIData.ProjVolume) * ACE.HEDensity / 1000--Volume of the projectile as a cylinder - Volume of the filler * density of steel + Volume of the filler * density of TNT
	Data.MuzzleVel		= ACE.MuzzleVelocity( Data.PropMass, Data.ProjMass, Data.Caliber )
	local Energy			= ACE.Kinetic( Data.MuzzleVel * 39.37 , Data.ProjMass, Data.LimitVel )

	local MaxVol			= ACE.RoundShellCapacity( Energy.Momentum, Data.FrArea, Data.Caliber, Data.ProjLength )
	GUIData.MinFillerVol	= 0
	GUIData.MaxFillerVol	= math.min(GUIData.ProjVolume,MaxVol * 0.9)
	GUIData.FillerVol	= math.min(PlayerData.FillerVol,GUIData.MaxFillerVol)
	Data.FillerMass		= GUIData.FillerVol * ACE.HEDensity / 1000

	Data.ProjMass		= math.max(GUIData.ProjVolume-GUIData.FillerVol,0) * 7.9 / 1000 + Data.FillerMass
	Data.MuzzleVel		= ACE.MuzzleVelocity( Data.PropMass, Data.ProjMass, Data.Caliber )

	--Random bullshit left
	Data.ShovePower		= 0.1
	Data.PenArea			= Data.FrArea ^ ACE.PenAreaMod
	Data.DragCoef		= ((Data.FrArea / 10000) / Data.ProjMass)
	Data.LimitVel		= 700									--Most efficient penetration speed in m/s
	Data.KETransfert		= 0.1								--Kinetic energy transfert to the target for movement purposes
	Data.Ricochet		= 56										--Base ricochet angle

	Data.BoomPower		= Data.PropMass + Data.FillerMass

	Data.HasPenned		= false
	Data.Normalize		= true
	Data.FuseDelay		= math.Clamp(PlayerData.FuseDelay, 0, 5)

	if SERVER then --Only the crates need this part
		ServerData.Id	= PlayerData.RoundGunClass
		ServerData.Type = PlayerData.RoundType
		return table.Merge(Data,ServerData)
	end

	if CLIENT then --Only tthe GUI needs this part
		GUIData = table.Merge(GUIData, Round.getDisplayData(Data))
		return table.Merge(Data,GUIData)
	end

end


function Round.getDisplayData(Data)
	local GUIData	= {}
	local Energy	= ACE.Kinetic( Data.MuzzleVel * 39.37 , Data.ProjMass, Data.LimitVel )
	GUIData.MaxPen  = (Energy.Penetration / Data.PenArea) * ACE.KEtoRHA

	GUIData.BlastRadius = Data.FillerMass ^ 0.33 * 8
	local FragMass	= Data.ProjMass - Data.FillerMass
	GUIData.Fragments	= math.max(math.floor((Data.FillerMass / FragMass) * ACE.HEFrag),2)
	GUIData.FragMass	= FragMass / GUIData.Fragments
	GUIData.FragVel	= (Data.FillerMass * ACE.HEPower * 1000 / GUIData.FragMass / GUIData.Fragments) ^ 0.5
	return GUIData
end


function Round.network( Crate, BulletData )

	Crate:SetNWString( "AmmoType", Round.Type )
	Crate:SetNWString( "AmmoID", BulletData.Id )
	Crate:SetNWFloat( "Caliber", BulletData.Caliber )
	Crate:SetNWFloat( "ProjMass", BulletData.ProjMass )
	Crate:SetNWFloat( "FillerMass", BulletData.FillerMass )
	Crate:SetNWFloat( "FuseDelay", BulletData.FuseDelay )
	Crate:SetNWFloat( "PropMass", BulletData.PropMass )
	Crate:SetNWFloat( "DragCoef", BulletData.DragCoef )
	Crate:SetNWFloat( "MuzzleVel", BulletData.MuzzleVel )
	Crate:SetNWFloat( "Tracer", BulletData.Tracer )

		--For propper bullet model
	Crate:SetNWFloat( "BulletModel", Round.model )

end

function Round.cratetxt( BulletData )

	local DData = Round.getDisplayData(BulletData)

	local str =
	{
		"Muzzle Velocity: ", math.Round(BulletData.MuzzleVel, 1), " m/s\n",
		"Max Penetration: ", math.floor(DData.MaxPen), " mm\n",
		"Blast Radius: ", math.Round(DData.BlastRadius, 1), " m\n",
		"Blast Energy: ", math.floor(BulletData.FillerMass * ACE.HEPower), " KJ\n",
		"Fuse Delay: ", math.floor(BulletData.FuseDelay * 1000), " ms"
	}

	return table.concat(str)

end

function Round.normalize( _, Bullet, HitPos, HitNormal, Target)

	local Mat = ACE.VerifyMaterial(Target.ACE.Material)
	local NormieMult = ACE.ArmorMaterials[ Mat ].NormMult or 1

	Bullet.Normalize = true
	Bullet.Pos = HitPos

	local FlightNormal = (Bullet.Flight:GetNormalized() - HitNormal * ACE.NormalizationFactor * NormieMult * 2):GetNormalized() --Guess it doesnt need localization
	local Speed = Bullet.Flight:Length()

	Bullet.Flight = FlightNormal * Speed

	local DeltaTime = SysTime() - Bullet.LastThink
	Bullet.StartTrace = Bullet.Pos - Bullet.Flight:GetNormalized() * math.min(ACE.PhysMaxVel * DeltaTime,Bullet.FlightTime * Bullet.Flight:Length())
	Bullet.NextPos = Bullet.Pos + (Bullet.Flight * ACE.VelScale * DeltaTime)		--Calculates the next shell position

end

function Round.propimpact( Index, Bullet, Target, HitNormal, HitPos, Bone )


	if ACE.Check( Target ) then

		if Bullet.Normalize then

			local Speed	= Bullet.Flight:Length() / ACE.VelScale
			local Energy	= ACE.Kinetic( Speed , Bullet.ProjMass, Bullet.LimitVel )
			local HitRes	= ACE.RoundImpact( Bullet, Speed, Energy, Target, HitPos, HitNormal , Bone )

			if HitRes.Overkill > 0 then

				if Bullet.HasPenned == false then --Activate APHE Fuse

					Bullet.HasPenned	= true
					Bullet.FuseDelay	= Bullet.FuseDelay or 0
					Bullet.InitTime	= SysTime()
					Bullet.FlightTime	= 0

				end

				table.insert( Bullet.Filter , Target )				--"Penetrate" (Ingoring the prop for the retry trace)
			ACE.CreateSpall( HitPos , Bullet.Flight , Bullet.Filter , Energy.Kinetic * HitRes.Loss , Bullet.Caliber , Target.ACE.Armour , Bullet.Owner , Target.ACE.Material) --Do some spalling
				Bullet.Flight = Bullet.Flight:GetNormalized() * (Energy.Kinetic * (1-HitRes.Loss) * 2000 / Bullet.ProjMass) ^ 0.5 * 39.37
				Bullet.Normalize = false
				return "Penetrated"
			elseif HitRes.Ricochet then
				Bullet.Normalize = false
				return "Ricochet"
			else
				return false
			end
		else
		Round.normalize( Index, Bullet, HitPos, HitNormal, Target)
--	print("Normalize")
		return "Penetrated"
		end
	else
		table.insert( Bullet.Filter , Target )
	return "Penetrated" end

end

function Round.worldimpact( _, Bullet, HitPos, HitNormal )

	local Energy = ACE.Kinetic( Bullet.Flight:Length() / ACE.VelScale, Bullet.ProjMass, Bullet.LimitVel )
	local HitRes = ACE.PenetrateGround( Bullet, Energy, HitPos, HitNormal )
	if HitRes.Penetrated then
		return "Penetrated"
	elseif HitRes.Ricochet then
		return "Ricochet"
	else
		return false
	end

end

function Round.endflight( Index, Bullet, HitPos, HitNormal )

ACE.HE( HitPos - Bullet.Flight:GetNormalized() * 3, HitNormal, Bullet.FillerMass, Bullet.ProjMass - Bullet.FillerMass, Bullet.Owner, nil, Bullet.Gun )
ACE.RemoveBullet( Index )

end

function Round.endeffect( _, Bullet )

	local Radius = Bullet.FillerMass ^ 0.33 * 8 * 39.37
	local Flash = EffectData()
		Flash:SetOrigin( Bullet.SimPos )
		Flash:SetNormal( Bullet.SimFlight:GetNormalized() )
		Flash:SetRadius( math.max( Radius, 1 ) )
	util.Effect( "ace_explosion", Flash )

end

function Round.pierceeffect( _, Bullet )

	local Spall = EffectData()
		Spall:SetEntity( Bullet.Crate )
		Spall:SetOrigin( Bullet.SimPos )
		Spall:SetNormal( (Bullet.SimFlight):GetNormalized() )
		Spall:SetScale( Bullet.SimFlight:Length() )
		Spall:SetMagnitude( Bullet.RoundMass )
	util.Effect( "ace_penetration", Spall )

end

function Round.ricocheteffect( _, Bullet )

	local Spall = EffectData()
		Spall:SetEntity( Bullet.Crate )
		Spall:SetOrigin( Bullet.SimPos )
		Spall:SetNormal( (Bullet.SimFlight):GetNormalized() )
		Spall:SetScale( Bullet.SimFlight:Length() )
		Spall:SetMagnitude( Bullet.RoundMass )
	util.Effect( "ace_ricochet", Spall )

end

function Round.guicreate( Panel, Table )

	acemenupanel:AmmoSelect( ACE.AmmoBlacklist.APHE )

ACE.UpperCommonDataDisplay()

	acemenupanel:AmmoSlider("PropLength",0,0,1000,3, "Propellant Length", "")	--Propellant Length Slider (Name, Value, Min, Max, Decimals, Title, Desc)
	acemenupanel:AmmoSlider("ProjLength",0,0,1000,3, "Projectile Length", "")	--Projectile Length Slider (Name, Value, Min, Max, Decimals, Title, Desc)
	acemenupanel:AmmoSlider("FillerVol",0,0,1000,3, "HE Filler", "") --Hollow Point Cavity Slider (Name, Value, Min, Max, Decimals, Title, Desc)
	acemenupanel:AmmoSlider("FuseDelay", acemenupanel.AmmoData.FuseDelay or 0, 0, 1, 2, "Detonation Fuse Delay", "")	--Keeps the stored delay

ACE.Checkboxes()

	acemenupanel:CPanelText("RicoDisplay", "")  --estimated rico chance

	acemenupanel:CPanelText("PenetrationDisplay", "")	--Proj muzzle penetration (Name, Desc)

	acemenupanel:CPanelText("BlastDisplay", "") --HE Blast data (Name, Desc)
	acemenupanel:CPanelText("FragDisplay", "")  --HE Fragmentation data (Name, Desc)

	Round.guiupdate( Panel, Table )

end

function Round.guiupdate( Panel )

	local PlayerData = {}
		PlayerData.RoundGunClass    = acemenupanel.AmmoData.Data.id			--AmmoSelect GUI
		PlayerData.RoundType        = Round.Type									--Hardcoded, match as Round.Type instead
		PlayerData.PropLength       = acemenupanel.AmmoData.PropLength		--PropLength slider
		PlayerData.ProjLength       = acemenupanel.AmmoData.ProjLength		--ProjLength slider
		PlayerData.FillerVol        = acemenupanel.AmmoData.FillerVol
		PlayerData.FuseDelay        = acemenupanel.AmmoData.FuseDelay
		PlayerData.Tracer           = acemenupanel.AmmoData.Tracer
		PlayerData.TwoPiece         = acemenupanel.AmmoData.TwoPiece

	local Data = Round.convert( Panel, PlayerData )
	ACE.MenuSendTableValue("Data", "RoundData", "RoundGunClass", acemenupanel.AmmoData.Data.id)
	ACE.MenuSendTableValue("Data", "RoundData", "RoundType", Round.Type)
	ACE.MenuSendTableValue("Data", "RoundData", "PropLength", Data.PropLength)
	ACE.MenuSendTableValue("Data", "RoundData", "ProjLength", Data.ProjLength)
	ACE.MenuSendTableValue("Data", "RoundData", "FillerVol", Data.FillerVol)
	ACE.MenuSendTableValue("Data", "RoundData", "FuseDelay", Data.FuseDelay)
	ACE.MenuSendTableValue("Data", "RoundData", "Tracer", Data.Tracer)
	ACE.MenuSendTableValue("Data", "RoundData", "TwoPiece", Data.TwoPiece)

	acemenupanel:AmmoSlider("PropLength", Data.PropLength, Data.MinPropLength, Data.MaxTotalLength, 3, "Propellant Length", "Propellant Mass : " .. (math.floor(Data.PropMass * 1000)) .. " g" .. "/ " .. (math.Round(Data.PropMass, 1)) .. " kg" )  --Propellant Length Slider (Name, Min, Max, Decimals, Title, Desc)
	acemenupanel:AmmoSlider("ProjLength", Data.ProjLength, Data.MinProjLength, Data.MaxTotalLength, 3, "Projectile Length", "Projectile Mass : " .. (math.floor(Data.ProjMass * 1000)) .. " g" .. "/ " .. (math.Round(Data.ProjMass, 1)) .. " kg")  --Projectile Length Slider (Name, Min, Max, Decimals, Title, Desc)	--Projectile Length Slider (Name, Min, Max, Decimals, Title, Desc)
	acemenupanel:AmmoSlider("FillerVol",Data.FillerVol,Data.MinFillerVol,Data.MaxFillerVol,3, "HE Filler Volume", "HE Filler Mass : " .. (math.floor(Data.FillerMass * 1000)) .. " g")	--HE Filler Slider (Name, Min, Max, Decimals, Title, Desc)
	acemenupanel:AmmoSlider("FuseDelay",Data.FuseDelay,0,1,2, "Detonation Fuse Delay", "Delay : " .. (math.Round(Data.FuseDelay * 1000,2)) .. " ms") --HE Filler Slider (Name, Min, Max, Decimals, Title, Desc)

	ACE.UpperCommonDataDisplay( Data, PlayerData )
	ACE.CommonDataDisplay( Data )
end

list.Set( "APRoundTypes", "APHECBC", Round )
ACE.RoundTypes[Round.Type] = Round     --Set the round properties
ACE.IdRounds[Round.netid] = Round.Type --Index must equal the ID entry in the table above, Data must equal the index of the table above