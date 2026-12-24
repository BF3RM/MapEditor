/**
 * The mini brush copies the selected object to where you click. The click casts a ray and the copy
 * is placed when its answer arrives, so it lands under the cursor and not at an earlier position.
 *
 * Imports nothing, so WebUI/tests can run it offline.
 */
export class MiniBrush<Cursor, Position> {
	// The ray of the last click, until it is answered. The ext keeps one ray at a time, so an older
	// one that is still open gets no answer.
	private pending: number | null = null;

	constructor(
		private hasSource: () => boolean,
		private castRay: (cursor: Cursor) => number,
		private paint: (position: Position) => void
	) {}

	public click(cursor: Cursor) {
		if (this.hasSource()) {
			this.pending = this.castRay(cursor);
		}
	}

	/** Answer to a ray, also to the ones cast by others. */
	public onRayPosition(position: Position, id?: number) {
		if (this.pending === null || id !== this.pending) {
			return;
		}
		this.pending = null;
		// The selection can have changed since the click.
		if (this.hasSource()) {
			this.paint(position);
		}
	}

	public cancel() {
		this.pending = null;
	}
}
