<template>
	<div>
		<div class="line">
			<div class="label">Name</div>
			<TextInput class="text-input grow" :value="text.name || row.name" @commit="rename" />
		</div>
		<FilePicker
			label="Picture"
			folder="images"
			:current="pictureName"
			:value="text.image ? '' : text.picture ? text.picture.instance : 'source'"
			:before="[{ key: 'source', label: original }]"
			:after="pictures"
			@input="setPicture"
			@file="setText({ picture: undefined, image: $event }, 'Picture')"
		/>
		<div v-if="text.image" class="muted small">
			The built mod shows this file, best with 256 x 64 pixels. Here you see the picture of the original.
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import FilePicker from '@/script/components/EditorComponents/Weapon/AuthorFilePicker.vue';
import TextInput from '@/script/components/widgets/TextInput.vue';
import { loadCatalog, recordOfRow } from '@/script/modules/Gameplay';
import type { GameplayRow } from '@/script/modules/Gameplay';
import { isDriven } from '@/script/modules/VehicleModel';
import { gameTextOf, setGameText } from '@/script/modules/VehiclePlaces';
import type { GameText } from '@/script/modules/VehiclePlaces';

// The name and the picture that the game shows for a new vehicle.
@Component({ components: { FilePicker, TextInput } })
export default class VehicleGameText extends Vue {
	@Prop({ required: true }) row!: GameplayRow;

	vehicles: GameplayRow[] = [];
	original = 'Same as the original';

	get text() {
		return gameTextOf(this.row);
	}

	get pictures() {
		return this.vehicles.map(({ instance, name }) => ({ key: instance, label: name }));
	}

	get pictureName() {
		const { picture, image } = this.text;
		if (image) return typeof image === 'string' ? image : image.name;
		return this.pictures.find(({ key }) => key === picture?.instance)?.label || this.original;
	}

	created() {
		// Without the list the author can still choose a file.
		loadCatalog('vehicle').then(
			({ rows }) => (this.vehicles = rows.filter((row) => row.origin !== 'project' && isDriven(row))),
			() => undefined
		);
	}

	setText(text: GameText, name: string) {
		setGameText(this.row, text, name);
	}

	rename(name: string) {
		this.setText({ name: name === this.row.name ? '' : name }, 'Name');
	}

	setPicture(key: string) {
		const vehicle = this.vehicles.find(({ instance }) => instance === key);
		this.setText({ picture: vehicle && recordOfRow(vehicle), image: undefined }, 'Picture');
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.label {
	flex: 0 0 90px;
}
</style>
