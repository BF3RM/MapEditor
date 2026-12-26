<template>
	<EditorComponent id="overrides-component" class="overrides-panel" title="Overrides" :showHeader="false">
		<div class="overrides-body">
			<div v-if="!selectedGameObject" class="overrides-empty">
				A local change is a value that you changed on one object only. Select an object to see its local
				changes.
			</div>
			<div v-else-if="overrideList.length === 0 && appliedList.length === 0" class="overrides-empty">
				<!-- Separate lines: Gameface wraps an inline name onto its own line and strands the
				     sentence's punctuation on the next. -->
				<div>No local changes on</div>
				<div class="ov-name">{{ shortName }}</div>
				<div>Edit a field to change only this object.</div>
			</div>
			<template v-else>
				<div class="overrides-head">
					<span class="ov-count"
						>{{ overrideList.length }} local {{ overrideList.length === 1 ? 'change' : 'changes' }} on
						{{ shortName }}</span
					>
					<!-- Plain elements, not <button>: Gameface paints a native white face on a button. -->
					<span
						class="ov-apply"
						@click="onApply"
						title="Changes the blueprint, so every object that uses it gets these values. Objects keep their own local changes."
					>
						Apply to Blueprint
					</span>
				</div>
				<div class="ov-row" v-for="o in overrideList" :key="o.id">
					<div class="ov-info">
						<div class="ov-path" :title="o.path">{{ o.path }}</div>
						<div class="ov-values">
							<span class="ov-old" :title="String(o.oldValue)">{{ formatVal(o.oldValue) }}</span>
							<!-- Drawn arrow: the glyph is not in the packaged Roboto subset. -->
							<span class="ov-arrow"></span>
							<span class="ov-new" :title="String(o.newValue)">{{ formatVal(o.newValue) }}</span>
						</div>
					</div>
					<span class="ov-revert" @click="onRevert(o)" title="Restore the value of the blueprint"
						><img class="ov-revert-icon" :src="revertIcon" alt=""
					/></span>
				</div>
			</template>

			<!--
				The BLUEPRINT layer. Applying moves an override here rather than deleting it: it is
				still an override, it just belongs to every instance of the blueprint now. Showing
				nothing after an apply is what made a successful apply look like a revert.
			-->
			<template v-if="selectedGameObject && appliedList.length > 0">
				<div class="overrides-head applied-head">
					<span class="ov-count"> {{ appliedList.length }} applied to blueprint {{ blueprintName }} </span>
					<span
						class="ov-apply ov-secondary"
						@click="onRevertAllApplied"
						title="Restores the original values of this blueprint."
					>
						Restore original
					</span>
				</div>
				<div class="ov-row applied-row" v-for="o in appliedList" :key="'bp-' + o.id">
					<div class="ov-info">
						<div class="ov-path" :title="o.path">{{ o.path }}</div>
						<div class="ov-values">
							<span class="ov-badge">blueprint</span>
							<span class="ov-new" :title="String(o.newValue)">{{ formatVal(o.newValue) }}</span>
						</div>
					</div>
				</div>
			</template>
		</div>
	</EditorComponent>
</template>

<script lang="ts">
import { Component } from 'vue-property-decorator';
import EditorComponent from './EditorComponent.vue';
import { signals } from '@/script/modules/Signals';
import { GameObject } from '@/script/types/GameObject';
import SetEBXFieldCommand, { dropEdits } from '@/script/commands/SetEBXFieldCommand';
import { isNewRecord } from '@/script/modules/StructuralOverrides';
import ApplyBlueprintOverridesCommand from '@/script/commands/ApplyBlueprintOverridesCommand';
import { fixed, plural } from '@/script/modules/Utils';

const REVERT_ICON = require('@/icons/editor/new/revert.svg');

@Component({
	components: {
		EditorComponent
	}
})
export default class OverridesComponent extends EditorComponent {
	selectedGameObject: GameObject | null = null;
	revertIcon: string = REVERT_ICON;

	private connections: { disconnect(): void }[] = [];

	mounted() {
		this.connections = [
			signals.selectedGameObject.connect(this.onSelectionChanged.bind(this)),
			signals.deselectedGameObject.connect(this.onSelectionChanged.bind(this)),
			// Fires after the ext echoes an EBX edit (FrostbiteDataManager applied the override just
			// before us), so the list refreshes as you edit.
			signals.setEBXField.connect(this.refresh.bind(this)),
			signals.setBlueprintOverrides.connect(this.refresh.bind(this))
		];
		this.onSelectionChanged();
	}

	beforeDestroy() {
		for (const connection of this.connections) {
			connection.disconnect();
		}
	}

	onSelectionChanged() {
		const group = window.editor.selectionGroup;
		this.selectedGameObject = group && group.selectedGameObjects.length === 1 ? group.selectedGameObjects[0] : null;
	}

	// overrides is a plain map mutated in place, so nudge Vue to recompute the list.
	refresh() {
		this.$forceUpdate();
	}

	get overrideList(): { id: string; path: string; label: string; newValue: any; oldValue: any }[] {
		return this.selectedGameObject ? this.selectedGameObject.overrideSummary : [];
	}

	get appliedList(): { id: string; path: string; label: string; newValue: any }[] {
		return this.selectedGameObject ? this.selectedGameObject.blueprintOverrideSummary : [];
	}

	get blueprintName(): string {
		const ref = this.selectedGameObject ? this.selectedGameObject.blueprintCtrRef : null;
		if (!ref || !ref.name) return '';
		const parts = String(ref.name).split('/');
		return parts[parts.length - 1];
	}

