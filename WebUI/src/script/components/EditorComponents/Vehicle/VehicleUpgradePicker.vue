<template>
	<div>
		<Search v-model="search" title="Search by upgrade or vehicle" />
		<div v-if="error" class="note">{{ error }}</div>
		<div v-else-if="!rows" class="muted small">Reading the list ...</div>
		<div v-else-if="!found.length" class="muted small">Nothing matches "{{ search }}".</div>
		<div
			v-for="row in found"
			:key="row.unlock.instance"
			class="item"
			:class="{ off: busy || row.why }"
			:title="row.why || row.assetName"
			@click="pick(row)"
		>
			<span class="cut">{{ row.name }}</span>
			<span class="grow muted cut from">{{ groupName(row.group) }}, {{ row.vehicle.name }}</span>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import Search from '@/script/components/widgets/Search.vue';
import { request, vehicleArgs } from '@/script/modules/Gameplay';
import type { GameplayRow } from '@/script/modules/Gameplay';
import { errorText, matcher } from '@/script/modules/Utils';
import { groupName } from '@/script/modules/VehicleUpgrades';
import type { OtherUpgrade } from '@/script/modules/VehicleUpgrades';
import { asList } from '@/script/modules/VEXT';

// The upgrades of the other vehicles of the level, with a search. The ones that this vehicle cannot have say why.
@Component({ components: { Search } })
export default class VehicleUpgradePicker extends Vue {
	@Prop({ required: true }) row!: GameplayRow;
	@Prop({ default: false }) busy!: boolean;

	groupName = groupName;
	search = '';
	rows: readonly OtherUpgrade[] | null = null;
	error = '';

	get found() {
		const matches = matcher(this.search);
		return (this.rows || []).filter(({ name, assetName, group, vehicle }) =>
			matches([name, assetName, groupName(group), vehicle.name].join(' '))
		);
	}

	pick(row: OtherUpgrade) {
		if (!row.why && !this.busy) this.$emit('pick', row);
	}

	async created() {
		try {
			const reply = await request('otherUpgrades', vehicleArgs(this.row));
			const rows = asList<OtherUpgrade>(reply.upgrades);
			const rank = ({ why }: OtherUpgrade) => (why ? 1 : 0);
			this.rows = Object.freeze(rows.sort((a, b) => rank(a) - rank(b) || a.name.localeCompare(b.name)));
		} catch (error) {
			this.error = 'Could not read the upgrades: ' + errorText(error);
		}
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.from {
	margin-left: 10px;
	text-align: right;
}
.off {
	opacity: 0.45;
	cursor: default;
}
</style>
