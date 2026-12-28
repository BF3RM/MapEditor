<template>
	<div class="vue-draggable-number-container" :class="inputName" @mousedown="onFieldMouseDown">
		<label :for="inputName" :style="{ cursor: cursorDirection }" v-if="!hideLabel">
			{{ label }}
		</label>
		<lazy-input
			ref="input"
			type="number"
			:min="min"
			:max="max"
			:name="inputName"
			:step="step"
			:value="formattedValue"
			@input="onTyped"
			@blur="$emit('blur')"
		/>
	</div>
</template>

<script lang="ts">
import { defineComponent } from '@vue/composition-api';
import { desktopWindowAt, desktopWindows } from '@/script/modules/DesktopWindows';
import { LogError } from '@/script/modules/Logger';
import { fixed } from '@/script/modules/Utils';

import LazyInput from './LazyInput.vue';

// EBX integer types (both the live serializer's engine names and WebX's pipeline names). A field
// of one of these is shown and edited as a whole number: "Index In Blueprint 0", not "0.00".
const INTEGER_TYPES = new Set([
	'Int8',
	'Int16',
	'Int32',
	'Int64',
	'Uint8',
	'Uint16',
	'Uint32',
	'Uint64',
	'UInt8',
	'UInt16',
	'UInt32',
	'UInt64',
	'SByte',
	'Byte'
]);

