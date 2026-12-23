<template>
	<div class="blueprint-details" tabindex="0" @keydown="key" @keyup.stop>
		<div v-if="wire || component" class="head">
			<div class="head-row">
				<span
					class="marker"
					:class="component && !wire ? groupOf(component).toLowerCase() : ''"
					:style="wire ? { backgroundColor: pinColor(wire.kind) } : {}"
				></span>
				<span class="title" :title="title">{{ title }}</span>
				<template v-if="component && !wire">
					<span
						v-for="action in editor.nodeActions(component.id)"
						:key="action.key"
						class="action"
						:title="action.label"
						@click="editor.runNodeAction(action.key, component.id)"
					>
						{{ action.key === 'open' ? 'Open' : action.label }}
					</span>
				</template>
			</div>
			<div v-if="component && !wire" class="subtitle">{{ component.typeName }}</div>
			<div v-if="scope" class="subtitle" :title="editor.ownerHint()">{{ scope }}</div>
			<div v-if="selectedCount > 1" class="subtitle">{{ selectedCount }} selected, showing the last</div>
		</div>
		<div v-if="error" class="muted">{{ error }}</div>

		<template v-if="wire">
			<div v-if="wires.length > 1" class="pin-row">
				<span class="grow muted-text">{{ wires.length }} connections selected, showing the last</span>
				<span v-if="editor.editable" class="action" @click="removeWires(wires)">Remove all</span>
			</div>
			<div class="pin-row" :title="slotLabel(wire)">
				<span class="field-name">Kind</span>
				<span class="grow">{{ kindNames[wire.kind] }}</span>
				<span v-if="editor.editable" class="action" @click="removeWires([wire])">Remove</span>
			</div>
			<div v-for="side in sides" :key="side" class="pin-row">
				<span class="field-name">{{ side === 'source' ? 'From' : 'To' }}</span>
				<span
					class="grow end"
					:class="{ link: hasComponent(wire[side].instanceGuid) }"
					:title="endTitle(wire, side)"
					@click="selectEnd(wire[side].instanceGuid)"
				>
					{{ editor.componentName(wire[side].instanceGuid) }} / {{ editor.pinLabel(wire, side) }}
				</span>
			</div>
			<template v-if="wire.kind === 'event'">
				<div class="pin-row">
					<span class="field-name">Route</span>
					<SelectMenu
						v-if="editor.editable && !editor.isAsset"
						:value="wire.targetType"
						:options="routeOptions"
						@input="setRoute(wire, $event)"
					/>
					<span v-else class="grow">{{ routeLabel(wire.targetType) }}</span>
				</div>
				<div class="muted">{{ routeHint(wire.targetType) }}</div>
			</template>
			<template v-if="siblings.length > 1">
				<div class="caption">Order from this output</div>
				<div
					v-for="(sibling, i) in siblings"
					:key="sibling.key"
					class="entry"
					:class="{ selected: sibling.key === wire.key }"
					:title="
						slotLabel(sibling) + (sibling.kind === 'event' ? ' / ' + routeLabel(sibling.targetType) : '')
					"
					@click="editor.selectWires([sibling.key])"
				>
					<span class="slot">{{ i + 1 }}</span>
					<span class="name">
						{{ editor.componentName(sibling.target.instanceGuid) }} /
						{{ editor.pinLabel(sibling, 'target') }}
					</span>
				</div>
				<div class="muted hint">
					Numbers match the badges on the wires and follow the owner's array order.
					<template v-if="editor.isLevel">Wires outside this graph are not counted.</template>
				</div>
			</template>
		</template>

		<template v-else-if="component">
			<div v-if="editor.isAsset && editor.isRoot" class="muted">
				New object. Add components from the toolbar or the graph, and child blueprints below.
			</div>
			<div v-else-if="editor.selectedMember && editor.selectedMember.added" class="muted">
				Added to this placement. Connect its pins, or use Remove to discard it.
			</div>

			<div v-if="assetMember" class="section">
				<div class="section-head" @click="toggle('Fields')">
					<span class="caret" :class="{ open: isOpen('Fields') }"></span>
					Fields
				</div>
				<div v-if="isOpen('Fields')" class="section-body" :class="{ readonly: !editor.fieldsEditable }">
					<div v-for="(leaf, field) in assetMember.fields || {}" :key="field" class="pin-row">
						<div class="field-name" :title="memberHelp(field) || leaf.type">
							<span :class="{ explained: memberHelp(field) }">{{ field }}</span>
						</div>
						<ColorPicker
							v-if="colorChannels(field, leaf.type, leaf.value)"
							:value="colorChannels(field, leaf.type, leaf.value)"
							:disabled="!editor.fieldsEditable"
							@change="setAssetValue(field, leaf.type, $event.join(' '))"
						/>
						<input
							:value="formatFieldValue(leaf.value)"
							@keydown.enter="$event.target.blur()"
							@change="setAssetValue(field, leaf.type, $event.target.value)"
						/>
						<span class="action" @click="editor.clearAssetField(field)">Clear</span>
					</div>
					<div class="pin-row">
						<Search v-model="fieldName" placeholder="Field name" />
						<SelectMenu v-model="fieldType" :options="fieldTypes" />
					</div>
					<div class="pin-row">
						<Search v-model="fieldValue" placeholder="Value" @keydown.enter.native="addAssetField" />
						<span class="action" :class="{ disabled: !fieldName.trim() }" @click="addAssetField">Set</span>
					</div>
				</div>
			</div>
			<template v-else-if="component.instance">
				<div class="filter">
					<Search v-model="filter" placeholder="Search details" @keydown.esc.native="filter = ''" />
				</div>
				<div v-for="section in fieldSections" :key="section.name" class="section">
					<div class="section-head" @click="toggle(section.name)">
						<span class="caret" :class="{ open: isOpen(section.name) }"></span>
						{{ section.name }}
					</div>
					<div
						v-if="isOpen(section.name)"
						class="section-body"
						:class="{ unlabelled: section.name === 'Transform' && section.fields.length === 1 }"
					>
						<Property
							v-for="field in section.fields"
							:key="[component.id, field.name, editor.refusals].join('.')"
							:currentPath="partition.name"
							:partition="partition"
							:instance="component.instance"
							:field="field"
							:overrides="editor.selectedOverrides[field.name]"
							:readOnly="isFixed(field)"
							@input="editor.setField($event)"
						/>
						<template v-if="section.name === 'Advanced'">
							<div class="info-row">
								<span class="info-name">Partition</span>
								<span class="info-value" :title="partition.name">{{ partition.name }}</span>
							</div>
							<div class="info-row">
								<span class="info-name">Instance</span>
								<GuidControl class="info-value" :value="component.id" />
							</div>
						</template>
					</div>
				</div>
			</template>
			<div v-else-if="!editor.isAsset && !editor.selectedMember" class="muted">Instance not loaded</div>

			<div v-if="editor.isAsset && editor.isRoot && editor.editable" class="section">
				<div class="section-head" @click="toggle('Child blueprints')">
					<span class="caret" :class="{ open: isOpen('Child blueprints') }"></span>
					Child blueprints
				</div>
				<div v-if="isOpen('Child blueprints')" class="section-body">
					<div class="pin-row">
						<Search v-model="childName" placeholder="Search blueprints" />
					</div>
					<div
						v-for="blueprint in childMatches"
						:key="blueprint.name"
						class="entry"
						:title="blueprint.name"
						@click="addChild(blueprint)"
					>
						<span class="name">{{ blueprint.name }}</span>
					</div>
				</div>
			</div>
			<div v-if="!(editor.isAsset && editor.isRoot)" class="section">
				<div class="section-head" @click="toggle('Connections')">
					<span class="caret" :class="{ open: isOpen('Connections') }"></span>
					<span class="grow">Connections</span>
					<span v-if="editor.editable" class="action" @click.stop="toggleAddPin">
						{{ addingPin ? 'Cancel' : 'Add pin' }}
					</span>
				</div>
				<div v-if="isOpen('Connections')" class="section-body">
					<div v-if="addingPin && editor.editable" class="add-pin">
						<div class="pin-row">
							<SelectMenu v-model="pinDirection" :options="editor.directionOptions" />
							<SelectMenu v-model="pinKind" :options="kindOptions" />
						</div>
						<div v-if="choiceOptions.length" class="pin-row">
							<SelectMenu v-model="pinName" placeholder="Known names" :options="choiceOptions" />
						</div>
						<div class="pin-row">
							<Search
								v-model="pinName"
								placeholder="Name, 0x hash or id"
								@keydown.enter.native="addPin"
							/>
							<span class="action" :class="{ disabled: !pinName.trim() }" @click="addPin">Add</span>
						</div>
					</div>
					<template v-for="side in connectionSides">
						<div :key="side.name" class="side-name">{{ side.name }}</div>
						<div
							v-for="end in side.ends"
							:key="side.name + end.wire.key"
							class="entry"
							:title="end.hint"
							@click="editor.selectWires([end.wire.key])"
						>
							<span class="dot" :style="{ backgroundColor: pinColor(end.wire.kind) }"></span>
							<span class="name">{{ end.pin }}</span>
							<span class="caret link-arrow" :class="{ left: side.isInput }"></span>
							<span
								class="name end"
								:class="{ link: hasComponent(end.guid) }"
								@click.stop="selectEnd(end.guid)"
							>
								{{ end.other }}
							</span>
						</div>
					</template>
					<div v-if="!connectionSides.length" class="none">
						{{ filterText ? 'No match' : 'No connections' }}
					</div>
				</div>
			</div>
		</template>

		<div v-else class="muted">{{ editor.current ? 'Select a component or connection' : 'Loading blueprint' }}</div>
	</div>
