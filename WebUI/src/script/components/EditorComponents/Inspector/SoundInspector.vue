<template>
	<div v-if="outputs.length" class="sound-inspector">
		<div class="sound-name">{{ name }}</div>
		<div v-for="row in rows" :key="row.what" class="sound-row" :title="row.help">
			<span class="sound-label">{{ row.label }}</span>
			<input
				class="sound-input"
				:value="row.value"
				@keydown.enter="$event.target.blur()"
				@blur="onChange(row.what, row.value, $event)"
			/>
			<span class="sound-unit">{{ row.unit }}</span>
		</div>
	</div>
</template>

<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import Instance from '@/script/types/ebx/Instance';
import Reference from '@/script/types/ebx/Reference';
import { getFilename } from '@/script/modules/Utils';
import { soundChanges, soundOutputs, soundValues, SoundValue } from '@/script/modules/SoundFields';

const ZERO_GUID = '00000000-0000-0000-0000-000000000000';

/** Volume, radius and fade of one sound of the selected object. Emits the changes of an input as one list. */
@Component
export default class SoundInspector extends Vue {
	/** Path of the sound field under `object` or `objects`. */
	@Prop({ required: true }) path: string[];
	@Prop({ required: true }) reference: Reference;
	/** The changes of the object, from the sound field on. */
	@Prop() overrides: any;

	name = '';
	/** Path of the sound patch from the sound field on: a configured sound points at its patch. */
	patchPath: string[] = [];
	outputs: { path: string[]; node: any }[] = [];

	mounted() {
		this.load();
	}

	@Watch('target')
	async load() {
		const target = this.target;
		this.outputs = [];
		try {
			const { instances, instance, name } = await this.find(target.partitionGuid, target.instanceGuid);
			let patch = instance;
			let all = instances;
			const path: string[] = [];
			if (patch && patch.typeName === 'SoundPatchConfigurationAsset' && patch.fields.sound.value) {
				const next = patch.fields.sound.value;
				const found = await this.find(next.partitionGuid.toString(), next.instanceGuid.toString());
				patch = found.instance;
				all = found.instances;
				path.push('sound');
			}
			if (target !== this.target) return;
			this.name = getFilename(name);
			this.patchPath = path;
			this.outputs = soundOutputs(patch, (ref: any) => all[String(ref.instanceGuid).toLowerCase()]);
		} catch (e) {
			console.warn('Sound ' + target.instanceGuid + ' cannot be read', e);
		}
	}

	private async find(partitionGuid: string, instanceGuid: string) {
		const guid = partitionGuid === ZERO_GUID ? instanceGuid : partitionGuid;
		const ref = new Reference(guid, instanceGuid);
		const partition =
			window.editor.fbdMan.getPartition(ref.partitionGuid) ||
			window.editor.fbdMan.registerPartition(guid, ref.partitionGuid, instanceGuid);
		await partition.data;
		const instances: { [guid: string]: Instance } = partition.instances;
		return { instances, instance: instances[instanceGuid.toLowerCase()], name: partition.name };
	}

	/** The sound that plays: another one when the object has a change that points at it. */
	get target(): { partitionGuid: string; instanceGuid: string } {
		const { partitionGuid, instanceGuid } = (this.overrides && this.overrides.__ref) || this.reference;
		return { partitionGuid: String(partitionGuid), instanceGuid: String(instanceGuid) };
	}

	get rows() {
		const own = this.patchPath.reduce((node, field) => node && node[field], this.overrides);
		const { volume, radius, fade } = soundValues(this.outputs, own);
		const round = (value: number) => Math.round(value * 100) / 100;
		const rows: { what: SoundValue; label: string; unit: string; value: number; help: string }[] = [
			{
				what: 'volume',
				label: 'Volume',
				unit: 'dB',
				value: round(volume),
				help: 'Louder (above 0) or softer (below 0) than the sound is by itself. 6 dB is about twice the level.'
			},
			{
				what: 'radius',
				label: 'Radius',
				unit: 'm',
				value: round(radius),
				help: 'The sound has its full volume up to this distance.'
			}
		];
		if (fade !== null) {
			rows.push({
				what: 'fade',
				label: 'Fade',
				unit: 'm',
				value: round(fade),
				help: 'From the radius on, the sound gets softer over this distance.'
			});
		}
		return rows;
	}

	onChange(what: SoundValue, shown: number, event: FocusEvent) {
		const input = event.target as HTMLInputElement;
		const value = Number(input.value.replace(',', '.'));
		const valid = input.value.trim() !== '' && isFinite(value) && (what === 'volume' || value >= 0);
		if (!valid || (what === 'fade' && value === 0)) {
			input.value = String(shown);
		} else if (value !== shown) {
			this.$emit('input', soundChanges([...this.path, ...this.patchPath], this.outputs, what, value));
		}
	}
}
</script>

<style lang="scss" scoped>
.sound-inspector {
	margin: 4px 0 8px;
	font-size: 12px;
	color: #dfe4ea;
}

.sound-name {
	margin-bottom: 4px;
	color: #8da1b6;
}

.sound-row {
	display: flex;
	flex-direction: row;
	align-items: center;
	margin-bottom: 4px;
}

.sound-label {
	flex: 0 0 60px;
}

.sound-input {
	flex: 1 1 auto;
	min-width: 0;
}

.sound-unit {
	flex: 0 0 24px;
	margin-left: 6px;
	color: #8da1b6;
}
</style>
