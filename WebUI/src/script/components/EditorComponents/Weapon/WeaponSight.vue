<template>
	<div>
		<div class="section">Looking through it</div>
		<div v-if="!eye" class="muted text">
			Choose Through the sight above the preview to see what the player sees. The cross is where shots go.
		</div>
		<template v-else>
			<WeaponAttachmentValue
				v-for="field in fields"
				:key="field.key"
				:label="field.label"
				unit="cm"
				:step="0.1"
				:min="field.min"
				:max="field.max"
				:value="Math.round(look[field.key] * 100) / 100"
				@commit="lookAt({ [field.key]: $event })"
			/>
			<div v-if="refusal" class="note">{{ refusal }}</div>
			<FilePicker
				label="Reticle"
				hint="Bright parts of the picture show in the color below. Black and transparent parts don't. Shots always go to the reticle."
				folder="images"
				:current="reticle ? reticle.file.name : original"
				:before="canRemove ? [{ key: 'remove', label: 'Remove this picture' }] : []"
				@file="draw($event, color)"
				@input="remove"
			/>
			<template v-if="reticle">
				<div class="line">
					<div class="label">Color</div>
					<ColorPicker :value="color" hex-only @change="draw(reticle.file, $event)" />
				</div>
				<WeaponAttachmentValue
					label="Reticle height"
					unit="cm"
					:step="0.5"
					:min="0.1"
					:max="100"
					:value="Math.round(size * 1000) / 10"
					@commit="place($event / 100, distance)"
				/>
				<WeaponAttachmentValue
					label="Reticle distance"
					unit="cm"
					:step="1"
					:min="5"
					:max="200"
					:value="Math.round(distance * 1000) / 10"
					@commit="place(size, $event / 100)"
				/>
			</template>
			<div v-if="busy" class="muted text">Making the reticle...</div>
			<WeaponScopeLens :document="document" :attachment="attachment" />
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import ColorPicker from '@/script/components/controls/ColorPicker.vue';
import type { PreviewTransform } from '@/script/components/EditorComponents/EnginePreview';
import type { Attachment } from '@/script/modules/WeaponData';
import { refreshWeapon } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { errorText } from '@/script/modules/Utils';
import FilePicker from './AuthorFilePicker.vue';
import { runAttachmentOp } from './WeaponAttachments';
import WeaponAttachmentValue from './WeaponAttachmentValue.vue';
import WeaponScopeLens from './WeaponScopeLens.vue';
import {
	aimAt,
	eyeOf,
	flatTransform,
	hasScopeModel,
	importReticle,
	lensOf,
	lookOf,
	openSight,
	pointAt,
	reticleObject,
	reticleOf,
	RETICLE_DISTANCE,
	sightHeight,
	sightPosition
} from './WeaponSight';
import type { Look, Reticle } from './WeaponSight';
import { currentValue, referenceTo } from '@/script/modules/GameplayRecords';

const SIZE = 0.05;

// Where the player looks through the open sight, and its own reticle.
@Component({ components: { ColorPicker, FilePicker, WeaponAttachmentValue, WeaponScopeLens } })
export default class WeaponSight extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ required: true }) attachment!: Attachment;

	fields: { key: keyof Look; label: string; min: number; max: number }[] = [
		{ key: 'up', label: 'Eye line, up', min: -30, max: 30 },
		{ key: 'right', label: 'Eye line, right', min: -30, max: 30 },
		{ key: 'eye', label: 'Eye distance', min: 0, max: 100 }
	];

	refusal = '';
	busy = false;

	get eye() {
		return eyeOf(this.document);
	}

	get reticle() {
		return this.object ? reticleOf(this.document, this.attachment) : null;
	}

	get object() {
		return reticleObject(this.attachment);
	}

	get original() {
		return this.object || hasScopeModel(this.attachment) ? 'Original' : 'None';
	}

	// The lens of a real scope is empty without a reticle.
	get canRemove() {
		return !!this.reticle && (!lensOf(this.document, this.attachment) || hasScopeModel(this.attachment));
	}

	get color() {
		return this.reticle ? this.reticle.color : [1, 0, 0];
	}

	get sight() {
		return sightPosition(this.attachment);
	}

	get look() {
		return lookOf(this.eye!, this.sight);
	}

	get transform() {
		return currentValue(this.object!, 'Transform') as PreviewTransform;
	}

	get size() {
		const { x, y, z } = this.transform.up;
		return Math.hypot(x, y, z);
	}

	get distance() {
		return this.transform.trans.z - this.sight.z;
	}

	async lookAt(change: Partial<Look>) {
		this.refusal = await aimAt(this.document, this.attachment, change);
	}

	async draw(file: string | Reticle['file'], color: number[]) {
		this.busy = true;
		this.refusal = '';
		try {
			const rgb = color.slice(0, 3);
			const built = await importReticle(this.document, this.attachment, file, rgb);
			const isOwn = !!this.reticle;
			const reply = await runAttachmentOp(this.document, this.attachment, 'Reticle', 'setReticle', {
				model: built.model,
				file: built.file,
				color: rgb,
				transform: this.flat(isOwn ? this.size : SIZE, isOwn ? this.distance : RETICLE_DISTANCE)
			});
			if (reply?.copied) await refreshWeapon(this.document);
		} catch (error) {
			this.refusal = errorText(error);
		} finally {
			this.busy = false;
		}
	}

	async remove() {
		this.refusal = '';
		try {
			const position = pointAt(this.eye!, this.sight.z + RETICLE_DISTANCE);
			position.y -= ((await sightHeight(this.attachment)) || 0) / 100;
			const reply = await runAttachmentOp(this.document, this.attachment, 'Reticle', 'removeReticle', {
				position
			});
			if (reply?.copied) await refreshWeapon(this.document);
		} catch (error) {
			this.refusal = errorText(error);
		}
	}

	flat(size: number, distance: number) {
		return flatTransform(pointAt(this.eye!, this.sight.z + distance), size);
	}

	place(size: number, distance: number) {
		return runAttachmentOp(this.document, this.attachment, 'Reticle', 'placeAttachment', {
			objects: [{ object: referenceTo(this.object!), transform: this.flat(size, distance) }]
		}).catch(() => undefined);
	}

	mounted() {
		openSight(this.document);
	}

	beforeDestroy() {
		openSight(null);
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

@include line;
@include label;
@include text;
.section {
	margin: 10px 0 2px;
	font-weight: 700;
}
</style>
