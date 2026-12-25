import Vue from 'vue';
import { request } from '@/script/modules/Gameplay';
import { asList } from '@/script/modules/VEXT';

// Files that the author put in a folder of Admin/Authoring on the server (ext/Server/AuthorFiles.lua).
// The ground takes more kinds of pictures than the menu.
export type AuthorFolder = 'sounds' | 'images' | 'ground';

// What the key of a file starts with in a list of choices.
export const FILE = 'file:';

// null while a folder is read. Frozen, so Vue does not observe the names.
export const authorFiles = Vue.observable({
	sounds: null as readonly string[] | null,
	images: null as readonly string[] | null,
	ground: null as readonly string[] | null
});

export async function readAuthorFiles(folder: AuthorFolder) {
	const { files } = await request<{ files: string[] }>('authorFiles', { folder });
	authorFiles[folder] = Object.freeze(asList<string>(files));
}

export const folderNotes: Record<AuthorFolder, string> = {
	sounds: 'Put your own WAV files in Admin/Authoring/sounds on the server. Open this list again to see them.',
	images: 'Put your own PNG files in Admin/Authoring/images on the server. Open this list again to see them.',
	ground: 'Put your own PNG or DDS files in Admin/Authoring/images on the server. Open this list again to see them.'
};
