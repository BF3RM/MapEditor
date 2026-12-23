<template>
	<div class="field" :class="{ own, blocked: modifier }" :title="tooltip">
		<div class="label">{{ field.label }}</div>
		<div class="value">
			<SelectMenu v-if="field.options" class="grow" :value="value" :options="field.options" @input="commit" />
			<div v-else-if="field.toggle" class="check" :class="{ on: value }" @click="commit(!value)">
				<div class="box"></div>
				{{ value ? 'Yes' : 'No' }}
			</div>
			<template v-else>
				<div class="number" @mousedown="startDrag">
					<input
						ref="input"
						class="input"
						:value="value"
						@keydown.enter="$event.target.blur()"
						@keydown.esc.stop="cancel"
						@blur="submit"
					/>
				</div>
				<span class="unit">{{ field.unit }}</span>
			</template>
		</div>
		<div v-if="modifier" class="origin">{{ modifier.name }}</div>
		<div v-else-if="own" class="origin reset" :title="'Go back to ' + format(original)" @click="clear">
			was {{ format(original) }}
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import type { Field, Value } from './data';
import type { FieldTarget } from './state';
import { get, inherited, isOwn, modifierOf, reset, set } from './state';

// One setting: type a value, drag it sideways, or click "was" to return to the source's value.
@Component({ components: { SelectMenu } })
export default class FieldRow extends Vue {
	@Prop({ required: true }) field!: Field;
	// Reads and writes somewhere other than the weapon, such as an attachment.
	@Prop({ default: null }) target!: FieldTarget | null;

	private startX = 0;
	private startValue = 0;
	private dragged = false;

	get value() {
		return this.target ? this.target.value : get(this.field.key);
	}

	get original() {
		return this.target ? this.target.original : inherited(this.field);
	}

	get own() {
		return this.target ? !!this.target.reset : isOwn(this.field);
	}

	get modifier() {
		return this.target ? undefined : modifierOf(this.field);
	}

	get tooltip() {
		const lines = [this.field.hint, this.field.native];
		if (this.modifier) lines.unshift('Set by ' + this.modifier.name + ' while it is previewed.');
		return lines.filter(Boolean).join('\n');
	}

	format(value?: Value) {
		const option = this.field.options?.find((item) => item.value === value);
		if (option) return option.label;
		return typeof value === 'boolean' ? (value ? 'Yes' : 'No') : String(value);
	}

	commit(value: Value) {
		if (this.target) this.target.set(value);
		else if (!this.modifier) set(this.field, value);
	}

	clamp(value: number) {
		const step = this.field.step || 1;
		const stepped = Number((Math.round(value / step) * step).toFixed(3));
		return Math.min(this.field.max!, Math.max(this.field.min!, stepped));
	}

	submit() {
		const input = this.$refs.input as HTMLInputElement;
		const value = parseFloat(input.value);
		if (!isNaN(value)) this.commit(Math.min(this.field.max!, Math.max(this.field.min!, value)));
		input.value = String(this.value);
	}

	cancel() {
		const input = this.$refs.input as HTMLInputElement;
		input.value = String(this.value);
		input.blur();
	}

	clear() {
		if (this.target) this.target.reset!();
		else reset(this.field);
	}

	startDrag(event: MouseEvent) {
		if (event.button !== 0 || document.activeElement === this.$refs.input) return;
		event.preventDefault();
		this.startX = event.clientX;
		this.startValue = Number(this.value);
		this.dragged = false;
		window.addEventListener('mousemove', this.drag);
		window.addEventListener('mouseup', this.endDrag);
	}

	drag(event: MouseEvent) {
		const moved = event.clientX - this.startX;
		if (Math.abs(moved) < 3 && !this.dragged) return;
		this.dragged = true;
		const perPixel = Math.max((this.field.step || 1) / 4, Math.abs(this.startValue) / 200);
		this.commit(this.clamp(this.startValue + moved * perPixel));
	}

	endDrag() {
		window.removeEventListener('mousemove', this.drag);
		window.removeEventListener('mouseup', this.endDrag);
		if (this.dragged) return;
		const input = this.$refs.input as HTMLInputElement;
		input.focus();
		input.select();
	}

	beforeDestroy() {
		window.removeEventListener('mousemove', this.drag);
		window.removeEventListener('mouseup', this.endDrag);
	}
}
</script>
<style lang="scss" scoped>
.field {
	display: flex;
	align-items: center;
	min-height: 26px;
}
.label {
	flex: 0 0 40%;
	min-width: 0;
	padding-right: 6px;
	color: #abb3bd;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.value {
	flex: 1 1 auto;
	display: flex;
	align-items: center;
	min-width: 0;
}
.grow {
	flex: 1 1 auto;
	min-width: 0;
}
.number {
	flex: 0 0 72px;
	cursor: ew-resize;
}
.input {
	width: 100%;
	height: 22px;
	padding: 0 6px;
	background: #1e2125 !important;
	border: 1px solid #15181b;
	border-radius: 3px;
	color: #e4e9ef;
	cursor: ew-resize;
}
.input:focus {
	border-color: #65b5ed;
	outline: none;
	cursor: text;
}
.own .input,
.own .check {
	color: #65b5ed;
}
.blocked .value {
	opacity: 0.6;
}
.unit {
	margin-left: 6px;
	color: #8d96a0;
	white-space: nowrap;
}
.origin {
	flex: 0 0 auto;
	margin-left: 6px;
	color: #f2b354;
	font-size: 12px;
	white-space: nowrap;
}
.origin.reset {
	color: #8d96a0;
	cursor: pointer;
}
.origin.reset:hover {
	color: #fff;
	text-decoration: underline;
}
.check {
	display: flex;
	align-items: center;
	color: #d4d8dd;
	cursor: pointer;
}
.box {
	width: 10px;
	height: 10px;
	margin-right: 6px;
	border: 1px solid #6b737c;
	border-radius: 2px;
}
.check.on .box {
	background-color: #65b5ed;
	border-color: #65b5ed;
}
</style>
