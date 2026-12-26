<template>
	<div class="field" :class="{ own }" :title="tooltip">
		<div class="label">{{ field.label }}</div>
		<div class="value">
			<SelectMenu
				v-if="field.options"
				class="grow"
				:value="target.value"
				:options="field.options"
				@input="target.set"
			/>
			<div
				v-else-if="field.toggle"
				class="check"
				:class="{ on: target.value }"
				@click="target.set(!target.value)"
			>
				<div class="box"></div>
				{{ target.value ? 'Yes' : 'No' }}
			</div>
			<template v-else>
				<div class="number" @mousedown="startDrag">
					<input
						ref="input"
						class="input"
						:value="target.value"
						@keydown.enter="$event.target.blur()"
						@keydown.esc.stop="cancel"
						@blur="submit"
					/>
				</div>
				<span class="unit">{{ field.unit }}</span>
			</template>
		</div>
		<div v-if="own" class="origin" :title="'Go back to ' + format(target.original)" @click="target.reset">
			was {{ format(target.original) }}
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import type { Field, Value } from './data';
import type { FieldTarget } from './state';

// One setting: type a value, drag it sideways, or click "was" to return to the source's value.
@Component({ components: { SelectMenu } })
export default class FieldRow extends Vue {
	@Prop({ required: true }) field!: Field;
	@Prop({ required: true }) target!: FieldTarget;

	private startX = 0;
	private startValue = 0;
	private dragged = false;

	get own() {
		return !!this.target.reset;
	}

	get tooltip() {
		return [this.field.hint, this.field.native].filter(Boolean).join('\n');
	}

	format(value?: Value) {
		const option = this.field.options?.find((item) => item.value === value);
		if (option) return option.label;
		return typeof value === 'boolean' ? (value ? 'Yes' : 'No') : String(value);
	}

	clamp(value: number) {
		const step = this.field.step || 1;
		const stepped = Number((Math.round(value / step) * step).toFixed(3));
		return Math.min(this.field.max!, Math.max(this.field.min!, stepped));
	}

	submit() {
		const input = this.$refs.input as HTMLInputElement;
		const value = parseFloat(input.value);
		if (!isNaN(value)) this.target.set(Math.min(this.field.max!, Math.max(this.field.min!, value)));
		input.value = String(this.target.value);
	}

	cancel() {
		const input = this.$refs.input as HTMLInputElement;
		input.value = String(this.target.value);
		input.blur();
	}

	startDrag(event: MouseEvent) {
		if (event.button !== 0 || document.activeElement === this.$refs.input) return;
		event.preventDefault();
		this.startX = event.clientX;
		this.startValue = Number(this.target.value);
		this.dragged = false;
		window.addEventListener('mousemove', this.drag);
		window.addEventListener('mouseup', this.endDrag);
	}

	drag(event: MouseEvent) {
		const moved = event.clientX - this.startX;
		if (Math.abs(moved) < 3 && !this.dragged) return;
		this.dragged = true;
		const perPixel = Math.max((this.field.step || 1) / 4, Math.abs(this.startValue) / 200);
		this.target.set(this.clamp(this.startValue + moved * perPixel));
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
.unit {
	margin-left: 6px;
	color: #8d96a0;
	white-space: nowrap;
}
.origin {
	flex: 0 0 auto;
	margin-left: 6px;
	color: #8d96a0;
	font-size: 12px;
	white-space: nowrap;
	cursor: pointer;
}
.origin:hover {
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
