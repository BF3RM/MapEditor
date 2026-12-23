import { LogError } from '@/script/modules/Logger';
import { CtrRef } from '@/script/types/CtrRef';
import { GameObjectParentData } from '@/script/types/GameObjectParentData';
import { GameEntityData } from '@/script/types/GameEntityData';
import { LinearTransform } from '@/script/types/primitives/LinearTransform';
import { Guid } from '@/script/types/Guid';
import { AxisAlignedBoundingBox } from '@/script/types/AxisAlignedBoundingBox';
import { IEBXFieldData } from '@/script/commands/SetEBXFieldCommand';
import { GAMEOBJECT_ORIGIN, REALM } from '@/script/types/Enums';

export interface IPrefabTag {
	name: string;
	instanceId: string;
	member: number;
	version: number;
}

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
	/** Can it be picked in the viewport? Absent means yes. */
	public isSelectable?: boolean;
	public origin: GAMEOBJECT_ORIGIN;
	public isUserModified: boolean;
	public originalRef: CtrRef;
	public overrides: IEBXFieldData[];
	/** Applied blueprint-layer overrides: shared by every instance of this blueprint. */
	public blueprintOverrides?: { [path: string]: IEBXFieldData } | IEBXFieldData[];
	public realm: REALM;
	/** Placed but deliberately not instantiated — see GH #394. */
	public isPlaceholder: boolean;
	/** Editor prefab membership (ext PrefabManager): which prefab, which placed instance, which member. */
	public prefab?: IPrefabTag;
	/** A SetField result that REPLACES the instance's personal overrides (Apply's echo). */
	public replaceOverrides?: boolean;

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
		this.blueprintOverrides = (args as any).blueprintOverrides;
		this.realm = args.realm;
		this.isPlaceholder = args.isPlaceholder === true;
		this.prefab = args.prefab && typeof args.prefab === 'object' ? (args.prefab as IPrefabTag) : undefined;
		// Without this the flag the ext sets on Apply's echo was dropped right here, so the WebUI
		// merged an empty set and the moved value stayed listed as a personal override.
		this.replaceOverrides = args.replaceOverrides === true;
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
