<template>
	<!-- window: a click on the panel is no click in the level. -->
	<div v-if="active" class="painter window" :style="place" @keydown.esc.stop="blur">
		<div class="title" @mousedown="move">
			<div class="grow">Object Painter</div>
			<div class="close" @click="close">×</div>
		</div>
		<div class="line">
			<div class="button tool" :class="{ on: !isPath }" @click="setTool('brush')">Brush</div>
			<div class="button tool" :class="{ on: isPath }" @click="setTool('path')">Along a Path</div>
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
		<div v-for="toggle in toggles" :key="toggle.field" class="line">
			<div class="grow label">{{ toggle.label }}</div>
			<div class="button" :class="{ on: settings[toggle.field] }" @click="flip(toggle.field)">
				{{ settings[toggle.field] ? 'On' : 'Off' }}
			</div>
		</div>
		<template v-if="isPath">
			<div class="line">
				<div v-tooltip="'Puts the longest object of the list end to end'" class="button" @click="fit">
					Fit Spacing
				</div>
				<div class="grow"></div>
				<div class="button" :class="{ off: !points }" @click="removePoint">Remove Point</div>
			</div>
			<div class="line">
				<div class="grow hint">{{ pathHint }}</div>
				<div class="button primary" :class="{ off: !planned }" @click="placePath">Place</div>
			</div>
		</template>
		<div v-else class="hint">
			Hold the left button to paint. The objects come when you release it, {{ maxObjects }} at most, and one Undo
			removes them.
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import { trackDrag } from '@/script/modules/Drag';
import { MAX_OBJECTS, PaintEntry, PainterSettings, PlacementTool } from '@/script/modules/ObjectPainter';
import { signals } from '@/script/modules/Signals';

/** The list and the settings of the object painter. It stays open beside the level while the author paints. */
@Component
export default class PainterPanel extends Vue {
	active = false;
	entries: PaintEntry[] = [];
	settings = {} as PainterSettings;
	maxObjects = MAX_OBJECTS;
	place: Record<string, string> = {};
	tool: PlacementTool = 'brush';
	points = 0;
	planned = 0;

	get isPath() {
		return this.tool === 'path';
	}

	get isDrop() {
		return !this.isPath && this.settings.drop;
	}

	get rows() {
		const radius = {
			label: 'Brush radius',
			unit: 'm',
			step: 0.5,
			fields: ['radius'],
			help: '0 paints single objects. Keys: [ and ]'
		};
		const heading = {
			label: 'Turn',
			unit: '°',
			step: 90,
			fields: ['heading'],
			help: 'From the direction of the path'
		};
		const spacing = this.isPath ? 'Along the path, from centre to centre' : 'Between the centres of two objects';
		return [
			...(this.isPath ? [] : [radius]),
			{ label: 'Spacing', unit: 'm', step: 0.5, fields: ['spacing'], help: spacing },
			...(this.isPath ? [heading] : []),
			...(this.isDrop
				? []
				: [
						{
							label: 'Random turn',
							unit: '±°',
							step: 5,
							fields: ['turn'],
							help: 'Around the vertical axis'
						},
						{
							label: 'Random tilt',
							unit: '°',
							step: 1,
							fields: ['tilt'],
							help: 'Away from the vertical axis, at most'
						}
				  ]),
			{
				label: 'Scale',
				unit: '',
				step: 0.05,
				fields: ['minScale', 'maxScale'],
				help: 'The smallest and the biggest'
			},
			{
				label: 'Height',
				unit: 'm',
				step: 0.05,
				fields: ['offset'],
				help: 'Above the ground, below it when negative'
			}
		];
	}

	get toggles() {
		const align = { label: 'Stand on the slope', field: 'align' };
		const drop = { label: 'Drop on any side', field: 'drop' };
		if (this.isDrop) return [drop];
		if (!this.isPath) return [align, drop];
		return [
			align,
			{ label: 'Put on the ground', field: 'ground' },
			{ label: 'Round corners', field: 'smooth' },
			{ label: 'Closed loop', field: 'closed' }
		];
	}

	get pathHint() {
		if (this.points < 2) return 'Click in the level to add the points of the path.';
		if (this.planned >= this.maxObjects) return `${this.planned} objects at most. A wider spacing reaches the end.`;
		return this.planned === 1 ? '1 object' : `${this.planned} objects`;
	}

	private connection: { disconnect(): void } | null = null;

	mounted() {
		this.connection = signals.objectPainterChanged.connect(this.refresh.bind(this));
		this.refresh();
	}

	beforeDestroy() {
		this.connection?.disconnect();
	}

	refresh() {
		const { active, entries, settings, tool, path, planned } = window.editor.objectPainter;
		this.tool = tool;
		this.points = path.length;
		this.planned = planned;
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

	flip(field: string) {
		window.editor.objectPainter.update({ [field]: !(this.settings as any)[field] });
	}

	setTool(tool: PlacementTool) {
		window.editor.objectPainter.setTool(tool);
	}

	fit() {
		window.editor.objectPainter.fitSpacing();
	}

	removePoint() {
		const { objectPainter } = window.editor;
		objectPainter.setPath(objectPainter.path.slice(0, -1));
	}

	placePath() {
		window.editor.objectPainter.placePath();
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
.tool {
	flex: 1 1 0;
	justify-content: center;
}
.hint {
	margin: 4px 0 8px;
	color: #abb3bd;
	line-height: 17px;
}
</style>
