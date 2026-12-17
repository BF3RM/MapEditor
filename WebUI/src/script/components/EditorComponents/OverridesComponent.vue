<template>
	<EditorComponent id="overrides-component" title="Overrides">
		<div class="overrides-body">
			<div v-if="!selectedGameObject" class="overrides-empty">Select an object to see its overrides.</div>
			<div v-else-if="overrideList.length === 0 && appliedList.length === 0" class="overrides-empty">
				<!-- Separate lines: Gameface wraps an inline name onto its own line and strands the
				     sentence's punctuation on the next. -->
				<div>No overrides on</div>
				<div class="ov-name">{{ shortName }}</div>
				<div>Edit a field to override it.</div>
			</div>
			<template v-else>
				<div class="overrides-head">
					<span class="ov-count"
						>{{ overrideList.length }} overridden {{ overrideList.length === 1 ? 'field' : 'fields' }} on
						{{ shortName }}</span
					>
					<!-- Plain elements, not <button>: Gameface paints a native white face on a button. -->
					<span
						class="ov-apply"
						@click="onApply"
						title="Apply these overrides onto the base blueprint. Every instance of it rebuilds with these as the new defaults, keeping any of their own overrides not yet applied."
					>
						Apply to Blueprint
					</span>
				</div>
				<div class="ov-row" v-for="o in overrideList" :key="o.path">
					<div class="ov-info">
						<div class="ov-path" :title="o.path">{{ o.path }}</div>
						<div class="ov-values">
							<span class="ov-old" :title="String(o.oldValue)">{{ formatVal(o.oldValue) }}</span>
							<!-- Drawn arrow: the glyph is not in the packaged Roboto subset. -->
							<span class="ov-arrow"></span>
							<span class="ov-new" :title="String(o.newValue)">{{ formatVal(o.newValue) }}</span>
						</div>
					</div>
					<span class="ov-revert" @click="onRevert(o)" title="Revert this field to the blueprint value"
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
						title="Revert every applied override on this blueprint back to the value the game shipped."
					>
						Revert to Vanilla
					</span>
				</div>
				<div class="ov-row applied-row" v-for="o in appliedList" :key="'bp-' + o.path">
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
import { isPrintable } from '@/script/modules/Utils';
import { IEBXFieldData } from '@/script/commands/SetEBXFieldCommand';
import SetEBXFieldCommand from '@/script/commands/SetEBXFieldCommand';
import ApplyBlueprintOverridesCommand from '@/script/commands/ApplyBlueprintOverridesCommand';
import { invertStructuralChain, structuralLeaf } from '@/script/modules/StructuralOverrides';

const REVERT_ICON = require('@/icons/editor/new/revert.svg');

@Component({
	components: {
		EditorComponent
	}
})
export default class OverridesComponent extends EditorComponent {
	selectedGameObject: GameObject | null = null;
	revertIcon: string = REVERT_ICON;

	mounted() {
		signals.selectedGameObject.connect(this.onSelectionChanged.bind(this));
		signals.deselectedGameObject.connect(this.onSelectionChanged.bind(this));
		// Fires after the ext echoes an EBX edit (FrostbiteDataManager applied the override just
		// before us), so the list refreshes as you edit.
		signals.setEBXField.connect(this.refresh.bind(this));
	}

	onSelectionChanged() {
		const group = window.editor.selectionGroup;
		this.selectedGameObject = group && group.selectedGameObjects.length === 1 ? group.selectedGameObjects[0] : null;
	}

	// overrides is a plain map mutated in place, so nudge Vue to recompute the list.
	refresh() {
		this.$forceUpdate();
	}

	get overrideList(): { path: string; label: string; newValue: any; oldValue: any }[] {
		return this.selectedGameObject ? this.selectedGameObject.overrideSummary : [];
	}

