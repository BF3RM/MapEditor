import { namedParts, ownModel, refreshModel } from '@/script/components/EditorComponents/Vehicle/VehicleModels';
import type { GameObject } from '@/script/types/GameObject';
import { asList } from '@/script/modules/VEXT';
import { isLogic, components, friendlyType, idOf } from '@/script/modules/BlueprintGraph';
import type { BlueprintComponent } from '@/script/modules/BlueprintGraph';
import { connectionFields, connectionKey, hashName, readPartition } from '@/script/modules/BlueprintConnections';
import type { BlueprintConnection, ConnectionEndRef, ConnectionKind } from '@/script/modules/BlueprintConnections';
import {
	editedFields,
	fieldState,
	gameplay,
	itemArgs,
	loadAsset,
	loadChanges,
	recordOfRow,
	resetField,
	runOp,
	showWaiting,
	storedState,
	vehicleArgs,
	withSources
} from '@/script/modules/Gameplay';
import type { GameplayAsset, GameplayTarget, OpReply, RecordRef } from '@/script/modules/Gameplay';
import { guidOf, referenceEdits, referenceTo, stateAt, valueAt } from '@/script/modules/GameplayRecords';
import type { Owner } from '@/script/modules/GameplayRecords';
import { GraphSource } from '@/script/modules/GraphSource';
import type { GraphClip } from '@/script/modules/GraphSource';
import { GraphPlace, GraphType, RecordValues, partTypes } from '@/script/modules/GraphTypes';
import { editedValues, elementFields, fieldText } from '@/script/modules/LevelFields';
import { levelConnections, loadLevelConnections } from '@/script/modules/LevelConnections';
import { loadPartition } from '@/script/modules/LevelGraph';
import { isNewRecord, isStock } from '@/script/modules/StructuralOverrides';
import type { IEbxRecordDraft } from '@/script/modules/StructuralOverrides';
import { refreshVehicle, vehicleDocument } from '@/script/modules/VehicleDocumentState';
import { isAdded } from '@/script/modules/VehicleModel';
import type { VehicleRecord } from '@/script/modules/VehicleModel';

const kinds = Object.keys(connectionFields) as ConnectionKind[];

// The changes of the server name a field as the game does, such as Keyframes[2].Value.
function gameField(field: string) {
	return field.replace(/(^|\.)([a-z])(?=\w)/g, (_, dot, letter) => dot + letter.toUpperCase());
}

// Vectors and transforms go to the server as plain tables.
function plain(value: any) {
	return value?.toTable ? value.toTable() : value;
}

// An end of a wire in the changes of the server.
interface WireRecord {
	Source: RecordRef;
	Target: RecordRef;
	SourceEvent?: { Id: number };
	TargetEvent?: { Id: number };
	SourceFieldId?: number;
	TargetFieldId?: number;
	TargetType?: number;
}

function endOf({ partition, instance }: RecordRef, id = 0) {
	return { partitionGuid: partition, instanceGuid: instance.toUpperCase(), id, name: hashName(id) };
}

function connectionOf(kind: ConnectionKind, wire: WireRecord, i: number): BlueprintConnection {
	return {
		kind,
		key: '',
		index: i + 1,
		source: endOf(wire.Source, wire.SourceEvent ? wire.SourceEvent.Id : wire.SourceFieldId),
		target: endOf(wire.Target, wire.TargetEvent ? wire.TargetEvent.Id : wire.TargetFieldId),
		targetType: wire.TargetType ?? null,
		added: false,
		removed: false
	};
}

/** The records of a vehicle. An edit is one of the vehicle's document and changes all vehicles of its kind. */
export class RecordSource extends GraphSource {
	readonly place: GraphPlace = 'vehicle';
	readonly addLabel: string = 'Add object';
	readonly movesObjects: boolean = true;
	private records = new Map<string, VehicleRecord>();
	// The wires that the vehicle was read with.
	private loaded: BlueprintConnection[] = [];

	private constructor(private vehicle: GameplayAsset, object: GameObject | null) {
		super(vehicle.row.instance.toLowerCase(), null, object);
	}

	static async read(target: GameplayTarget, object: GameObject | null) {
		const [asset] = await Promise.all([loadAsset(target), loadChanges(), loadLevelConnections()]);
		const source = new RecordSource(asset, object);
		await source.refresh();
		return source;
	}

	get readOnlyReason() {
		return levelConnections.testing ? 'Test Build running' : '';
	}

	get ownerLabel() {
		return 'All vehicles of this kind';
	}

