<template>
	<div class="ColorPicker" :class="{ disabled }">
		<div class="label" v-if="label">
			<span>{{ label }}</span>
		</div>
		<div
			class="color-picker-swatch"
			:class="{ active: open }"
			:style="{ backgroundColor: swatchColor }"
			:title="disabled ? '' : 'Edit color'"
			@mousedown.stop
			@click.stop="toggle"
		></div>
		<!-- Fixed, so a panel with overflow hidden cannot clip the popover (see SelectMenu). -->
		<div
			v-if="open"
			ref="popover"
			v-over-level
			class="color-picker-popover"
			:style="popoverStyle"
			@mousedown.stop
			@mouseup.stop
			@click.stop
			@dblclick.stop
			@wheel.stop
			@contextmenu.stop
		>
			<div class="color-picker-title" v-if="label">{{ label }}</div>
			<div
				ref="sv"
				class="color-picker-sv"
				:style="{ background: 'linear-gradient(to right, #fff, ' + hueColor + ')' }"
				@mousedown="startDrag('sv', $event)"
			>
				<div class="color-picker-sv-black"></div>
				<div class="color-picker-sv-indicator" :style="svIndicatorStyle"></div>
			</div>
			<div ref="hue" class="color-picker-hue" @mousedown="startDrag('hue', $event)">
				<div
					v-for="(segment, i) in hueSegments"
					:key="i"
					class="color-picker-hue-segment"
					:style="segment"
				></div>
				<div class="color-picker-hue-indicator" :style="{ left: hue * 100 + '%' }"></div>
			</div>
			<div class="color-picker-compare">
				<div class="color-picker-previous" title="Previous" :style="{ backgroundColor: previousColor }"></div>
				<div class="color-picker-current" title="Current" :style="{ backgroundColor: currentColor }"></div>
			</div>
			<div class="color-picker-hex">
				<span>Hex</span>
				<input
					type="text"
					:class="{ wrong: isWrong('Hex') }"
					:value="isWrong('Hex') ? wrong.text : hex"
					title="sRGB hex. Alpha stays unchanged."
					@change="setHex"
					@keydown.enter="$event.target.blur()"
				/>
			</div>
			<div v-if="!hexOnly" class="color-picker-channels" :class="{ rgba: channels.length > 3 }">
				<div
					v-for="(channel, i) in channels"
					:key="channel.name"
					class="color-picker-channel"
					:class="'channel-' + channel.name.toLowerCase()"
				>
					<span>{{ channel.name }}</span>
					<input
						type="text"
						:class="{ wrong: isWrong(channel.name) }"
						:value="isWrong(channel.name) ? wrong.text : channel.text"
						@change="setChannel(i, $event)"
						@keydown.enter="$event.target.blur()"
					/>
				</div>
			</div>
			<div v-if="wrong" class="color-picker-problem">{{ wrong.problem }}</div>
			<div class="color-picker-actions">
				<div class="color-picker-cancel" @click="cancel">Cancel</div>
				<div class="color-picker-apply" @click="apply">Apply</div>
			</div>
		</div>
	</div>
</template>

<script lang="ts">
import { defineComponent, PropType } from '@vue/composition-api';
import { desktopBounds } from '@/script/modules/DesktopWindows';

const CHANNEL_NAMES = ['R', 'G', 'B', 'A'];

const POPOVER_WIDTH = 224;
// The most that it needs, with a title, an alpha channel and a problem.
const POPOVER_HEIGHT = 350;

// Six two-stop gradients instead of one multi-stop gradient, which Gameface may not draw.
const HUE_STOPS = ['#ff0000', '#ffff00', '#00ff00', '#00ffff', '#0000ff', '#ff00ff', '#ff0000'];
const HUE_SEGMENTS = HUE_STOPS.slice(0, 6).map((stop, i) => ({
	background: 'linear-gradient(to right, ' + stop + ', ' + HUE_STOPS[i + 1] + ')'
}));

function clamp01(c: number): number {
	return Math.max(0, Math.min(1, c));
}

