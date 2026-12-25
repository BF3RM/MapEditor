<template>
	<VehicleUpgrade v-if="open" :key="openId" :document="document" :upgrade="open" @close="openId = 0" />
	<div v-else-if="making">
		<div class="line">
			<div class="link" @click="making = null">All upgrades</div>
		</div>
		<div class="line">
			<div class="label">Name</div>
			<input ref="name" v-model="making.name" class="text-input grow" @keydown.enter="create" />
		</div>
		<div class="line">
			<div class="label">Group</div>
			<SelectMenu
				class="grow"
				:value="making.group"
				:options="groupOptions"
				@input="Object.assign(making, { group: $event, copyOf: '' })"
			/>
		</div>
		<div class="line">
			<div class="label">Start from</div>
			<SelectMenu v-model="making.copyOf" class="grow" :options="starts" />
		</div>
		<div class="line">
			<div class="button" :class="{ off: busy || !making.name.trim() }" @click="create">Add</div>
		</div>
		<div class="section">Or take one from another vehicle</div>
		<VehicleUpgradePicker :row="row" :busy="busy" @pick="take" />
	</div>
	<div v-else>
		<div v-if="error" class="note">Could not read the upgrades: {{ error }}</div>
		<div v-else-if="!upgrades" class="muted small">Reading the upgrades ...</div>
		<template v-else>
			<div v-if="!groups.length" class="muted small">
				This vehicle has no upgrades. With the first one, players can choose upgrades for it.
			</div>
			<div v-else class="muted small">
				Players choose one of each group when they spawn. The ticked ones are allowed.
			</div>
			<div v-for="group in groups" :key="group.index">
				<div class="section">{{ group.name }}</div>
				<div v-if="!listed(group).length" class="muted small">Nothing yet.</div>
				<div
					v-for="upgrade in listed(group)"
					:key="upgrade.unlock.instance"
					class="item"
					:title="upgrade.assetName || upgrade.name"
					@click="openId = upgrade.identifier"
				>
					<div
						class="box"
						:class="{ on: upgrade.choice !== 'off' }"
						:title="upgrade.choice === 'off' ? 'Allow it' : 'Forbid it'"
						@click.stop="toggle(upgrade)"
					></div>
					<span class="cut name">{{ upgrade.name }}</span>
					<span class="grow muted cut about">{{ about(upgrade) }}</span>
					<span
						v-if="upgrade.choice !== 'always'"
						class="link show"
						:class="{ lit: isInPlay(document, upgrade) }"
						title="You have it when you press Play here"
						@click.stop="useInPlay(document, upgrade)"
						>{{ isInPlay(document, upgrade) ? 'In Play' : 'Use in Play' }}</span
					>
				</div>
			</div>
			<div class="line buttons">
				<div class="button" @click="start">Add an upgrade</div>
				<div v-if="allowed.length" class="button" :class="{ off: busy }" @click="turnOff">Turn off all</div>
			</div>
			<template v-if="startGroups.length">
				<div class="section">Players who never chose get</div>
				<div v-for="group in startGroups" :key="group.index" class="line">
					<div class="label">{{ group.name }}</div>
					<SelectMenu
						class="grow"
						:value="choices(group)[0].unlock.instance"
						:options="choices(group).map(optionOf)"
						@input="setFirst"
					/>
				</div>
			</template>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import type { SelectOption } from '@/script/components/widgets/SelectMenu.vue';
import { recordKey } from '@/script/modules/Gameplay';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import {
	allowedUpgrades,
	describeUpgrade,
	groupKind,
	groupName,
	isInPlay,
	newGroups,
	runUpgradeOp,
	useInPlay,
	upgradesOf,
	vehicleUpgrades
} from '@/script/modules/VehicleUpgrades';
import type { OtherUpgrade, Upgrade, UpgradeGroup } from '@/script/modules/VehicleUpgrades';
import VehicleUpgrade from './VehicleUpgrade.vue';
import VehicleUpgradePicker from './VehicleUpgradePicker.vue';

