import { GameObject } from '@/script/types/GameObject';
import { GAMEOBJECT_ORIGIN } from '@/script/types/Enums';
import { IAssetMember, IAssetRecipe, signals } from '@/script/modules/Signals';
import { effectiveOf, placeAssetCommand, recipeOf } from '@/script/modules/BlueprintAssets';
import { CreateAssetMessage } from '@/script/messages/AssetMessages';
import DeleteGameObjectCommand from '@/script/commands/DeleteGameObjectCommand';
import { getFilename } from '@/script/modules/Utils';
import { LogError } from '@/script/modules/Logger';

const TYPE = 'VehicleSpawnReferenceObjectData';

/** The values that most vehicle spawns of the game have. */
const fields: IAssetMember['fields'] = {
	enabled: { type: 'Boolean', value: true },
	initialAutoSpawn: { type: 'Boolean', value: true },
	autoSpawn: { type: 'Boolean', value: true },
	useAsSpawnPoint: { type: 'Boolean', value: true },
	applyDamageToAbandonedVehicles: { type: 'Boolean', value: true },
	affectedByImpulse: { type: 'Boolean', value: true },
	maxCountSimultaneously: { type: 'Int32', value: 1 },
	spawnDelay: { type: 'Float32', value: 15 },
	spawnAreaRadius: { type: 'Float32', value: 2.5 },
	timeUntilAbandoned: { type: 'Float32', value: 10 },
	timeUntilAbandonedIsDestroyed: { type: 'Float32', value: 10 },
	keepAliveRadius: { type: 'Float32', value: 50 },
	respawnRange: { type: 'Float32', value: 15 }
};

export function canBecomeSpawn(object: GameObject) {
	return object.origin === GAMEOBJECT_ORIGIN.CUSTOM && object.blueprintCtrRef.typeName === 'VehicleBlueprint';
}

// The prefabs of the library have one name each. A prefab of the author with this name can hold something else.
function spawnRecipe(object: GameObject): { name: string; recipe: IAssetRecipe | null } {
	const base = 'Vehicle spawn ' + getFilename(object.blueprintCtrRef.name.toString());
	const vehicle = object.blueprintCtrRef.instanceGuid.toString().toUpperCase();
	for (let i = 1; ; i++) {
		const name = i === 1 ? base : base + ' ' + i;
		const recipe = recipeOf(name);
		if (!recipe) return { name, recipe };
		const { members } = effectiveOf(recipe);
		const [first] = members;
		if (
			members.length === 1 &&
			first.typeName === TYPE &&
			String(first.blueprint?.instanceGuid).toUpperCase() === vehicle
		) {
			return { name, recipe };
		}
	}
}

function replace(object: GameObject, recipe: IAssetRecipe) {
	// The object can be gone since the request.
	const vehicle = window.editor.getGameObjectByGuidStr(object.guid.toString());
	if (!vehicle) return;

	const place = placeAssetCommand(recipe, vehicle.transform.clone());
	const remove = new DeleteGameObjectCommand(vehicle.getSpawnData());
	window.editor.DeselectAll();
	// One step in the History.
	window.editor.editorCore.PasteObjects([place], 'Turn into ' + recipe.name, [remove]);
}

/**
 * Puts a spawn of the vehicle in the place of a vehicle. The spawn is a prefab with one component, the same prefab for
 * all spawns of one vehicle, so that the author sets its team and times in the graph of the prefab.
 */
export function turnIntoSpawn(object: GameObject) {
	const { name, recipe } = spawnRecipe(object);
	if (recipe) {
		replace(object, recipe);
		return;
	}

	const { instanceGuid, partitionGuid, name: path } = object.blueprintCtrRef;
	const connection = signals.assetResult.connect(({ ok, result }: { ok: boolean; result: any }) => {
		if (ok && result?.name !== name) return;
		connection.disconnect();
		const created = ok && recipeOf(name);
		if (created) replace(object, created);
		else LogError('Could not make ' + name + ': ' + result);
	});
	const blueprint = {
		instanceGuid: instanceGuid.toString(),
		partitionGuid: partitionGuid.toString(),
		name: path.toString()
	};
	window.vext.SendMessage(new CreateAssetMessage(name, [{ typeName: TYPE, blueprint, fields }]));
}
