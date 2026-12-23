/** Parent lookups in the scene tree. Imports nothing, so WebUI/tests can run it offline. */
export interface INode {
	parent: INode | null;
}

export function isDescendantOf(node: INode, ancestor: INode): boolean {
	for (let parent = node.parent; parent; parent = parent.parent) {
		if (parent === ancestor) {
			return true;
		}
	}
	return false;
}

/** The nodes that are somewhere below `ancestor`: a new list, so they can be removed from `nodes`. */
export function descendantsAmong<T extends INode>(nodes: readonly T[], ancestor: INode): T[] {
	return nodes.filter((node) => isDescendantOf(node, ancestor));
}
