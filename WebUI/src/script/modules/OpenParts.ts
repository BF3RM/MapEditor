import Vue from 'vue';

// The references and lists of Details that the author opened or closed, by their path in the selected object.
const openParts = new Map<string, boolean>();

function pathOf(part: Vue): string {
	const path: string[] = [];
	for (let component: Vue | null = part; component; component = component.$parent) {
		if (component.$props?.field) path.push(component.$props.field.name);
		const { objectGuid } = component as any;
		if (objectGuid) path.push(objectGuid);
	}
	return path.join('/');
}

export function isPartOpen(part: Vue, initially: boolean): boolean {
	return openParts.get(pathOf(part)) ?? initially;
}

export function setPartOpen(part: Vue, open: boolean) {
	openParts.set(pathOf(part), open);
}
