AddCSLuaFile("cl_init.lua")
AddCSLuaFile("shared.lua")

include("shared.lua")

function ENT:SpawnFunction( _, trace )

	if not trace.Hit then return end

	local SPos = (trace.HitPos + Vector(0,0,1))

	local ent = ents.Create( "ace_ecm" )
	ent:SetPos( SPos )
	ent:Spawn()
	ent:Activate()

	return ent
end

local ACE = ACE or {}

-- Half angle of the jamming beam, in degrees
local BeamAngle = 10
local Warmup = 3
local Capacity = 100
local DrainRate = 10 -- energy per second while active, about 10 s of use
local RechargeRate = 5 -- about 20 s from empty

function ENT:Initialize()

	self.ThinkDelay = 0.25

	self.Active = false

	self:SetModel( "models/missiles/minipod.mdl" )
	self:PhysicsInit(SOLID_VPHYSICS)

	self:GetPhysicsObject():SetMass(1000)

	self.Inputs = self:SetWireInputs({ "Active", "JamDirection [VECTOR]", "JamPos [VECTOR]" } )
	self.Outputs = self:SetWireOutputs({ "Energy", "JamCount" } )

	self.JamEnergy = Capacity
	self.OutOfEnergy = false
	self.ReadyAt = 0
	self.LastThink = CurTime()

	self.JamDirection = vector_origin
	self.JamPos = nil
	self.CurrentlyJamming = 0

	self.LegalTick = 0
	self.checkLegalIn = 20 + math.random(0, 20) --Random checks every 5-10 seconds
	self.IsLegal = true

	self:SetActive(false)
end

function ENT:InitializeOnCollector()
	ACE.AddECMPod(self)
end

function ENT:OnRemoveCollectorData()
	ACE.RemoveECMPod(self)
end

function ENT:isLegal()

	if self:GetPhysicsObject():GetMass() < 1000 then return false end
	if not self:IsSolid() then return false end

	local Base = ACE.GetPhysicalParent(self)
	self.IsLegal = Base:IsSolid()

	return self.IsLegal

end

function ENT:TriggerInput( inp, value )
	if inp == "Active" then
		self:SetActive((value ~= 0) and self:isLegal())
	elseif inp == "JamDirection" then
		self.JamDirection = value
		self.JamPos = nil
	elseif inp == "JamPos" then
		self.JamPos = value
	end
end

function ENT:SetActive(active)

	if active and not self.Active then self.ReadyAt = CurTime() + Warmup end

	self.Active = active

	local sequence = self:LookupSequence(active and "active" or "idle") or 0
	self:ResetSequence(sequence)
	self.AutomaticFrameAdvance = active

	if not active then
		self.CurrentlyJamming = 0
	end

end

-- Returns true when the target sits in the beam and got jammed
function ENT:JamTarget(target, duration, beam)
	local from = self:GetPos()
	local pos = target:WorldSpaceCenter()
	local ang = (pos - from):Angle()

	local pitch = math.abs(math.AngleDifference(ang.p, beam.p))
	local yaw = math.abs(math.AngleDifference(ang.y, beam.y))

	if pitch >= BeamAngle or yaw >= BeamAngle then return false end
	if not ACE.GuidanceLib.HasWorldLOS(from, pos) then return false end

	-- Full strength on the beam axis, 1/4 at the edge of one axis, 1/7 at the corner
	local strength = 1 / (1 + (pitch / BeamAngle + yaw / BeamAngle) * 3)
	ACE.Jam(target, strength, duration, (from - pos):GetNormalized())

	return true
end

function ENT:Jam()
	if self.JamPos then
		self.JamDirection = (self.JamPos - self:GetPos()):GetNormalized()
	end

	local beam = self.JamDirection:Angle()
	local count = 0

	for radar in pairs(ACE.radarEntities) do
		if IsValid(radar) and self:JamTarget(radar, ACE.RadarJamDuration, beam) then count = count + 1 end
	end

	for missile in pairs(ACE.Missiles) do
		if IsValid(missile) and missile.Launched and self:JamTarget(missile, ACE.MissileJamDuration, beam) then count = count + 1 end
	end

	return count
end

function ENT:Think()

	local curTime = CurTime()
	self:NextThink(curTime + self.ThinkDelay)

	local elapsed = curTime - self.LastThink
	self.LastThink = curTime

	self.LegalTick = (self.LegalTick or 0) + 1

	if	self.LegalTick >= (self.checkLegalIn or 0) then

		self.LegalTick = 0
		self.checkLegalIn = 20 + math.random(0, 20) --Random checks every 5-10 seconds
		self:isLegal()

	end

	self.CurrentlyJamming = 0

	if self.Active and self.IsLegal and not self.OutOfEnergy then

		self.JamEnergy = math.max(self.JamEnergy - DrainRate * elapsed, 0)
		self.OutOfEnergy = self.JamEnergy == 0

		if curTime >= self.ReadyAt then
			self.CurrentlyJamming = self:Jam()
		end

	else

		self.JamEnergy = math.min(self.JamEnergy + RechargeRate * elapsed, Capacity)

		if self.JamEnergy == Capacity then
			self.OutOfEnergy = false
		end
	end

	self:TriggerWireOutput("Energy", self.OutOfEnergy and 0 or math.Round(self.JamEnergy) )
	self:TriggerWireOutput("JamCount", self.CurrentlyJamming )

	self:UpdateOverlayText()

	return true
end

function ENT:UpdateOverlayText()


	local text = "Status: " .. (self.Active and "On" or "Off") .. "\n\n"
	text = text .. "Energy: " .. math.Round((self.JamEnergy / Capacity) * 100) .. "%\n\n"

	if self.CurrentlyJamming > 0 then
		text = text .. self.CurrentlyJamming .. " Targets Jammed\n\n"
	end

	text = text .. "Max Cone Towards Target: " .. (BeamAngle * 2) .. " deg"

	if self.OutOfEnergy then
		text = text .. "\n\nWarning: Out of energy!"
	end

	self:SetWireOverlayText( text )
end