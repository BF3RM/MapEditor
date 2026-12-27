<template>
	<div>
		<div v-if="press" class="sentence">{{ press }}</div>

		<template v-if="part === 'firing'">
			<WeaponFieldRow :document="document" :field="modeField" />
			<div v-if="otherModes.length" class="line top">
				<div class="label">Player can switch to</div>
				<div class="modes">
					<div
						v-for="mode in otherModes"
						:key="mode.value"
						class="check"
						:class="{ on: selectable.includes(mode.value) }"
						@click="toggleMode(mode.value)"
					>
						<div class="box"></div>
						{{ mode.label }}
					</div>
				</div>
			</div>
		</template>

		<div v-if="part === 'aiming'" class="line">
			<div class="label">Can aim</div>
			<div v-if="canSwitchAiming" class="check" :class="{ on: aims }" @click="toggleAiming">
				<div class="box"></div>
				{{ aims ? 'Yes' : 'No' }}
			</div>
			<div v-else class="muted">No. The weapon it was made from can't aim either.</div>
		</div>

		<WeaponFieldRow v-for="field in fields" :key="field.id" :document="document" :field="field" />

		<WeaponOwnAmmunition v-if="part === 'weapon'" :document="document" />

		<template v-if="part === 'handling' && document.model.sway">
			<div class="section">Recoil and spread by stance</div>
			<div class="line wraps">
				<div
					v-for="item in stances"
					:key="item.value"
					class="button choice"
					:class="{ on: stance === item.value }"
					@click="stance = item.value"
				>
					{{ item.label }}
				</div>
				<div class="button choice" :class="{ on: stanceAimed }" @click="stanceAimed = !stanceAimed">Aiming</div>
			</div>
			<WeaponFieldRow v-for="field in stanceRows" :key="field.id" :document="document" :field="field" />
		</template>

		<div class="section link" @click="showMore = !showMore">
			{{ showMore ? 'Fewer settings' : 'More settings' }}
		</div>
		<template v-if="showMore">
			<WeaponFieldRow v-for="field in unused" :key="field.id" :document="document" :field="field" />
			<WeaponDetails
				:asset="document.asset"
				:visible="visible"
				:focus="document.focus"
				:part="part"
				:hidden="hidden"
			/>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import WeaponDetails from '@/script/components/EditorComponents/WeaponDetails.vue';
import { changeFor } from '@/script/modules/Gameplay';
import { currentValue, fieldAt, restoreField, targetOf } from '@/script/modules/GameplayRecords';
import type { RefValue } from '@/script/modules/GameplayRecords';
import { fireModes } from '@/script/modules/GunTiming';
import { editWeapon } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { describePress, modeOptions } from '@/script/modules/GunFields';
import {
	fieldNumber,
	fieldsOf,
	isUsed,
	namedKeys,
	stanceFields,
	weaponField,
	weaponValues,
	zoomLevelCount
} from '@/script/modules/WeaponFields';
import type { Stance } from '@/script/modules/WeaponFields';
import WeaponFieldRow from './WeaponFieldRow.vue';
import WeaponOwnAmmunition from './WeaponOwnAmmunition.vue';

const modeList = 'FireLogic.FireLogicTypeArray';

// The settings of the weapon itself and of its firing, reload, aiming and handling parts.
@Component({ components: { WeaponDetails, WeaponFieldRow, WeaponOwnAmmunition } })
export default class WeaponSettings extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) visible!: boolean;

	showMore = false;
	stance: Stance = 'Stand';
	stanceAimed = false;
	stances: { value: Stance; label: string }[] = [
		{ value: 'Stand', label: 'Standing' },
		{ value: 'Crouch', label: 'Crouched' },
		{ value: 'Prone', label: 'Prone' }
	];
	modeField = weaponField('mode');

	get part() {
		return this.document.part;
	}

	get press() {
		const shown = this.document.model!.primary && (this.part === 'weapon' || this.part === 'firing');
		return shown ? describePress(weaponValues(this.document)) : '';
	}

	get allFields() {
		return fieldsOf(this.document, this.part);
	}

	get fields() {
		return this.allFields.filter(
			(field) => isUsed(this.document, field) && !(this.part === 'firing' && field.id === 'mode')
		);
	}

	get unused() {
		return this.part === 'weapon' ? [] : this.allFields.filter((field) => !isUsed(this.document, field));
	}

	get hidden() {
		return namedKeys(this.document);
	}

	get stanceRows() {
		return stanceFields(this.stance, this.stanceAimed);
	}

	// The modes after the default one, as the game reads them.
	get selectable(): number[] {
		const modes = currentValue(this.document.model!.primary!, modeList);
		return Array.isArray(modes) ? modes.map(Number) : [];
	}

	get otherModes() {
		const { primary } = this.document.model!;
		if (!primary || !fieldAt(primary.instance, modeList)) return [];
		const current = fieldNumber(this.document, 'mode');
		if (current === fireModes.detonated) return [];
		return modeOptions.filter((mode) => mode.value !== current && mode.value !== fireModes.detonated);
	}

	toggleMode(mode: number) {
		const modes = this.selectable.includes(mode)
			? this.selectable.filter((item) => item !== mode)
			: this.selectable.concat(mode);
		editWeapon(this.document, this.document.model!.primary!, modeList, modes, 'Fire modes');
	}

	get aims() {
		return zoomLevelCount(this.document) > 1;
	}

	get zoomLevelsChanged() {
		const { aiming } = this.document.model!;
		return !!aiming && !!changeFor(targetOf(aiming, 'ZoomLevels'));
	}

	get canSwitchAiming() {
		return this.document.model!.zoomLevels.length > 1 || this.zoomLevelsChanged;
	}

	// A weapon aims when its aiming record has more levels than the one from the hip.
	toggleAiming() {
		const aiming = this.document.model!.aiming!;
		if (!this.aims) {
			restoreField(aiming, 'ZoomLevels', 'Can aim');
			return;
		}
		const hip = currentValue(aiming, 'ZoomLevels[0]') as RefValue;
		editWeapon(this.document, aiming, 'ZoomLevels', [hip], 'Can aim');
	}

	@Watch('part')
	partChanged() {
		this.showMore = false;
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

.sentence {
	margin-bottom: 8px;
	padding: 8px;
	background-color: #22262a;
	border-radius: 3px;
	line-height: 18px;
}
@include line;
.line.top {
	align-items: flex-start;
}
.line.top .label {
	line-height: 28px;
}
@include label;
.section {
	margin: 10px 0 4px;
	font-weight: 700;
}
@include link;
@include link-hover;
.choice {
	margin-right: 4px;
}
.modes {
	flex: 1 1 0;
	padding: 4px 0;
}
.check {
	display: flex;
	align-items: center;
	height: 22px;
	cursor: pointer;
}
.box {
	flex: 0 0 10px;
	height: 10px;
	margin-right: 6px;
	border: 1px solid #6b737c;
	border-radius: 2px;
}
@include check-on;
</style>