</template>

<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import ColorPicker from '@/script/components/controls/ColorPicker.vue';
import Search from '@/script/components/widgets/Search.vue';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import GuidControl from '@/script/components/controls/GuidControl.vue';
import Property from './Inspector/EBXComponents/Property.vue';
import { colorChannels } from './Inspector/filters';
import { groupOf, isSelfLink, kindNames } from '@/script/modules/BlueprintGraph';
import { keyName, pinColor } from '@/script/modules/Graph';
import { propertyHelp } from '@/script/modules/PropertyHelp';
import Field, { normalizeFieldName } from '@/script/types/ebx/Field';
import { Guid } from '@/script/types/Guid';
import type { BlueprintConnection, ConnectionKind } from '@/script/modules/BlueprintConnections';
import type { Blueprint } from '@/script/types/Blueprint';
import type BlueprintEditor from './BlueprintEditor.vue';

type ConnectionSide = 'source' | 'target';

interface FieldSection {
	name: string;
	fields: Field<any>[];
}

// One wire as seen from the shown component.
interface WireEnd {
	wire: BlueprintConnection;
	pin: string;
	// The object and pin at the other end.
	guid: string;
	other: string;
	hint: string;
}

interface ConnectionList {
	name: string;
	isInput: boolean;
	ends: WireEnd[];
}

