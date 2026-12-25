/** Imports nothing, so WebUI/tests can run it offline. */

/**
 * Gives every visible row the number of the element that shows it. A row keeps its element while it is visible,
 * wherever the list moves it, so a click does not go to another row. New rows take over the elements that became free.
 * `slots` holds the numbers from the last call. The element of `held`, the row under a press, stays free after it left.
 */
export function assignRowSlots<Id>(slots: Map<Id, number>, visible: Id[], held?: Id) {
	const isVisible = new Set(visible);
	for (const id of Array.from(slots.keys())) {
		if (!isVisible.has(id) && id !== held) slots.delete(id);
	}

	const taken = new Set(slots.values());
	let free = 0;
	for (const id of visible) {
		if (slots.has(id)) continue;
		while (taken.has(free)) free++;
		slots.set(id, free);
		taken.add(free);
	}
}
