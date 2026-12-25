<template>
	<div class="backdrop" @mousedown.self="cancel">
		<div class="dialog">
			<div class="title">New vehicle</div>
			<div class="line">
				<div class="label">Name</div>
				<input ref="name" v-model="name" class="text-input grow" placeholder="Name of the new vehicle" />
			</div>
			<div class="line">
				<div class="label">Start from</div>
				<input v-model="filter" class="text-input grow" placeholder="Search every vehicle" />
			</div>
			<div class="sources">
				<div
					v-for="source in shown"
					:key="source.id"
					class="source"
					:class="{ on: source.id === selected }"
					@click="selected = source.id"
					@dblclick="create"
				>
					<div class="source-head">
						<strong>{{ filter ? source.name : source.template }}</strong>
						<span class="muted">{{ filter ? source.template : source.name }}</span>
					</div>
					<div class="muted">{{ source.summary }}</div>
				</div>
				<div v-for="other in others" :key="other" class="source missing">
					<div class="source-head">
						<strong>{{ other }}</strong>
						<span class="muted">Not in this prototype</span>
					</div>
				</div>
			</div>
			<div class="line footer">
				<div class="muted grow">
					Works right away with everything of the {{ source.name }}. The original stays as it is.
				</div>
				<div class="button" @click="cancel">Cancel</div>
				<div class="button primary" :class="{ off: !name.trim() }" @click="create">Create</div>
			</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import { otherVehicles, sources } from './data';
import { createVehicle, prototype } from './state';

@Component
export default class CreateVehicle extends Vue {
	name = '';
	filter = '';
	selected = 'growler';

	get source() {
		return sources.find((item) => item.id === this.selected)!;
	}

	get shown() {
		const text = this.filter.toLowerCase();
		return sources.filter((item) => (item.name + ' ' + item.template).toLowerCase().includes(text));
	}

	get others() {
		const text = this.filter.toLowerCase();
		return text ? otherVehicles.filter((name) => name.toLowerCase().includes(text)) : [];
	}

	mounted() {
		(this.$refs.name as HTMLInputElement).focus();
		window.addEventListener('keydown', this.key, true);
	}

	beforeDestroy() {
		window.removeEventListener('keydown', this.key, true);
	}

	// A click on a template takes the focus out of the dialog.
	key(event: KeyboardEvent) {
		if (event.key === 'Enter') this.create();
		else if (event.key === 'Escape') this.cancel();
		else return;
		event.stopImmediatePropagation();
	}

	create() {
		if (this.name.trim()) createVehicle(this.name.trim(), 'stock:' + this.selected);
	}

	cancel() {
		prototype.creating = false;
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.backdrop {
	position: absolute;
	top: 0;
	left: 0;
	width: 100%;
	height: 100%;
	display: flex;
	align-items: center;
	justify-content: center;
	background-color: rgba(16, 18, 21, 0.6);
	z-index: 20;
}
.dialog {
	width: 560px;
	max-width: 94%;
	max-height: 96%;
	padding: 16px;
	box-sizing: border-box;
	overflow-y: auto;
	background-color: #292d32;
	border: 1px solid #15181b;
	border-radius: 4px;
}
.title {
	margin-bottom: 12px;
	font-size: 15px;
	font-weight: 700;
	color: #f2f6fb;
}
.line {
	margin-bottom: 8px;
}
.label {
	flex: 0 0 80px;
}
.sources {
	height: 262px;
	margin: 0 0 12px 80px;
	overflow-y: auto;
}
.source {
	margin-bottom: 4px;
	padding: 8px 10px;
	background-color: #22262a;
	border: 1px solid #15181b;
	border-radius: 3px;
	line-height: 18px;
	cursor: pointer;
}
.source:hover,
.source.on {
	border-color: #65b5ed;
}
.source.on {
	background-color: #2f4b63;
}
.source.missing {
	opacity: 0.45;
	cursor: default;
}
.source-head {
	display: flex;
	justify-content: space-between;
}
.footer {
	margin: 0;
	line-height: 17px;
}
.footer .button {
	margin-left: 8px;
}
</style>