// Written by the game's own tools, or shown by the graph itself.
const advancedFields = new Set([
	'alwaysCreateEntityBusClient',
	'alwaysCreateEntityBusServer',
	'descriptor',
	'eventConnections',
	'hackToSolveRealTimeTweakingIssue',
	'indexInBlueprint',
	'inputEvents',
	'inputLinks',
	'interfaceHasConnections',
	'isEventConnectionTarget',
	'isPropertyConnectionTarget',
	'linkConnections',
	'objects',
	'obstructionHandle',
	'outputEvents',
	'outputLinks',
	'propertyConnections',
	'runtimeComponentCount'
]);

// "GameEntityData" reads as "Game Entity", apart from "Game Object".
function typeTitle(typeName: string) {
	return typeName.replace(/Data$/, '').replace(/([a-z0-9])([A-Z])/g, '$1 $2');
}

// "Run Once" and "runOnce" match the same field.
function searchText(text: string) {
	return text.replace(/\s/g, '').toLowerCase();
}

// Looks into structs and arrays, but not behind references, which load on demand.
function matchesField(field: Field<any>, text: string): boolean {
	if (field.name.toLowerCase().includes(text)) return true;
	if (!field.value || field.isReference() || typeof field.value !== 'object') return false;
	return Object.values(field.value).some((child) => child instanceof Field && matchesField(child, text));
}

const fieldTypes = ['Float32', 'Int32', 'UInt32', 'Boolean', 'CString', 'Vec3', 'Vec4'];