	private get errorKey() {
		return 'graph ' + this.id;
	}

	get notice() {
		return gameplay.errors[this.errorKey] || '';
	}

	state() {
		return referenceEdits();
	}

	async refresh() {
		const { row } = this.vehicle;
		const document = vehicleDocument(this.vehicle);
		const reads = [refreshVehicle(document), refreshModel(row)];
		const [partition] = await Promise.all([loadPartition(row.partition), ...reads]);
		if (!document.model || !partition) throw new Error(document.error || "This vehicle isn't in this level");

		const { blueprint, records } = document.model;
		const own = records.filter(({ isShared }) => !isShared);
		const ebx = {
			...readPartition(partition, blueprint.instance),
			instances: own.map(({ owner }) => owner.instance)
		};
		this.loaded = ebx.connections;
		this.records = new Map(own.map((record) => [guidOf(record.owner), record]));
		this.ebx = { ...ebx, connections: [] };
		this.rename();
	}

	rename() {
		const list = components(this.ebx!);
		const names = this.partNames();
		for (const component of list) {
			component.name = names[component.id] || component.name;
			const { owner, field } = this.records.get(component.id)!;
			component.partitionGuid = owner.partition;
			component.outside = undefined;
			component.drawnUnwired = isLogic(owner.instance) && this.isHeld(field);
		}
		list[0].name = this.vehicle.row.name;
		this.components = list;
	}

	// The names that the pages of the vehicle use, and those of the objects from Blender.
	private partNames(): Record<string, string> {
		const own = ownModel(this.vehicle.row);
		if (!own) return {};
		const parts = namedParts(own, vehicleDocument(this.vehicle).model!).map(({ key, label }) => [key, label]);
		const items = own.model ? own.model.items.flatMap((item) => item.parts.map((part) => [part, item.name])) : [];
		return Object.fromEntries([...parts, ...items]);
	}

