/**
 * Structural overrides: add / remove an element of an EBX array at runtime, per instance.
 *
 * A value override is a chain of `{field, value}` nodes ending in a printable leaf. A STRUCTURAL
 * override is a chain ending in an OP node instead -- the ext (EBXManager:ApplyArrayOp) consumes:
 *
 *   { field: 'components', op: 'add', typeName: 'BoolEntityData', key: '<guid>', fields: {...} }
 *   { field: 'components', op: 'remove', guid: '<instanceGuid of the element>' }
 *
 * and records it under `<path>.components#add:<key>` / `#remove:<guid>`. The same node sent back
 * with `revert: true` drops the recorded op again (GameObject:SetOverrides, server side); that is
 * the structural equivalent of re-sending a value leaf's oldValue, and what undo uses.
 *
 * This module has NO imports on purpose: it is the one piece of the override grammar that is
 * tested offline with plain node (WebUI/tests/), so it must compile standalone.
 */

export type StructuralOp = 'add' | 'remove';

export interface IStructuralNode {
	field: string;
	op: StructuralOp;
	/** add: the type to construct. */
	typeName?: string;
	/** add: guid of the new element (chosen by the WebUI so the path is stable across realms). */
	key?: string;
	/** add: initial leaf values, { name: { type, value } }. */
	fields?: { [name: string]: { type: string; value: any } };
	/** remove: instanceGuid of the element to drop. */
	guid?: string;
	/** Undo marker: drop the recorded op instead of applying it. */
	revert?: boolean;
	/** Carried like on any node; the ext ignores it for ops. */
	reference?: any;
	type?: string;
}

export function isStructuralNode(node: any): node is IStructuralNode {
	return !!node && typeof node === 'object' && (node.op === 'add' || node.op === 'remove');
}

/**
 * Does this node carry a value of its own? A printable type, a new target of a reference (`ref`), or an enum: its
 * type is the name of the enum, and its value a number instead of the next node.
 */
function isValueNode(node: any, isPrintable: (type: any) => boolean): boolean {
	return isPrintable(node.type) || node.ref === true || typeof node.value === 'number';
}

/** Walk a chain to its terminal op node, or null when it ends in a value leaf. */
export function structuralLeaf(chain: any): IStructuralNode | null {
	let node = chain;
	let guard = 0;
	while (node && typeof node === 'object' && guard++ < 64) {
		if (isStructuralNode(node)) {
			return node;
		}
		node = node.value;
	}
	return null;
}

/** The override key the ext records for an op node at `pathSoFar` (no leading dot). */
export function structuralSuffix(node: IStructuralNode): string {
	return node.op === 'add' ? `#add:${node.key}` : `#remove:${node.guid}`;
}

/**
 * Dot-path of a chain, matching the ext's key (without its leading dot): value chains give
 * `object.components.1.radius`; structural ones `object.components#add:<key>`.
 */
export function chainPath(chain: any, isPrintable: (type: any) => boolean): string {
	const parts: string[] = [];
	let node = chain;
	let guard = 0;
	while (node && typeof node === 'object' && 'field' in node && guard++ < 64) {
		parts.push(String(node.field));
		if (isStructuralNode(node)) {
			return parts.join('.') + structuralSuffix(node);
		}
		if (isValueNode(node, isPrintable)) {
			break;
		}
		node = node.value;
	}
	return parts.join('.');
}

/**
 * The changes of an object by path, as the page keeps them. The ext sends a list, or a map whose keys start with a dot;
 * the dot has to go, or a change that came back from a respawn or a load is not found by its path.
 */
export function overridesByPath<T>(
	overrides: { [path: string]: T } | T[] | null | undefined,
	isPrintable: (type: any) => boolean
): { [path: string]: T } {
	const out: { [path: string]: T } = {};
	if (Array.isArray(overrides)) {
		for (const o of overrides) {
			out[chainPath(o, isPrintable)] = o;
		}
	} else {
		for (const [path, o] of Object.entries(overrides || {})) {
			out[path.replace(/^\./, '')] = o;
		}
	}
	return out;
}

/**
 * The node a value chain ends in: one with a value (an enum too), or one that points a field at another
 * instance (`ref`, value = {partitionGuid, instanceGuid}). null for a chain that has neither.
 */
export function valueLeaf(chain: any, isPrintable: (type: any) => boolean): any {
	let node = chain;
	let guard = 0;
	while (node && typeof node === 'object' && guard++ < 64) {
		if (isValueNode(node, isPrintable)) {
			return node;
		}
		node = node.value;
	}
	return null;
}