	onRevertAllApplied() {
		if (!this.selectedGameObject) return;
		window.vext.SendCommand({
			type: 'RevertBlueprintOverridesCommand',
			sender: '',
			gameObjectTransferData: { guid: this.selectedGameObject.guid.toString() }
		} as any);
	}

	get shortName(): string {
		return this.selectedGameObject ? this.selectedGameObject.getCleanName() : '';
	}

	formatVal(v: any): string {
		if (v === null || v === undefined) return '-';
		if (typeof v === 'number') return Number.isInteger(v) ? String(v) : fixed(v, 3);
		if (typeof v === 'object') {
			if ('x' in v) {
				return ['x', 'y', 'z', 'w']
					.filter((k) => k in v)
					.map((k) => this.formatVal(v[k]))
					.join(', ');
			}
			if (Array.isArray(v)) return plural(v.length, 'element');
			if (isNewRecord(v)) return 'New ' + v.type;
			return JSON.stringify(v);
		}
		return String(v);
	}

	onApply() {
		if (!this.selectedGameObject || this.overrideList.length === 0) return;
		window.editor.execute(new ApplyBlueprintOverridesCommand(this.selectedGameObject));
		this.selectedGameObject.overrides = {};
		this.$forceUpdate();
	}

	// Drops the record: the field goes back to the blueprint value, an add or remove is undone.
	onRevert(o: { id: string }) {
		const object = this.selectedGameObject;
		const record = object && object.overrides[o.id];
		if (!record) return;
		window.editor.execute(new SetEBXFieldCommand(object!.guid, dropEdits(object!, record), 'Undo local change'));
		this.$forceUpdate();
	}
}
</script>

<style lang="scss" scoped>
/* Italic text matches no packaged @font-face, so Gameface falls back to monospace (see style.scss). */
.overrides-panel {
	background: #292d32;
}

.overrides-body {
	padding: 6px 10px;
	font-size: 13px;
	color: #abb3bd;
}

.overrides-empty {
	color: #abb3bd;
	padding: 4px 0;
	line-height: 1.4;

	.ov-name {
		color: #dfe4ea;
		white-space: nowrap;
		overflow: hidden;
		text-overflow: ellipsis;
	}
}

.overrides-head {
	display: flex;
	align-items: center;
	margin-bottom: 4px;
	padding-bottom: 4px;
	border-bottom: 1px solid #15181b;
}

.ov-count {
	display: block;
	flex: 1 1 auto;
	min-width: 0;
	margin-right: 8px;
	overflow: hidden;
	white-space: nowrap;
	text-overflow: ellipsis;
	color: #65b5ed;
	font-size: 12px;
	font-weight: 500;
}

.ov-apply {
	flex: 0 0 auto;
	display: flex;
	align-items: center;
	height: 24px;
	box-sizing: border-box;
	padding: 0 8px;
	background-color: #26669b;
	border: 1px solid #1e527e;
	color: #ffffff;
	border-radius: 3px;
	font-size: 12px;
	font-weight: 500;
	white-space: nowrap;
	cursor: pointer;

	&:hover {
		background-color: #317ab6;
	}

	&.ov-secondary {
		color: #dfe4ea;
		background-color: #404751;
		border-color: #15181b;

		&:hover {
			background-color: #505b68;
		}
	}
}

.ov-row {
	display: flex;
	align-items: center;
	padding: 4px 0;
	border-bottom: 1px solid #15181b;
}

.ov-info {
	min-width: 0;
	flex: 1 1 auto;
	margin-right: 8px;
}

.ov-path {
	font-size: 13px;
	color: #dfe4ea;
	white-space: nowrap;
	overflow: hidden;
	text-overflow: ellipsis;
}

.ov-values {
	display: flex;
	align-items: center;
	font-size: 12px;
	margin-top: 1px;
}

.ov-old {
	display: block;
	color: #abb3bd;
	text-decoration: line-through;
	max-width: 90px;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}

/* CSS triangle pointing right. */
.ov-arrow {
	flex: 0 0 auto;
	width: 0;
	height: 0;
	margin: 0 6px;
	border-left: 5px solid #abb3bd;
	border-top: 4px solid transparent;
	border-bottom: 4px solid transparent;
}

.ov-new {
	display: block;
	color: #65b5ed;
	max-width: 120px;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}

.ov-revert {
	flex: 0 0 auto;
	display: flex;
	align-items: center;
	justify-content: center;
	box-sizing: border-box;
	width: 22px;
	height: 22px;
	padding: 3px;
	background-color: #404751;
	border: 1px solid #15181b;
	border-radius: 3px;
	cursor: pointer;

	&:hover {
		background-color: #505b68;
	}
}

/* Gameface does not reliably bubble a click from a child <img> to its parent's handler. */
.ov-revert-icon {
	width: 100%;
	height: 100%;
	pointer-events: none;
}

/* The blueprint layer reads as a distinct tier, not as more personal overrides. */
.applied-head {
	margin-top: 8px;
	border-top: 1px solid #15181b;
	padding-top: 6px;
}
.applied-row .ov-path {
	opacity: 0.85;
}
.ov-badge {
	font-size: 11px;
	padding: 0 4px;
	margin-right: 6px;
	border: 1px solid #15181b;
	border-radius: 3px;
	background-color: #1e2125;
	color: #abb3bd;
}
</style>
