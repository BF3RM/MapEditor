// The same as the default of Windows.
export const DOUBLE_CLICK_MS = 500;

export function hasLowerCase(str: string) {
	return /[a-z]/.test(str);
}

export function hasUpperCase(str: string) {
	return /[A-Z]/.test(str);
}

export function getPaths(path: string) {
	const paths = path.split('/');
	paths.pop();
	return paths;
}

export function getFilename(path: string) {
	return path
		.split('/')
		.filter((value) => {
			return value && value.length;
		})
		.reverse()[0];
}
/**
 * The EBX types that render as a plain value rather than as a nested instance.
 *
 * A Set, not a chain of comparisons: the chain was 20 `||` branches, scoring 21 on cyclomatic
 * complexity -- the metric counts every one as a decision point -- and adding a type meant adding
 * another branch. Same answer, same case-insensitivity, complexity 1.
 */
const PRINTABLE_TYPES = new Set([
	'cstring',
	'single',
	'float8',
	'float16',
	'float32',
	'float64',
	'int8',
	'int16',
	'int32',
	'int64',
	'uint8',
	'uint16',
	'uint32',
	'uint64',
	'lineartransform',
	'vec2',
	'vec3',
	'vec4',
	'boolean',
	'guid',
	'sbyte'
]);

export function isPrintable(type: string) {
	return PRINTABLE_TYPES.has(String(type).toLowerCase());
}

/** Runs callback when the page has laid out its last changes. Gameface runs animation callbacks before layout. */
export function afterLayout(callback: () => void) {
	requestAnimationFrame(() => requestAnimationFrame(() => callback()));
}

/** toFixed, but a value that rounds to zero has no minus sign. */
export function fixed(value: number, digits: number) {
	return (Number(value.toFixed(digits)) + 0).toFixed(digits);
}

export function errorText(error: unknown) {
	return String((error as Error).message || error);
}

/** Whether a text has every word of the query, in any order and case. An empty query matches every text. */
export function matcher(query: string) {
	const words = query.toLowerCase().split(/\s+/).filter(Boolean);
	return (text: string) => words.every((word) => text.toLowerCase().includes(word));
}

export function plural(count: number, noun: string) {
	return `${count} ${noun}${count === 1 ? '' : 's'}`;
}

export function nameList(names: string[]) {
	return names.slice(0, -1).join(', ') + (names.length > 1 ? ' and ' : '') + names.slice(-1);
}

/** The first three names and how many more there are. */
export function shortList(names: string[]) {
	return names.slice(0, 3).join(', ') + (names.length > 3 ? ` and ${names.length - 3} more` : '');
}

// The number that an author typed, with a point or a comma. NaN when the text is none.
export function parseNumber(text: string, unit = '') {
	const number = (unit && text.endsWith(unit) ? text.slice(0, -unit.length) : text).trim();
	return number ? Number(number.replace(',', '.')) : NaN;
}
