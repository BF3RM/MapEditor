/**
 * Placing a sound of the game: an asset with one sound entity as its member (Assets > Place sound).
 * No imports on purpose, so that it is tested offline (WebUI/tests/sound_assets.test.mjs).
 */

export interface ILoadedSound {
	name: string;
	partitionGuid: string;
	instanceGuid: string;
}

/** The server takes letters, digits, space, _ - . and at most 64 of them (AssetManager ValidName). */
const MAX_NAME = 64;

/** Sounds whose path has every word of `text`. */
export function searchSounds(sounds: ILoadedSound[], text: string): ILoadedSound[] {
	const words = text.toLowerCase().split(/\s+/).filter(Boolean);
	return sounds.filter((sound) => {
		const name = sound.name.toLowerCase();
		return words.every((word) => name.indexOf(word) !== -1);
	});
}

/** The sound entity, as the levels of the game have it: it plays from the start. */
export function soundMember(sound: ILoadedSound) {
	return {
		typeName: 'SoundEntityData',
		label: sound.name.split('/').pop() as string,
		fields: {
			sound: {
				type: 'SoundAsset',
				ref: true,
				value: { partitionGuid: sound.partitionGuid, instanceGuid: sound.instanceGuid }
			},
			playOnCreation: { type: 'Boolean', value: true }
		}
	};
}

function playsOnly(recipe: any, sound: ILoadedSound): boolean {
	const members = (!recipe.base && recipe.members) || [];
	const field = members.length === 1 && members[0].fields && members[0].fields.sound;
	return !!field && String(field.value.instanceGuid).toUpperCase() === sound.instanceGuid.toUpperCase();
}

/** The asset for this sound: the one that is there already, or a free name for a new one. */
export function soundAsset(sound: ILoadedSound, recipes: { [name: string]: any }): { name: string; exists: boolean } {
	const label = (sound.name.split('/').pop() as string).replace(/[^\w .-]/g, '_');
	for (let i = 1; ; i++) {
		const suffix = i === 1 ? '' : ' ' + i;
		const name = 'Sound ' + label.slice(0, MAX_NAME - 6 - suffix.length) + suffix;
		if (!recipes[name]) {
			return { name, exists: false };
		}
		if (playsOnly(recipes[name], sound)) {
			return { name, exists: true };
		}
	}
}
