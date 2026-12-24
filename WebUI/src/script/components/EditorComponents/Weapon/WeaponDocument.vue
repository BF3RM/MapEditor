<template>
	<div class="weapon-document">
		<div class="toolbar">
			<strong class="name">{{ asset.row.name }}</strong>
			<span v-if="asset.row.source" class="link" @click="openSource">from {{ asset.row.source.name }}</span>
			<template v-else-if="asset.row.origin === 'game'">
				<span class="stock">{{ changes }}</span>
				<div
					v-if="asset.row.unlock"
					class="button"
					title="Make a new weapon from this one and leave this one as it is"
					@click="duplicate"
				>
					Duplicate
				</div>
			</template>
			<div class="grow"></div>
			<span v-if="waiting" class="waiting">Waiting for the server...</span>
			<div class="button" title="Every record, reference and change of this weapon" @click="$emit('records')">
				All records
			</div>
			<WeaponPlay :document="document" :visible="visible" />
		</div>
		<WeaponArrival :document="document" :visible="visible" :focused="focused" />
		<div v-if="document.error" class="note">Could not read this weapon: {{ document.error }}</div>
		<div class="body">
			<div class="parts">
				<div
					v-for="part in parts"
					:key="part.id"
					class="part"
					:class="{ on: document.part === part.id, top: part.id === 'weapon' }"
					@click="open(part.id)"
				>
					<span class="dot" :class="{ on: document.model && part.changed(document) }"></span>
					<div class="part-name">{{ part.id === 'weapon' ? asset.row.name : part.label }}</div>
					<span
						v-if="document.model && part.attention && part.attention(document)"
						class="attention"
						title="Something here needs a look"
						>!</span
					>
					<div class="part-value">{{ document.model ? part.summary(document) : '' }}</div>
				</div>
			</div>
			<div class="middle">
				<div class="viewport">
					<GameplayPreview
						ref="preview"
						class="preview"
						:asset="asset"
						:visible="visible"
						:attachments="attachmentObjects"
						:unlocks="attachmentsOf(document)"
						:handle="moveHandle"
						:animation="document.part === 'motions' ? previewAnimation(motion) : null"
						:inputs="document.part === 'motions' ? previewInputs(motion) : null"
						:aimed-fov="aimedFov"
						:eye="shownEye(document)"
						@eye="takeMeasuredEye(document, $event)"
						@time="motion.playedTime = $event"
						@view="motion.view = $event === 'third' ? 'thirdPerson' : 'firstPerson'"
					/>
					<div v-if="chosen.length" class="chips">
						<div
							v-for="item in chosen"
							:key="item.name"
							class="chip"
							title="Stop previewing"
							@click="togglePreview(document, item)"
						>
							<div class="chip-name">{{ item.label }} previewed</div>
							<span class="cross">x</span>
						</div>
					</div>
				</div>
				<div v-if="current.lower && document.model" class="lower">
					<component :is="current.lower" :key="current.id" :document="document" :visible="visible" />
				</div>
			</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import type { SignalConnection } from 'typed-signals';
import type { GameplayAsset } from '@/script/modules/Gameplay';
import { gameplay, showGameplay } from '@/script/modules/Gameplay';
import { assetAnimation, previewAnimation, previewInputs } from '@/script/modules/GameplayAnimationState';
import { signals } from '@/script/modules/Signals';
import { nameList } from '@/script/modules/Utils';
import {
	attachmentId,
	previewedAttachments,
	referenceEdits,
	refreshWeapon,
	resolvePreviewed,
	togglePreview,
	weaponDocument
} from '@/script/modules/WeaponDocumentState';
import type { WeaponModel } from '@/script/modules/WeaponData';
import type { WeaponPartId } from '@/script/modules/WeaponDocumentState';
import { alsoChangedIn, fieldNumber, zoomLevelCount } from '@/script/modules/WeaponFields';
import { attachmentsOf } from '@/script/modules/WeaponPlay';
import GameplayPreview from '../GameplayPreview.vue';
import { attachmentObjects, placing } from './WeaponAttachments';
import WeaponArrival from './WeaponArrival.vue';
import WeaponPlay from './WeaponPlay.vue';
import { shownEye, takeMeasuredEye } from './WeaponSight';
import { weaponParts } from './WeaponParts';

@Component({ components: { GameplayPreview, WeaponArrival, WeaponPlay } })
export default class WeaponDocument extends Vue {
	@Prop({ required: true }) asset!: GameplayAsset;
	@Prop({ default: false }) visible!: boolean;
	@Prop({ default: false }) focused!: boolean;

	gameplay = gameplay;
	waiting = false;
	private waitTimer = 0;
	private aiming: SignalConnection | null = null;
	parts = weaponParts;
	togglePreview = togglePreview;
	previewAnimation = previewAnimation;
	previewInputs = previewInputs;
	attachmentsOf = attachmentsOf;
	shownEye = shownEye;
	takeMeasuredEye = takeMeasuredEye;

	get document() {
		return weaponDocument(this.asset);
	}

	// What the Motions part plays in the preview.
	get motion() {
		return assetAnimation(this.asset);
	}

	// How the previewed sight, or the weapon's own, shows the weapon while aiming.
	get aimedFov() {
		if (!this.document.model || zoomLevelCount(this.document) < 2) return null;
		return fieldNumber(this.document, 'aimedWeaponView') || null;
	}

	get current() {
		return weaponParts.find((part) => part.id === this.document.part)!;
	}

	// What the author previews. The attachment that the weapon always has is shown without a chip.
	get chosen() {
		return previewedAttachments(this.document).filter((item) => !item.isAlwaysOn);
	}

