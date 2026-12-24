import JSZip from 'jszip';
import { JSZipUtils } from '@/script/libs/jszip-utils';

// Pictures of the assets of the game that come with the editor, made by tools/ship_pictures.py. The name of each is the
// key of its request. It is empty for an asset that cannot be drawn.
const FILE = '/pictures.zip';

let archive: Promise<JSZip | null> | null = null;

/** The picture with this key, '' if it cannot be drawn, or null if the editor came without it. */
export async function shippedPicture(key: string): Promise<string | null> {
	archive =
		archive ||
		new JSZipUtils()
			.getBinaryContent(FILE, {})
			.then(JSZip.loadAsync)
			.catch(() => null);

	const file = (await archive)?.file(key);
	if (!file) {
		return null;
	}

	const data = await file.async('base64');
	return data && 'data:image/webp;base64,' + data;
}