// EventConnectionTargetType, in Frostbite's value order.
const routes: Record<number, { label: string; hint: string }> = {
	0: { label: 'Invalid', hint: 'Neither realm delivers this event.' },
	1: { label: 'Client and server', hint: 'Each realm fires it locally. Nothing crosses the network.' },
	2: { label: 'Client', hint: 'Only clients fire it locally. The server skips it.' },
	3: { label: 'Server', hint: 'Only the server fires it. Clients skip it.' },
	4: { label: 'Networked client', hint: 'The server sends it to clients and does not fire it itself.' },
	5: { label: 'Networked client and server', hint: 'The server fires it and also sends it to clients.' }
};

function parseFieldValue(type: string, text: string): any {
	if (type === 'CString') {
		return text;
	}
	if (type === 'Boolean') {
		return text.trim() === 'true' || text.trim() === '1';
	}

	const numbers = text.trim().split(/[ ,]+/).map(Number);
	if (numbers.some(isNaN)) {
		throw new Error('Enter numbers for a ' + type);
	}
	if (type === 'Vec3') {
		return { x: numbers[0] || 0, y: numbers[1] || 0, z: numbers[2] || 0 };
	}
	if (type === 'Vec4') {
		return { x: numbers[0] || 0, y: numbers[1] || 0, z: numbers[2] || 0, w: numbers[3] || 0 };
	}
	return numbers[0];
}

@Component({
	components: { ColorPicker, GuidControl, Property, Search, SelectMenu },
	provide() {
		const details = this as BlueprintDetails;
		return {
			propertyAccess: {
				get readOnly() {
					return !details.editor.fieldsEditable;
				},
				get ownOnly() {
					return details.editor.isLevel;
				}
			}
		};
	}
})
export default class BlueprintDetails extends Vue {
	@Prop({ required: true }) editor!: BlueprintEditor;

	colorChannels = colorChannels;
	groupOf = groupOf;
	pinColor = pinColor;
	filter = '';
	// By section name, so a section stays open or closed when the selection changes.
	collapsed: Record<string, boolean> = { Advanced: true };
	addingPin = false;
	sides: ConnectionSide[] = ['source', 'target'];
	kindNames = kindNames;
	kindOptions = [
		{ value: 'event', label: 'Event' },
		{ value: 'property', label: 'Property' },
		{ value: 'link', label: 'Link' }
	];
	fieldTypes = fieldTypes;
	routeOptions = [1, 2, 3, 4, 5].map((value) => ({ value, label: routes[value].label }));

	childName = '';
	fieldName = '';
	fieldType = 'Float32';
	fieldValue = '';
	pinDirection: 'in' | 'out' = 'in';
	pinKind: ConnectionKind = 'event';
	pinName = '';
	error = '';

	// A different component or wire starts with an empty form.
	@Watch('component')
	@Watch('wire')
	onSelection() {
		this.fieldName = '';
		this.fieldValue = '';
		this.pinName = '';
		this.addingPin = false;
		this.error = '';
	}

	// Level entities keep their transforms and what the game's own tools wrote.
	isFixed(field: Field<any>) {
		return this.editor.isLevel && (field.type === 'LinearTransform' || advancedFields.has(field.name));
	}

	get wires(): BlueprintConnection[] {
		return this.editor.selectedWires;
	}

	get wire(): BlueprintConnection | null {
		return this.wires.length ? this.wires[this.wires.length - 1] : null;
	}

	get component() {
		return this.editor.selectedComponent;
	}

	memberHelp(field: string) {
		return propertyHelp(normalizeFieldName(field), this.component!.typeName);
	}

	get assetMember() {
		return this.editor.selectedAssetMember;
	}

	get title() {
		if (this.wire) return kindNames[this.wire.kind] + ' connection';
		return this.component ? this.component.name : 'Details';
	}

	// What an edit here changes, or why there is none.
	get scope(): string {
		if (!this.editor.editable) return this.editor.current ? 'Read-only: ' + this.editor.readOnlyReason : '';
		if (this.wire || !this.editor.isLevel) return this.editor.ownerLabel;
		return this.editor.fieldProblem || 'Values run in game after a build';
	}

	get selectedCount(): number {
		return this.wire ? 0 : new Set(this.editor.selectedIds).size;
	}

	// The one that holds the component. An object of another layer is not in the partition of the graph.
	get partition() {
		return (
			window.editor.fbdMan.getPartition(new Guid(this.component!.partitionGuid)) ||
			this.editor.current!.ebx!.partition
		);
	}

