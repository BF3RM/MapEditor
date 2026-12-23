/**
 * Remembers where each object was in the scene tree. New objects go last; an object that comes back
 * (undo of a delete, redo of a spawn) goes back between the neighbours it had, in whatever order a
 * group of them comes back.
 *
 * Imports nothing, so WebUI/tests can run it offline.
 */
export class TreeOrder {
	// Ids in the order they were first added. Kept after a removal, that is the point.
	private order = new Map<string, number>();

	/**
	 * Where to insert `ids` among `siblings` (the current ids, in order): lists to add as a whole at
	 * `index`. Going through them in the returned order keeps the indexes valid.
	 */
	public place(ids: readonly string[], siblings: readonly string[]): { index: number; ids: string[] }[] {
		const known = ids.filter((id) => this.order.has(id));
		const added = ids.filter((id) => !this.order.has(id));
		this.remember(added);

		const groups = added.length > 0 ? [{ index: siblings.length, ids: added }] : [];
		if (known.length === 0) {
			return groups;
		}
		known.sort((a, b) => this.at(b) - this.at(a));
		let index = siblings.length;
		let group: { index: number; ids: string[] } | null = null;
		for (const id of known) {
			while (index > 0 && this.at(siblings[index - 1]) > this.at(id)) {
				index--;
				group = null;
			}
			if (!group) {
				group = { index, ids: [] };
				groups.push(group);
			}
			group.ids.unshift(id);
		}
		return groups;
	}

	/** The children of an object that is added together with them, in the order they had before. */
	public sort<T extends { id: string }>(children: T[]): T[] {
		this.remember(children.map((child) => child.id));
		return children.sort((a, b) => this.at(a.id) - this.at(b.id));
	}

	private remember(ids: string[]) {
		for (const id of ids) {
			if (!this.order.has(id)) {
				this.order.set(id, this.order.size);
			}
		}
	}

	private at(id: string): number {
		const order = this.order.get(id);
		return order === undefined ? -1 : order;
	}
}
