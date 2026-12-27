include("shared.lua")

-- No burn sound, particles or light
function ENT:Initialize() end

function ENT:Draw()
	self:DrawModel()
end

function ENT:OnRemove() end
