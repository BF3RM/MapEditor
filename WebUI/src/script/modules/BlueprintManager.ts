import { signals } from '@/script/modules/Signals';
import { Blueprint } from '@/script/types/Blueprint';
import { LogError } from '@/script/modules/Logger';
import * as Collections from 'typescript-collections';
import { Guid } from '@/script/types/Guid';
import { IBlueprint } from '@/script/interfaces/IBlueprint';

export function createBlueprint({ partitionGuid, instanceGuid, typeName, name, variations }: IBlueprint): Blueprint {
	return new Blueprint(
		Guid.parse(partitionGuid as string),
		Guid.parse(instanceGuid as string),
		typeName,
		name,
		variations
	);
}

export class BlueprintManager {
	private blueprints = new Collections.Dictionary<Guid, Blueprint>();

	public RegisterBlueprint(guid: Guid, blueprint: IBlueprint) {
		const bp = createBlueprint(blueprint);
		this.blueprints.setValue(guid, bp);

		// The shipped partition list misses some blueprints.
		window.editor.fbdMan.registerPartition(blueprint.name, bp.partitionGuid);
	}

	public RegisterBlueprints(blueprintsRaw: string) {
		const scope = this;
		const blueprints = JSON.parse(blueprintsRaw);
		const blueprintArray: IBlueprint[] = Object.values(blueprints);

		if (blueprintArray.length === 0) {
			return;
		}

		for (const bp of blueprintArray) {
			if (bp !== undefined && bp.name !== undefined) {
				scope.RegisterBlueprint(Guid.parse(bp.instanceGuid as string), bp);
			} else {
				console.error('Empty blueprint??');
			}
		}
		signals.blueprintsRegistered.emit(this.GetBlueprintsSorted());
	}

	public GetBlueprintsSorted(): Blueprint[] {
		return this.blueprints.values().sort((a, b) => {
			if (a.name < b.name) {
				return -1;
			}
			if (a.name > b.name) {
				return 1;
			}
			return 0;
		});
	}

	/** Exact-name lookup (case-insensitive); the asset editor adds a reference by typed name. */
	public findByName(name: string): Blueprint | null {
		const want = String(name || '').toLowerCase();
		const found = this.blueprints.values().find((bp) => String(bp.name).toLowerCase() === want);
		return found || null;
	}

	/** Up to `limit` blueprints whose name contains `fragment` (for the asset editor's picker). */
	public search(fragment: string, limit = 12): Blueprint[] {
		const want = String(fragment || '').toLowerCase();
		if (want.length < 2) {
			return [];
		}
		const out: Blueprint[] = [];
		for (const bp of this.blueprints.values()) {
			if (String(bp.name).toLowerCase().indexOf(want) !== -1) {
				out.push(bp);
				if (out.length >= limit) {
					break;
				}
			}
		}
		return out;
	}

	/** Every loaded blueprint of one type (the vehicle-parts window lists VehicleBlueprints). */
	public byType(typeName: string): Blueprint[] {
		return this.blueprints.values().filter((bp) => bp.typeName === typeName);
	}

	public getBlueprintByGuid(instanceGuid: Guid) {
		const bp = this.blueprints.getValue(instanceGuid);
		if (!bp) {
			LogError('Failed to find blueprint with guid ' + instanceGuid);
			return null;
		}
		return bp;
	}
}
