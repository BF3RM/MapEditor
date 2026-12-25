<template>
	<div>
		<div class="line">
			<div class="button" :class="{ on: open, off: full }" @click="full || toggle()">{{ label }}</div>
		</div>
		<div v-if="full" class="muted small">{{ full }}</div>
		<div v-if="open && !full" class="offers">
			<input
				ref="search"
				v-model="search"
				class="text-input"
				placeholder="Search"
				@keydown.esc.stop="open = false"
			/>
			<div class="list">
				<div
					v-for="offer in shown"
					:key="offer.id"
					class="offer"
					:class="{ off: offer.blocked }"
					@click="take(offer)"
				>
					<div class="head">
						<strong class="cut">{{ offer.name }}</strong>
						<span class="muted cut from">{{ offer.from }}</span>
					</div>
					<div class="muted">{{ offer.blocked || offer.summary }}</div>
				</div>
				<div v-if="!shown.length" class="muted">Nothing matches "{{ search }}".</div>
			</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import type { MountedGun } from './data';
import { offers } from './state';
import type { Offer, Taking } from './state';

// The one way to bring a part of another vehicle: a gun, wheels, a seat, handling, damage, an upgrade or sounds.
@Component
export default class TakeFrom extends Vue {
	@Prop({ required: true }) kind!: Taking;
	@Prop({ default: 'Take from ...' }) label!: string;
	@Prop({ default: undefined }) gun!: MountedGun | undefined;

	open = false;
	search = '';

	// Said before the click when nothing in the list can be taken.
	get full() {
		const all = offers(this.kind, this.gun);
		return all.length && all.every((offer) => offer.blocked) ? all[0].blocked : '';
	}

	get shown() {
		const text = this.search.toLowerCase();
		return offers(this.kind, this.gun).filter((offer) =>
			(offer.name + ' ' + offer.from + ' ' + offer.summary).toLowerCase().includes(text)
		);
	}

	toggle() {
		this.open = !this.open;
		this.search = '';
		if (this.open) this.$nextTick(() => (this.$refs.search as HTMLInputElement).focus());
	}

	take(offer: Offer) {
		if (offer.blocked) return;
		this.open = false;
		offer.take();
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.offers {
	margin: 4px 0 8px;
	padding: 6px;
	background-color: #22262a;
	border-radius: 3px;
}
.text-input {
	width: 100%;
	box-sizing: border-box;
}
.list {
	max-height: 250px;
	margin-top: 6px;
	overflow-y: auto;
}
.offer {
	padding: 5px 6px;
	border-radius: 3px;
	line-height: 17px;
	cursor: pointer;
}
.offer:hover {
	background-color: #2f4b63;
}
.offer.off {
	opacity: 0.55;
	cursor: default;
}
.head {
	display: flex;
	justify-content: space-between;
}
.head strong {
	flex: 0 1 auto;
}
.from {
	margin-left: 8px;
}
</style>
