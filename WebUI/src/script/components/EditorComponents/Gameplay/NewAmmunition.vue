<template>
	<div v-if="!making" class="line">
		<div class="button" :class="{ off: disabled }" @click="startMaking">New ammunition</div>
	</div>
	<div v-else class="make">
		<div class="line">
			<div class="label">Name</div>
			<input
				ref="name"
				v-model="name"
				class="text-input grow"
				@keydown.enter="create"
				@keydown.esc.stop="making = false"
			/>
		</div>
		<div
			v-for="kind in kinds"
			:key="kind.id"
			class="kind"
			:class="{ on: kindId === kind.id }"
			@click="kindId = kind.id"
		>
			<strong>{{ kind.label }}</strong>
			<div class="muted">{{ kind.summary }}</div>
		</div>
		<div v-if="kindId !== 'copy'" class="muted text">
			The {{ shooter }} gets the damage and flight of the new ammunition. To keep the present ones, choose the
			copy.
		</div>
		<div class="line">
			<div class="button" @click="making = false">Cancel</div>
			<div class="button primary" :class="{ off: !name.trim() || busy }" @click="create">Create and use</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { runOp } from '@/script/modules/Gameplay';
import { targetOf } from '@/script/modules/GameplayRecords';
import type { Owner } from '@/script/modules/GameplayRecords';

// Makes new ammunition, which the weapon or the gun then fires.
@Component
export default class NewAmmunition extends Vue {
	// The kind, the path and the record of the weapon or vehicle, for the server.
	@Prop({ required: true }) item!: { path: string; [key: string]: unknown };
	// The firing function that gets the round.
	@Prop({ required: true }) primary!: Owner;
	// What it fires now.
	@Prop({ default: '' }) roundName!: string;
	@Prop({ default: 'weapon' }) shooter!: string;
	@Prop({ default: false }) disabled!: boolean;

	making = false;
	busy = false;
	name = '';
	kindId = 'copy';

	get kinds() {
		return [
			{
				id: 'copy',
				label: 'Copy of ' + (this.roundName || 'this ammunition'),
				summary: 'To change some of its settings.'
			},
			{
				id: 'bullet',
				label: 'Bullet',
				summary: 'For what hits once, also when it is thrown.'
			},
			{ id: 'grenade', label: 'Grenade', summary: 'For what bounces until its fuse ends.' },
			{
				id: 'missile',
				label: 'Thrown or rocket',
				summary: 'For what explodes at its hit or has an engine.'
			}
		];
	}

	startMaking() {
		if (this.disabled) return;
		this.making = true;
		this.name = '';
		this.$nextTick(() => (this.$refs.name as HTMLInputElement).focus());
	}

	async create() {
		const name = this.name.trim();
		if (!name || this.busy) return;
		this.busy = true;
		try {
			await runOp('Create ' + name, 'createAmmunition', {
				...this.item,
				name,
				type: this.kindId,
				shot: targetOf(this.primary, '')
			});
			this.making = false;
		} catch {
			// The document shows it.
		} finally {
			this.busy = false;
		}
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

.line {
	display: flex;
	align-items: center;
	min-height: 28px;
	margin: 4px 0;
}
.line .button {
	margin-right: 6px;
}
@include label;
@include text;
.make {
	margin: 6px 0;
	padding: 8px;
	background-color: #22262a;
	border-radius: 3px;
}
.kind {
	margin-top: 6px;
	padding: 6px 8px;
	border: 1px solid #3b4148;
	border-radius: 3px;
	line-height: 17px;
	cursor: pointer;
}
.kind:hover,
.kind.on {
	border-color: #65b5ed;
}
.kind.on {
	background-color: #29394a;
}
</style>