	private isHeld(field: string) {
		return /^components\[/i.test(field);
	}

	get connections() {
		const list = kinds.flatMap((kind) => {
			const { value } = storedState({ ...recordOfRow(this.vehicle.row), field: connectionFields[kind] }, null);
			if (!value) return this.loaded.filter((connection) => connection.kind === kind);
			return asList<WireRecord>(value).map((wire, i) => connectionOf(kind, wire, i));
		});

		// A removed seat or gun leaves its wires behind.
		const isThere = ({ instanceGuid }: ConnectionEndRef) => this.records.has(instanceGuid.toLowerCase());
		const counts: Record<string, number> = {};
		return list
			.filter(({ source, target }) => isThere(source) && isThere(target))
			.map((connection) => {
				const key = connection.kind + ':' + connectionKey(connection);
				counts[key] = (counts[key] || 0) + 1;
				return { ...connection, key: counts[key] > 1 ? key + ':' + counts[key] : key };
			});
	}

	get parents() {
		const parents = new Map<string, string>();
		this.records.forEach(({ parent }, id) => parent && parents.set(id, guidOf(parent.owner)));
		return parents;
	}

	overridesOf(id: string) {
		const record = this.records.get(id);
		return record ? editedValues(this.editsOf(record.owner)) : {};
	}

	// The changes of a record, with the values that it now has.
	private editsOf(owner: Owner) {
		return editedFields(referenceTo(owner)).flatMap(({ field, type }) => {
			const { value, changed } = stateAt(owner, field);
			const isEdited = changed || JSON.stringify(value) !== JSON.stringify(valueAt(owner.instance, field));
			return isEdited ? [{ field, type, value }] : [];
		});
	}

	private editsBehind(reference: RecordRef) {
		const record = this.recordOf(reference.instance);
		if (record) return this.editsOf(record.owner);
		const edits = editedFields(reference).map(({ field, type }) => {
			return { field, type, ...fieldState({ ...reference, field }, undefined) };
		});
		return edits.filter(({ changed }) => changed);
	}

	readonly overridesBehind = (reference: RecordRef) => editedValues(this.editsBehind(reference));

	/** The same for Details of a placed vehicle, which has changes of its own over them. */
	readonly sharedBehind = (reference: RecordRef) => editedValues(this.editsBehind(reference), true);

	isPart(id: string) {
		return /ComponentData$/.test(this.records.get(id)?.type || '');
	}

	// A vehicle that was made before an edit still has the record that this one is a copy of.
	partRecords(id: string) {
		if (!this.isPart(id)) return [];
		return withSources(this.target(id)).map(({ instance }) => instance.toLowerCase());
	}

	fieldProblem(component: BlueprintComponent) {
		return component === this.components[0] ? 'Edit the objects of the vehicle' : '';
	}

	// By the guid of the record, or of one of the game that the vehicle has a copy of.
	private recordOf(id: string) {
		const isIt = ({ instance }: RecordRef) => instance.toLowerCase() === id;
		return (
			this.records.get(id) ||
			[...this.records.values()].find(({ owner }) => withSources(referenceTo(owner)).some(isIt))
		);
	}

	// A part goes below the selected one when the game puts parts below it, else below the body.
	private holderOf(selected: string) {
		const record = this.recordOf(selected);
		return record && partTypes(record.type).length ? record : undefined;
	}

	hasPart(id: string) {
		return !!this.recordOf(id);
	}

	/** What the list of components of a part can get. */
	typesBelow(id: string): GraphType[] {
		const record = this.recordOf(id);
		if (!record) return [];
		return record.type === 'VehicleEntityData' ? this.typesFor(id) : partTypes(record.type);
	}

	/** The components of a part that the game does not have there. */
	addedBelow(id: string) {
		const holder = this.recordOf(id);
		return [...this.records.values()]
			.filter((record) => record.parent === holder && this.isHeld(record.field) && isAdded(record))
			.map(({ type, owner }) => ({ type, guid: guidOf(owner) }));
	}

	typesFor(selected: string) {
		const holder = this.holderOf(selected);
		const parts = partTypes(holder ? holder.type : 'ChassisComponentData');
		const logic = super.typesFor(selected);
		const used = logic.filter(({ isUsed }) => isUsed);
		const others = logic.filter(({ isUsed }) => !isUsed);
		return holder ? [...parts, ...used, ...others] : [...used, ...parts, ...others];
	}

	holds(id: string) {
		const record = this.records.get(id);
		return !!record && this.isHeld(record.field) && record.type !== 'ChassisComponentData';
	}

	removeProblem(ids: string[]) {
		return super.removeProblem(ids) && 'This belongs to another object';
	}

	copyProblem(ids: string[]) {
		return this.removeProblem(ids);
	}

	clipProblem(ids: string[]) {
		return this.removeProblem(ids);
	}

	protected valuesOf({ id }: BlueprintComponent) {
		return elementFields(this.editsOf(this.records.get(id)!.owner));
	}

	clip(ids: string[]) {
		const from = { vehicle: recordOfRow(this.vehicle.row), objects: ids.map((id) => this.target(id)) };
		return { ...super.clip(ids), from };
	}

	pasteProblem(clip: GraphClip) {
		return clip.from ? '' : super.pasteProblem(clip);
	}

	connectProblem(
		kind: ConnectionKind,
		source: ConnectionEndRef,
		target: ConnectionEndRef,
		connections: BlueprintConnection[]
	) {
		if (this.touchesRoot(source, target)) return 'Connect the objects of the vehicle';
		return super.connectProblem(kind, source, target, connections);
	}

	private run<T extends OpReply>(name: string, op: string, args: Record<string, unknown>) {
		return runOp<T>(name, op, { ...vehicleArgs(this.vehicle.row), ...args }, this.errorKey);
	}

	private target(id: string): RecordRef {
		return referenceTo(this.recordOf(id)!.owner);
	}

	private nameOf(ids: string[]) {
		return ids.length === 1 ? 'object' : ids.length + ' objects';
	}

	async add(type: string, values: RecordValues, selected: string) {
		const record = this.holderOf(selected);
		const holder = record && referenceTo(record.owner);
		const objects = [{ type, guid: 'new', fields: values }];
		const copies = await this.make('Add ' + friendlyType(type), 'addObjects', { objects, holder });
		return copies.new;
	}

	private async make(name: string, op: string, args: Record<string, unknown>) {
		const { copies } = await this.run<OpReply & { copies: Record<string, string> }>(name, op, args);
		await this.refresh();
		return copies;
	}

	// The server copies the objects of a vehicle with all their values and the objects below them.
	async paste({ from, objects, wires, note }: GraphClip) {
		const ids = objects.map(({ guid }) => guid);
		const name = 'Copy ' + this.nameOf(ids);
		if (from) {
			const copies = await this.make(name, 'copyObjects', { from: from.vehicle, objects: from.objects });
			return { copies: Object.fromEntries(ids.map((id) => [id, copies[id]]).filter(([, copy]) => copy)) };
		}

		const elements = objects.map(({ type, guid, fields }) => ({
			type,
			guid,
			fields: Object.fromEntries(Object.entries(fields).map(([field, { value }]) => [field, plain(value)]))
		}));
		const end = ({ instanceGuid }: ConnectionEndRef) => idOf(instanceGuid);
		const inner = wires.map(({ kind, source, target, targetType }) => ({
			...{ kind, source: end(source), sourceId: source.id, target: end(target), targetId: target.id },
			targetType: targetType ?? undefined
		}));
		return { copies: await this.make(name, 'addObjects', { objects: elements, wires: inner }), note };
	}

	async move(id: string, holder: string) {
		if (this.parents.get(id) === holder) return;
		await this.run('Move part', 'moveObject', { object: this.target(id), holder: this.target(holder) });
	}

	async remove(ids: string[]) {
		await this.run('Remove ' + this.nameOf(ids), 'removeObjects', { objects: ids.map((id) => this.target(id)) });
	}

	private wire(kind: ConnectionKind, source: ConnectionEndRef, target: ConnectionEndRef, targetType?: number) {
		const end = ({ instanceGuid }: ConnectionEndRef) => this.target(idOf(instanceGuid));
		return { kind, source: end(source), sourceId: source.id, target: end(target), targetId: target.id, targetType };
	}

	// Two wires can differ only in their route.
	private wireOf({ kind, source, target, targetType }: BlueprintConnection) {
		return this.wire(kind, source, target, targetType ?? undefined);
	}

	// The server's refusal is in the notice.
	private changeWires(name: string, wires: { before?: unknown; after?: unknown }[]) {
		this.run(name, 'changeWires', { wires }).catch(() => undefined);
	}

	// An input takes one property wire, so a wire that gets there replaces the one it has.
	replacedWires(kind: ConnectionKind, target: ConnectionEndRef) {
		if (kind !== 'property') return [];
		return this.connections.filter(
			(c) =>
				c.kind === kind &&
				c.target.id === target.id &&
				idOf(c.target.instanceGuid) === idOf(target.instanceGuid)
		);
	}

	connect(kind: ConnectionKind, source: ConnectionEndRef, target: ConnectionEndRef) {
		const replaced = this.replacedWires(kind, target).map((wire) => ({ before: this.wireOf(wire) }));
		const added = { after: this.wire(kind, source, target) };
		this.changeWires('Add ' + kind + ' wire', [...replaced, added]);
	}

	disconnect(connections: BlueprintConnection[]) {
		const name = connections.length === 1 ? connections[0].kind + ' wire' : connections.length + ' wires';
		const wires = connections.map((connection) => ({ before: this.wireOf(connection) }));
		this.changeWires('Remove ' + name, wires);
	}

	// Only the author chooses a route, so a wire that moves gets the one that fits its new ends.
	rewire(
		connection: BlueprintConnection,
		source: ConnectionEndRef,
		target: ConnectionEndRef,
		targetType: number | null
	) {
		const { kind, targetType: route } = connection;
		const after = this.wire(kind, source, target, targetType === route ? undefined : targetType ?? undefined);
		const replaced = this.replacedWires(kind, target)
			.filter(({ key }) => key !== connection.key)
			.map((wire) => ({ before: this.wireOf(wire) }));
		const moved = { before: this.wireOf(connection), after };
		this.changeWires('Rewire ' + kind + ' wire', [...replaced, moved]);
	}

	async setField(component: BlueprintComponent, draft: IEbxRecordDraft) {
		if (draft.op !== 'set') throw new Error('Change this list on the pages of the vehicle');
		const { reference, path } = draft.behind || { reference: this.target(component.id), path: draft.path };
		const field = gameField(fieldText(path));
		const target = { ...reference, field };

		const list = Array.isArray(draft.value) ? draft.value : null;
		const record = (list || [draft.value]).find(isNewRecord);
		if (record) {
			const index = list ? list.indexOf(record) : undefined;
			const values = Object.entries(record.fields).map(([name, { value }]) => [gameField(name), plain(value)]);
			const args = { holder: reference, field, type: record.type, index, fields: Object.fromEntries(values) };
			await this.make('Add ' + friendlyType(record.type), 'addRecord', args);
			return;
		}

		if (!draft.behind && isStock(draft)) {
			await resetField(target, field);
			return;
		}
		const edit = { ...target, value: plain(draft.value) };
		const args = { ...itemArgs(this.vehicle.row), ...edit };
		const merge = { key: reference.instance + '/' + field };
		const name = 'Edit ' + component.name + ' ' + field;
		await showWaiting([{ ...edit, type: draft.type }], () => runOp(name, 'edit', args, this.errorKey, merge));
	}
}
