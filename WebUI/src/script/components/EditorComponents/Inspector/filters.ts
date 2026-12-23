export function colorChannels(name: string, type: string, value: any): number[] | null {
	if ((type !== 'Vec3' && type !== 'Vec4') || !value || !/(colou?r|tint)\d*$/i.test(name)) return null;
	return type === 'Vec3' ? [value.x, value.y, value.z] : [value.x, value.y, value.z, value.w];
}

export function capitalize(string: string): string {
	return `${string.charAt(0).toUpperCase()}${string.slice(1)}`;
}

export function removeExtension(string: string): string {
	if (!string.includes('.')) {
		return string;
	}

	const i = string.lastIndexOf('.');
	return string.slice(0, i);
}