	get filterText(): string {
		return searchText(this.filter);
	}

	// Transform first, then the fields of the component's own type, then those of its base types. The game sends the
	// declaring types. Without them there is one list.
	get fieldSections(): FieldSection[] {
		const instance = this.component!.instance!;
		const groups = instance.groups.length
			? [...instance.groups].reverse().map((group) => ({ name: typeTitle(group.typeName), fields: group.fields }))
			: [{ name: 'Properties', fields: Object.values(instance.fields) }];
		const transform: FieldSection = { name: 'Transform', fields: [] };
		const advanced: FieldSection = { name: 'Advanced', fields: [] };
		const sections: FieldSection[] = [];

		for (const group of groups) {
			const section: FieldSection = { name: group.name, fields: [] };
			for (const field of group.fields) {
				if (field.name === 'name' || (this.filterText && !matchesField(field, this.filterText))) continue;

				const isTransform = field.type === 'LinearTransform' && !field.isArray();
				// The game leaves some transforms unread.
				if (advancedFields.has(field.name) || (isTransform && !field.value)) advanced.fields.push(field);
				else if (isTransform) transform.fields.push(field);
				else section.fields.push(field);
			}
			sections.push(section);
		}

		const filled = [transform, ...sections].filter((section) => section.fields.length);
		return advanced.fields.length || !this.filterText ? [...filled, advanced] : filled;
	}

	get connectionSides(): ConnectionList[] {
		const id = this.component!.id;
		// The interface names its pins from the outside: a wire that ends there leaves the blueprint.
		const isInterface = this.component!.isInterface;
		const sides = [
			{ name: isInterface ? 'Interface outputs' : 'Inputs', isInput: true, ends: this.wireEnds('target', id) },
			{ name: isInterface ? 'Interface inputs' : 'Outputs', isInput: false, ends: this.wireEnds('source', id) }
		];
		return sides.filter((side) => side.ends.length);
	}

	wireEnds(side: ConnectionSide, id: string): WireEnd[] {
		const far = side === 'source' ? 'target' : 'source';
		return this.editor.connectionList
			.filter((wire) => wire[side].instanceGuid.toLowerCase() === id)
			.map((wire) => {
				const pin = this.editor.pinLabel(wire, side);
				const guid = wire[far].instanceGuid;
				const farPin = isSelfLink(wire.kind, wire[far].id) ? '' : ' / ' + this.editor.pinLabel(wire, far);
				const other = this.editor.componentName(guid) + farPin;
				const route = wire.kind === 'event' ? '\nRoute: ' + this.routeLabel(wire.targetType) : '';
				return { wire, pin, guid, other, hint: kindNames[wire.kind] + ' ' + pin + '\n' + other + route };
			})
			.filter((end) => searchText(end.pin + end.other).includes(this.filterText));
	}

	// Wires shown leaving the same output pin, in the owner's array order. The graph numbers its badges the same way.
	get siblings(): BlueprintConnection[] {
		const wire = this.wire;
		if (!wire) {
			return [];
		}
		const guid = wire.source.instanceGuid.toLowerCase();
		return this.editor.connectionList.filter(
			(c) =>
				c.kind === wire.kind && c.source.id === wire.source.id && c.source.instanceGuid.toLowerCase() === guid
		);
	}

	get childMatches(): Blueprint[] {
		return window.editor.blueprintManager.search(this.childName, 8);
	}

	get choiceOptions() {
		return this.editor.pinChoices(this.pinKind).map((choice) => choice.label);
	}

	// A search opens every section that has a match.
	isOpen(name: string): boolean {
		return !!this.filterText || !this.collapsed[name];
	}

	toggle(name: string) {
		this.$set(this.collapsed, name, !this.collapsed[name]);
	}

	toggleAddPin() {
		this.addingPin = !this.addingPin;
		this.$set(this.collapsed, 'Connections', false);
	}

	hasComponent(guid: string) {
		return !!this.editor.componentById(guid.toLowerCase());
	}

	selectEnd(guid: string) {
		if (this.hasComponent(guid)) this.editor.selectComponent(guid.toLowerCase());
	}

