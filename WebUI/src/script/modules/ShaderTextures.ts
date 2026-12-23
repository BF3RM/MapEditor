import Vue from 'vue';
import { inEngine } from '@/script/modules/VEXT';

// Preview images of game textures by resource path. In game the fb:// scheme serves the loaded texture. In the browser
// tools/meshes/mesh_server.py serves the DDS, and one small mip is decoded here. null marks a texture without a preview.
const state = Vue.observable({ urls: {} as Record<string, string | null> });

const LARGEST = 128;

export function texturePreview(path: string): string | null | undefined {
	if (inEngine) return 'fb://' + path;
	if (!(path in state.urls)) {
		Promise.resolve().then(() => {
			if (path in state.urls) return;
			Vue.set(state.urls, path, undefined);
			load(path).then((url) => Vue.set(state.urls, path, url));
		});
	}
	return state.urls[path];
}

// mesh_server answers 404 while it extracts a texture for the first time, so a 404 is asked again a few times.
async function load(path: string) {
	try {
		for (let attempt = 0; attempt < 10; attempt++) {
			const response = await fetch('/meshes/texture/' + path + '.dds');
			if (response.ok) return decode(new DataView(await response.arrayBuffer()));
			if (response.status !== 404) return null;
			await new Promise((resolve) => setTimeout(resolve, 1500));
		}
	} catch {
		// No server: the node shows the texture name only.
	}
	return null;
}

type Format = 'bc1' | 'bc2' | 'bc3' | 'bc4' | 'bc5';

const fourCCs: Record<string, Format> = {
	DXT1: 'bc1',
	DXT3: 'bc2',
	DXT5: 'bc3',
	ATI1: 'bc4',
	BC4U: 'bc4',
	ATI2: 'bc5',
	BC5U: 'bc5'
};

// DXGI_FORMAT values of the DX10 header: BC1 to BC5, typeless, unorm, srgb or snorm.
function dxgiFormat(value: number): Format | undefined {
	if (value >= 70 && value <= 72) return 'bc1';
	if (value >= 73 && value <= 75) return 'bc2';
	if (value >= 76 && value <= 78) return 'bc3';
	if (value >= 79 && value <= 81) return 'bc4';
	if (value >= 82 && value <= 84) return 'bc5';
	return undefined;
}

// Decodes the largest mip that fits LARGEST into a PNG data URL.
function decode(view: DataView) {
	if (view.byteLength < 128 || view.getUint32(0, true) !== 0x20534444) return null;
	const height = view.getUint32(12, true);
	const width = view.getUint32(16, true);
	const mips = Math.max(1, view.getUint32(28, true));
	const fourCC = String.fromCharCode(view.getUint8(84), view.getUint8(85), view.getUint8(86), view.getUint8(87));
	if (fourCC === '\0\0\0\0') return decodeMasked(view, width, height, mips);
	const dx10 = fourCC === 'DX10';
	const format = dx10 ? dxgiFormat(view.getUint32(128, true)) : fourCCs[fourCC];
	if (!format) return null;

	const blockSize = format === 'bc1' || format === 'bc4' ? 8 : 16;
	const mip = smallMip(
		width,
		height,
		mips,
		dx10 ? 148 : 128,
		(w, h) => Math.ceil(w / 4) * Math.ceil(h / 4) * blockSize
	);
	const columns = Math.ceil(mip.width / 4);
	const rows = Math.ceil(mip.height / 4);
	if (mip.offset + columns * rows * blockSize > view.byteLength) return null;

	const block = new Uint8ClampedArray(64);
	return image(columns * 4, rows * 4, (pixels, stride) => {
		for (let by = 0; by < rows; by++) {
			for (let bx = 0; bx < columns; bx++) {
				decodeBlock(view, mip.offset + (by * columns + bx) * blockSize, format, block);
				for (let y = 0; y < 4; y++) {
					pixels.set(block.subarray(y * 16, y * 16 + 16), ((by * 4 + y) * stride + bx * 4) * 4);
				}
			}
		}
	});
}

// Uncompressed pixels whose channels the header gives as bit masks, such as B8G8R8A8 or L8.
function decodeMasked(view: DataView, width: number, height: number, mips: number) {
	const bits = view.getUint32(88, true);
	if (bits !== 8 && bits !== 16 && bits !== 24 && bits !== 32) return null;
	const bytes = bits / 8;
	const masks = [92, 96, 100, 104].map((at) => view.getUint32(at, true));
	const luminance = (view.getUint32(80, true) & 0x20000) !== 0;
	const mip = smallMip(width, height, mips, 128, (w, h) => w * h * bytes);
	if (mip.offset + mip.width * mip.height * bytes > view.byteLength) return null;

	const read = (value: number, mask: number) => {
		if (!mask) return undefined;
		const shift = 31 - Math.clz32(mask & -mask);
		return (((value & mask) >>> 0) >>> shift) * (255 / (mask >>> shift));
	};
	return image(mip.width, mip.height, (pixels) => {
		for (let i = 0; i < mip.width * mip.height; i++) {
			let value = 0;
			for (let b = 0; b < bytes; b++) value |= view.getUint8(mip.offset + i * bytes + b) << (b * 8);
			const red = read(value, masks[0]) ?? 0;
			pixels[i * 4] = red;
			pixels[i * 4 + 1] = luminance ? red : read(value, masks[1]) ?? 0;
			pixels[i * 4 + 2] = luminance ? red : read(value, masks[2]) ?? 0;
			pixels[i * 4 + 3] = read(value, masks[3]) ?? 255;
		}
	});
}