/** Do both {partitionGuid, instanceGuid} name the same instance? The partition may be left zero, the instance never. */
export function sameReference(a: any, b: any): boolean {
	return !!a && !!b && String(a.instanceGuid).toUpperCase() === String(b.instanceGuid).toUpperCase();
}

/** The same chain with its leaf set back to the value it had before the edit. */
export function revertValueChain(node: any, isPrintable: (type: any) => boolean): any {
	if (!node || typeof node !== 'object') {
		return node;
	}
	if (isValueNode(node, isPrintable)) {
		return { ...node, value: node.oldValue };
	}
	return { ...node, value: revertValueChain(node.value, isPrintable) };
}

/**
 * Put one override chain into the tree that the inspector reads: field -> field -> value. What is not a value of
 * its own is parked on the node of its field: structural ops of an array under `__ops`, the new target of a
 * reference under `__ref`.
 */
export function mergeOverride(out: any, override: any, isPrintable: (type: any) => boolean): void {
	if (!override || typeof override !== 'object') {
		return;
	}
	const special = isStructuralNode(override) || override.ref === true;
	if (!special && isValueNode(override, isPrintable)) {
		out[override.field] = override.value;
		return;
	}
	if (!out[override.field] || typeof out[override.field] !== 'object') {
		out[override.field] = {};
	}
	const node = out[override.field];
	if (isStructuralNode(override)) {
		node.__ops = [...(node.__ops || []), override];
	} else if (override.ref === true) {
		node.__ref = override.value;
	} else {
		mergeOverride(node, override.value, isPrintable);
	}
}

/** The same chain with its op node's `revert` flag toggled (undo of an add/remove, redo of an undo). */
export function invertStructuralChain(chain: any): any {
	if (isStructuralNode(chain)) {
		const out: any = { ...chain };
		if (chain.revert === true) {
			delete out.revert;
		} else {
			out.revert = true;
		}
		return out;
	}
	if (chain && typeof chain === 'object' && chain.value !== undefined) {
		return { ...chain, value: invertStructuralChain(chain.value) };
	}
	return chain;
}

/** A fresh element guid for an add. Random v4-shaped, upper-case like every other guid on the wire. */
export function newElementKey(random: () => number = Math.random): string {
	const hex = (n: number) => {
		let out = '';
		for (let i = 0; i < n; i++) {
			out += ((random() * 16) | 0).toString(16);
		}
		return out;
	};
	// 4 = version nibble; the variant nibble is one of 8,9,a,b.
	const variant = ((random() * 4) | 0) + 8;
	return `${hex(8)}-${hex(4)}-4${hex(3)}-${variant.toString(16)}${hex(3)}-${hex(12)}`.toUpperCase();
}

export function addComponentNode(
	arrayField: string,
	typeName: string,
	fields: { [name: string]: { type: string; value: any } } = {},
	key: string = newElementKey()
): IStructuralNode {
	return { field: arrayField, op: 'add', typeName, key, fields };
}

export function removeComponentNode(arrayField: string, elementGuid: string): IStructuralNode {
	return { field: arrayField, op: 'remove', guid: String(elementGuid).toUpperCase() };
}

/** Human label for the Overrides panel: `components +BoolEntityData` / `components -<guid>`. */
export function describeStructural(node: IStructuralNode): { label: string; newValue: string; oldValue: string } {
	if (node.op === 'add') {
		return {
			label: `${node.field} + ${node.typeName}`,
			oldValue: 'absent',
			newValue: `added ${node.typeName}`
		};
	}
	const short = String(node.guid || '').slice(0, 8);
	return { label: `${node.field} − ${short}`, oldValue: 'present', newValue: 'removed' };
}

/**
 * How many components, counted from the first, the physics of this instance names by POSITION
 * (physicsPartInfos[].partComponentIndex, from 0). Removing one of those would turn the parts after it into
 * other parts, and the ext refuses it. `fields` are the parsed fields of the instance that owns the array.
 */
export function physicsBoundComponents(fields: any, componentCount: number): number {
	const parts = fields && fields.physicsPartInfos && fields.physicsPartInfos.value;
	let bound = 0;
	for (const part of Array.isArray(parts) ? parts : []) {
		const index = part && part.value && part.value.partComponentIndex && part.value.partComponentIndex.value;
		if (typeof index === 'number' && index < componentCount) {
			bound = Math.max(bound, index + 1);
		}
	}
	return bound;
}