	routeLabel(type: number | null) {
		if (type === null) return 'Not set';
		return routes[type] ? routes[type].label : 'Unknown (' + type + ')';
	}

	routeHint(type: number | null) {
		return type !== null && routes[type] ? routes[type].hint : 'The game decides the route.';
	}

	slotLabel(wire: BlueprintConnection) {
		return wire.index
			? 'Slot ' + wire.index + " of the owner's " + wire.kind + ' connections'
			: 'Added in this project';
	}

	endTitle(wire: BlueprintConnection, side: ConnectionSide) {
		const end = wire[side];
		return 'Pin ' + end.id + ' (' + end.partitionGuid + ' / ' + end.instanceGuid + ')';
	}

	// Keys stay in the panel, so level hotkeys do not act on the selection. Undo and redo go to this graph's history,
	// except in a text field, where they edit the text.
	key(e: KeyboardEvent) {
		e.stopPropagation();
		const target = e.target as HTMLElement;
		if (!(e.ctrlKey || e.metaKey) || target.tagName === 'INPUT' || target.tagName === 'TEXTAREA') {
			return;
		}

		const key = keyName(e);
		if (key === 'y' || (key === 'z' && e.shiftKey)) this.editor.redo();
		else if (key === 'z') this.editor.undo();
		else return;
		e.preventDefault();
	}

	removeWires(wires: BlueprintConnection[]) {
		this.editor.removeWires(wires);
		this.focusGraph();
	}

	setRoute(wire: BlueprintConnection, targetType: number) {
		this.editor.setRoute(wire, targetType);
		this.focusGraph();
	}

	// The clicked option or Remove button leaves the DOM, and Gameface then sends keys to the body. Focusing the graph
	// after the update keeps undo and redo working.
	focusGraph() {
		this.$nextTick(() => this.editor.graphEditor()?.focus());
	}

	formatFieldValue(value: any): string {
		if (value && typeof value === 'object') {
			return [value.x, value.y, value.z, value.w].filter((n) => n !== undefined).join(' ');
		}
		return String(value);
	}

	setAssetValue(field: string, type: string, text: string) {
		try {
			this.editor.setAssetValue(field, type, parseFieldValue(type, text));
			this.error = '';
		} catch (e: any) {
			this.error = e && e.message ? e.message : String(e);
		}
	}

	addAssetField() {
		const field = this.fieldName.trim();
		if (!field) {
			return;
		}
		this.setAssetValue(field, this.fieldType, this.fieldValue);
		this.fieldName = '';
		this.fieldValue = '';
	}

	addChild(blueprint: Blueprint) {
		this.editor.addChild(blueprint);
		this.childName = '';
	}

	addPin() {
		const name = this.pinName.trim();
		if (!name) {
			return;
		}
		this.editor.addPin(this.pinKind, this.pinDirection, name);
		this.pinName = '';
		this.addingPin = false;
	}
}
</script>

<style lang="scss" scoped>
@use '@/style/inspection.scss' as *;

