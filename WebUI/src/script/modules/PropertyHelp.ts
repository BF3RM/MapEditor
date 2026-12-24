// Short texts for unclear properties, by declaring type and field, or by field where every type means the same.
const texts: Record<string, string> = {
	realm: 'Where this object exists: on the server, on the computer of each player (Client) or on both. A wire works only on a side where both of its objects exist, except for an event with a "Networked" route.',
	isEventConnectionTarget:
		'The side on which this object receives events: Client, Server, both or None. With None, an event wire into this object does nothing.',
	isPropertyConnectionTarget:
		'The side on which this object follows a property wire into it: Client, Server, both or None. With None, it does not notice when the value changes.',
	excluded: 'On: the game does not create this object.',

	'EntityBusData.needNetworkId':
		'Lets wires with a "Networked" route send events between the server and the players for this object.',

	'ReferenceObjectData.castSunShadowEnable': 'Whether this object throws a shadow in sunlight.',
	'ReferenceObjectData.objectVariation': 'Another look for the same object, for example other materials or colours.',
	'ReferenceObjectData.streamRealm':
		'None creates the object with the level. With Client or Both it appears only after the event Stream In, on each player or also on the server.',

	'LogicReferenceObjectData.subRealm':
		'For parts of a soldier: whether they exist only for the own player, only for the other players, or for all.',

	'EffectReferenceObjectData.autoStart': 'Starts the effect by itself. Off: it waits for the event Start.',

	'GameEntityData.enabled':
		'Whether the object is active at the start. The events Enable and Disable change it later.',

	'StaticModelEntityData.excludeFromNearbyObjectDestruction':
		'On: a building that breaks next to this object does not destroy it.',
	'StaticModelEntityData.animatePhysics':
		'On: the collision moves with the object when a wire changes its Transform. Off: only the visible model moves.',
	'StaticModelEntityData.visible':
		'Whether the model is visible at the start. The collision stays when it is hidden.',

	'MeshAsset.cullScale':
		'How far away the model still shows. More than 1 shows it from farther away, less than 1 hides it sooner, which saves frames.',

	'PartComponentData.healthStates':
		'The steps of damage of this part, from whole to destroyed. Each step can show another mesh.',
	'PartComponentData.isSupported':
		'On: this part stands by itself. Off: it falls when no part that holds it is left.',
	'PartComponentData.isFragile': 'A fragile part breaks when the parts around it break.',

	'HealthStateData.health':
		'This step starts when the part has this much health left, in percent of the health of its material.',
	'HealthStateData.spawnedBangerBlueprint':
		'The loose object that appears when this step starts, for example a falling piece of the wall.',
	'HealthStateData.canSupportOtherParts': 'Whether the part still holds up other parts in this step.',
	'HealthStateData.copyDamageToBanger': 'The loose object that appears starts with the damage of this part.',

	'BangerEntityData.timeToLive': 'Seconds until the object disappears. 0 keeps it.',
	'BangerEntityData.destructiblePartCount':
		'The object explodes or disappears when this many of its parts are destroyed. 0 turns this off.',

	'DebrisClusterData.clusterLifetime': 'Seconds until the pieces disappear. 0 keeps them.',
	'DebrisClusterData.clientSideOnly': 'On: the pieces exist only on the computer of each player.',
	'DebrisClusterData.activateOnSpawn': 'The pieces fall as soon as the object appears.',
	'DebrisClusterData.onPartCollisionEnable':
		'Pieces can break further and play the effect when they hit something fast enough.',
	'DebrisClusterData.onPartCollisionSpeedThreshold':
		'How fast a piece must hit something, in metres per second, before it breaks or plays the effect.',
	'DebrisClusterData.killPartsOnCollision': 'A piece disappears at its first hard hit.',
	'DebrisClusterData.deactivatePartsOnSleep': 'The physics lets go of pieces that lie still.',
	'DebrisClusterData.spawnExplosionOnFirstImpactOnly': 'Only the first hit makes the explosion, not every piece.',

	'RigidBodyData.mass': 'Weight of the object in kilograms.',
	'RigidBodyData.restitution': 'How much the object bounces: 0 does not bounce, 1 bounces back with full speed.',
	'RigidBodyData.friction': 'How hard the object slides over others: 0 is like ice.',
	'RigidBodyData.linearVelocityDamping': 'How fast the object loses speed by itself, for example through air.',
	'RigidBodyData.angularVelocityDamping': 'How fast the object stops turning by itself.',
	'RigidBodyData.motionType':
		'Fixed never moves, Keyframed moves only when told to, Dynamic falls and can be pushed. Invalid chooses by the mass: 0 is Fixed.',
	'RigidBodyData.inertiaModifier':
		'How hard it is to turn the object around each axis. 1 is the value that fits its form.',

	'EffectEntityData.cullDistance':
		'The effect stops when the camera is farther away than this, in metres. 0 never stops it.',
	'EffectEntityData.startDelay': 'Seconds after the start of the effect until this part begins.',
	'EffectEntityData.lowEndPc': 'Whether this part shows when the player sets the effect quality to low.',
	'EffectEntityData.mediumPc': 'Whether this part shows when the player sets the effect quality to medium.',
	'EffectEntityData.highEndPc': 'Whether this part shows when the player sets the effect quality to high.',

	'EmitterEntityData.spawnProbability': 'Chance that this part shows when the effect starts: 0 never, 1 always.',

	'EffectComponentData.autoStart': 'Starts the effect with the object. Off: it waits for the event Start.',
	'EffectComponentData.snapToWaterSurface': 'Keeps the effect at the height of the water.',

	'SoundEntityData.playOnCreation': 'Starts the sound by itself. Off: it waits for the event Start.',

	'ExplosionEntityData.blastDamage':
		'Damage inside the Inner Blast Radius. From there it falls to nothing at the Blast Radius.',
	'ExplosionEntityData.innerBlastRadius': 'Up to this distance, in metres, the full Blast Damage counts.',
	'ExplosionEntityData.blastRadius': 'Distance in metres at which the Blast Damage ends.',
	'ExplosionEntityData.shockwaveDamage': 'The least damage within the Shockwave Radius. It also hits behind cover.',
	'ExplosionEntityData.shockwaveRadius': 'Distance in metres that the pressure wave reaches.',
	'ExplosionEntityData.shockwaveTime': 'Seconds that the pressure wave needs to reach the Shockwave Radius.',
	'ExplosionEntityData.cameraShockwaveRadius': 'Up to this distance, in metres, the camera of a player shakes.',
	'ExplosionEntityData.blastImpulse':
		'How hard the explosion pushes objects. The push falls to nothing at the Blast Radius.',
	'ExplosionEntityData.shockwaveImpulse': 'The least push on every object within the Shockwave Radius.',
	'ExplosionEntityData.disableOcclusion': 'On: walls do not protect from the Blast Damage.',
	'ExplosionEntityData.empTime':
		'Seconds that the electromagnetic pulse of the explosion disables a hit vehicle. 0 turns this off.',
	'ExplosionEntityData.triggerImpairedHearing': 'Players close to the explosion hear less for a short time.',

	'LocalLightEntityData.radius': 'How far the light reaches, in metres.',
	'LocalLightEntityData.intensity': 'Strength of the light. It multiplies the colour.',
	'LocalLightEntityData.visible':
		'Whether the light is on at the start. The events Enable and Disable change it later.',
	'LocalLightEntityData.specularEnable': 'Whether the light makes bright spots on shiny surfaces.',
	'LocalLightEntityData.particleColorScale':
		'How strongly the light colours smoke and other particles. 0 leaves them alone.',
	'LocalLightEntityData.enlightenEnable': 'Adds light that bounces from the surfaces around it.',
	'LocalLightEntityData.enlightenColorMode':
		'Multiply: the bounced light has the colour of the light times Enlighten Color Scale. Otherwise Enlighten Color Scale is the bounced colour itself.',
	'LocalLightEntityData.enlightenColorScale': 'Strength or colour of the bounced light, see Enlighten Color Mode.',

	'PointLightEntityData.width':
		'Makes a long light, such as a tube, with this length in metres. 0 is a single point.',

	'SpotLightEntityData.shape':
		'Cone is a round beam, Frustum a square beam that opens, Ortho Frustum a square beam of equal width. Only the square beams can project a Texture.',
	'SpotLightEntityData.coneInnerAngle':
		'Up to this angle, in degrees, the beam has full strength. Only for the shape Cone.',
	'SpotLightEntityData.coneOuterAngle': 'The full angle of the beam in degrees. Only for the shape Cone.',
	'SpotLightEntityData.frustumFov': 'The angle of the beam in degrees. Only for the shape Frustum.',
	'SpotLightEntityData.frustumAspect': 'Width of the beam divided by its height. Only for the shape Frustum.',
	'SpotLightEntityData.orthoWidth': 'Width of the beam in metres. Only for the shape Ortho Frustum.',
	'SpotLightEntityData.orthoHeight': 'Height of the beam in metres. Only for the shape Ortho Frustum.',
	'SpotLightEntityData.texture': 'An image that the light projects. It does not work with the shape Cone.',
	'SpotLightEntityData.castShadowsEnable':
		'Whether objects in the beam throw shadows. A beam wider than 150 degrees has none.',
	'SpotLightEntityData.castShadowsMinLevel':
		'The lowest shadow quality in the settings of the player at which this light throws shadows.',

	'SpawnReferenceObjectData.team': 'The team that spawns here. Team Neutral belongs to nobody.',
	'SpawnReferenceObjectData.enabled':
		'Whether the spawn works at the start. The events Enable and Disable change it later.',
	'SpawnReferenceObjectData.initialAutoSpawn':
		'The first soldier or vehicle appears by itself. Off: it waits for the event Spawn.',
	'SpawnReferenceObjectData.autoSpawn':
		'After each spawn the next soldier or vehicle is requested by itself. Off: each one needs the event Spawn.',
	'SpawnReferenceObjectData.initialSpawnDelay': 'Seconds before the first soldier or vehicle appears.',
	'SpawnReferenceObjectData.spawnDelay':
		'Seconds before each later soldier or vehicle appears. The time runs only while there is room for one more, see Max Count Simultaneously.',
	'SpawnReferenceObjectData.maxCount': 'How many soldiers or vehicles appear here in the whole round. 0 is no limit.',
	'SpawnReferenceObjectData.maxCountSimultaneously':
		'How many soldiers or vehicles from this spawn may be alive at the same time. 0 is no limit.',
	'SpawnReferenceObjectData.totalCountSimultaneouslyOfType':
		'How many soldiers or vehicles of this kind may be alive on the whole map, from all spawns together. 0 is no limit.',
	'SpawnReferenceObjectData.lockedTeam':
		'On: with a linked capture point, the spawn keeps its team and works only while that team owns the point. Off: it changes to the team that owns the point.',
	'SpawnReferenceObjectData.locationNameSid':
		'The name that players see for this place. A linked capture point uses it too.',
	'SpawnReferenceObjectData.spawnAreaRadius':
		'Another spawn point is taken when a soldier or vehicle is within this many metres. 0 turns this off.',
	'SpawnReferenceObjectData.clearBangersOnSpawn':
		'Removes loose objects within the Spawn Area Radius before the spawn.',
	'SpawnReferenceObjectData.spawnProtectionRadius':
		'A player does not spawn at a point with a living enemy within this many metres.',
	'SpawnReferenceObjectData.spawnProtectionFriendlyKilledCount':
		'The spawn avoids a point where this many teammates died a short time ago. 0 turns this off.',
	'SpawnReferenceObjectData.spawnProtectionFriendlyKilledTime':
		'How many seconds a death counts for Spawn Protection Friendly Killed Count.',
	'SpawnReferenceObjectData.spawnProtectionCheckAllTeams':
		'On: deaths of all teams count for Spawn Protection Friendly Killed Count, not only those of the own team.',
	'SpawnReferenceObjectData.tryToSpawnOutOfSight':
		'Bots appear where no player sees them, when that is possible. It does nothing for players and vehicles.',
	'SpawnReferenceObjectData.onlySendEventForHumanPlayers':
		'On: bots do not cause the events On Player Enter and On Player Leave.',
	'SpawnReferenceObjectData.initialVelocity':
		'The speed forward of the vehicle when it appears, in metres per second. Values up to 1 do nothing.',
	'SpawnReferenceObjectData.throttle': 'The throttle that the level logic gives while it controls the vehicle.',
	'SpawnReferenceObjectData.overwriteThrottle':
		'On: the vehicle always drives with the value of Throttle. It works only when Max Count Simultaneously is 1.',
	'SpawnReferenceObjectData.takeControlEntryIndex':
		'The seat that the event Take Control steers. 0 is the first seat.',
	'SpawnReferenceObjectData.returnControlOnIdle':
		'The level logic gives back the control of the vehicle when it sends no new input for a short time.',

	'VehicleSpawnReferenceObjectData.timeUntilAbandoned':
		'Seconds without anybody inside or within the Keep Alive Radius until the vehicle counts as abandoned. It needs Apply Damage To Abandoned Vehicles.',
	'VehicleSpawnReferenceObjectData.timeUntilAbandonedIsDestroyed':
		'Seconds in which an abandoned vehicle loses all its health.',
	'VehicleSpawnReferenceObjectData.applyDamageToAbandonedVehicles':
		'Destroys a vehicle that nobody uses, so that a new one can appear.',
	'VehicleSpawnReferenceObjectData.keepAliveRadius':
		'A soldier within this many metres keeps the vehicle from being abandoned.',
	'VehicleSpawnReferenceObjectData.wreckDuration': 'Seconds that the wreck stays.',
	'VehicleSpawnReferenceObjectData.respawnRange':
		'No new vehicle appears while one from this spawn is within this many metres.',
	'VehicleSpawnReferenceObjectData.setTeamOnSpawn':
		'Gives the vehicle the team of the spawn. Off: it keeps the default team of the vehicle.',
	'VehicleSpawnReferenceObjectData.enterRestriction':
		'Which seats players can enter: every seat (No Restriction) or only the main one (Only Primary Entry).',
	'VehicleSpawnReferenceObjectData.disregardSpawnAllowedSetting':
		'The vehicle appears also on a server that turns vehicles off.',
	'VehicleSpawnReferenceObjectData.affectedByImpulse': 'Whether explosions and hits can push the vehicle.',
	'VehicleSpawnReferenceObjectData.vehicleIsNearDistance':
		'The output Vehicle Is Near is on while the vehicle is within this many metres. 0 turns this off.',
	'VehicleSpawnReferenceObjectData.botBailWhenHealthBelow':
		'Bots leave the vehicle when its health is below this value.',
	'VehicleSpawnReferenceObjectData.botBailOutDelay':
		'Seconds that the bots wait before they leave the vehicle, see Bot Bail When Health Below.',

	'CharacterSpawnReferenceObjectData.playerType': 'Who spawns here: a player or a bot.',
	'CharacterSpawnReferenceObjectData.vehicleEntryIndex':
		'With a linked vehicle, the seat in which the soldier spawns. 0 is the first seat.',
	'CharacterSpawnReferenceObjectData.allowFallbackOnNextAvailabeVehicleEntry':
		'The soldier takes the next free seat when the seat of Vehicle Entry Index is taken.',
	'CharacterSpawnReferenceObjectData.checkMaxPlayersInVehicle':
		'The soldier does not spawn into a vehicle that is full.',
	'CharacterSpawnReferenceObjectData.affectMinimapPosition':
		'The map on the spawn screen includes this point in its area.',

	'AlternateSpawnEntityData.team': 'Only this team uses the spawn point. Team Neutral is for every team.',
	'AlternateSpawnEntityData.enabled': 'Whether the spawn point is in use at the start.',

	'CapturePointEntityData.initialOwnerTeam': 'The team that owns the flag at the start. Team Neutral: nobody.',
	'CapturePointEntityData.capturableType':
		'Default: players can take the flag. Unable To Change Team: it always stays with its first team.',
	'CapturePointEntityData.onlyTakeableByTeam': 'Only this team can take the flag. Team Neutral is for every team.',
	'CapturePointEntityData.captureRadius':
		'The area in which players take the flag, in metres. It counts only when no area is linked to Geometry.',
	'CapturePointEntityData.isCapturedInUpperSphere':
		'Players below the flag do not count. It works only with the Capture Radius.',
	'CapturePointEntityData.timeToGetControl': 'Seconds that one player needs to raise the flag.',
	'CapturePointEntityData.timeToLoseControl': 'Seconds that one player needs to lower the flag of the enemy.',
	'CapturePointEntityData.minNrToTakeControl': 'How many players of a team must be in the area to move the flag.',
	'CapturePointEntityData.addedMultiplierPerPlayer':
		'Extra capture speed for each further player in the area. 1 makes two players twice as fast, 0 gives nothing.',
	'CapturePointEntityData.maxCaptureMultiplier': 'How many players count at most for the capture speed.',
	'CapturePointEntityData.seesawCapturing':
		'On: with both teams in the area, the larger one still moves the flag. Off: the flag stops.',
	'CapturePointEntityData.returnMultiplier':
		'Speed at which a flag that the players left goes back, where 1 is the speed of one player. 0 leaves the flag where it is.',
	'CapturePointEntityData.loseControlWhenNotClose':
		'On: the flag goes down when nobody is near, also for the team that owns it.',
	'CapturePointEntityData.disableIfEnemyInside': 'Nobody spawns at the flag while an enemy is in the area.',
	'CapturePointEntityData.startAtBottom': 'The flag starts lowered and belongs to nobody.',
	'CapturePointEntityData.removeWhenCaptured': 'The flag disappears when a team has taken it.',
	'CapturePointEntityData.areaValue':
		'How much the flag counts for the tickets. The more the flags of the other team count, the faster a team loses tickets.',
	'CapturePointEntityData.useAreaValuesPerTeam':
		'On: Area Values gives each team its own value. Off: Area Value counts for all.',
	'CapturePointEntityData.intruderWarning': 'Tells the owners of the flag when an enemy enters the area.',
	'CapturePointEntityData.showRadius':
		'The icon of the flag is hidden when the player is farther away than this, in metres. 0 takes the normal distance.',
	'CapturePointEntityData.hideRadius':
		'The icon of the flag is hidden when the player is nearer than this, in metres. 0 takes the normal distance.',
	'CapturePointEntityData.modify3DIconVerticalOffset': 'Moves the icon of the flag up or down, in metres.',
	'CapturePointEntityData.forceSnap':
		'Keeps the icon of the flag at the edge of the screen when the flag is out of view.',
	'CapturePointEntityData.isVisible': 'Whether the flag and its icon are visible.',
	'CapturePointEntityData.flagTemplates': 'The flag model of each team.',

	'DelayEntityData.delay': 'Seconds between the event In and the event Out. With 0, Out follows at once.',
	'DelayEntityData.autoStart': 'Starts the delay when the object is created, without an event In.',
	'DelayEntityData.runOnce':
		'Only the first event In counts, all later ones are ignored. The event Restart still starts the delay again.',
	'DelayEntityData.removeDuplicateEvents':
		'On: an event In during the delay starts the time again, so only one Out follows. Off: every In gets its own Out.',

	'RandomDelayEntityData.minDelay':
		'The shortest delay in seconds. Each event In gets a random delay between Min Delay and Max Delay.',
	'RandomDelayEntityData.maxDelay':
		'The longest delay in seconds. Each event In gets a random delay between Min Delay and Max Delay.',
	'RandomDelayEntityData.autoStart': 'Starts the delay when the object is created, without an event In.',
	'RandomDelayEntityData.runOnce': 'Only the first event In counts, all later ones are ignored.',

	'RandomEventEntityData.probability': 'Chance in percent that In sends On Success. Otherwise it sends On Fail.',
	'RandomEventEntityData.randomizeFirstOnly':
		'Only the first result is random. After that, On Success and On Fail take turns.',
	'RandomEventEntityData.autoStart': 'Sends one random result when the object is created, without an event In.',

	'EventGateEntityData.default': 'Whether the gate is open at the start. A closed gate sends Blocked instead of Out.',

	'EventAndGateEntityData.eventCount':
		'How many inputs (In1, In2 and so on, up to 16) must have fired before Out is sent. The event Reset starts again.',

	'EventSwitchEntityData.outEvents': 'The number of outputs (Out0, Out1 and so on).',
	'EventSwitchEntityData.autoIncrement':
		'On: each event In goes to the next output. Off: the output changes only with Next Out and Previous Out.',

	'EventSplitterEntityData.runOnce': 'Only the first event passes, all later ones are ignored.',

	'BoolToEventEntityData.initalEvent':
		'Sends On True or On False also at the start. Off: only when the value changes.',

	'BoolEntityData.defaultValue': 'The value at the start. The events Set True, Set False and Toggle change it.',

	'IntEntityData.defaultValue': 'The value at the start and after the event Reset.',
	'IntEntityData.incDecValue': 'How much the events Increment and Decrement add or take away.',

	'FloatEntityData.defaultValue': 'The value at the start and after the event Reset.',
	'FloatEntityData.incDecValue': 'How much the events Increment and Decrement add or take away.',

	'SyncedBoolEntityData.in': 'The value on the server. Every player gets it on the output Out.',

	'CompareBoolEntityData.triggerOnPropertyChange':
		'Sends On True or On False by itself when the compared value changes. Off: only after an event In.',

	'CompareIntEntityData.triggerOnPropertyChange':
		'Compares A and B by itself when one of them changes. Off: only after an event In.',
	'CompareIntEntityData.triggerOnStart': 'Compares A and B once at the start and sends the result.',

	'CompareFloatEntityData.triggerOnPropertyChange':
		'Compares A and B by itself when one of them changes. Off: only after an event In.',
	'CompareFloatEntityData.triggerOnStart': 'Compares A and B once at the start and sends the result.',

	'TeamFilterEntityData.team': 'The event passes when its player is in this team.',
	'TeamFilterEntityData.invertFilter': 'On: the event passes for every other team.',
	'TeamFilterEntityData.generateEventForEveryMatchingTeamMember':
		'Also sends On Triggered For Every Matching Team Member, once for each player in the team of the player that caused the event.',

	'PlayerFilterEntityData.invertFilter': 'On: the event goes to every player except the one that caused it.',

	'TriggerEntityData.delay': 'Seconds that the trigger waits before it sends its event.',
	'TriggerEntityData.runOnce': 'The trigger works once and then turns itself off.',

	'AreaTriggerEntityData.include':
		'Which players the trigger notices: all, only humans, humans on foot, only bots, or the bots of one side.',
	'AreaTriggerEntityData.radius': 'Players within this many metres are inside. A linked Geometry adds its area.',
	'AreaTriggerEntityData.insideAreaEventRepeatTime':
		'Seconds between two events On Inside Area while somebody is inside. 0 turns these events off.',
	'AreaTriggerEntityData.oneInsideAreaEventPerSoldier':
		'On: On Inside Area is sent for each player inside. Off: once for all.',
	'AreaTriggerEntityData.triggerOnlyOnLeave': 'Sends On Leave but not On Enter.',
	'AreaTriggerEntityData.triggerOnLeaveOnDeath': 'Also sends On Leave when a player dies inside.',
	'AreaTriggerEntityData.useCharacterEntity':
		'On: the position of the soldier counts. Off: the position of the vehicle that the player steers.',

	'SequenceEntityData.autoStart':
		'Starts the sequence by itself when the object is created. Off: it waits for the event Start.',
	'SequenceEntityData.looping': 'The sequence starts again at its end. Off: it stops there.',
	'SequenceEntityData.playInReverse': 'Plays the sequence from the end to the start.',
	'SequenceEntityData.sequenceStartTime': 'Where the sequence starts, in milliseconds.',
	'SequenceEntityData.sequenceLength': 'Where the sequence ends, in milliseconds.',
	'SequenceEntityData.externalTime':
		'With a wire to this value, the wire sets the time in seconds and the sequence does not run by itself.',

	'MapMarkerEntityData.visibleForTeam': 'Only this team sees the marker. Team Neutral: every team.',
	'MapMarkerEntityData.useMarkerTransform':
		'On: the marker follows its own Transform, for example through a wire. Off: it stays where it started.',
	'MapMarkerEntityData.blinkTime':
		'Seconds that the marker blinks after the event that starts it. 0 blinks without end.',
	'MapMarkerEntityData.verticalOffset': 'Moves the icon of the marker up or down, in metres.',

	'VehicleEntityData.maxPlayersInVehicle': 'How many players may be in the vehicle. -1 allows all seats.',
	'VehicleEntityData.exitAllowed': 'Whether players can leave the vehicle.',
	'VehicleEntityData.useAsTeamSpawner':
		'Teammates can spawn in this vehicle while a player is in it and a seat is left.',
	'VehicleEntityData.disabledDamageThreshold':
		'At this health the vehicle is disabled and does not repair itself any more. 0 turns this off.',
	'VehicleEntityData.preDestructionDamageThreshold':
		'The vehicle explodes at once when the hit that takes its last health does more damage than this. 0 turns this off.',
	'VehicleEntityData.healthZonesShareDamage':
		'A hit on one side of the vehicle takes the same share of health from all sides.',
	'VehicleEntityData.armorMultiplier': 'Divides all damage to the vehicle: 2 halves it.',
	'VehicleEntityData.regenerationDelay': 'Seconds without damage until the vehicle repairs itself.',
	'VehicleEntityData.regenerationRate': 'Health per second that the vehicle gets back by itself. 0 turns this off.',
	'VehicleEntityData.criticalDamageTime': 'Seconds between the loss of all health and the explosion.',
	'VehicleEntityData.waterDamage': 'Damage per second while the vehicle is under water. 0 turns this off.',
	'VehicleEntityData.upsideDownDamage': 'Damage per second while the vehicle lies on its roof.',

	'ControllableEntityData.defaultTeam': 'The team of the vehicle while nobody has used it.',
	'ControllableEntityData.lowHealthThreshold': 'The health below which the warning for low health starts.',

	'VehicleHealthZoneData.maxHealth': 'The health of this side of the vehicle. 0: hits on this side do nothing.',
	'VehicleHealthZoneData.maxShieldHealth':
		'This side has a shield that takes one hit of at least this damage. It works only with Use Protected Shields.',

	'VehicleConfigData.gravityModifier': 'How strongly gravity pulls the vehicle. 1 is normal.',
	'VehicleConfigData.bodyMass': 'Weight of the vehicle in kilograms. 0 takes the weight of the model.',
	'VehicleConfigData.centerOfMass': 'The balance point of the vehicle. A lower point makes it harder to roll over.',
	'VehicleConfigData.airDensity': 'How thick the air is for this vehicle. Thicker air slows it more.',
	'VehicleConfigData.airDragArea':
		'The area that the air pushes against. More area makes the vehicle slower at high speed.',
	'VehicleConfigData.useGearbox': 'Whether the vehicle changes gears.',

	'GearboxConfigData.gearChangeTime': 'Seconds that a gear change takes.',
	'GearboxConfigData.useNeutralGear':
		'The gearbox stops in neutral between forward and reverse. Off: it skips neutral.',

	'WeaponComponentData.damageMultiplier': 'Multiplies the damage of this weapon on this vehicle.',
	'WeaponComponentData.explosionDamageMultiplier': 'Multiplies the damage of the explosions of this weapon.',
	'WeaponComponentData.reloadTimeMultiplier': 'Multiplies the time of a reload. Less than 1 is faster.',
	'WeaponComponentData.overheatDropPerSecondMultiplier': 'Multiplies the speed at which the weapon cools down.',

	'FireLogicData.rateOfFire': 'How many shots the weapon fires per minute.',
	'FireLogicData.reloadTime': 'Seconds that a reload takes.',

	'OverHeatData.heatPerBullet': 'Heat that each shot adds. At 1 the weapon overheats.',
	'OverHeatData.heatDropPerSecond': 'Heat that the weapon loses each second.',
	'OverHeatData.overHeatPenaltyTime': 'Seconds after overheating until the weapon starts to cool down.',

	'ShotConfigData.numberOfBulletsPerShot':
		'How many bullets leave with one shot, for example the pellets of a shotgun.'
};

export function propertyHelp(field: string, declaringType = ''): string {
	return texts[declaringType + '.' + field] || texts[field] || '';
}
