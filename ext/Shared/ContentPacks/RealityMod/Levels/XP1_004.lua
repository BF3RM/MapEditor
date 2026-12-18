return {
	terrainAssetName = 'Levels/XP1_004/XP1_004_Terrain8k',
	superBundles = {
		'Levels/Coop_006/Coop_006',
		'MpChunks',
		'Levels/MP_012/MP_012',
		'Levels/MP_013/MP_013'
	},
	bundles = {
		[ResourceCompartment.ResourceCompartment_Game] = {
			'Levels/Coop_006/Coop_006' -- sky textures used by RealityMod's VE presets for this map
		},
		[3] = {
			'Levels/MP_013/MP_013',
			'Levels/MP_012/MP_012'
		},
		[4] = {
			'levels/MP_013/ConquestLarge',
			'Levels/MP_012/Conquest_Large'
		}
	},
	registries = {
		[ResourceCompartment.ResourceCompartment_Game] = {
			'Levels/Coop_006/Coop_006'
		},
		[3] = {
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
