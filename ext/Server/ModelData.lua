---What Rime has to know about the game's data to build a model from Blender.
local ModelData = {}

-- What a part can be made of: the numbers of pairs in Materials/MaterialContainer, which are the same for all levels, with their
-- flags. The second half of a pair decides the damage. Weapons do none to Indestructible, which a part that stays has. No part has
-- DamageClass_2, because its flag 0x02000000 lets the client break a part at the first hit, before the server does.
local PHYSICAL_MATERIALS = {
	concrete = { stays = 0x48C, breaks = 0x1448 }, -- DamageClass_4, which no round harms
	stone = { stays = 0x492, breaks = 0x144E },
	metal = { stays = 0x487, breaks = 0x1443 },
	wood = { stays = 0x491, breaks = 0x200014DE }, -- DamageClass_3
	glass = { stays = 0x0800048E, breaks = 0x0900302B }, -- AllProjectiles, which rounds pass through
	plastic = { stays = 0x48D, breaks = 0x01003109 }, -- BulletsOnly, which rounds pass through
	cloth = { stays = 0x493, breaks = 0x0100310F },
	cardboard = { stays = 0x2248, breaks = 0x0100315D }
}

local OBJECT_LOD_GROUP, WEAPON_LOD_GROUP = 'lodgroups/world', 'lodgroups/weapon_main'

---The members of a request of build_asset.
function ModelData.Object()
	return { lodGroup = OBJECT_LOD_GROUP, physicalMaterials = PHYSICAL_MATERIALS }
end

---The members of a request of build_weapon_model.
---@param p_Use string 'Held', 'Projectile', 'Attachment' or 'Reticle'
---@param p_Scope string|nil the partition of the game's aiming model that a reticle is for
function ModelData.WeaponModel(p_Id, p_Use, p_Scope)
	return {
		lodGroup = p_Use == 'Projectile' and OBJECT_LOD_GROUP or WEAPON_LOD_GROUP,
		model = {
			id = p_Id, use = p_Use,
			scope = p_Scope and {
				partition = p_Scope, marks = 'weapons/shaders/scope_hud_preset', opacity = { 'OpacityMod', 'OpacityModENVG' },
				edge = 'weapons/shaders/scope_hud'
			}
		}
	}
end

return ModelData