// The upgrades that players can choose for the vehicle, and one of them opened.
@Component({ components: { SelectMenu, VehicleUpgrade, VehicleUpgradePicker } })
export default class VehicleUpgrades extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;

	isInPlay = isInPlay;
	useInPlay = useInPlay;
	openId = 0;
	making: { name: string; group: number; copyOf: string } | null = null;
	busy = false;

	get row() {
		return this.document.asset.row;
	}

	get upgrades() {
		return upgradesOf(this.row);
	}

	get error() {
		return vehicleUpgrades.errors[recordKey(this.row)];
	}

	get groups() {
		return this.upgrades?.groups || [];
	}

	get allowed() {
		return allowedUpgrades(this.row);
	}

	get all() {
		return this.groups.flatMap(({ upgrades }) => upgrades);
	}

	get open() {
		return this.all.find(({ identifier }) => identifier === this.openId);
	}

	get startGroups() {
		return this.groups.filter((group) => this.choices(group).length > 1);
	}

	get groupOptions(): SelectOption[] {
		if (!this.groups.length) return newGroups.map((name, i) => ({ value: i + 1, label: groupName(name) }));
		return this.groups.map(({ index, name }) => ({ value: index, label: name }));
	}

	get starts(): SelectOption[] {
		const group = this.groups.find(({ index }) => index === this.making!.group);
		return [{ value: '', label: 'Nothing' }].concat(group ? this.listed(group).map(this.optionOf) : []);
	}

	listed(group: UpgradeGroup) {
		return group.upgrades.filter(({ isNothing }) => !isNothing);
	}

	choices(group: UpgradeGroup) {
		return group.upgrades.filter(({ choice }) => choice === 'on');
	}

	optionOf({ unlock, name, isNothing }: Upgrade) {
		return { value: unlock.instance, label: isNothing ? 'Nothing' : name };
	}

	about(upgrade: Upgrade) {
		const text = describeUpgrade(this.document.model!, upgrade);
		if (upgrade.choice !== 'always') return text;
		return text ? 'Every player has it. ' + text : 'Every player has it';
	}

	// The first change of a copied vehicle gives its new upgrades identifiers of their own.
	@Watch('all')
	keepOpen(now: Upgrade[], before: Upgrade[]) {
		const index = before.findIndex(({ identifier }) => identifier === this.openId);
		if (index >= 0 && !this.open && now.length === before.length) this.openId = now[index].identifier;
	}

	async run(name: string, op: string, args: Record<string, unknown> = {}) {
		if (this.busy) return null;
		this.busy = true;
		const reply = await runUpgradeOp(this.document, name, op, args);
		this.busy = false;
		return reply;
	}

	toggle({ unlock, name, choice }: Upgrade) {
		const isOff = choice === 'off';
		return this.run((isOff ? 'Allow ' : 'Forbid ') + name, 'chooseUpgrade', {
			unlock,
			choice: isOff ? 'on' : 'off'
		});
	}

	turnOff() {
		return this.run('Turn off all upgrades', 'turnOffUpgrades');
	}

	setFirst(instance: string) {
		const upgrade = this.all.find(({ unlock }) => unlock.instance === instance)!;
		return this.run('Start with ' + this.optionOf(upgrade).label, 'firstUpgrade', { unlock: upgrade.unlock });
	}

	start() {
		this.making = { name: '', group: 1, copyOf: '' };
		this.$nextTick(() => (this.$refs.name as HTMLInputElement).focus());
	}

	create() {
		const { name, group, copyOf } = this.making!;
		const source = this.groups[group - 1]?.upgrades.find(({ unlock }) => unlock.instance === copyOf);
		if (name.trim()) this.add({ name: name.trim(), group, copyOf: source?.unlock });
	}

	take({ name, group, unlock, vehicle }: OtherUpgrade) {
		const names = this.all.map((upgrade) => upgrade.name.toLowerCase());
		let free = name;
		for (let i = 2; names.includes(free.toLowerCase()); i++) free = `${name} ${i}`;
		const groups = this.groups.length ? this.groups.map(({ id }) => id) : newGroups;
		const index = groups.findIndex((id) => groupKind(id) === groupKind(group));
		this.add({ name: free, group: Math.max(index, 0) + 1, copyOf: unlock, from: vehicle });
	}

	async add(args: { name: string; [key: string]: unknown }) {
		const reply = await this.run('Add ' + args.name, 'createUpgrade', args);
		if (!reply) return;
		this.making = null;
		this.openId = reply.identifier!;
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.label {
	flex: 0 0 90px;
}
.name {
	flex: 0 0 auto;
	max-width: 60%;
}
.about {
	margin-left: 10px;
}
.show {
	flex: 0 0 auto;
	margin-left: 10px;
	visibility: hidden;
}
.item:hover .show,
.show.lit {
	visibility: visible;
}
.buttons {
	margin-top: 8px;
}
</style>
