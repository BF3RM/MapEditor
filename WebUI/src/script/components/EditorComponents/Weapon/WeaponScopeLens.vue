<template>
	<div v-if="lens || magnifies">
		<div v-if="!eye.canDrawLens" class="muted text">Real scopes need a newer VU.</div>
		<template v-else>
			<div class="check" :class="{ on: lens }" @click="toggle">
				<div class="box"></div>
				Real scope: magnify only inside the lens
			</div>
			<div class="muted text">
				{{ busy ? 'Setting the lens...' : 'Aiming then costs more graphics card time than from the hip.' }}
			</div>
			<div v-if="refusal" class="note">{{ refusal }}</div>
			<template v-if="lens && values">
				<div v-if="!values.isFound && !lens.radius" class="note">
					No opening was found in this model. Set the lens under Advanced.
				</div>
				<div class="muted text">
					You see the lens when you play. The preview above shows only the weapon.
					<span class="link" @click="isAdvanced = !isAdvanced">
						{{ isAdvanced ? 'Hide advanced' : 'Advanced' }}
					</span>
				</div>
				<template v-if="isAdvanced">
					<WeaponAttachmentValue
						v-for="field in fields"
						:key="field.label"
						:label="field.label"
						:unit="field.unit"
						:step="field.step"
						:min="field.min"
						:max="field.max"
						:note="field.note"
						:value="field.value"
						v-on="field.isOwn ? { restore: () => set({ [field.key]: undefined }) } : {}"
						@commit="set(field.change($event))"
					/>
				</template>
			</template>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { request, weaponArgs } from '@/script/modules/Gameplay';
import { currentValue, referenceTo } from '@/script/modules/GameplayRecords';
import type { Attachment } from '@/script/modules/WeaponData';
import { refreshWeapon } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { errorText } from '@/script/modules/Utils';
import { runAttachmentOp } from './WeaponAttachments';
import WeaponAttachmentValue from './WeaponAttachmentValue.vue';
import {
	eyeOf,
	flatTransform,
	importReticle,
	lensOf,
	pointAt,
	reticleObject,
	RETICLE_DISTANCE,
	sightPosition
} from './WeaponSight';
import type { Lens, Point, Reticle } from './WeaponSight';

// The game's sights without magnification have a wider view.
const MAGNIFIED_VIEW = 30;
const BLACK = [0, 0, 0];

interface LensReply {
	values: Required<Pick<Lens, 'center' | 'radius' | 'exitPupil'>> & { isFound: boolean };
	// The center in the space of the weapon.
	place: Point;
	eye: Point;
	reticle?: Reticle['file'];
	keepsHipModel: boolean;
}

const round = (value: number) => Math.round(value * 1000) / 1000;

// The lens that makes a sight a real scope. The server finds where it is (ext/Server/ScopeLens.lua).
@Component({ components: { WeaponAttachmentValue } })
export default class WeaponScopeLens extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ required: true }) attachment!: Attachment;

	values: LensReply['values'] | null = null;
	isAdvanced = false;
	busy = false;
	refusal = '';

	get eye() {
		return eyeOf(this.document)!;
	}

	get lens() {
		return lensOf(this.document, this.attachment);
	}

	get magnifies() {
		const { zoomLevel } = this.attachment;
		return !!zoomLevel && (currentValue(zoomLevel, 'FieldOfView') as number) < MAGNIFIED_VIEW;
	}

	get fields() {
		const { center, radius, exitPupil } = this.values!;
		const { lens } = this;
		const place = { unit: 'cm', step: 0.05, min: -50, max: 50, key: 'center', isOwn: !!lens!.center };
		return [
			{ ...place, label: 'Lens, up', value: round(center.y * 100), change: (y: number) => this.move({ y }) },
			{
				...place,
				label: 'Lens, right',
				value: round(-center.x * 100),
				change: (x: number) => this.move({ x: -x })
			},
			{ ...place, label: 'Lens, forward', value: round(center.z * 100), change: (z: number) => this.move({ z }) },
			{
				key: 'radius',
				label: 'Lens radius',
				unit: 'cm',
				step: 0.05,
				min: 0.1,
				max: 10,
				isOwn: !!lens!.radius,
				value: round(radius * 100),
				change: (value: number) => ({ radius: value / 100 })
			},
			{
				key: 'exitPupil',
				label: 'Exit pupil',
				unit: '%',
				step: 1,
				min: 5,
				max: 100,
				note: 'With less, the edge gets dark sooner when the scope moves.',
				isOwn: !!lens!.exitPupil,
				value: Math.round(exitPupil * 100),
				change: (value: number) => ({ exitPupil: value / 100 })
			}
		];
	}

	move(change: Partial<Point>) {
		const { center } = this.values!;
		const metres = Object.fromEntries(Object.entries(change).map(([axis, value]) => [axis, value! / 100]));
		return { center: { ...center, ...metres } };
	}

	readLens(needsReticle = false) {
		return request<LensReply>('scopeLens', {
			...weaponArgs(this.document.asset.row),
			unlock: referenceTo(this.attachment.unlock),
			lens: this.lens || undefined,
			eye: this.eye.position,
			needsReticle
		});
	}

	// The lens changes with the model, the zoom and the eye line as well.
	@Watch('attachment')
	@Watch('lens')
	async readValues() {
		this.values = this.lens ? (await this.readLens()).values : null;
	}

	toggle() {
		return this.run(async () => {
			if (this.lens) return this.save(null);

			const reply = await this.readLens(!reticleObject(this.attachment));
			const { keepsHipModel, eye } = reply;
			await this.save({ eye }, { keepsHipModel, reticle: reply.reticle && (await this.reticleFor(reply)) });
		});
	}

	// Fills the lens with the picture.
	async reticleFor({ reticle, values, place }: LensReply) {
		const { model, file } = await importReticle(referenceTo(this.attachment.unlock), reticle!, BLACK);
		const position = pointAt(this.eye, sightPosition(this.attachment).z + RETICLE_DISTANCE);
		const from = this.eye.position.z;
		const size = (2 * values.radius * (position.z - from)) / (place.z - from);
		return { model, file, color: BLACK, transform: flatTransform(position, size) };
	}

	set(change: Partial<Lens>) {
		return this.run(() => this.save({ ...this.lens!, ...change }));
	}

	async save(lens: Lens | null, args: Record<string, unknown> = {}) {
		const reply = await runAttachmentOp(this.document, this.attachment, 'Real scope', 'setScopeLens', {
			lens: lens || undefined,
			...args
		});
		if (reply?.copied) await refreshWeapon(this.document);
	}

	async run(action: () => Promise<void>) {
		if (this.busy) return;
		this.busy = true;
		this.refusal = '';
		try {
			await action();
		} catch (error) {
			this.refusal = errorText(error);
		} finally {
			this.busy = false;
		}
	}

	created() {
		return this.readValues();
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;

@include text;
@include link;
@include link-hover;
@include check;
@include check-on;
.box {
	flex: none;
	width: 11px;
	height: 11px;
	margin-right: 6px;
	border: 1px solid #6b737c;
	border-radius: 2px;
}
.check {
	margin-top: 6px;
}
</style>
