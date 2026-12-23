import type { AmmoKind, Mode, ReloadKind } from './data';

export interface Setup {
	mode: Mode;
	rate: number;
	preDelay: number;
	release: number;
	pump: number;
	burst: number;
	minHold: number;
	capacity: number;
	magazines: number;
	reloadKind: ReloadKind;
	reloadTime: number;
	reloadPartial: number;
	transfer: number;
	emptyDelay: number;
	autoReload: boolean;
	pellets: number;
	speed: number;
	up: number;
	gravity: number;
	life: number;
	damage: number;
	damageFar: number;
	falloffStart: number;
	falloffEnd: number;
	spread: number;
	recoilUp: number;
	ammoKind: AmmoKind;
}

export type Phase = 'ready' | 'hold' | 'throw' | 'recover' | 'pump' | 'empty' | 'reload' | 'after';

// A simplified weapon: one press, its release delay, recovery, pump and interruptible reload.
export class FiringSimulation {
	loaded: number;
	reserve: number;
	phase: Phase = 'ready';
	time = 0;
	length = 0;
	trigger = false;
	private pressed = false;
	private burstLeft = 0;

	constructor(public setup: Setup, private onShot: () => void) {
		this.loaded = setup.capacity;
		this.reserve = setup.capacity * (setup.magazines - 1);
	}

	get reloading() {
		return this.phase === 'empty' || this.phase === 'reload' || this.phase === 'after';
	}

	press() {
		this.trigger = true;
		this.pressed = true;
	}

	let() {
		this.trigger = false;
	}

	reload() {
		if (this.phase !== 'ready' || this.loaded >= this.setup.capacity || !this.reserve) return;
		if (this.loaded === 0 && this.setup.emptyDelay > 0) this.enter('empty', this.setup.emptyDelay);
		else this.startCycle();
	}

	update(delta: number) {
		this.time += delta;
		// A press interrupts a reload once a round is loaded.
		if (this.reloading && this.setup.reloadKind === 'rounds' && this.pressed && this.loaded > 0)
			this.enter('ready', 0);
		for (let i = 0; i < 4 && this.step(); i++);
		this.pressed = false;
	}

	private enter(phase: Phase, length: number) {
		this.phase = phase;
		this.time = 0;
		this.length = length;
		return true;
	}

	private cycleTime() {
		const partial = this.setup.reloadKind === 'magazine' && this.loaded > 0;
		return partial ? this.setup.reloadPartial : this.setup.reloadTime;
	}

	private startCycle() {
		return this.enter('reload', this.cycleTime() * this.setup.transfer);
	}

	private step(): boolean {
		const setup = this.setup;
		if (this.phase === 'ready') {
			const wants = this.pressed || (this.trigger && setup.mode === 'auto') || this.burstLeft > 0;
			if (wants && this.loaded > 0) {
				this.pressed = false;
				if (setup.mode === 'hold') return this.enter('hold', setup.minHold);
				if (setup.mode === 'burst' && !this.burstLeft) this.burstLeft = setup.burst;
				return this.enter('throw', setup.preDelay + setup.release);
			}
			this.burstLeft = 0;
			if (this.loaded === 0 && setup.autoReload && this.reserve) this.reload();
			return false;
		}
		if (this.time < this.length) return false;
		switch (this.phase) {
			case 'hold':
				return !this.trigger && this.enter('throw', setup.release);
			case 'throw':
				this.loaded--;
				this.burstLeft = Math.max(0, this.burstLeft - 1);
				this.onShot();
				return this.enter('recover', 60 / Math.max(1, setup.rate));
			case 'recover':
				return setup.mode === 'pump' ? this.enter('pump', setup.pump) : this.enter('ready', 0);
			case 'empty':
				return this.startCycle();
			case 'reload': {
				const rest = this.cycleTime() * (1 - setup.transfer);
				const count = Math.min(setup.reloadKind === 'rounds' ? 1 : setup.capacity - this.loaded, this.reserve);
				this.loaded += count;
				this.reserve -= count;
				return this.enter('after', rest);
			}
			case 'after':
				if (setup.reloadKind === 'rounds' && this.loaded < setup.capacity && this.reserve)
					return this.startCycle();
				return this.enter('ready', 0);
			default:
				return this.enter('ready', 0);
		}
	}
}

export function damageAt(setup: Setup, distance: number) {
	if (setup.ammoKind !== 'bullet') return setup.damage;
	const range = Math.max(0.1, setup.falloffEnd - setup.falloffStart);
	const fraction = Math.min(1, Math.max(0, (distance - setup.falloffStart) / range));
	return setup.damage + (setup.damageFar - setup.damage) * fraction;
}
