import { gameplayKind } from '@/script/types/Blueprint';
import type { GameObject } from '@/script/types/GameObject';
import { kindLabels, showGameplay } from './Gameplay';

// The blueprint of a new vehicle has a guid in its name. The path of its document does not have it.
const newVehiclePath = /^vehicles\/[0-9a-f-]{36}\//;

// Opens the document of what an object of the level is, or undefined when it has none.
export function openingOf({ guid, blueprintCtrRef }: GameObject) {
	const { typeName, name, partitionGuid, instanceGuid } = blueprintCtrRef;
	const isEffect = typeName === 'EffectBlueprint';
	const kind = gameplayKind(typeName);
	if (!isEffect && !kind) return undefined;
	return {
		label: isEffect ? 'Open effect' : 'Open in ' + kindLabels[kind!],
		open: () =>
			showGameplay({
				kind: isEffect ? 'effect' : kind!,
				path: name.toLowerCase().replace(newVehiclePath, 'project/vehicles/'),
				partition: partitionGuid.toString(),
				instance: instanceGuid.toString(),
				// Every object with this effect opens the same document.
				placement: isEffect ? undefined : guid.toString()
			})
	};
}
