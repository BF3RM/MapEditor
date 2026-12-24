<template>
	<!-- window: a click on the panel is no click in the level. -->
	<div v-if="active" class="painter window" :style="place" @keydown.esc.stop="blur">
		<div class="title" @mousedown="move">
			<div class="grow">Object Painter</div>
			<div class="close" @click="close">×</div>
		</div>
		<div v-if="entries.length" class="list">
			<div v-for="(entry, index) in entries" :key="index" class="line">
				<div class="grow name" :title="entry.data.name">{{ entry.name }}</div>
				<div class="muted">{{ share(entry) }}</div>
				<input
					v-tooltip="'Weight: how often it is picked'"
					class="text-input number"
					type="number"
					min="0"
					step="0.5"
					:value="entry.weight"
					@change="setWeight(entry, $event)"
				/>
				<div v-tooltip="'Remove from the list'" class="close" @click="remove(entry)">×</div>
			</div>
		</div>
		<div v-else class="hint">Select objects of the level and add them to the list.</div>
		<div class="line">
			<div class="button" @click="addSelected">Add Selected Objects</div>
		</div>
		<div v-for="row in rows" :key="row.label" class="line">
			<div v-tooltip="row.help" class="grow label">{{ row.label }}</div>
			<input
				v-for="field in row.fields"
				:key="field"
				class="text-input number"
				type="number"
				:step="row.step"
				:value="settings[field]"
				@change="set(field, $event)"
			/>
			<div class="unit">{{ row.unit }}</div>
		</div>
		<div class="line">
			<div class="grow label">Stand on the slope</div>
			<div class="button" :class="{ on: settings.align }" @click="toggleAlign">
				{{ settings.align ? 'On' : 'Off' }}
			</div>
		</div>
		<div class="hint">
			Hold the left button to paint. The objects come when you release it, {{ maxObjects }} at most, and one Undo
			removes them.
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import { trackDrag } from '@/script/modules/Drag';
import { MAX_OBJECTS, PaintEntry, PainterSettings } from '@/script/modules/ObjectPainter';
import { signals } from '@/script/modules/Signals';

/** The list and the settings of the object painter. It stays open beside the level while the author paints. */
@Component
export default class PainterPanel extends Vue {
	active = false;
	entries: PaintEntry[] = [];
	settings = {} as PainterSettings;
	maxObjects = MAX_OBJECTS;
	place: Record<string, string> = {};
	rows = [
		{
			label: 'Brush radius',
			unit: 'm',
			step: 0.5,
			fields: ['radius'],
			help: '0 paints single objects. Keys: [ and ]'
		},
		{ label: 'Spacing', unit: 'm', step: 0.5, fields: ['spacing'], help: 'Between the centres of two objects' },
		{ label: 'Random turn', unit: '±°', step: 5, fields: ['turn'], help: 'Around the vertical axis' },
		{ label: 'Random tilt', unit: '°', step: 1, fields: ['tilt'], help: 'Away from the vertical axis, at most' },
		{
			label: 'Scale',
			unit: '',
			step: 0.05,
			fields: ['minScale', 'maxScale'],
			help: 'The smallest and the biggest'
		},
		{ label: 'Height', unit: 'm', step: 0.05, fields: ['offset'], help: 'Above the ground, below it when negative' }
	];

	private connection: { disconnect(): void } | null = null;

	mounted() {
		this.connection = signals.objectPainterChanged.connect(this.refresh.bind(this));
		this.refresh();
	}

	beforeDestroy() {
		this.connection?.disconnect();
	}

	refresh() {
		const { active, entries, settings } = window.editor.objectPainter;
		if (active && !this.active) this.putIntoLevel();
		this.active = active;
		// Copies, so Vue does not watch the data of the objects.
		this.entries = entries.map((entry) => Object.freeze({ ...entry, source: entry }));
		this.settings = { ...settings };
	}

	putIntoLevel() {
		if (this.place.left) return;
		const area = document.querySelector('.fx-viewport .panel-body')?.getBoundingClientRect();
		this.place = { left: (area?.left ?? 300) + 12 + 'px', top: (area?.top ?? 60) + 12 + 'px' };
	}

	move(e: MouseEvent) {
		const { left, top } = (this.$el as HTMLElement).getBoundingClientRect();
		trackDrag(e, (dx, dy) => {
			this.place = { left: Math.max(0, left + dx) + 'px', top: Math.max(0, top + dy) + 'px' };
		});
	}

	share(entry: PaintEntry) {
		const total = this.entries.reduce((sum, { weight }) => sum + weight, 0);
		return total ? Math.round((100 * entry.weight) / total) + ' %' : '';
	}

	set(field: string, e: Event) {
		window.editor.objectPainter.update({ [field]: this.read(e) });
		// The painter can have kept another value than the text says.
		(e.target as HTMLInputElement).value = String((this.settings as any)[field]);
	}

	setWeight(entry: PaintEntry & { source: PaintEntry }, e: Event) {
		window.editor.objectPainter.setWeight(entry.source, this.read(e));
		(e.target as HTMLInputElement).value = String(entry.source.weight);
	}

	private read(e: Event) {
		return parseFloat((e.target as HTMLInputElement).value);
	}

	remove(entry: PaintEntry & { source: PaintEntry }) {
		window.editor.objectPainter.remove(entry.source);
	}

	toggleAlign() {
		window.editor.objectPainter.update({ align: !this.settings.align });
	}

	addSelected() {
		window.editor.objectPainter.addSelected();
	}

	blur() {
		(document.activeElement as HTMLElement | null)?.blur();
	}

	close() {
		window.editor.objectPainter.setActive(false);
	}
}
</script>
<style lang="scss" scoped>
@import './Weapon/controls';

.painter {
	position: fixed;
	z-index: 20;
	width: 290px;
	padding: 0 10px 8px;
	box-sizing: border-box;
	background-color: #292d32;
	border: 1px solid #15181b;
	border-radius: 4px;
	color: #d4d8dd;
	font-size: 13px;
}
.title {
	display: flex;
	align-items: center;
	height: 30px;
	margin-bottom: 4px;
	cursor: move;
}
.close {
	flex: 0 0 20px;
	text-align: center;
	font-size: 16px;
	cursor: pointer;
}
.close:hover {
	color: #fff;
}
.list {
	max-height: 180px;
	overflow-y: auto;
}
.line {
	display: flex;
	align-items: center;
	margin-bottom: 6px;
}
.name {
	overflow: hidden;
	white-space: nowrap;
	text-overflow: ellipsis;
}
.label {
	color: #abb3bd;
}
.number {
	flex: 0 0 62px;
	width: 62px;
	margin-left: 6px;
	box-sizing: border-box;
}
.unit {
	flex: 0 0 20px;
	margin-left: 6px;
	color: #abb3bd;
}
.hint {
	margin: 4px 0 8px;
	color: #abb3bd;
	line-height: 17px;
}
</style>
