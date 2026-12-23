return {
	terrainAssetName = 'levels/xp3_legrandval/terrain/legrandval',
	superBundles = {
		'Levels/Coop_006/Coop_006',
		'Xp3Chunks',
		'Levels/XP3_Alborz/XP3_Alborz',
		'Levels/MP_013/MP_013',
		'Levels/Coop_003/Coop_003',
	},
	bundles = {
		[ResourceCompartment.ResourceCompartment_Game] = {
			'Levels/Coop_006/Coop_006', -- sky textures used by RealityMod's VE presets for this map
			'Levels/XP3_Alborz/XP3_Alborz',
			'Levels/MP_013/MP_013', -- For vodnik
			'Levels/Coop_003/Coop_003',
			'levels/coop_003/ab00_art_sewer_parent'
		},
		[4] = {
			'Levels/MP_013/ConquestLarge'
		}
	},
	registries = {
		[ResourceCompartment.ResourceCompartment_Game] = {
			'Levels/Coop_006/Coop_006',
			'levels/coop_003/ab00_art_sewer_parent'
		},
		[4] = {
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