// The first mip whose larger side fits LARGEST, or the last one, and where its data starts.
function smallMip(width: number, height: number, mips: number, offset: number, size: (w: number, h: number) => number) {
	for (let mip = 1; mip < mips && Math.max(width, height) > LARGEST; mip++) {
		offset += size(width, height);
		width = Math.max(1, width >> 1);
		height = Math.max(1, height >> 1);
	}
	return { width, height, offset };
}

function image(width: number, height: number, fill: (pixels: Uint8ClampedArray, stride: number) => void) {
	const canvas = document.createElement('canvas');
	canvas.width = width;
	canvas.height = height;
	const context = canvas.getContext('2d')!;
	const data = context.createImageData(width, height);
	fill(data.data, width);
	context.putImageData(data, 0, 0);
	return canvas.toDataURL();
}

// Writes the 16 RGBA pixels of one block, row by row.
function decodeBlock(view: DataView, at: number, format: Format, out: Uint8ClampedArray) {
	if (format === 'bc4' || format === 'bc5') {
		const red = channel(view, at);
		const green = format === 'bc5' ? channel(view, at + 8) : red;
		for (let i = 0; i < 16; i++) {
			out[i * 4] = red[i];
			out[i * 4 + 1] = green[i];
			// A normal map stores X and Y. Z follows from the unit length.
			if (format === 'bc5') {
				const x = red[i] / 127.5 - 1;
				const y = green[i] / 127.5 - 1;
				out[i * 4 + 2] = (Math.sqrt(Math.max(0, 1 - x * x - y * y)) * 0.5 + 0.5) * 255;
			} else {
				out[i * 4 + 2] = red[i];
			}
			out[i * 4 + 3] = 255;
		}
		return;
	}

	const colorAt = format === 'bc1' ? at : at + 8;
	color(view, colorAt, format === 'bc1', out);
	if (format === 'bc3') {
		const alpha = channel(view, at);
		for (let i = 0; i < 16; i++) out[i * 4 + 3] = alpha[i];
	} else if (format === 'bc2') {
		for (let i = 0; i < 16; i++) out[i * 4 + 3] = ((view.getUint8(at + (i >> 1)) >> ((i & 1) * 4)) & 15) * 17;
	}
}

function rgb565(value: number) {
	return [((value >> 11) & 31) * 8.226, ((value >> 5) & 63) * 4.048, (value & 31) * 8.226];
}

function color(view: DataView, at: number, threeColor: boolean, out: Uint8ClampedArray) {
	const c0 = view.getUint16(at, true);
	const c1 = view.getUint16(at + 2, true);
	const a = rgb565(c0);
	const b = rgb565(c1);
	const palette = [a, b];
	if (c0 > c1 || !threeColor) {
		palette.push(
			a.map((v, i) => (2 * v + b[i]) / 3),
			a.map((v, i) => (v + 2 * b[i]) / 3)
		);
	} else {
		palette.push(
			a.map((v, i) => (v + b[i]) / 2),
			[0, 0, 0]
		);
	}
	const transparent = threeColor && c0 <= c1;
	const indices = view.getUint32(at + 4, true);
	for (let i = 0; i < 16; i++) {
		const index = (indices >> (i * 2)) & 3;
		const [r, g, bl] = palette[index];
		out[i * 4] = r;
		out[i * 4 + 1] = g;
		out[i * 4 + 2] = bl;
		out[i * 4 + 3] = transparent && index === 3 ? 0 : 255;
	}
}

// One BC4 channel: two end points and a 3-bit index per pixel.
function channel(view: DataView, at: number) {
	const e0 = view.getUint8(at);
	const e1 = view.getUint8(at + 1);
	const values = [e0, e1];
	if (e0 > e1) {
		for (let i = 1; i < 7; i++) values.push(((7 - i) * e0 + i * e1) / 7);
	} else {
		for (let i = 1; i < 5; i++) values.push(((5 - i) * e0 + i * e1) / 5);
		values.push(0, 255);
	}
	const low = view.getUint16(at + 2, true) | (view.getUint8(at + 4) << 16);
	const high = view.getUint8(at + 5) | (view.getUint16(at + 6, true) << 8);
	const result = new Array<number>(16);
	for (let i = 0; i < 16; i++) {
		const bits = i < 8 ? (low >> (i * 3)) & 7 : (high >> ((i - 8) * 3)) & 7;
		result[i] = values[bits];
	}
	return result;
}
