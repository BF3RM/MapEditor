/**
 * What the editor is doing while a level comes in, and what it is waiting on.
 *
 * A cold level takes minutes standalone: every mesh and texture is extracted from the game one at
 * a time. Until it finishes the viewport shows white geometry and empty ground, which reads as a
 * broken editor rather than a busy one -- and the parts arrive in an order nobody can guess
 * (terrain before statics, geometry before its textures). This says which stage is running, what
 * has arrived, and hints at the things that are surprising rather than wrong.
 *
 * It reads live counters instead of being told: whatever finishes, finishes, and the panel keeps
 * up without every loader having to report in.
 *
 * It lives in the viewport toolbar's #standalone-progress-slot as one compact entry, so it hides
 * with the viewport and covers nothing. Clicking it opens the details.
 */

const HINTS = [
	'First load of a level extracts every mesh and texture from the game — later loads are instant.',
	'Right-drag looks, middle-drag pans, wheel zooms. Left-click selects.',
	'White objects have their geometry but not their textures yet — those stream in one at a time.',
	'FX meshes are never drawn: they are particle emitters, not geometry.',
	'Roads are ribbons painted on the terrain, not meshes — they arrive separately.',
	'Terrain streams coarse-to-fine, so the ground sharpens as its tiles land.'
];

const HINT_EVERY = 7000;
const POLL_EVERY = 500;
/** Quiet for this long, with something loaded, and the level is considered in. */
const SETTLED_AFTER = 6000;

export class StandaloneProgress {
	private panel: HTMLSpanElement | null = null;
	private summary: HTMLSpanElement | null = null;
	private fill: HTMLSpanElement | null = null;
	private body: HTMLSpanElement | null = null;
	private hint: HTMLSpanElement | null = null;
	private name = '';
	private timer = 0;
	private hintTimer = 0;
	private hintIndex = 0;
	private lastSignature = '';
	private quietSince = 0;

	public start(level: string): void {
		this.stop();

		const slot = document.getElementById('standalone-progress-slot');

		if (slot === null) {
			return;
		}

		this.name = level.split('/').pop() || level;

		const panel = document.createElement('span');
		panel.className = 'standalone-progress';

		this.summary = document.createElement('span');
		this.summary.className = 'summary';
		this.summary.textContent = 'Loading ' + this.name;

		const track = document.createElement('span');
		track.className = 'track';
		this.fill = document.createElement('span');
		this.fill.className = 'fill';
		this.fill.style.width = '0%';
		track.appendChild(this.fill);

		const details = document.createElement('span');
		details.className = 'details';
		details.style.display = 'none';

		this.body = document.createElement('span');
		this.hint = document.createElement('span');
		this.hint.className = 'hint';

		details.appendChild(this.body);
		details.appendChild(this.hint);
		details.onclick = (event) => event.stopPropagation();

		panel.appendChild(this.summary);
		panel.appendChild(track);
		panel.appendChild(details);
		panel.onclick = () => {
			details.style.display = details.style.display === 'none' ? 'block' : 'none';
		};

		slot.appendChild(panel);
		this.panel = panel;

		this.hintIndex = 0;
		this.showHint();
		this.hintTimer = window.setInterval(() => this.showHint(), HINT_EVERY);
		this.timer = window.setInterval(() => this.tick(), POLL_EVERY);
	}

	public stop(): void {
		if (this.timer) {
			window.clearInterval(this.timer);
			this.timer = 0;
		}

		if (this.hintTimer) {
			window.clearInterval(this.hintTimer);
			this.hintTimer = 0;
		}

		if (this.panel !== null && this.panel.parentElement !== null) {
			this.panel.parentElement.removeChild(this.panel);
		}

		this.panel = null;
	}

	/** A bar for a known fraction; nothing at all for an unknown one. */
	private static bar(fraction: number): string {
		if (fraction < 0) {
			return '';
		}

		return (
			'<span class="track"><span class="fill" style="width:' + Math.round(fraction * 100) + '%"></span></span>'
		);
	}

	private showHint(): void {
		if (this.hint === null) {
			return;
		}

		this.hint.textContent = HINTS[this.hintIndex % HINTS.length];
		this.hintIndex++;
	}

	private tick(): void {
		const editor = (window as any).editor;
		const meshes = (window as any).meshes;

		if (editor === undefined || this.body === null) {
			return;
		}

		const scene = editor.threeManager.scene;
		const count = (name: string): number => {
			const group = scene.getObjectByName(name);
			return group ? group.children.length : 0;
		};

		// gameObjects is their Dictionary, whose `size` is a METHOD -- reading it as a property
		// printed the function's source into the panel. Call it if callable, else count the values.
		let objects = 0;

		if (editor.gameObjects) {
			const size = editor.gameObjects.size;
			objects = typeof size === 'function'
				? editor.gameObjects.size()
				: (typeof size === 'number' ? size : (editor.gameObjects.values() || []).length);
		}
		const stats = meshes && meshes.stats ? meshes.stats : { attached: 0, missing: 0 };
		const waiting = meshes && meshes.pendingCount !== undefined ? meshes.pendingCount : 0;
		const textures = meshes && meshes.textureProgress !== undefined
			? meshes.textureProgress : { loaded: 0, total: 0 };

		// A fraction only where a real denominator exists, and none invented where it does not.
		// Textures are the one that matters: geometry is in within seconds, textures take minutes,
		// so their share IS the load's progress -- which is why it drives the headline percentage.
		const rows: Array<[string, string, number]> = [
			['Objects', String(objects), -1],
			['Meshes drawn',
				String(stats.attached) + (waiting > 0 ? '  (+' + waiting + ' waiting)' : ''),
				waiting > 0 ? stats.attached / (stats.attached + waiting) : -1],
			['Textures',
				textures.total > 0 ? textures.loaded + ' / ' + textures.total : String(textures.loaded),
				textures.total > 0 ? Math.min(1, textures.loaded / textures.total) : -1],
			['Terrain tiles', String(count('terrain')), -1],
			['Roads', String(count('roads')), -1]
		];

		this.body.innerHTML = rows.map(([k, v, fraction]) =>
			'<span class="row"><span>' + k + '</span><span class="value">' + v + '</span></span>' +
			StandaloneProgress.bar(fraction)
		).join('');

		const percent = textures.total > 0 ? Math.round(100 * Math.min(1, textures.loaded / textures.total)) : -1;

		if (this.summary !== null && this.fill !== null) {
			this.summary.textContent = 'Loading ' + this.name + (percent >= 0 ? ' ' + percent + '%' : '');
			this.fill.style.width = (percent >= 0 ? percent : 0) + '%';
		}

		// Nothing has moved for a while and something did arrive -> the level is in.
		const signature = rows.map((r) => r[1]).join('|');
		const now = Date.now();

		if (signature !== this.lastSignature) {
			this.lastSignature = signature;
			this.quietSince = now;
			return;
		}

		if (objects > 0 && now - this.quietSince > SETTLED_AFTER) {
			this.stop();
		}
	}
}
