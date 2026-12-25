import { recordKey, request } from './Gameplay';
import type { RecordRef } from './Gameplay';
import { inEngine } from './VEXT';

// Tells the server which weapon or vehicle the author works on, so that Blender offers it first.
export default class OpenInBlender {
	// The documents that were on screen. The one that the author worked in last is at the end.
	private opened: { document: unknown; item: RecordRef | null }[] = [];
	// The key of the item that the server knows. The page ends with the level, as the server's note does.
	private told: string | null = null;

	// name is the argument of the op that has the item.
	constructor(private readonly op: string, private readonly name: string) {}

	mark(document: unknown, item: RecordRef | null, visible: boolean, focused: boolean) {
		const known = this.opened.find((entry) => entry.document === document);
		if (known) known.item = item;
		const entry = known || { document, item };
		if (focused) this.opened = [...this.opened.filter((other) => other !== entry), entry];
		else if (visible && !known) this.opened = [entry, ...this.opened];
		this.tell();
	}

	leave(document: unknown) {
		this.opened = this.opened.filter((entry) => entry.document !== document);
		this.tell();
	}

	private tell() {
		const item = this.opened[this.opened.length - 1]?.item;
		const key = item ? recordKey(item) : '';
		if (!inEngine || key === this.told) return;
		this.told = key;
		request(this.op, { [this.name]: item || undefined }).catch(() => (this.told = null));
	}
}
