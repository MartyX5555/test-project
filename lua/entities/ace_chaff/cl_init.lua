include("shared.lua")

local Density = CreateClientConVar("ace_cl_chaff_particles", "1", true, false, "Amount of chaff glints drawn, from 0 (none) to 1", 0, 1)

local GlintMaterial = "sprites/physg_glow1"
local HazeMaterial = "particle/smokesprites_0001"
local EmitInterval = 0.1

local Strips, CountedAt = 1, 0

-- Strips share the particle budget
local function StripCount()
	if CurTime() - CountedAt > 0.5 then
		Strips = math.max(#ents.FindByClass("ace_chaff"), 1)
		CountedAt = CurTime()
	end

	return Strips
end

-- Glints each strip keeps alive with the current budget and client setting
local function ParticlesAlive()
	return math.min(ACE.ChaffParticlesPerStrip, ACE.ChaffParticleBudget / StripCount()) * Density:GetFloat()
end

-- Seconds one glint lasts
local function GlintDuration()
	return ACE.ChaffParticleLife * math.Rand(0.5, 1.5)
end

-- Adds one glint at pos, moving along dir at speed for duration seconds, strength 0..1 is its brightness
local function EmitGlint(emitter, pos, dir, speed, duration, strength)
	local glint = emitter:Add(GlintMaterial, pos)
	if not glint then return end

	local size = math.max(ACE.ChaffGlintSize, EyePos():Distance(pos) * 0.003) * math.Rand(0.6, 1.4) -- still visible from afar

	glint:SetDieTime(duration)
	glint:SetStartAlpha(255 * strength)
	glint:SetEndAlpha(0)
	glint:SetStartSize(size)
	glint:SetEndSize(size * 0.5)
	glint:SetColor(210, 220, 230)
	glint:SetVelocity(dir * speed)
	glint:SetGravity(Vector(0, 0, -20))

	return glint
end

-- Random direction within halfAngle degrees of axis
local function ConeDirection(axis, halfAngle)
	local ang = axis:Angle()
	ang:RotateAroundAxis(axis, math.Rand(0, 360))
	ang:RotateAroundAxis(ang:Up(), math.Rand(0, halfAngle))

	return ang:Forward()
end

-- The burst thrown out of the launcher when the strip is released
local function InitialChaffSplash(ent)
	if not ent.Emitter or ent:WaterLevel() == 3 then return end

	-- a strip that only now comes into view has already bloomed
	if CurTime() - ent:GetNWFloat("ACE_SpawnTime", CurTime()) > 0.5 then return end

	local pos = ent:GetPos()
	local aim = ent:GetNWVector("ACE_EjectDir", ent:GetForward())

	for _ = 1, math.floor(ParticlesAlive() / 2) do
		local speed = ACE.ChaffBurstSpeed * math.Rand(0.2, 1)
		local glint = EmitGlint(ent.Emitter, pos, ConeDirection(aim, ACE.ChaffBurstCone), speed, GlintDuration(), 1)
		if glint then glint:SetAirResistance(ACE.ChaffBurstDrag) end
	end
end

local function CreateHaze(ent)
	if ACE.ChaffHazeAlpha <= 0 then return end
	if not ent.Emitter then return end

	local pos = ent:GetPos()
	local Haze = ent.Emitter:Add(HazeMaterial, pos)
	if not Haze then return end

	local life = ent:GetNWFloat("ACE_Life", 0)
	local density = Density:GetFloat()

	Haze:SetDieTime(life)
	Haze:SetStartAlpha(ACE.ChaffHazeAlpha * density * 0.25)
	Haze:SetEndAlpha(0)
	Haze:SetColor(200, 205, 215)
	Haze:SetRoll(math.Rand(0, 2 * math.pi)) -- strips released together must not stack as one picture

	ent.Haze = Haze
end

-- No burn sound or light
function ENT:Initialize()
	self.NextEmit = 0
	self.Pending = 0
	self.Emitter = ParticleEmitter(self:GetPos())
	InitialChaffSplash(self)
end

function ENT:Think()
	if not self.Emitter then return end
	local now = CurTime()

	-- followed every frame so it does not jump, only new particles wait for the interval
	if self.Haze then self.Haze:SetPos(self:GetPos()) end

	if now >= self.NextEmit then

		self.NextEmit = now + EmitInterval

		local density = Density:GetFloat()
		if density <= 0 or self:IsDormant() or self:WaterLevel() == 3 then return end

		self.Pending = self.Pending + ParticlesAlive() * EmitInterval / ACE.ChaffParticleLife

		local count = math.floor(self.Pending)
		self.Pending = self.Pending - count

		local pos = self:GetPos()
		self.Emitter:SetPos(pos)

		-- Same spread as the cloud the radar seekers read
		local spread = math.Clamp((now - self:GetNWFloat("ACE_SpawnTime", self:GetCreationTime())) / ACE.ChaffBloomTime, 0, 1)
		local radius = Lerp(spread, ACE.ChaffStartRadius, ACE.ChaffEndRadius)

		-- Glints and haze fade with the signature
		local life = self:GetNWFloat("ACE_Life", 0)
		local left = life - (now - self:GetNWFloat("ACE_SpawnTime", self:GetCreationTime()))
		if left <= 0 then return end
		local strength = math.min(left / life, 1)

		-- Replace the glints that die, spread over the cloud
		for _ = 1, count do
			local offset = VectorRand():GetNormalized() * radius * math.Rand(0, 1) ^ (1 / 3)
			EmitGlint(self.Emitter, pos + offset, VectorRand(), ACE.ChaffDriftSpeed, math.min(GlintDuration(), left), strength)
		end

		if not self.Haze and life > 0 then CreateHaze(self) end

		-- A single puff that follows the strip, grows with it and fades out as it dies
		if self.Haze then
			self.Haze:SetStartSize(radius * 0.75)
			self.Haze:SetEndSize(radius * 2)
		end
	end
end

-- Only the particles are seen, not the round
function ENT:Draw() end

function ENT:OnRemove()
	if self.Emitter then self.Emitter:Finish() end
end