export default defineComponent({
	name: 'DraggableNumberInput',
	components: {
		LazyInput
	},
	props: {
		dragDirection: {
			type: String,
			default: 'Y'
		},
		hideLabel: {
			type: Boolean,
			default: false
		},
		label: {
			type: String,
			required: true
		},
		max: {
			type: Number
		},
		min: {
			type: Number
		},
		/** The smallest size of a number that can also be negative. */
		leastSize: {
			type: Number
		},
		step: {
			type: Number,
			default: 1
		},
		value: {
			type: Number,
			required: true
		},
		type: {
			type: String,
			required: true
		}
	},
	data() {
		return { fieldStartX: 0, fieldStartVal: 0, fieldDidDrag: false };
	},
	computed: {
		boundFieldMove(): (e: MouseEvent) => void {
			return this.onFieldMove.bind(this);
		},
		boundFieldUp(): () => void {
			return this.onFieldUp.bind(this);
		},
		boundAdjust(): (event: MouseEvent) => void {
			return this.onDrag.bind(this);
		},
		boundEnd(): () => void {
			return this.dragEnd.bind(this);
		},
		cursorDirection(): 'ns-resize' | 'ew-resize' {
			return this.dragDirection === 'Y' ? 'ns-resize' : 'ew-resize';
		},
		isInteger(): boolean {
			return INTEGER_TYPES.has(this.type);
		},
		// Drag sensitivity: a float step of 0.014/px would take a 70px drag to move an integer by one.
		dragStep(): number {
			return this.isInteger ? Math.max(this.step, 0.1) : this.step;
		},
		inputName(): string {
			return `draggable-number-${this.label.toLowerCase().replace(' ', '-')}`;
		},
		formattedValue: {
			get(): string {
				if (this.isInteger) {
					return String(Math.round(Number(this.value)));
				}
				const text = fixed(Number(this.value), 2);
				// Below this is only what a calculation leaves over.
				const small = Number(Number(this.value).toFixed(5));
				return small && !Number(text) ? String(small) : text;
			},
			set(val: string) {
				let newVal = val === '' ? 0 : Number(val);

				if (Number.isNaN(newVal)) {
					return;
				}
				if (this.isInteger) {
					newVal = Math.round(newVal);
				}

				if (this.leastSize !== undefined) {
					const isNegative = newVal < 0 || (newVal === 0 && this.value < 0);
					newVal = Math.max(Math.abs(newVal), this.leastSize) * (isNegative ? -1 : 1);
				}
				if (this.min !== undefined && !Number.isNaN(this.min) && newVal < this.min) {
					newVal = Math.max(newVal, this.min);
				}
				if (this.max !== undefined && !Number.isNaN(this.max) && newVal > this.max) {
					newVal = Math.min(newVal, this.max);
				}

				this.$emit('input', newVal);
			}
		}
	},
	methods: {
		onTyped(val: string | number): void {
			if (this.min !== undefined && this.min > 0 && Number(val) < 0) {
				(this.$refs.input as any).inputValue = this.formattedValue;
				LogError(`${val} is not possible here. The least value is ${this.min}.`);
				return;
			}
			this.formattedValue = String(val);
		},
		// UE5-style scrub: hold left-click on the field and drag left/right to
		// decrease/increase. A plain click (no drag) still focuses the input to type.
		onFieldMouseDown(e: MouseEvent): void {
			if (e.button !== 0) return;
			this.fieldStartX = e.clientX;
			this.fieldStartVal = Number(this.value);
			this.fieldDidDrag = false;
			document.addEventListener('mousemove', this.boundFieldMove);
			document.addEventListener('mouseup', this.boundFieldUp);
			// Gameface: do NOT preventDefault here. Blocking native focus and then
			// re-focusing on mouseup relies on a document-level mouseup + input.focus()
			// that Cohtml doesn't fire reliably — so vector fields became un-clickable
			// (you couldn't focus them to type, while plain NumberControl inputs worked).
			// Let the native click focus the input; a real drag (detected in onFieldMove)
			// blurs the input and scrubs instead.
		},
		onFieldMove(e: MouseEvent): void {
			const dx = e.clientX - this.fieldStartX;
			if (!this.fieldDidDrag && Math.abs(dx) < 3) return;
			if (!this.fieldDidDrag) {
				this.fieldDidDrag = true;
				document.body.style.cursor = 'ew-resize';
				document.body.style.userSelect = 'none';
				const active = document.activeElement as HTMLElement | null;
				if (active && active.blur) active.blur();
				this.$emit('dragstart');
			}
			const dragged = this.fieldStartVal + dx * this.dragStep;
			// A drag stops at zero, so that it does not mirror the object by accident.
			const isPastZero = this.leastSize !== undefined && dragged * this.fieldStartVal < 0;
			this.formattedValue = isPastZero ? '0' : dragged.toFixed(2);
			e.preventDefault();
		},
		onFieldUp(): void {
			document.removeEventListener('mousemove', this.boundFieldMove);
			document.removeEventListener('mouseup', this.boundFieldUp);
			document.body.style.cursor = '';
			document.body.style.userSelect = '';
			if (this.fieldDidDrag) {
				this.$emit('dragend');
			} else {
				// Plain click -> focus the input for typing (we blocked native focus).
				const input = (this.$el as HTMLElement).querySelector('input') as HTMLInputElement | null;
				if (input) {
					input.focus();
					input.select();
				}
			}
		},
		onDrag(event: MouseEvent): void {
			// The game cursor teleport only works in the game area, not in desktop windows.
			const inGame = !desktopWindowAt(event.clientX, event.clientY);

			if (inGame && event.clientX > desktopWindows.width - 2) {
				console.log('Right edge');
				window.editor.threeManager.inputControls.TeleportMouse(event, 'left');
			}

			if (inGame && event.clientX < 2) {
				console.log('Left edge');
				window.editor.threeManager.inputControls.TeleportMouse(event, 'right');
			}

			const newValDelta =
				this.dragDirection === 'Y'
					? -window.editor.threeManager.inputControls.movementY * this.step
					: window.editor.threeManager.inputControls.movementX * this.step;

			this.formattedValue = (this.value + newValDelta).toFixed(2);
		},
		dragStart(): void {
			document.body.style.cursor = this.cursorDirection;
			document.body.style.userSelect = 'none';

			document.addEventListener('mousemove', this.boundAdjust);
			document.addEventListener('mouseup', this.boundEnd);

			this.$emit('dragstart');
		},
		dragEnd(): void {
			document.body.style.cursor = '';
			document.body.style.userSelect = '';

			document.removeEventListener('mousemove', this.boundAdjust);
			document.removeEventListener('mouseup', this.boundEnd);

			this.$emit('dragend');
		}
	}
});
</script>

<style lang="scss" scoped>
.vue-draggable-number-container {
	display: flex;
	flex-direction: row;
	align-items: center;

	label {
		padding-left: 0.2em;
		padding-right: 0.3em;
		flex: 0 0 auto;
	}

	/* The real <input> lives inside the LazyInput child component, so a plain scoped
	   `input {}` selector does NOT reach it -> use ::v-deep. This is also why the
	   earlier user-select fix didn't take. */
	::v-deep input {
		flex-grow: 1;
		flex-shrink: 1;
		flex-basis: 0px;
		min-width: 0;
		width: 100%;
		height: 24px;
		box-sizing: border-box;
		border-radius: 4px;
		padding: 0 4px;
		font-size: 12px;
		/* Cohtml selects the number on drag despite preventDefault/user-select. Make the
		   input transparent to the mouse so mousedown hits the container (drag scrubs,
		   no text selection); typing still works via the programmatic focus in
		   onFieldUp (pointer-events only blocks the mouse, not the keyboard). */
		pointer-events: none;
		-webkit-user-select: none;
		user-select: none;
	}
}
</style>
