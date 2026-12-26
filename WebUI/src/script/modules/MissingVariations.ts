import Vue from 'vue';
import type Command from '@/script/libs/three/Command';
import BulkCommand from '@/script/commands/BulkCommand';
import DeleteGameObjectCommand from '@/script/commands/DeleteGameObjectCommand';
import SetVariationCommand from '@/script/commands/SetVariationCommand';
import { memberVariationCommand, recipeOf, requestAssets } from '@/script/modules/BlueprintAssets';
import type { RecordRef } from '@/script/modules/Gameplay';
import { importVariation, OtherVariation, variationsInGame } from '@/script/modules/OtherVariations';
import { signals } from '@/script/modules/Signals';
import { errorText } from '@/script/modules/Utils';
import { GameObject } from '@/script/types/GameObject';
import type { SelectOption } from '@/script/components/widgets/SelectMenu.vue';

/** Objects with the same blueprint and the same variation, which the level does not have (ext/Server/MissingVariations.lua). */
export interface MissingVariation {
	key: string;
	name: string;
	blueprint: RecordRef;
	/** The author gave the objects another model than the blueprint has. */
	hasOtherModel: boolean;
	variation: number;
	variationName?: string;
	/** Those that the level has. The objects show the first one. */
	variations: { hash: number; name?: string }[];
	guids: string[];
	/** Parts of the project's prefabs. */
	members: { prefab: string; key: string }[];
	text: string;
}

/** The hash of a variation of the level, or what else to do. */
export type ObjectChoice = number | 'delete';
export type VariationChoice = ObjectChoice | 'import' | 'search';

export const missingVariations = Vue.observable({
	open: false,
	groups: [] as MissingVariation[],
	/** The missing variations that another level has, by the key of the group. */
	others: {} as Record<string, OtherVariation>,
	/** The groups whose variation other levels may have, while the game is searched for it, by their key. */
	searching: {} as Record<string, boolean>,
	/** The groups whose variation is on its way, by their key. */
	importing: {} as Record<string, boolean>,
	/** Why an import failed, by the key of the group. */
	errors: {} as Record<string, string>
});

signals.setMissingVariations.connect((groups, isOwn) => {
	const added = groups.filter(({ key }) => !groupOf(key));

	missingVariations.groups = groups;

	for (const group of added) {
		window.LogError(group.text, { missingVariation: group.key });
		findOther(group);
	}

	if (added.length > 0) {
		signals.openPanel.emit('output');
	}

	if (groups.some(({ members }) => members.length > 0)) {
		requestAssets();
	}

	missingVariations.open = groups.length > 0 && (missingVariations.open || (isOwn && added.length > 0));
});

async function findOther({ key, blueprint, hasOtherModel, variation }: MissingVariation) {
	// No level has the default variation as a variation of its own. The game is only searched for the model of the blueprint.
	if (variation === 0 || hasOtherModel) return;

	Vue.set(missingVariations.searching, key, true);
	const others = await variationsInGame(blueprint).catch(() => []);
	const other = others.find(({ hash }) => hash === variation);

	if (other) {
		Vue.set(missingVariations.others, key, other);
	}

	Vue.delete(missingVariations.searching, key);
}

export function groupOf(key: string) {
	return missingVariations.groups.find((group) => group.key === key);
}

/** The group that has a level object. */
export function missingVariationOf(guid: string) {
	return missingVariations.groups.find((group) => group.guids.includes(guid.toUpperCase()));
}

/** The server does not know the names of variations that the level does not have. */
export function lineOf(message: string, key: string) {
	const other = missingVariations.others[key];
	return other ? message.replace('a variation without a name', `variation ${other.name}`) : message;
}

export function missingNameOf({ key, variation, variationName }: MissingVariation) {
	if (variation === 0) return 'Default variation';
	return variationName || missingVariations.others[key]?.name || 'Unnamed variation';
}

export function objectsOf(group: MissingVariation): GameObject[] {
	return group.guids.map((guid) => window.editor.getGameObjectByGuidStr(guid)!).filter((object) => object);
}

function levelOptions({ variations }: MissingVariation): SelectOption[] {
	return variations.map(({ hash, name }) => ({
		value: hash,
		label: hash === 0 ? 'Default variation' : name || String(hash)
	}));
}

/** The best choice is the first one. A part of a prefab can only be deleted in the prefab. */
export function optionsOf(group: MissingVariation): SelectOption[] {
	const other = missingVariations.others[group.key];
	const options = levelOptions(group);

	if (group.members.length === 0) {
		options.push({ value: 'delete', label: group.guids.length > 1 ? 'Delete objects' : 'Delete object' });
	}

	if (other) {
		options.unshift({ value: 'import', label: `Import from ${other.level}` });
	} else if (missingVariations.searching[group.key]) {
		options.unshift({ value: 'search', label: 'Looking in other levels...' });
	}

	return options;
}

/** The choices for one object of a group. An import is for all of them. */
export function objectOptionsOf(group: MissingVariation): SelectOption[] {
	return [...levelOptions(group), { value: 'delete', label: 'Delete object' }];
}

function objectCommands(objects: GameObject[], choice: ObjectChoice): Command[] {
	return objects.map((object) =>
		choice === 'delete'
			? new DeleteGameObjectCommand(object.getSpawnData())
			: new SetVariationCommand(object.getGameObjectTransferData(), choice)
	);
}

export function chooseForObject(object: GameObject, choice: ObjectChoice) {
	window.editor.execute(new BulkCommand(objectCommands([object], choice)));
}

/** One step of the history. The server gives an imported variation to the objects itself. */
export function chooseForAll(group: MissingVariation, choice: VariationChoice) {
	if (choice === 'search') return;

	if (choice === 'import') {
		importMissing(group);
		return;
	}

	const objects = objectCommands(objectsOf(group), choice);
	const edits = choice === 'delete' ? [] : prefabCommands(group, choice, objects);
	const commands = edits.length > 0 ? edits : objects;

	if (commands.length > 0) {
		window.editor.execute(new BulkCommand(commands));
	}
}

/** The first one takes the commands of the objects along. */
function prefabCommands(group: MissingVariation, variation: number, objects: Command[]): Command[] {
	const recipes = [...new Set(group.members.map(({ prefab }) => prefab))].map(recipeOf).filter((recipe) => recipe);

	return recipes.map((recipe, i) => {
		const keys = group.members.filter(({ prefab }) => prefab === recipe!.name).map(({ key }) => key);
		return memberVariationCommand(recipe!, keys, variation, i === 0 ? objects : []);
	});
}

async function importMissing({ key, name, blueprint }: MissingVariation) {
	Vue.set(missingVariations.importing, key, true);
	Vue.delete(missingVariations.errors, key);

	try {
		await importVariation(blueprint, missingVariations.others[key]);
	} catch (error) {
		Vue.set(missingVariations.errors, key, errorText(error));
		window.LogError(`${name}: ${errorText(error)}`);
	} finally {
		Vue.delete(missingVariations.importing, key);
	}
}
