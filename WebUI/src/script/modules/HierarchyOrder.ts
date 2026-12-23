import type { Node } from 'infinite-tree';

/**
 * Remembers where deleted nodes were among their siblings, so they return to the same place when they are respawned.
 * Stores the sibling order instead of a plain index, as an index is off when several siblings are deleted and restored.
 */
export class HierarchyOrder {
	// Children ids by parent id, including the deleted ones. Only filled for parents that had a child deleted.
	private childrenIds = new Map<string, string[]>();

	// Has to be called before the node is removed from the tree.
	public saveOrder(parentNode: Node) {
		const ids = this.childrenIds.get(parentNode.id) || [];
		const knownIds = new Set(ids);

		for (const child of parentNode.children) {
			if (!knownIds.has(child.id)) {
				ids.push(child.id);
			}
		}
		this.childrenIds.set(parentNode.id, ids);
	}

	// Returns undefined if the node was never deleted from this parent.
	public getIndex(id: string, parentNode: Node): number | undefined {
		const ids = this.childrenIds.get(parentNode.id) || [];
		const position = ids.indexOf(id);
		if (position === -1) return undefined;

		// Place it after the closest previous sibling that still exists
		const previousIds = new Set(ids.slice(0, position));
		for (let i = parentNode.children.length - 1; i >= 0; i--) {
			if (previousIds.has(parentNode.children[i].id)) {
				return i + 1;
			}
		}
		return 0;
	}
}
