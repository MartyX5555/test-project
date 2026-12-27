
AddCSLuaFile( "cl_init.lua" )
AddCSLuaFile( "shared.lua" )

include("shared.lua")
include("radar_types_support.lua")

CreateConVar("sbox_max_ace_radar", 6)

DEFINE_BASECLASS("ace_base")


local RadarWireDescs = {

	--Outputs
	["Detected"]  = "Returns the amount of missiles that this radar is currently detecting.",
	["Entities"]  = "Returns all the detected missiles into an array.",
	["Position"]  = "Returns the current position of all the flying missiles of this radar",
	["Velocity"]  = "Returns the velocity of all the active missiles into an array.",

}

function ENT:Initialize()

	BaseClass.Initialize(self)

	self.Inputs				= self:SetWireInputs({ "Active" } )
	self.Outputs			= self:SetWireOutputs({"Detected (" .. RadarWireDescs["Detected"] .. ")", "ClosestDistance", "Entities (" .. RadarWireDescs["Entities"] .. ") [ARRAY]", "Position (" .. RadarWireDescs["Position"] .. ") [ARRAY]", "Velocity (" .. RadarWireDescs["Velocity"] .. ") [ARRAY]"} )
	self.OutputData = {
		Detected = 0,
		ClosestDistance = 0,
		Entities = {},
		Position = {},
		Velocity = {},
	}

	self.ThinkDelay			= 0.1
	self.StatusUpdateDelay	= 0.5
	self.LastStatusUpdate	= CurTime()

	self.NextLegalCheck		= ACE.CurTime + math.random(ACE.Legal.Min, ACE.Legal.Max) -- give any spawning issues time to iron themselves out
	self.Legal				= true
	self.LegalIssues		= ""

	self.Active				= false

	self:CreateRadar(self.ACEName or "Missile Radar", self.ConeDegs or 180)

	self:EnableClientInfo(true)

	self:ConfigureForClass()

	self:UpdateWireOverlay()

	self:SetActive(false)

end




function ENT:InitializeOnCollector()
	ACE.AddRadarEmitter(self)
end

function ENT:OnRemoveCollectorData()
	ACE.RemoveRadarEmitter(self)
end

function ENT:ConfigureForClass()

	local behaviour = ACEM.RadarBehaviour[self.Class]

	if not behaviour then return end

	self.GetDetectedEnts = behaviour.GetDetectedEnts

end




function ENT:TriggerInput( inp, value )
	if inp == "Active" then
		self:SetActive(value ~= 0 and self.Legal)
	end
end




function ENT:SetActive(active)

	self.Active = active

	if active then
		local sequence = self:LookupSequence("active") or 0
		self:ResetSequence(sequence)
		self.AutomaticFrameAdvance = true
	else
		local sequence = self:LookupSequence("idle") or 0
		self:ResetSequence(sequence)
		self.AutomaticFrameAdvance = false
	end

end




function MakeACE_MissileRadar(Owner, Pos, Angle, Id)

	if not Owner:CheckLimit("_ace_radar") then return false end

	local radar = ACE.Weapons.Radars[Id]

	if not radar then return false end

	local Radar = ents.Create("ace_radar")
	if not Radar:IsValid() then return false end
	Radar:SetAngles(Angle)
	Radar:SetPos(Pos)

	Radar.Model        = radar.model
	Radar.Weight       = radar.weight
	Radar.ACEName      = radar.name
	Radar.ConeDegs     = radar.viewcone
	Radar.Range        = radar.range
	Radar.Id           = Id
	Radar.Class        = radar.class

	Radar.Sound        = ACEM.DefaultRadarSound
	Radar.DefaultSound = Radar.Sound
	Radar.SoundPitch   = 100

	Radar:Spawn()
	Radar:SetPlayer(Owner)

	ACE.SetEntityOwner(Radar, Owner)

	Radar:SetModelEasy(radar.model)

	Owner:AddCount( "_ace_radar", Radar )
	Owner:AddCleanup( "acemenu", Radar )

	Radar:SetNW2String( "WireName", Radar.ACEName )
	Radar:SetNWString( "Sound", Radar.Sound )
	Radar:SetNWInt( "SoundPitch",  Radar.SoundPitch )

	return Radar

end
list.Set( "ACECvars", "ace_radar", {"id"} )
duplicator.RegisterEntityClass("ace_radar", MakeACE_MissileRadar, "Pos", "Angle", "Id" )

function ENT:CreateRadar(ACEName, ConeDegs)

	self.ConeDegs = ConeDegs
	self.ACEName = ACEName

	self:RefreshClientInfo()

end

function ENT:RefreshClientInfo()

	self:SetNWFloat("ConeDegs", self.ConeDegs)
	self:SetNWFloat("Range", self.Range)
	self:SetNWString("Id", self.ACEName)
	self:SetNWString("Name", self.ACEName)

end

