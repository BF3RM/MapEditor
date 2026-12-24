-- Loaded on EVERY level. Do not add another level's main bundle (Levels/X/X) here unless no
-- level places the same destructible content: a level bundle carries its placed breakables, and
-- when the running level places the same one (e.g. me_house01_garage_destruction, shared by
-- Coop_006 and MP_001/MP_003/MP_007/MP_018) the server dies creating it, before Level:Loaded.
-- Coop_006 (sky textures for RealityMod's VE presets) is therefore loaded per level instead.
return {
	superBundles = {
		'SpChunks',
		'Levels/SP_Tank/SP_Tank',
		'Levels/SP_Bank/SP_Bank',
		'Levels/Coop_009/Coop_009',
		'Levels/MP_001/MP_001'
	},
	bundles = {
		[ResourceCompartment.ResourceCompartment_Game] = {
			"Levels/SP_Tank/SP_Tank",
			"Levels/SP_Tank/DesertFort",
			"Levels/SP_Bank/SP_Bank",
			"Levels/SP_Bank/Ride_SUB",
			'Levels/Coop_009/Coop_009'
		},
		[4] = {
			'Levels/MP_001/Conquest_Large'
		}
	},
	registries = {
		[ResourceCompartment.ResourceCompartment_Game] = {
			"Levels/SP_Tank/DesertFort",
			"Levels/SP_Bank/Ride_SUB",
			"Levels/Coop_009/Coop_009"
		},
		[4] = {
			'Levels/MP_001/Conquest_Large'
		}
	}
}