function toSrgb(c: number): number {
	c = clamp01(c);
	return c <= 0.0031308 ? c * 12.92 : 1.055 * Math.pow(c, 1 / 2.4) - 0.055;
}

function toLinear(c: number): number {
	return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
}

function hsvToRgb(h: number, s: number, v: number): number[] {
	const i = Math.floor(h * 6) % 6;
	const f = h * 6 - Math.floor(h * 6);
	const p = v * (1 - s);
	const q = v * (1 - f * s);
	const t = v * (1 - (1 - f) * s);

	return [
		[v, t, p],
		[q, v, p],
		[p, v, t],
		[p, q, v],
		[t, p, v],
		[v, p, q]
	][i];
}

function rgbToHsv(r: number, g: number, b: number): { h: number; s: number; v: number } {
	const max = Math.max(r, g, b);
	const delta = max - Math.min(r, g, b);
	let h = 0;

	if (delta > 0) {
		if (max === r) {
			h = ((g - b) / delta + 6) % 6;
		} else if (max === g) {
			h = (b - r) / delta + 2;
		} else {
			h = (r - g) / delta + 4;
		}
	}

	return { h: h / 6, s: max > 0 ? delta / max : 0, v: max };
}

function cssColor(rgb: number[]): string {
	const bytes = rgb.slice(0, 3).map((c) => Math.round(toSrgb(c) * 255));
	return 'rgb(' + bytes.join(', ') + ')';
}

function formatChannel(c: number): string {
	return String(Number(c.toFixed(4)));
}