	// The other variants of the weapon that get an edit of the open part.
	get alsoChanged() {
		const { model, part, openAttachment } = this.document;
		if (!model) return [];
		const open = model.attachments.find((item) => attachmentId(item) === openAttachment);
		if (part === 'attachments' && open && !open.part) return [];
		return alsoChangedIn(this.document, part);
	}

	@Watch('alsoChanged', { immediate: true })
	tellRows() {
		this.document.alsoChanged = this.alsoChanged;
	}

	get changes() {
		if (!this.document.model?.otherVariants.length) return 'Changes the stock weapon';
		if (!this.alsoChanged.length) return 'Changes only ' + this.asset.row.name;
		return 'Also changes ' + nameList(this.alsoChanged);
	}

	get attachmentObjects() {
		return attachmentObjects(this.document);
	}

	// The attachment that is open in Details can be dragged.
	get moveHandle() {
		return placing.document === this.document ? placing.handle : null;
	}

	get references() {
		return referenceEdits();
	}

	@Watch('document', { immediate: true })
	@Watch('references')
	refresh() {
		refreshWeapon(this.document);
	}

	// The attachment that the weapon always has comes with the model, after the first picture.
	@Watch('document.model')
	modelChanged(model: WeaponModel | null, before: WeaponModel | null) {
		if (model && !before) (this.$refs.preview as GameplayPreview).frame();
	}

	// Most answers come at once. Only a longer wait is shown.
	@Watch('gameplay.busy')
	busyChanged(busy: number, before: number) {
		if (busy && before) return;
		window.clearTimeout(this.waitTimer);
		this.waiting = false;
		if (busy) this.waitTimer = window.setTimeout(() => (this.waiting = true), 500);
	}

	mounted() {
		this.aiming = signals.showAiming.connect((document) => {
			if (document === this.document) (this.$refs.preview as GameplayPreview).aim();
		});
	}

	beforeDestroy() {
		this.aiming?.disconnect();
		window.clearTimeout(this.waitTimer);
	}

	@Watch('document.previewed')
	previewedChanged() {
		resolvePreviewed(this.document);
	}

	openSource() {
		const { path, partition, instance, variant } = this.asset.row.source!;
		showGameplay({ kind: 'weapon', path, partition, instance, variant });
	}

	duplicate() {
		signals.newWeapon.emit(this.asset.row);
	}

	open(part: WeaponPartId) {
		this.document.part = part;
		this.document.visits++;
		this.document.search = '';
		this.document.focus = '';
		this.$emit('inspect');
	}
}
</script>
<style lang="scss" scoped>
@import './controls';

.weapon-document {
	position: relative;
	display: flex;
	flex-direction: column;
	flex: 1 1 auto;
	min-height: 0;
	color: #d4d8dd;
}
.toolbar {
	flex: 0 0 36px;
	display: flex;
	align-items: center;
	padding: 0 8px;
	border-bottom: 1px solid #15181b;
}
.name {
	flex: 0 1 auto;
	min-width: 0;
	margin-right: 8px;
	font-size: 14px;
	color: #f2f6fb;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.link {
	color: #8d96a0;
	cursor: pointer;
}
.link:hover {
	color: #65b5ed;
}
.stock {
	margin-right: 8px;
	color: #f2b354;
}
.waiting {
	margin-right: 12px;
	color: #f2b354;
}
.toolbar > .button {
	margin-right: 4px;
}
.body {
	flex: 1 1 auto;
	display: flex;
	min-height: 0;
}
.parts {
	flex: 0 0 250px;
	padding: 4px 0;
	border-right: 1px solid #15181b;
	overflow-y: auto;
}
.part {
	display: flex;
	align-items: center;
	height: 28px;
	padding: 0 10px 0 6px;
	cursor: pointer;
}
.part:hover {
	background-color: #30353b;
}
.part.on {
	background-color: #2f4b63;
}
.part.top {
	margin-bottom: 4px;
	font-weight: 700;
	color: #f2f6fb;
}
.part.top .part-name {
	flex: 1 1 0;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
}
.dot {
	flex: 0 0 6px;
	height: 6px;
	margin-right: 8px;
	border-radius: 3px;
}
.dot.on {
	background-color: #65b5ed;
}
.part-name {
	flex: 1 0 auto;
	margin-right: 10px;
	white-space: nowrap;
}
.attention {
	flex: 0 0 auto;
	margin-right: 6px;
	color: #f2b354;
	font-weight: 700;
}
.part-value {
	flex: 0 1 auto;
	min-width: 0;
	color: #8d96a0;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.middle {
	flex: 1 1 auto;
	display: flex;
	flex-direction: column;
	min-width: 0;
}
.viewport {
	position: relative;
	flex: 1 1 auto;
	display: flex;
	flex-direction: column;
	min-height: 0;
}
.preview {
	flex: 1 1 auto;
	padding: 0 8px;
}
.lower {
	flex: 0 0 216px;
	border-top: 1px solid #15181b;
	overflow: hidden;
}
.chips {
	position: absolute;
	bottom: 8px;
	left: 16px;
	right: 16px;
	display: flex;
	pointer-events: none;
}
.chip {
	flex: 0 1 auto;
	display: flex;
	min-width: 0;
	margin-right: 6px;
	padding: 4px 8px;
	background-color: #332f27;
	border-radius: 3px;
	color: #f2b354;
	cursor: pointer;
	pointer-events: auto;
}
.chip-name {
	flex: 0 1 auto;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.cross {
	margin-left: 4px;
	color: #d4d8dd;
}
</style>
