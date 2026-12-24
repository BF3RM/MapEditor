return {
	terrainAssetName = 'Levels/XP5_002/XP5_002_Terrain/XP5_002_Terrain',
	superBundles = {
		'Levels/Coop_006/Coop_006',
		'MpChunks',
		'Levels/MP_012/MP_012',
		'Levels/MP_013/MP_013',
	},
	bundles = {
		[ResourceCompartment.ResourceCompartment_Game] = {
			'Levels/Coop_006/Coop_006', -- sky textures used by RealityMod's VE presets for this map
			'Levels/MP_012/MP_012'
		},
		[4] = {
			'levels/xp5_002/air_superiority',
			'Levels/MP_013/ConquestLarge'
		}
	},
	registries = {
		[ResourceCompartment.ResourceCompartment_Game] = {
			'Levels/Coop_006/Coop_006'
		},
		[4] = {
			'levels/xp5_002/air_superiority',
			'Levels/MP_013/ConquestLarge'
		}
	},
	uiBundles = {
	},
	blueprintGuidsToBlock = {
	},
	exceptionGameModeList = {
	}
}