export default defineComponent({
	name: 'ColorPicker',
	props: {
		value: {
			type: Array as PropType<number[]>,
			required: true
		},
		disabled: {
			type: Boolean,
			default: false
		},
		// Leaves out the numbers, which can go above 1.
		hexOnly: {
			type: Boolean,
			default: false
		},
		label: {
			type: String,
			required: false
		}
	},
	data() {
		return {
			open: false,
			original: [] as number[],
			current: [] as number[],
			hue: 0,
			saturation: 0,
			brightness: 0,
			// Linear intensity above 1 is kept out of the HSV square and multiplied back in, so
			// picking a hue on HDR data keeps its intensity.
			scale: 1,
			dragging: '',
			// The field with a text that is no color or number. It keeps the text until a color is set.
			wrong: null as { name: string; text: string; problem: string } | null,
			popoverStyle: {} as Record<string, string>,
			hueSegments: HUE_SEGMENTS
		};
	},
	computed: {
		swatchColor(): string {
			return cssColor(this.value);
		},
		previousColor(): string {
			return cssColor(this.original);
		},
		currentColor(): string {
			return cssColor(this.current);
		},
		hueColor(): string {
			const rgb = hsvToRgb(this.hue, 1, 1).map((c) => Math.round(c * 255));
			return 'rgb(' + rgb.join(', ') + ')';
		},
		svIndicatorStyle(): Record<string, string> {
			return {
				left: this.saturation * 100 + '%',
				top: (1 - this.brightness) * 100 + '%'
			};
		},
		hex(): string {
			const bytes = this.current.slice(0, 3).map((c) => {
				return Math.round(toSrgb(c) * 255)
					.toString(16)
					.padStart(2, '0');
			});
			return '#' + bytes.join('').toUpperCase();
		},
		channels(): { name: string; text: string }[] {
			return this.current.map((c, i) => ({ name: CHANNEL_NAMES[i], text: formatChannel(c) }));
		}
	},
	methods: {
		toggle() {
			if (this.open) {
				this.close();
			} else if (!this.disabled) {
				this.show();
			}
		},
		show() {
			this.original = this.value.slice();
			this.current = this.value.slice();
			this.hue = 0;
			this.saturation = 0;
			this.wrong = null;
			this.syncHsv();

			this.place(this.$el.querySelector('.color-picker-swatch')!.getBoundingClientRect());
			this.open = true;

			document.addEventListener('mousedown', this.onOutside, true);
			document.addEventListener('scroll', this.onOutside, true);
			window.addEventListener('keydown', this.onKey, true);
			window.addEventListener('keyup', this.onKey, true);
			window.addEventListener('resize', this.close);

			this.$nextTick(this.moveToBody);
		},
		// Below the swatch, or above it when only that fits, and always inside the window. Gameface lays the popover out
		// later, so its size cannot be measured here.
		place(swatch: DOMRect) {
			const area = desktopBounds(swatch.left, swatch.top);
			const lowest = area.y + area.height - POPOVER_HEIGHT;
			const left = Math.max(area.x, Math.min(swatch.left, area.x + area.width - POPOVER_WIDTH));

			this.popoverStyle = { left: left + 'px', width: POPOVER_WIDTH + 'px' };

			if (swatch.bottom + 2 > lowest && swatch.top - 2 - POPOVER_HEIGHT >= area.y) {
				this.popoverStyle.bottom = window.innerHeight - swatch.top + 2 + 'px';
			} else {
				this.popoverStyle.top = Math.max(area.y, Math.min(swatch.bottom + 2, lowest)) + 'px';
			}
		},
		// A transformed graph node scales fixed descendants. Gameface also clips them at the dock edge.
		moveToBody() {
			const popover = this.$refs.popover as HTMLElement | undefined;
			if (popover) document.body.appendChild(popover);
		},
		close() {
			this.stopDrag();
			const popover = this.$refs.popover as HTMLElement | undefined;
			if (popover && popover.parentNode === document.body) this.$el.appendChild(popover);
			this.open = false;

			document.removeEventListener('mousedown', this.onOutside, true);
			document.removeEventListener('scroll', this.onOutside, true);
			window.removeEventListener('keydown', this.onKey, true);
			window.removeEventListener('keyup', this.onKey, true);
			window.removeEventListener('resize', this.close);
		},
		cancel() {
			this.close();
		},
		apply() {
			if (this.wrong) {
				return;
			}

			const changed = this.current.some((c, i) => c !== this.original[i]);
			this.close();

			if (changed) {
				this.$emit('change', this.current.slice());
			}
		},
		onOutside(event: Event) {
			const popover = this.$refs.popover as HTMLElement;
			if (!this.$el.contains(event.target as Node) && !popover?.contains(event.target as Node)) {
				this.cancel();
			}
		},
		// Capture on window: editor hotkeys listen on window and document and must not see keys
		// typed while the picker is open. Stopping propagation keeps the inputs' default typing.
		onKey(event: KeyboardEvent) {
			event.stopPropagation();

			if (event.type !== 'keydown') {
				return;
			}

			const target = event.target as HTMLElement;

			if (event.key === 'Escape' || event.keyCode === 27) {
				event.preventDefault();
				this.cancel();
			} else if (event.key === 'Enter' || event.keyCode === 13) {
				event.preventDefault();

				if (target.tagName === 'INPUT' && (this.$refs.popover as HTMLElement).contains(target)) {
					target.blur();
				} else {
					this.apply();
				}
			}
		},
		startDrag(kind: string, event: MouseEvent) {
			if (event.button !== 0) {
				return;
			}

			event.preventDefault();

			// Commit a half-typed field first, so its change does not land after the drag.
			const active = document.activeElement as HTMLElement | null;
			if (active && active.tagName === 'INPUT' && (this.$refs.popover as HTMLElement).contains(active)) {
				active.blur();
			}

			this.dragging = kind;
			this.onDrag(event);
			document.addEventListener('mousemove', this.onDrag);
			document.addEventListener('mouseup', this.stopDrag, true);
		},
		onDrag(event: MouseEvent) {
			if (this.dragging === 'sv') {
				const rect = (this.$refs.sv as HTMLElement).getBoundingClientRect();
				this.saturation = clamp01((event.clientX - rect.left) / rect.width);
				this.brightness = 1 - clamp01((event.clientY - rect.top) / rect.height);
			} else if (this.dragging === 'hue') {
				const rect = (this.$refs.hue as HTMLElement).getBoundingClientRect();
				this.hue = clamp01((event.clientX - rect.left) / rect.width);
			} else {
				return;
			}

			event.preventDefault();
			this.applyHsv();
		},
		stopDrag() {
			this.dragging = '';
			document.removeEventListener('mousemove', this.onDrag);
			document.removeEventListener('mouseup', this.stopDrag, true);
		},
		applyHsv() {
			const rgb = hsvToRgb(this.hue, this.saturation, this.brightness).map((c) => toLinear(c) * this.scale);
			this.setCurrent(rgb.concat(this.current.slice(3)));
		},
		isWrong(field: string) {
			return this.wrong !== null && this.wrong.name === field;
		},
		setCurrent(color: number[]) {
			this.current = color;
			this.wrong = null;
		},
		// Hue and saturation stay where they were when the color has none, as on gray or black.
		syncHsv() {
			const [r, g, b] = this.current;
			this.scale = Math.max(1, r, g, b);

			const hsv = rgbToHsv(toSrgb(r / this.scale), toSrgb(g / this.scale), toSrgb(b / this.scale));

			if (hsv.s > 0 && hsv.v > 0) {
				this.hue = hsv.h;
			}
			if (hsv.v > 0) {
				this.saturation = hsv.s;
			}
			this.brightness = hsv.v;
		},
		setChannel(index: number, event: Event) {
			const text = (event.target as HTMLInputElement).value.trim();
			const channel = Number(text);

			if (text === '' || !Number.isFinite(channel)) {
				this.wrong = { name: CHANNEL_NAMES[index], text, problem: '"' + text + '" isn\'t a number.' };
				return;
			}

			const next = this.current.slice();
			next[index] = channel;
			this.setCurrent(next);

			if (index < 3) {
				this.syncHsv();
			}
		},
		setHex(event: Event) {
			const text = (event.target as HTMLInputElement).value.trim();
			const digits = text.replace(/^#/, '');

			if (!/^[0-9a-f]{6}$/i.test(digits)) {
				this.wrong = {
					name: 'Hex',
					text,
					problem: '"' + text + '" isn\'t a color. Type 6 hex digits, such as 2F9E44.'
				};
				return;
			}

			const rgb = [0, 2, 4].map((i) => toLinear(parseInt(digits.substr(i, 2), 16) / 255));
			this.setCurrent(rgb.concat(this.current.slice(3)));
			this.syncHsv();
		}
	},
	beforeDestroy() {
		this.close();
	}
});
</script>

<style lang="scss" scoped>
.ColorPicker {
	display: flex;
	flex-direction: row;
	flex-wrap: nowrap;
	align-items: center;

	> .label {
		flex: 1 1 auto;
		min-width: 0;
		overflow: hidden;
		margin-right: 6px;

		span {
			font-size: 10px;
			text-transform: uppercase;
			font-weight: 500;
			letter-spacing: 0.3px;
			color: #dfe4ea;
			white-space: nowrap;
		}
	}
}

.color-picker-swatch {
	flex: 0 0 48px;
	width: 48px;
	height: 18px;
	box-sizing: border-box;
	border: 1px solid #15181b;
	border-radius: 3px;
	cursor: pointer;
}

.color-picker-swatch:hover,
.color-picker-swatch.active {
	border-color: #65b5ed;
}

/* Gameface does not match :disabled, so the state is a class. */
.ColorPicker.disabled .color-picker-swatch {
	opacity: 0.5;
	cursor: default;
	border-color: #15181b;
}

.color-picker-popover {
	position: fixed;
	padding: 8px;
	box-sizing: border-box;
	background-color: #292d32;
	border: 1px solid #15181b;
	border-radius: 4px;
	box-shadow: 0 5px 18px rgba(0, 0, 0, 0.45);
	z-index: 1000;
	color: #dfe4ea;
	font-size: 11px;
	cursor: default;
	user-select: none;
}

.color-picker-title {
	margin-bottom: 6px;
	font-weight: 500;
	white-space: nowrap;
	overflow: hidden;
	text-overflow: ellipsis;
}

.color-picker-sv {
	position: relative;
	width: 100%;
	height: 140px;
	border-radius: 2px;
	cursor: crosshair;
}

/* Children must not take the press: the square reads the position from its own rect. */
.color-picker-sv > div,
.color-picker-hue > div {
	pointer-events: none;
}

.color-picker-sv-black {
	position: absolute;
	left: 0;
	top: 0;
	right: 0;
	bottom: 0;
	border-radius: 2px;
}

.color-picker-sv-black {
	background: linear-gradient(to bottom, rgba(0, 0, 0, 0), rgba(0, 0, 0, 1));
}

.color-picker-sv-indicator {
	position: absolute;
	width: 10px;
	height: 10px;
	margin-left: -6px;
	margin-top: -6px;
	border: 1px solid #ffffff;
	border-radius: 6px;
	box-shadow: 0 0 0 1px rgba(0, 0, 0, 0.6);
}

.color-picker-hue {
	position: relative;
	display: flex;
	flex-direction: row;
	width: 100%;
	height: 12px;
	margin-top: 6px;
	border-radius: 2px;
	cursor: ew-resize;
}

.color-picker-hue-segment {
	flex: 0 0 auto;
	width: 16.6667%;
	height: 100%;
}

.color-picker-hue-indicator {
	position: absolute;
	top: -2px;
	width: 4px;
	height: 14px;
	margin-left: -3px;
	border: 1px solid #ffffff;
	border-radius: 2px;
	box-shadow: 0 0 0 1px rgba(0, 0, 0, 0.6);
}

.color-picker-compare {
	display: flex;
	flex-direction: row;
	height: 18px;
	margin-top: 8px;
	border: 1px solid #15181b;
	border-radius: 3px;
	overflow: hidden;
}

.color-picker-previous,
.color-picker-current {
	flex: 1 1 auto;
	width: 50%;
	height: 100%;
}

.color-picker-hex,
.color-picker-channel {
	display: flex;
	flex-direction: row;
	align-items: center;

	span {
		flex: 0 0 auto;
		margin-right: 4px;
		color: #abb3bd;
	}

	input {
		flex: 1 1 auto;
		width: 100%;
		min-width: 0;
		height: 20px;
		padding: 0 4px;
		box-sizing: border-box;
		background-color: #1e2125;
		border: 1px solid #15181b;
		border-radius: 3px;
		color: #dfe3e8;
		font-size: 11px;
	}

	input:focus {
		border-color: #65b5ed;
	}

	input.wrong {
		border-color: #ecd9b4;
	}
}

.color-picker-problem {
	margin-top: 6px;
	color: #ecd9b4;
	line-height: 14px;
	word-break: break-word;
}

.color-picker-hex {
	margin-top: 8px;
}

.color-picker-channels {
	display: flex;
	flex-direction: row;
	flex-wrap: nowrap;
	margin-top: 6px;
}

/* Margins, not gap, and percentages, not grow-from-zero: Gameface (see Vec4Control). */
.color-picker-channel {
	flex: 1 1 auto;
	width: 33%;
	min-width: 0;
	margin-left: 4px;
}

.color-picker-channels.rgba .color-picker-channel {
	width: 25%;
}

.color-picker-channel.channel-r {
	margin-left: 0;
}

.channel-r span {
	color: #ff6b6b;
}

.channel-g span {
	color: #35ff68;
}

.channel-b span {
	color: #4aa3ff;
}

.channel-a span {
	color: #c58bff;
}

.color-picker-actions {
	display: flex;
	flex-direction: row;
	justify-content: flex-end;
	margin-top: 8px;
}

/* Plain elements, not <button>: Gameface paints a native face on a button. */
.color-picker-cancel,
.color-picker-apply {
	height: 20px;
	line-height: 18px;
	padding: 0 10px;
	box-sizing: border-box;
	border: 1px solid #15181b;
	border-radius: 3px;
	background-color: #1e2125;
	cursor: pointer;
}

.color-picker-apply {
	margin-left: 6px;
	background-color: #3d6f99;
	color: #ffffff;
}

.color-picker-cancel:hover,
.color-picker-apply:hover {
	border-color: #65b5ed;
}
</style>