function ENT:SetModelEasy(mdl)

	local Rack = self

	Rack:SetModel( mdl )
	Rack.Model = mdl

	Rack:PhysicsInit( SOLID_VPHYSICS )
	Rack:SetMoveType( MOVETYPE_VPHYSICS )
	Rack:SetSolid( SOLID_VPHYSICS )

	local phys = Rack:GetPhysicsObject()
	if (phys:IsValid()) then
		phys:SetMass(Rack.Weight)
	end
end

function ENT:Think()

	if self.Inputs.Active.Value ~= 0 and self.Active and self.Legal then
		self:ScanForMissiles()
	else
		self:ClearOutputs()
	end

	local curTime = CurTime()
	self:NextThink(curTime + self.ThinkDelay)

	if ACE.CurTime > self.NextLegalCheck then

		self.Legal, self.LegalIssues = ACE.CheckLegal(self, self.Model, math.Round(self.Weight,2), nil, true, true)
		self.NextLegalCheck = ACE.Legal.NextCheck(self.legal)

		if not self.Legal then
			self.Active = false
			self:SetActive(false)
		end

	end

	if (self.LastStatusUpdate + self.StatusUpdateDelay < curTime) then
		self:UpdateStatus()
		self.LastStatusUpdate = curTime
	end

	self:UpdateWireOverlay()

	return true
end

function ENT:UpdateStatus()

	if self.Active then
		self.Status = "On"
	else
		self.Status = "Off"
	end
end

function ENT:GetDetectedEnts()

	--print("reached base GetDetectedEnts")

end

function ENT:ScanForMissiles()

	local missiles = self:GetDetectedEnts() or {}

	local entArray = {}
	local posArray = {}
	local velArray = {}

	local i = 0

	local closest
	local closestSqr = math.huge

	local thisPos = self:GetPos()

	-- When jammed only missiles this close still show up
	local jam = ACE.GetJamStrength(self)
	local burnReachSqr = jam > 0 and (40 / jam * 39.37) ^ 2 or math.huge

	for _, missile in pairs(missiles) do

		if thisPos:DistToSqr(missile.CurPos) > burnReachSqr then continue end

		i = i + 1

		entArray[i] = missile
		posArray[i] = missile.CurPos
		velArray[i] = missile.TrueVel or missile.LastVel

		local curSqr = thisPos:DistToSqr(missile.CurPos)

		if curSqr < closestSqr then
			closest = missile.CurPos
			closestSqr = curSqr
		end
	end

	if not closest then closestSqr = 0 end

	local closestOutput = math.sqrt(closestSqr)

	self:TriggerWireOutput("Detected", i )
	self:TriggerWireOutput("ClosestDistance", closestOutput )
	self:TriggerWireOutput("Entities", entArray )
	self:TriggerWireOutput("Position", posArray )
	self:TriggerWireOutput("Velocity", velArray )

	self.OutputData.Detected = i
	self.OutputData.ClosestDistance = closestOutput
	self.OutputData.Entities = entArray
	self.OutputData.Position = posArray
	self.OutputData.Velocity = velArray

	if i > (self.LastMissileCount or 0) then
		self:EmitRadarSound()
	end

	self.LastMissileCount = i

end

function ENT:EmitRadarSound()
	local Effect = EffectData()
		Effect:SetEntity( self )
	util.Effect( "ace_radar_noise", Effect, true, true )
end

function ENT:ClearOutputs()

	if #self.Outputs.Entities.Value > 0 then
		self:TriggerWireOutput("Entities", {} )
		self.OutputData.Entities = {}
	end

	if #self.Outputs.Position.Value > 0 then
		self:TriggerWireOutput("Position", {} )
		self:TriggerWireOutput("ClosestDistance", 0 )
		self.OutputData.Position = {}
		self.OutputData.ClosestDistance = 0
	end

	if #self.Outputs.Velocity.Value > 0 then
		self:TriggerWireOutput("Velocity", {} )
		self.OutputData.Velocity = {}
	end

end

function ENT:EnableClientInfo(bool)
	self.ClientInfo = bool
	self:SetNWBool("VisInfo", bool)

	if bool then
		self:RefreshClientInfo()
	end
end

--New Overlay text that is shown when you are looking at the radar
function ENT:UpdateWireOverlay()

	local cone	= self.ConeDegs
	local range	= self.Range
	local status	= self.Status or "Off"
	local detected  = self.Outputs.Detected.Value

	local txt = "Status: " .. status

	txt = txt .. "\n\nView Cone: " .. math.Round(cone * 2, 2) .. " deg"

	if ACE.GetJamStrength(self) > 0 then
		txt = txt .. "\n\nWarning: Jammed"
	end

	txt = txt .. "\nMax Range: " .. (isnumber(range) and math.Round(range / 39.37 , 2) .. " m" or "Unlimited" )

	if detected and detected > 0 then
		txt = txt .. "\n\nMissiles detected: " .. detected
	end

	if not self.Legal then
		txt = txt .. "\n\nNot legal, disabled for " .. math.ceil(self.NextLegalCheck - ACE.CurTime) .. "s\nIssues: " .. self.LegalIssues
	end

	self:SetWireOverlayText(txt)

end
