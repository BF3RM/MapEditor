<template>
	<div v-if="arrival" class="arrival" :class="{ failed: arrival.errors.length }">
		<div class="grow text">
			<div v-if="arrival.building">
				Building what Blender sent. The weapon keeps its last version until it is ready.
			</div>
			<div v-else-if="text" :title="names">{{ text }}</div>
			<div class="messages" :class="{ all: showAll, cut: errors.length > 1 && !showAll }">
				<div v-for="(error, i) in showAll ? errors : errors.slice(0, 3)" :key="i" :title="error">
					{{ error }}
				</div>
				<template v-if="showAll">
					<div v-for="remark in arrival.remarks" :key="remark" class="muted">{{ remark }}</div>
				</template>
			</div>
		</div>
		<div v-if="errors.length > 1 || arrival.remarks.length" class="link" @click="showAll = !showAll">
			{{ showAll ? 'Show less' : plural(errors.length + arrival.remarks.length, 'message') }}
		</div>
		<div v-if="unusedPart" class="button" @click="document.part = unusedPart">Choose a use</div>
		<div
			v-if="arrival.command"
			class="button"
			:class="{ off: !canUndo }"
			:title="canUndo ? 'Take back what arrived' : 'Undo your later changes first'"
			@click="canUndo && undo()"
		>
			Undo
		</div>
		<div v-if="!arrival.building" class="button" @click="close">Close</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import type { SignalConnection } from 'typed-signals';
import { request } from '@/script/modules/Gameplay';
import { signals } from '@/script/modules/Signals';
import { plural, shortList } from '@/script/modules/Utils';
import { inEngine } from '@/script/modules/VEXT';
import type { Attachment } from '@/script/modules/WeaponData';
import { attachmentId, togglePreview } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { arrivals, readWeaponModels, unlockGuid, unusedModels, weaponModels } from './WeaponModels';
import { unusedMotions } from './WeaponMotions';

// The weapon documents that were on screen. The one that the author worked in last is at the end.
let opened: WeaponArrival[] = [];

// The unlock guid of the weapon that the server knows. The page ends with the level, as the server's note does.
let told: string | null = null;

function tellServer() {
	const weapon = opened[opened.length - 1]?.weapon;
	const guid = weapon?.instance || '';
	if (!inEngine || guid === told) return;
	told = guid;
	request('openWeapon', { weapon }).catch(() => (told = null));
}

// Says what arrived from Blender for this weapon, and tells the server which weapon the author works on.
@Component
export default class WeaponArrival extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) visible!: boolean;
	@Prop({ default: false }) focused!: boolean;

	canUndo = false;
	showAll = false;
	plural = plural;
	historyChanged: SignalConnection | null = null;

	get arrival() {
		const { latest } = arrivals;
		return latest && latest.weapon === unlockGuid(this.document) ? latest : null;
	}

	// The author can give these a use after they arrived.
	get unused() {
		const { unusedModels: models, unusedMotions: motions } = this.arrival!;
		const names = [...unusedModels(this.document), ...unusedMotions(this.document)].map(({ name }) => name);
		return [...models, ...motions].filter((name) => names.includes(name));
	}

	get used() {
		const { used, unusedModels: models, unusedMotions: motions } = this.arrival!;
		return [...used, ...[...models, ...motions].filter((name) => !this.unused.includes(name))];
	}

	get text() {
		const { again, deleted, command } = this.arrival!;
		if (!command) return '';
		const parts = [again ? 'Updated from Blender.' : 'Arrived from Blender.'];
		if (this.used.length) parts.push('In use: ' + shortList(this.used) + '.');
		if (this.unused.length) parts.push('Not used yet: ' + shortList(this.unused) + '.');
		if (deleted.length) parts.push('Deleted in Blender and removed here: ' + shortList(deleted) + '.');
		return parts.join(' ');
	}

	get names() {
		return [...this.used, ...this.unused, ...this.arrival!.deleted].join('\n');
	}

	// A message of the server can have one line for each problem.
	get errors() {
		return this.arrival!.errors.flatMap((error) => error.split('\n'));
	}

	// The part where the author gives the new items a use.
	get unusedPart() {
		if (!this.unused.length) return '';
		return this.arrival!.unusedModels.some((name) => this.unused.includes(name)) ? 'model' : 'motions';
	}

	get weapon() {
		return this.document.asset.row.sharedUnlock;
	}

	@Watch('weapon', { immediate: true })
	@Watch('visible')
	@Watch('focused')
	markOpen() {
		const others = opened.filter((o) => o !== this);
		if (this.focused) opened = [...others, this];
		else if (this.visible && others.length === opened.length) opened = [this, ...opened];
		tellServer();
	}

	@Watch('arrival')
	arrived() {
		this.showAll = false;
		this.checkHistory();
	}

	// A new attachment is in the model once its records are read.
	get arrivedAttachments() {
		const guids = this.arrival?.attachments || [];
		return (this.document.model?.attachments || []).filter((item) => guids.includes(attachmentId(item)));
	}

	@Watch('arrivedAttachments')
	previewArrived(attachments: Attachment[]) {
		if (!attachments.length) return;
		const guids = attachments.map(attachmentId);
		this.arrival!.attachments = this.arrival!.attachments.filter((guid) => !guids.includes(guid));
		for (const item of attachments) {
			if (!item.isAlwaysOn && !this.document.previewed.includes(attachmentId(item)))
				togglePreview(this.document, item);
		}
	}

	checkHistory() {
		const command = this.arrival?.command?.();
		if (!command) return;
		const { undos } = window.editor.history;
		this.canUndo = undos[undos.length - 1] === command;
		if (!undos.includes(command)) this.close();
	}

	mounted() {
		this.historyChanged = signals.historyChanged.connect(() => this.checkHistory());
		this.checkHistory();
		// The parts list shows the names of the models.
		if (!weaponModels.imported) readWeaponModels();
	}

	beforeDestroy() {
		this.historyChanged?.disconnect();
		opened = opened.filter((o) => o !== this);
		tellServer();
	}

	undo() {
		window.editor.undo();
	}

	close() {
		arrivals.latest = null;
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

@include link;
@include link-hover;

.arrival {
	flex: 0 0 auto;
	display: flex;
	align-items: center;
	padding: 5px 8px;
	border-bottom: 1px solid #15181b;
	background-color: #22303c;
	line-height: 17px;
}
.arrival.failed {
	background-color: #332f27;
}
// The page stays in view below many messages.
.messages.cut div {
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.messages.all {
	max-height: 170px;
	overflow-y: auto;
}
.link {
	flex: 0 0 auto;
	margin: 0 6px;
}
.button {
	margin-left: 6px;
}
</style>
