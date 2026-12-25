import { LogError } from '@/script/modules/Logger';
import { CtrRef } from '@/script/types/CtrRef';
import { GameObjectParentData } from '@/script/types/GameObjectParentData';
import { GameEntityData } from '@/script/types/GameEntityData';
import { LinearTransform } from '@/script/types/primitives/LinearTransform';
import { Guid } from '@/script/types/Guid';
import { AxisAlignedBoundingBox } from '@/script/types/AxisAlignedBoundingBox';
import type { IEbxEdit } from '@/script/commands/SetEBXFieldCommand';
import type { VehicleToCopy } from '@/script/modules/VehicleCopies';
import type { IEbxRecord } from '@/script/modules/StructuralOverrides';
import { GAMEOBJECT_ORIGIN, REALM } from '@/script/types/Enums';

export class GameObjectTransferData {
	public guid: any;
	public name: any;
	public parentData: GameObjectParentData | any;
	public blueprintCtrRef: CtrRef;
	public transform: LinearTransform;
	public variation: number;
	public gameEntities: GameEntityData[];
	public isDeleted: boolean;
	public isEnabled: boolean;
	/** Whether a click in the level can select it. Absent means yes. */
	public isSelectable?: boolean;
	public origin: GAMEOBJECT_ORIGIN;
	public isUserModified: boolean;
	public originalRef: CtrRef;
	public overrides: { [id: string]: IEbxRecord };
	/** The shared records of this object's blueprint (Apply to Blueprint). */
	public blueprintOverrides?: { [id: string]: IEbxRecord };
	/** SetEBXFieldCommand: the record changes of one step. */
	public edits?: IEbxEdit[];
	public realm: REALM;
	/** Placed but deliberately not instantiated — see GH #394. */
	public isPlaceholder: boolean;
	/** The game made it: a soldier with its weapons, a vehicle. No reference of the level places it. */
	public isMadeInPlay: boolean;
	/**
	 * The changed parts of a placed prefab, outer ones first. A spawn puts them in place of the prefab's own parts and
	 * leaves out the deleted ones.
	 */
	public parts?: GameObjectTransferData[];
	/** For a copy of a vehicle that the level spawned. A paste makes a place for it. */
	public vehicle?: VehicleToCopy;

	constructor(args: any = {}) {
		if (Object.keys(args).length !== 0 && args.guid === undefined) {
			LogError('Attempted to create a GameObjectTransferData without a specified GUID');
		}

		this.guid = args.guid;
		this.name = args.name; // for debugging only
		this.parentData = args.parentData;
		this.blueprintCtrRef = args.blueprintCtrRef;
		this.transform = args.transform;
		this.variation = args.variation;
		this.gameEntities = args.gameEntities;
		this.isDeleted = args.isDeleted;
		this.isEnabled = args.isEnabled;
		this.isSelectable = args.isSelectable;
		this.origin = args.origin;
		this.isUserModified = args.isUserModified;
		this.originalRef = args.originalRef;
		this.overrides = args.overrides;
		this.blueprintOverrides = args.blueprintOverrides;
		this.edits = args.edits;
		this.realm = args.realm;
		this.isPlaceholder = args.isPlaceholder === true;
		this.isMadeInPlay = args.isMadeInPlay === true;
		this.parts = args.parts;
		this.vehicle = args.vehicle;
	}

	/** The same object with a new guid, at transform when there is one. */
	public copy(transform: LinearTransform = this.transform): GameObjectTransferData {
		const guid = Guid.create();
		const move = transform.toMatrix().multiply(this.transform.toMatrix().invert());

		const parts = this.parts?.map(
			(part) =>
				new GameObjectTransferData({
					...part,
					guid: part.guid.inCopy(this.guid, guid),
					parentData: Object.assign(new GameObjectParentData(), part.parentData, {
						guid: part.parentData.guid.inCopy(this.guid, guid)
					}),
					transform: new LinearTransform().setFromMatrix(part.transform.toMatrix().premultiply(move))
				})
		);

		return new GameObjectTransferData({ ...this, guid, transform, parts });
	}

	public static FromTable(table: any) {
		if (table.guid === undefined) {
			LogError('Attempted to create a GameObjectTransferData without a specified GUID');
		}
		const gameEntities = [] as GameEntityData[];
		const args: any[string] = [];
		Object.keys(table).forEach((key) => {
			let value = table[key];

			switch (key) {
				case 'guid':
					value = Guid.parse(value.toString());
					break;
				case 'blueprintCtrRef':
					value = new CtrRef().setFromTable(value);
					break;
				case 'originalRef':
					value = new CtrRef().setFromTable(value);
					break;
				case 'transform':
					value = LinearTransform.setFromTable(value);
					break;
				case 'parentData':
					value = GameObjectParentData.FromTable(table.parentData);
					break;
				case 'gameEntities':
					Object.keys(value).forEach((index) => {
						const gameEntityDataTable = value[index];
						gameEntities.push(GameEntityData.FromTable(gameEntityDataTable));
					});
					value = gameEntities;
					break;
				default:
					break;
			}

			args[key] = value;
		});

		return new GameObjectTransferData(args);
	}
}