	get appliedList(): { path: string; label: string; newValue: any }[] {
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
			gameObjectTransferData: { guid: this.selectedGameObject.guid.toString(), overrides: [] }
		} as any);
	}

	get shortName(): string {
		return this.selectedGameObject ? this.selectedGameObject.getCleanName() : '';
	}

	formatVal(v: any): string {
		if (v === null || v === undefined) return '-';
		if (typeof v === 'number') return Number.isInteger(v) ? String(v) : v.toFixed(3);
		if (typeof v === 'object') {
			if ('x' in v) {
				return ['x', 'y', 'z', 'w']
					.filter((k) => k in v)
					.map((k) => this.formatVal(v[k]))
					.join(', ');
			}
			return JSON.stringify(v);
		}
		return String(v);
	}

	onApply() {
		if (!this.selectedGameObject || this.overrideList.length === 0) return;
		window.editor.execute(
			new ApplyBlueprintOverridesCommand({
				guid: this.selectedGameObject.guid,
				reference: this.selectedGameObject.originalRef,
				overrides: this.selectedGameObject.overrides
			})
		);
		this.selectedGameObject.overrides = {};
		this.$forceUpdate();
	}

	// Revert a single field to its blueprint value: re-send the SAME override chain with the
	// printable leaf set back to its captured oldValue, then drop the local entry.
	onRevert(o: { path: string }) {
		if (!this.selectedGameObject) return;
		const stored = this.selectedGameObject.overrides[o.path];
		if (!stored) return;

		// A structural op (component add/remove) has no base value to re-send: its revert is the
		// recorded op with `revert: true`, which the ext drops and re-clones from (the command's
		// own undo re-applies the op).
		if (structuralLeaf(stored) !== null) {
			window.editor.execute(
				new SetEBXFieldCommand({
					guid: this.selectedGameObject.guid,
					reference: this.selectedGameObject.originalRef,
					field: stored.field,
					type: stored.type,
					value: invertStructuralChain(stored.value)
				})
			);
			const nextOps = { ...this.selectedGameObject.overrides };
			delete nextOps[o.path];
			this.selectedGameObject.overrides = nextOps;
			this.$forceUpdate();
			return;
		}

		const revertLeaf = (node: IEBXFieldData): IEBXFieldData => {
			const clone: IEBXFieldData = { ...node };
			if (isPrintable(node.type)) {
				clone.value = (node as any).oldValue;
			} else {
				clone.value = revertLeaf(node.value as IEBXFieldData);
			}
			return clone;
		};

		window.editor.execute(
			new SetEBXFieldCommand({
				guid: this.selectedGameObject.guid,
				reference: this.selectedGameObject.originalRef,
				field: stored.field,
				type: stored.type,
				value: revertLeaf(stored.value as IEBXFieldData)
			})
		);

		// Drop the entry locally so the row clears immediately (the field now equals the base).
		const next = { ...this.selectedGameObject.overrides };
		delete next[o.path];
		this.selectedGameObject.overrides = next;
		this.$forceUpdate();
	}
}
</script>

<style lang="scss" scoped>
/* Same type, sizes and palette as the Inspector field rows (Property.vue): Roboto 12px, muted
   #8da1b6 labels, #dfe4ea values. The monospace look this panel had in-game was not a choice --
   its italic empty-state text matched no @font-face, so Gameface fell back to its default
   monospace font (see style.scss). */
.overrides-body {
	padding: 6px 10px;
	font-size: 12px;
	color: #8da1b6;
}

.overrides-empty {
	color: #7a8797;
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
	border-bottom: 1px solid rgba(255, 255, 255, 0.08);
}

.ov-count {
	flex: 1 1 auto;
	min-width: 0;
	margin-right: 8px;
	overflow: hidden;
	white-space: nowrap;
	text-overflow: ellipsis;
	color: #4ea3ff;
	font-size: 11px;
	font-weight: 500;
}

.ov-apply {
	flex: 0 0 auto;
	display: flex;
	align-items: center;
	height: 22px;
	box-sizing: border-box;
	padding: 0 10px;
	background-color: #037fff;
	color: #fff;
	border-radius: 4px;
	font-size: 11px;
	font-weight: 500;
	white-space: nowrap;
	cursor: pointer;

	&:hover {
		background-color: #2a95ff;
	}

	&.ov-secondary {
		color: #dfe4ea;
		background-color: #313848;
		border: 1px solid rgba(255, 255, 255, 0.15);

		&:hover {
			border-color: #037fff;
			background-color: #313848;
		}
	}
}

.ov-row {
	display: flex;
	align-items: center;
	padding: 3px 0;
	border-bottom: 1px solid rgba(255, 255, 255, 0.05);
}

.ov-info {
	min-width: 0;
	flex: 1 1 auto;
	margin-right: 8px;
}

.ov-path {
	font-size: 12px;
	color: #e0b64e;
	white-space: nowrap;
	overflow: hidden;
	text-overflow: ellipsis;
}

.ov-values {
	display: flex;
	align-items: center;
	font-size: 11px;
	margin-top: 1px;
}

.ov-old {
	color: #7a8797;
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
	border-left: 5px solid #5f6f80;
	border-top: 4px solid transparent;
	border-bottom: 4px solid transparent;
}

.ov-new {
	color: #57d18a;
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
	background-color: rgba(255, 255, 255, 0.06);
	border: 1px solid rgba(255, 255, 255, 0.15);
	border-radius: 4px;
	cursor: pointer;

	&:hover {
		background-color: rgba(224, 82, 82, 0.2);
		border-color: #e05252;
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
	border-top: 1px solid rgba(255, 255, 255, 0.12);
	padding-top: 6px;
}
.applied-row .ov-path {
	opacity: 0.85;
}
.ov-badge {
	font-size: 9px;
	text-transform: uppercase;
	letter-spacing: 0.04em;
	padding: 1px 4px;
	margin-right: 6px;
	border-radius: 2px;
	background-color: rgba(120, 170, 255, 0.18);
	color: #9ec5ff;
}
</style>
