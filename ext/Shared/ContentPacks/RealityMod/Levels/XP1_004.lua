return {
	terrainAssetName = 'Levels/XP1_004/XP1_004_Terrain8k',
	superBundles = {
		'Levels/Coop_006/Coop_006',
		'MpChunks',
		'Levels/MP_012/MP_012',
		'Levels/MP_013/MP_013'
	},
	bundles = {
		-- [3] is ResourceCompartment_Game: one key, or the later one silently replaces the earlier.
		[3] = {
			'Levels/Coop_006/Coop_006', -- sky textures used by RealityMod's VE presets for this map
			'Levels/MP_013/MP_013',
			'Levels/MP_012/MP_012'
		},
		[4] = {
			'levels/MP_013/ConquestLarge',
			'Levels/MP_012/Conquest_Large'
		}
	},
	registries = {
		[3] = {
			'Levels/Coop_006/Coop_006',
			'Levels/MP_013/MP_013',
			'Levels/MP_012/MP_012'
		},
		[4] = {
			'levels/MP_013/ConquestLarge',
			'Levels/MP_012/Conquest_Large'
		}
	},
	uiBundles = {
	},
	blueprintGuidsToBlock = {
	},
	exceptionGameModeList = {
	}
}
