import { Guid } from '@/script/types/Guid';
import { CtrRef } from '@/script/types/CtrRef';
import { LogError } from '@/script/modules/Logger';
import { IBlueprint } from '@/script/interfaces/IBlueprint';

import type { GameplayKind } from '@/script/modules/Gameplay';

export function gameplayKind(typeName: string): GameplayKind | undefined {
	switch (typeName) {
		case 'SoldierWeaponBlueprint':
			return 'weapon';
		case 'ProjectileBlueprint':
			return 'ammo';
		case 'VehicleBlueprint':
			return 'vehicle';
	}
}

export interface BlueprintSource {
	partition: string;
	instance: string;
	variation: number;
}

export class Blueprint implements IBlueprint {
	public instanceGuid: Guid;
	public name: string;
	public partitionGuid: Guid;
	public typeName: string;
	public variations: any;
	public favorited = false;

	constructor(partitionGuid: Guid, instanceGuid: Guid, typeName: string, name: string, variations: any) {
		this.partitionGuid = partitionGuid;
		this.instanceGuid = instanceGuid;
		this.typeName = typeName;
		this.name = name;
		this.variations = Object.values(variations || {});
	}

	public getDefaultVariation() {
		const scope = this;
		if (scope.hasVariations()) {
			return this.variations[0].hash;
		} else {
			return 0;
		}
	}

	public SetFavorite(favStatus: boolean) {
		this.favorited = favStatus;
	}

	public hasVariations() {
		return this.variations.length > 0;
	}

	public isVariationValid(variation: number) {
		const scope = this;
		return scope.hasVariations() && scope.getVariation(variation);
	}

	public getVariation(hash: number) {
		const scope = this;
		return scope.variations.find((e: any) => e.hash === hash);
	}

	public fromObject(object: any) {
		if (object.partitionGuid === null || object.instanceGuid === null || object.name === null) {
			LogError('Failed to register blueprint from object: ' + object);
		} else {
			this.partitionGuid = object.partitionGuid;
			this.instanceGuid = object.instanceGuid;
			this.typeName = object.typeName;
			this.name = object.name;
			this.variations = Object.values(object.variations || {});
			return this;
		}
	}

	/** What the game needs to draw the blueprint, for thumbnails and previews. */
	public getSource(): BlueprintSource {
		return {
			partition: this.partitionGuid.toString().toLowerCase(),
			instance: this.instanceGuid.toString().toLowerCase(),
			variation: this.getDefaultVariation()
		};
	}

	public getCtrRef() {
		const scope = this;
		return new CtrRef(scope.typeName, scope.name, scope.partitionGuid, scope.instanceGuid);
	}

	// Changes Some/Path/BlueprintName into just BlueprintName
	public get fileName(): string {
		return this.name.substring(this.name.lastIndexOf('/') + 1);
	}

	public get id() {
		return this.instanceGuid.toString();
	}
}
