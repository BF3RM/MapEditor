<template>
	<div v-if="items.length">
		<div class="section">Not used yet</div>
		<div v-for="item in items" :key="item.id" class="line">
			<div class="label" :title="item.name">
				{{ item.name }}
				<span v-if="item.perspective" class="muted">{{ item.perspective }} person</span>
			</div>
			<SelectMenu class="grow" placeholder="Use as..." :options="uses" @input="use(item, $event)" />
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import type { Clip, ModelAsset, ModelUse } from './data';
import { currentAmmo, setModel, setMotion, startAttachment, unusedClips, unusedModels, weapon } from './state';

// What Blender sent that this weapon does not use.
@Component({ components: { SelectMenu } })
export default class UnusedAssets extends Vue {
	@Prop({ required: true }) kind!: 'model' | 'motion';

	get items() {
		return this.kind === 'model' ? unusedModels() : unusedClips();
	}

	get uses() {
		if (this.kind === 'motion') {
			return weapon().source.motions.map((item) => ({ value: item.action, label: item.action }));
		}
		return [
			{ value: 'held', label: 'Held model' },
			{ value: 'aiming', label: 'Model while aiming' },
			{ value: 'others', label: 'Model seen by others' },
			{ value: 'projectile', label: 'Projectile of ' + currentAmmo().name },
			{ value: 'attachment', label: 'New attachment' }
		];
	}

	use(item: ModelAsset | Clip, use: string) {
		if ('perspective' in item) setMotion(item.perspective, use, item.id);
		else if (use === 'attachment') startAttachment(item.name, item.id);
		else setModel(use as ModelUse, item.id);
	}
}
</script>
<style lang="scss" scoped>
.section {
	margin: 8px 0 2px;
	font-weight: 700;
}
.line {
	display: flex;
	align-items: center;
	min-height: 28px;
}
.label {
	flex: 0 0 40%;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.muted {
	margin-left: 4px;
	color: #abb3bd;
}
.grow {
	flex: 1 1 auto;
	min-width: 0;
}
</style>
