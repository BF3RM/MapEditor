<template>
	<div class="parts">
		<div
			v-for="part in parts"
			:key="part.id"
			class="part"
			:class="{ on: current === part.id, top: part.isTop, numbered: part.number }"
			@click="$emit('open', part.id)"
		>
			<span v-if="part.number" class="number" :class="{ changed: part.changed }">{{ part.number }}</span>
			<span v-else class="dot" :class="{ on: part.changed }"></span>
			<div class="part-name">{{ part.label }}</div>
			<span v-if="part.attention" class="attention" :title="part.attention">!</span>
			<div class="part-value">{{ part.value }}</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';

export interface PartRow {
	id: string;
	label: string;
	// Shown beside the label.
	value: string;
	changed: boolean;
	// What needs a look.
	attention?: string;
	// A place in an ordered list below another part, from 1.
	number?: number;
	// The item itself, above its parts.
	isTop?: boolean;
}

// The parts of a weapon or a vehicle, on the left of its document.
@Component
export default class PartsList extends Vue {
	@Prop({ required: true }) parts!: PartRow[];
	@Prop({ required: true }) current!: string;
}
</script>
<style lang="scss" scoped>
.parts {
	flex: 0 0 250px;
	padding: 4px 0;
	border-right: 1px solid #15181b;
	overflow-y: auto;
}
.part {
	display: flex;
	align-items: center;
	height: 28px;
	padding: 0 10px 0 6px;
	cursor: pointer;
}
.part:hover {
	background-color: #30353b;
}
.part.on {
	background-color: #2f4b63;
}
.part.top {
	margin-bottom: 4px;
	font-weight: 700;
	color: #f2f6fb;
}
.part.numbered {
	padding-left: 20px;
}
.number {
	flex: 0 0 18px;
	color: #8d96a0;
}
.number.changed {
	color: #65b5ed;
}
.part.top .part-name {
	flex: 1 1 0;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
}
.dot {
	flex: 0 0 6px;
	height: 6px;
	margin-right: 8px;
	border-radius: 3px;
}
.dot.on {
	background-color: #65b5ed;
}
.part-name {
	flex: 1 0 auto;
	margin-right: 10px;
	white-space: nowrap;
}
.attention {
	flex: 0 0 auto;
	margin-right: 6px;
	color: #f2b354;
	font-weight: 700;
}
.part-value {
	flex: 0 1 auto;
	min-width: 0;
	color: #8d96a0;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
</style>
