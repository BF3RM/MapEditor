<template>
	<div>
		<div v-for="job in jobs" :key="job" class="line">
			<div class="label" :title="jobHints[job]">{{ jobNames[job] }}</div>
			<SelectMenu
				class="grow"
				:value="vehicle.models[job] || ''"
				:options="options(job)"
				@input="setModel(job, $event)"
			/>
		</div>

		<template v-if="unused.length">
			<div class="section">Not used yet</div>
			<div class="note">{{ attention('model') }}</div>
			<div v-for="model in unused" :key="model.id" class="line">
				<div class="label" :title="model.file">{{ model.name }}</div>
				<SelectMenu
					class="grow"
					value=""
					:options="uses()"
					placeholder="Use as"
					@input="setModel($event, model.id)"
				/>
			</div>
		</template>

		<template v-if="!vehicle.models.body && source.details.length">
			<div class="section">Small parts of the {{ source.name }}</div>
			<div v-for="name in source.details" :key="name" class="line check" @click="toggleDetail(name)">
				<div class="box" :class="{ on: !vehicle.hidden.includes(name) }"></div>
				{{ name }}
			</div>
		</template>

		<div class="section">Pretend to send from Blender</div>
		<div class="line wrap">
			<div v-for="item in samples" :key="item.label" class="button" @click="send(item)">
				{{ item.label }}{{ sent(item) ? ' again' : '' }}
			</div>
		</div>
		<div v-for="note in remarks" :key="note.text" class="muted small">{{ note.text }}</div>
	</div>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import { blenderSamples, jobNames } from './data';
import type { BlenderFile, BlenderModel, Job } from './data';
import {
	allModels,
	attention,
	notesFor,
	prototype,
	receive,
	setModel,
	sourceOf,
	toggleDetail,
	unusedModels,
	vehicle
} from './state';

const fromBody: Partial<Record<Job, string>> = {
	wreck: 'The body, burnt',
	collision: 'Made from the body',
	inside: 'The body'
};

@Component({ components: { SelectMenu } })
export default class VehicleModel extends Vue {
	prototype = prototype;
	jobNames = jobNames;
	jobHints: Partial<Record<Job, string>> = {
		inside: 'What the people in the vehicle see around them',
		collision: 'The simple shape that touches the world and stops bullets',
		wreck: 'What is left after it was destroyed'
	};
	samples = blenderSamples;
	attention = attention;
	setModel = setModel;
	toggleDetail = toggleDetail;

	get vehicle() {
		return vehicle();
	}

	get source() {
		return sourceOf();
	}

	get jobs() {
		const { jobs } = sourceOf();
		return this.vehicle.models.moving ? jobs.concat('moving') : jobs;
	}

	get unused() {
		return unusedModels();
	}

	get remarks() {
		return notesFor('model').filter((note) => !note.fix);
	}

	options(job: Job) {
		const own = this.vehicle.models.body && fromBody[job];
		const options = [{ value: '', label: job === 'moving' ? 'None' : own || this.source.name + ' (original)' }];
		if (job !== 'body' && job !== 'wreck' && job !== 'collision' && job !== 'moving')
			options.push({ value: 'none', label: 'None' });
		const fits = (item: BlenderModel) => (item.id.startsWith('game/') ? job === 'wheels' : true);
		return options.concat(
			allModels()
				.filter(fits)
				.map((item) => ({ value: item.id, label: item.name }))
		);
	}

	uses() {
		const jobs = this.jobs.map((job) => ({ value: job as string, label: jobNames[job] }));
		return this.vehicle.models.moving ? jobs : jobs.concat({ value: 'moving', label: jobNames.moving });
	}

	sent(sample: { versions: BlenderFile[] }) {
		return this.vehicle.files.some((file) => file.name === sample.versions[0].name);
	}

	send(sample: { versions: BlenderFile[] }) {
		receive(sample.versions[this.sent(sample) ? sample.versions.length - 1 : 0]);
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.check {
	min-height: 24px;
	cursor: pointer;
}
.box {
	width: 10px;
	height: 10px;
	margin-right: 8px;
	border: 1px solid #6b737c;
	border-radius: 2px;
}
.box.on {
	background-color: #65b5ed;
	border-color: #65b5ed;
}
</style>
