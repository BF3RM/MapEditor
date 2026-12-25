<template>
	<div>
		<div v-if="!vehicle.upgrades.length" class="muted small">
			The {{ source.name }} has no upgrades. In the game only tanks, armored vehicles, attack helicopters and jets
			have them.
		</div>
		<template v-else>
			<div class="muted small">Players choose one of each group. Click one to forbid or allow it.</div>
			<div v-for="group in groups" :key="group.slot">
				<div class="section">{{ group.slot }}</div>
				<div
					v-for="item in group.items"
					:key="item.id"
					class="line upgrade"
					:title="item.summary"
					@click="toggleUpgrade(item)"
				>
					<div class="box" :class="{ on: item.allowed }"></div>
					<span class="name">{{ item.name }}</span>
					<span class="grow muted cut">{{ item.summary }}</span>
				</div>
			</div>
			<TakeFrom kind="upgrade" label="Take an upgrade from ..." />
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import TakeFrom from './TakeFrom.vue';
import { sourceOf, toggleUpgrade, vehicle } from './state';

@Component({ components: { TakeFrom } })
export default class VehicleUpgrades extends Vue {
	toggleUpgrade = toggleUpgrade;

	get vehicle() {
		return vehicle();
	}

	get source() {
		return sourceOf();
	}

	get groups() {
		const { upgrades } = vehicle();
		const slots = upgrades.map((item) => item.slot).filter((slot, i, all) => all.indexOf(slot) === i);
		return slots.map((slot) => ({ slot, items: upgrades.filter((item) => item.slot === slot) }));
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.upgrade {
	min-height: 24px;
	cursor: pointer;
}
.box {
	flex: 0 0 10px;
	height: 10px;
	margin-right: 8px;
	border: 1px solid #6b737c;
	border-radius: 2px;
}
.box.on {
	background-color: #65b5ed;
	border-color: #65b5ed;
}
.name {
	flex: 0 0 auto;
	margin-right: 10px;
}
</style>