.blueprint-details {
	display: flex;
	flex-direction: column;
	height: 100%;
	overflow-y: auto;
	background-color: #292d32;
	color: #dfe3e8;
	font-family: Roboto, sans-serif;
	font-size: 13px;
}
.blueprint-details:focus {
	outline: none;
}
.readonly {
	pointer-events: none;
}
.head {
	padding: 8px;
	border-bottom: 1px solid #15181b;
}
.head-row {
	display: flex;
	align-items: center;
}
@include component-marker;
.title {
	display: block;
	flex: 1;
	min-width: 0;
	overflow: hidden;
	white-space: nowrap;
	text-overflow: ellipsis;
	font-size: 15px;
	font-weight: 500;
}
.head-row .action {
	margin-left: 4px;
}
.subtitle {
	margin-top: 2px;
	padding-left: 16px;
	overflow: hidden;
	text-overflow: ellipsis;
	color: #abb3bd;
	font-size: 12px;
}
.filter {
	padding: 6px 8px;
	border-bottom: 1px solid #15181b;
}
.filter ::v-deep input {
	height: 22px;
	padding: 0 6px;
	box-sizing: border-box;
	background-color: #1e2125;
	color: #dfe3e8;
	border: 1px solid #15181b;
	border-radius: 3px;
	font-size: 13px;
}
.filter ::v-deep input:focus {
	border-color: #65b5ed;
}
.section {
	flex-shrink: 0;
	border-bottom: 1px solid #15181b;
}
.section-head {
	display: flex;
	align-items: center;
	height: 26px;
	padding: 0 8px;
	background-color: #32373d;
	font-weight: 500;
	cursor: pointer;
	user-select: none;
}
.section-head .action {
	height: 20px;
	font-weight: 400;
	font-size: 12px;
}
/* A CSS triangle, because Gameface has no font with one. */
.caret {
	width: 0;
	height: 0;
	margin-right: 8px;
	flex-shrink: 0;
	border-left: 5px solid #abb3bd;
	border-top: 4px solid transparent;
	border-bottom: 4px solid transparent;
}
.caret.open {
	transform: rotate(90deg);
}
.section-body {
	padding: 4px 2px 6px;
}
/* The section already names its only transform. */
.section-body.unlabelled ::v-deep .row-wide > .field-name {
	display: none;
}
.info-row {
	display: flex;
	padding: 3px 6px;
	font-size: 12px;
	line-height: 16px;
}
.info-name {
	margin-right: 8px;
	flex-shrink: 0;
	color: #8da1b6;
}
.info-value {
	display: block;
	flex: 1;
	min-width: 0;
	overflow: hidden;
	white-space: nowrap;
	text-overflow: ellipsis;
	text-align: right;
}
.side-name {
	padding: 4px 8px 2px;
	color: #abb3bd;
	font-size: 11px;
}
.entry:hover {
	background-color: #32373d;
}
.dot {
	width: 8px;
	height: 8px;
	margin-right: 6px;
	flex-shrink: 0;
	border-radius: 4px;
}
.link-arrow {
	margin: 0 6px;
}
.link-arrow.left {
	transform: rotate(180deg);
}
.none {
	padding: 4px 8px;
	color: #abb3bd;
	font-size: 12px;
}
.caption {
	padding: 6px 8px;
	color: #abb3bd;
	border-bottom: 1px solid #15181b;
}
.action {
	display: flex;
	align-items: center;
	height: 22px;
	padding: 0 8px;
	box-sizing: border-box;
	background-color: #1e2125;
	color: #dfe3e8;
	border: 1px solid #15181b;
	border-radius: 3px;
	white-space: nowrap;
	cursor: pointer;
	user-select: none;
}
.action:hover {
	border-color: #65b5ed;
}
/* Gameface does not match :disabled, so disabled actions use a class. */
.action.disabled {
	color: #abb3bd;
	border-color: #15181b;
	cursor: default;
}
.entry {
	display: flex;
	align-items: center;
	height: 22px;
	padding: 0 8px;
	cursor: pointer;
}
.entry.selected {
	background-color: #1e2125;
	color: #65b5ed;
}
.name,
.grow {
	display: block;
	flex: 1;
	min-width: 0;
	overflow: hidden;
	white-space: nowrap;
	text-overflow: ellipsis;
}
.slot {
	width: 24px;
	color: #abb3bd;
	font-size: 11px;
}
.entry .end {
	flex: 1.6;
}
.end.link {
	color: #65b5ed;
	cursor: pointer;
}
.end.link:hover {
	text-decoration: underline;
}
.muted,
.muted-text {
	color: #abb3bd;
}
.muted {
	padding: 8px;
}
.muted.hint {
	padding-top: 0;
	font-size: 11px;
}
.add-pin {
	display: flex;
	flex-direction: column;
	padding-bottom: 6px;
}
.pin-row {
	display: flex;
	align-items: center;
	margin: 4px 8px 0;
}
.pin-row > * + * {
	margin-left: 4px;
}
.pin-row .select-menu,
.pin-row .search-wrap,
.pin-row input {
	flex: 1;
	min-width: 0;
}
.pin-row ::v-deep input {
	height: 22px;
	padding: 0 4px;
	background-color: #1e2125;
	color: #dfe3e8;
	border: 1px solid #15181b;
	font-size: 13px;
}
.field-name {
	width: 90px;
	flex-shrink: 0;
	overflow: hidden;
	white-space: nowrap;
	text-overflow: ellipsis;
}
.field-name > span {
	display: block;
	max-width: 100%;
	overflow: hidden;
	text-overflow: ellipsis;
}
</style>
