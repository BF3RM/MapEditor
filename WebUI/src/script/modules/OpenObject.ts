import { gameplayKind } from '@/script/types/Blueprint';
import type { CtrRef } from '@/script/types/CtrRef';
import type { GameObject } from '@/script/types/GameObject';
import { kindLabels, showGameplay } from './Gameplay';
import type { GameplayTarget } from './Gameplay';

// The blueprint of a new vehicle has a guid in its name. The path of its document does not have it.
const newVehiclePath = /^vehicles\/[0-9a-f-]{36}\//;

function blueprintOf({ name, partitionGuid, instanceGuid }: CtrRef) {
	return {
		path: name.toLowerCase().replace(newVehiclePath, 'project/vehicles/'),
		partition: partitionGuid.toString(),
		instance: instanceGuid.toString()
	};
}

// The document of a placed vehicle, or undefined for another object.
export function vehicleOf({ blueprintCtrRef }: GameObject): GameplayTarget | undefined {
	const isVehicle = gameplayKind(blueprintCtrRef.typeName) === 'vehicle';
	return isVehicle ? { kind: 'vehicle', ...blueprintOf(blueprintCtrRef) } : undefined;
}

// Opens the document of what an object of the level is, or undefined when it has none.
export function openingOf({ guid, blueprintCtrRef }: GameObject) {
	const { typeName } = blueprintCtrRef;
	const isEffect = typeName === 'EffectBlueprint';
	const kind = gameplayKind(typeName);
	if (!isEffect && !kind) return undefined;
	return {
		label: isEffect ? 'Open effect' : 'Open in ' + kindLabels[kind!],
		open: () =>
			showGameplay({
				kind: isEffect ? 'effect' : kind!,
				...blueprintOf(blueprintCtrRef),
				// Every object with this effect opens the same document.
				placement: isEffect ? undefined : guid.toString()
			})
	};
}
