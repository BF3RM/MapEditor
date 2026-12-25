<template>
	<div>
		<div v-if="error" class="note">{{ error }}</div>
		<div v-for="text in warnings" :key="text" class="note">{{ text }}</div>
		<div v-if="!document.asset.row.unlock" class="muted">Nobody can hold this weapon, so it has no motions.</div>
		<div v-else-if="!actions" class="muted">{{ error ? '' : 'Reading the motions of this weapon...' }}</div>
		<div v-else-if="!actions.length" class="muted">
			This weapon has no motions that you can replace. To use your own, make the weapon from another one.
		</div>
		<template v-else>
			<div class="status muted">{{ building ? 'Building the motion...' : '' }}</div>
			<div class="row muted">
				<div class="action"></div>
				<div v-for="(label, view) in viewLabels" :key="view" class="cell">{{ label }}</div>
			</div>
			<template v-for="group in groups">
				<div v-if="group.label" :key="group.label" class="section" @click="toggle(group.label)">
					{{ group.label }}
					<span v-if="group.replaced" class="muted count">{{ group.replaced }} replaced</span>
					<span class="muted count">{{ isOpen(group.label) ? 'Hide' : 'Show' }}</span>
				</div>
				<template v-if="!group.label || isOpen(group.label)">
					<div v-if="group.users" :key="group.label + 'users'" class="muted shared">{{ group.users }}</div>
					<template v-for="action in group.actions">
						<div
							:key="action.id"
							class="row line"
							:class="{ on: selected && selected.action === action }"
							@click="playMotion(document, action, animation.view)"
						>
							<div class="action">{{ action.label }}</div>
							<div
								v-for="cell in cells(action)"
								:key="cell.view"
								class="cell"
								@click.stop="playMotion(document, action, cell.view)"
							>
								<span v-if="!cell.motions.length" class="muted">None</span>
								<SelectMenu
									v-else-if="!hasList(cell.motions)"
									:class="{ off: building }"
									:value="chosen(cell.motions)"
									:options="optionsFor(action, cell.motions)"
									@input="choose(action, cell.motions, $event)"
								/>
								<div
									v-else
									class="button several"
									:class="{ on: isOpen(action.id + cell.view) }"
									:title="versionsText(cell.motions) ? 'By loaded rounds' : severalText(cell.motions)"
									@click="toggle(action.id + cell.view)"
								>
									{{ severalText(cell.motions) }}
								</div>
							</div>
						</div>
						<div v-for="text in notes(action)" :key="action.id + text" class="muted shared">
							{{ text }}
						</div>
						<div v-for="time in wrongTimes(action)" :key="action.id + time.id" class="muted shared">
							{{ time.text }}
							<span class="link" @click="setTime(time.id, time.seconds)">{{ time.button }}</span>
						</div>
						<template v-for="cell in cells(action)">
							<div
								v-if="hasList(cell.motions) && isOpen(action.id + cell.view)"
								:key="action.id + cell.view"
								class="list"
							>
								<div class="row line">
									<div class="action">
										{{ cell.motions.length > 1 ? 'All ' + cell.motions.length : 'Every number' }}
									</div>
									<SelectMenu
										class="grow"
										:class="{ off: building }"
										:placeholder="placeholder(cell.motions)"
										:value="chosen(cell.motions)"
										:options="optionsFor(action, cell.motions)"
										@input="choose(action, cell.motions, $event)"
									/>
								</div>
								<div
									v-for="line in lines(action, cell.motions)"
									:key="line.key"
									class="row line"
									:class="{ on: isShown(line, cell.view) }"
									@click="playMotion(document, action, cell.view, line.controller, line.rounds)"
								>
									<div class="action" :class="{ version: line.rounds !== undefined }">
										{{ line.label }}
									</div>
									<SelectMenu
										class="grow"
										:class="{ off: building }"
										:placeholder="placeholder(line.motions)"
										:value="line.value"
										:options="line.options"
										@input="choose(action, line.motions, $event, line.rounds)"
									/>
								</div>
							</div>
						</template>
					</template>
				</template>
			</template>

			<template v-if="unplayed.length">
				<div class="section">Never played</div>
				<div class="muted shared">
					These replace motions of the game that this weapon never plays, so they have no effect there.
				</div>
				<div v-for="{ motion, controllers } in unplayed" :key="'unplayed' + motion.id" class="row">
					<div class="unused">
						{{ motionName(motion) }}
						<div class="muted">{{ viewLabels[motion.view] }}</div>
					</div>
					<div class="button" :class="{ off: building }" @click="remove(motion, controllers)">Remove</div>
				</div>
			</template>
			<template v-if="unused.length">
				<div class="section">Not used yet</div>
				<div v-for="text in missing" :key="text" class="muted shared">{{ text }}</div>
				<div v-for="motion in unused" :key="motion.id" class="row line">
					<div class="unused">
						{{ motionName(motion) }}
						<div class="muted">{{ viewLabels[motion.view] }}</div>
					</div>
					<SelectMenu
						class="grow"
						:class="{ off: building }"
						placeholder="Use for..."
						:options="actionsFor(motion.view)"
						@input="use(motion, $event)"
					/>
				</div>
			</template>
			<div v-if="!motions.received.length" class="muted text">
				To use your own motion, send its Action from the Weapon panel in Blender while this weapon is open.
			</div>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import type { SelectOption } from '@/script/components/widgets/SelectMenu.vue';
import { close, connect } from '@/script/modules/AssetSession';
import { assetAnimation } from '@/script/modules/GameplayAnimationState';
import type { AnimationView } from '@/script/modules/InspectionGraph';
import { plural } from '@/script/modules/Utils';
import { editWeapon } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { readField, weaponField } from '@/script/modules/WeaponFields';
import { holdOf, holds } from './AttachmentChanges';
import type { WeaponAction, WeaponMotion } from './WeaponActions';
import {
	firesAtStart,
	isReload,
	lateFirstRound,
	loadsByRound,
	missingVersions,
	repeatedSeconds,
	roundTime,
	timedAction
} from './WeaponMotionTimes';
import {
	actionName,
	chooseMotion,
	followMotion,
	gameMotions,
	motionLinks,
	motions,
	motionName,
	motionsOf,
	otherUses,
	playMotion,
	readMotions,
	receivedMotion,
	replacements,
	selectedMotion,
	sequenceOf,
	sentMotions,
	shownReplacement,
	stanceLabels,
	unplayedMotions,
	unusedMotions,
	usedMotions,
	viewLabels
} from './WeaponMotions';
import type { ReceivedMotion, SentMotion } from './WeaponMotions';
import { unlockGuid } from './WeaponModels';

const original = 'original';
// Before the id of an action whose motions an option stands for.
const sameAs = 'same as ';
// The WeaponType values of hand weapons and bags. Other players see these thrown, placed or swung.
const classesWithoutRecoil = [1, 2];
// The group of the soldier's own movement. The other groups have the name of their attachment.
const movement = 'Movement';
const views = Object.keys(viewLabels) as AnimationView[];

// A game motion of an open list, or one of the versions by loaded rounds that play in place of it.
interface MotionLine {
	key: string;
	label: string;
	motions: WeaponMotion[];
	// Without one a click plays the motion in the stance of the last one.
	controller?: string;
	rounds?: number;
	value?: string;
	options: SelectOption[];
}

function groupOf({ isMovement, attachment }: WeaponAction) {
	return isMovement ? movement : attachment;
}

function isSame(a: ReceivedMotion[], b: ReceivedMotion[]) {
	return a.length === b.length && a.every((motion, i) => motion === b[i]);
}

// The actions of the weapon with the motion that each view plays for them.
@Component({ components: { SelectMenu } })
export default class WeaponMotions extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) visible!: boolean;

	motions = motions;
	viewLabels = viewLabels;
	motionName = motionName;
	playMotion = playMotion;
	// The open attachments and the open lists of motions.
	open: string[] = [];

	get animation() {
		return assetAnimation(this.document.asset);
	}

	get actions() {
		return gameMotions(this.document)?.actions;
	}

	get building() {
		return !!motions.building[unlockGuid(this.document)];
	}

	get error() {
		return motions.errors[unlockGuid(this.document)];
	}

	get warnings() {
		return motions.warnings[unlockGuid(this.document)];
	}

	get selected() {
		return selectedMotion(this.document);
	}

	get groups() {
		const labels = [...new Set(this.actions!.map(({ attachment }) => attachment)), movement];
		return labels
			.map((label) => {
				const actions = this.actions!.filter((action) => groupOf(action) === label);
				return { label, actions, replaced: this.replacedIn(actions), users: this.usersOf(actions) };
			})
			.filter(({ actions }) => actions.length);
	}

	// The attachments that make the soldier play these actions. They share the motions.
	usersOf(actions: WeaponAction[]) {
		const [motions] = (actions[0]?.id || ':').split(':');
		if (!motions) return '';
		const users = this.document
			.model!.attachments.filter((attachment) => holds[holdOf(attachment)]?.motions === motions)
			.map(({ label }) => label);
		if (!users.length) return 'No attachment of this weapon is held like this.';
		return 'Played with ' + users.join(', ') + '.';
	}

	// The motions in the place of each replaced game motion, by its controller.
	get replaced() {
		return new Map(
			usedMotions(this.document).map(({ controller }) => [controller, replacements(this.document, controller)])
		);
	}

	get links() {
		return motionLinks(this.document);
	}

	get receivedByName() {
		return sentMotions(this.document).sort((a, b) => a.name.localeCompare(b.name, undefined, { numeric: true }));
	}

	get unused() {
		return unusedMotions(this.document);
	}

	get unplayed() {
		return unplayedMotions(this.document);
	}

	// Why "Use for..." does not list every action.
	get missing() {
		const lacks = (view: AnimationView, id?: string) =>
			this.unused.some((motion) => motion.view === view) &&
			this.actions!.some((action) => (!id || action.id === id) && !motionsOf(action, view).length);
		const texts = views
			.filter((view) => lacks(view))
			.map(
				(view) =>
					'An action with "None" in ' +
					viewLabels[view].toLowerCase() +
					' has no motion that you can replace.'
			);
		const { classValue } = gameMotions(this.document)!.report.weapons[0];
		if (!classesWithoutRecoil.includes(classValue!) && lacks('thirdPerson', ':fire'))
			texts.push('When this weapon fires, other players see only a small recoil.');
		return texts;
	}

	mounted() {
		connect();
		this.read();
	}

	beforeDestroy() {
		close();
	}

	@Watch('document')
	read() {
		if (this.document.asset.row.unlock) readMotions(this.document);
	}

	// The text is above the list, which can be scrolled down to the motion that the author changed.
	@Watch('error')
	showError() {
		if (this.error) this.$el.parentElement!.scrollTop = 0;
	}

	// A motion that the author opens from another place, such as a mark, is in view.
	@Watch('selected.action', { immediate: true })
	openGroup(action?: WeaponAction) {
		if (action && !this.isOpen(groupOf(action))) this.toggle(groupOf(action));
	}

	replacedIn(actions: WeaponAction[]) {
		const controllers = actions.flatMap((action) =>
			this.cells(action).flatMap(({ motions }) => motions.map(({ controller }) => controller))
		);
		return usedMotions(this.document).filter(({ controller }) => controllers.includes(controller)).length;
	}

	isOpen(key: string) {
		return this.open.includes(key);
	}

	toggle(key: string) {
		this.open = this.isOpen(key) ? this.open.filter((other) => other !== key) : [...this.open, key];
	}

	cells(action: WeaponAction) {
		return views.map((view) => ({ view, motions: motionsOf(action, view) }));
	}

	replacements(controller: string) {
		return this.replaced.get(controller) || [];
	}

	// The replacements when they are the same for all of the motions, otherwise undefined.
	shared(list: WeaponMotion[]) {
		const [first, ...others] = list.map(({ controller }) => this.replacements(controller));
		return others.every((other) => isSame(other, first)) ? first : undefined;
	}

	// The action whose motions all of these motions follow.
	followed(list: WeaponMotion[]) {
		const [first, ...others] = list.map(({ controller }) => this.links[controller]);
		if (!first || others.some((other) => other !== first)) return undefined;
		return this.actions!.find((action) =>
			motionsOf(action, this.viewOf(list[0])).some(({ controller }) => controller === first)
		);
	}

	// undefined when there is not one motion for all.
	chosen(list: WeaponMotion[]) {
		const followed = this.followed(list);
		if (followed) return sameAs + followed.id;
		const shared = this.shared(list);
		if (!shared || this.versionsText(list)) return undefined;
		return shared.length ? shared[0].id : original;
	}

	// Empty when the motions have no versions by loaded rounds, or different ones.
	versionsText(list: WeaponMotion[]) {
		const { length } = (this.shared(list) || []).filter(({ rounds }) => rounds !== undefined);
		return length ? plural(length, 'version') : '';
	}

	placeholder(list: WeaponMotion[]) {
		const versions = this.versionsText(list);
		return versions ? versions + ' by loaded rounds' : 'Different motions';
	}

	hasList(list: WeaponMotion[]) {
		return list.length > 1 || (!this.followed(list) && !!this.versionsText(list));
	}

	severalText(list: WeaponMotion[]) {
		const followed = this.followed(list);
		if (followed) return 'Same as ' + actionName(followed);
		const value = this.chosen(list);
		if (value === original) return list.length + ' originals';
		const changed = list.filter(({ controller }) => this.replacements(controller).length).length;
		if (value) return motionName(receivedMotion(value)!);
		return this.versionsText(list) || changed + ' of ' + list.length + ' new';
	}

	// Versions that all of the motions share are listed once, before the motions.
	lines(action: WeaponAction, list: WeaponMotion[]): MotionLine[] {
		const isShared = !!this.versionsText(list);
		if (list.length === 1) return this.versionLines(action, list);
		const lines = list.flatMap((motion) => [
			{
				key: motion.controller,
				label: this.motionLabel(motion, list),
				motions: [motion],
				controller: motion.controller,
				value: this.chosen([motion]),
				options: this.optionsFor(action, [motion])
			},
			...(isShared ? [] : this.versionLines(action, [motion]))
		]);
		return isShared ? [...this.versionLines(action, list), ...lines] : lines;
	}

	versionLines(action: WeaponAction, list: WeaponMotion[]): MotionLine[] {
		if (this.followed(list)) return [];
		return this.replacements(list[0].controller)
			.filter(({ rounds }) => rounds !== undefined)
			.map((version) => {
				const received = this.receivedFor(action, list).filter(({ rounds }) => rounds === version.rounds);
				return {
					key: list[0].controller + version.rounds,
					label: plural(version.rounds!, 'round'),
					motions: list,
					controller: list.length === 1 ? list[0].controller : undefined,
					rounds: version.rounds,
					value: version.id,
					options: [{ value: original, label: 'None' }, ...this.receivedOptions(received, version)]
				};
			});
	}

	isShown({ motions, rounds }: MotionLine, view: AnimationView) {
		const motion = this.selected?.motion;
		if (!motion || this.animation.view !== view || !motions.includes(motion)) return false;
		return rounds === undefined || shownReplacement(this.document, motion.controller)?.rounds === rounds;
	}

	// A motion that both views play is a first-person motion.
	viewOf(motion: WeaponMotion) {
		return motion.views.includes('firstPerson') ? 'firstPerson' : 'thirdPerson';
	}

	// The names of received motions to choose from, with the used one when it is an earlier version.
	receivedOptions(received: ReceivedMotion[], used?: ReceivedMotion): SelectOption[] {
		const earlier =
			used && !received.includes(used) ? [{ value: used.id, label: motionName(used) + ' (used)' }] : [];
		return [...earlier, ...received.map((item) => ({ value: item.id, label: motionName(item) }))];
	}

	isMadeFor({ source, action: name }: ReceivedMotion, action: WeaponAction, list: WeaponMotion[]) {
		return action.id === ':' + name || list.some(({ controller }) => controller === source);
	}

	// The motions from Blender that game motions can get, first those that the artist made for them, then by name.
	receivedFor(action: WeaponAction, list: WeaponMotion[]) {
		const received = this.receivedByName.filter(({ view }) => view === this.viewOf(list[0]));
		const isMadeFor = (motion: ReceivedMotion) => this.isMadeFor(motion, action, list);
		return [...received.filter(isMadeFor), ...received.filter((motion) => !isMadeFor(motion))];
	}

	optionsFor(action: WeaponAction, list: WeaponMotion[]): SelectOption[] {
		const received = this.receivedFor(action, list);
		const others = received.filter((motion) => !this.isMadeFor(motion, action, list)).length;
		const [used] = this.versionsText(list) ? [] : this.replacements(list[0].controller);
		const same = this.sameActions(action, list).map((other) => ({
			value: sameAs + other.id,
			label: 'Same as ' + actionName(other)
		}));
		const options = this.receivedOptions(received, used);
		options.splice(options.length - others, 0, ...same);
		return [{ value: original, label: 'Original' }, ...options];
	}

	// The other actions with motions from Blender that these game motions can follow.
	sameActions(action: WeaponAction, list: WeaponMotion[]) {
		const view = this.viewOf(list[0]);
		const followed = this.followed(list);
		return this.actions!.filter((other) => {
			if (other === followed) return true;
			const motions = motionsOf(other, view);
			if (other === action || !motions.length || this.followed(motions) || !this.shared(motions)?.length)
				return false;
			return list.every(({ canHaveVersions }) => canHaveVersions) || !this.versionsText(motions);
		});
	}

	motionLabel(motion: WeaponMotion, list: WeaponMotion[]) {
		const label = this.stanceLabel(motion, list);
		const same = list.filter((other) => this.stanceLabel(other, list) === label);
		return same.length > 1 ? label + ', ' + (same.indexOf(motion) + 1) : label;
	}

	stanceLabel(motion: WeaponMotion, list: WeaponMotion[]) {
		const label = motion.stance ? stanceLabels[motion.stance] || motion.stance : 'Any stance';
		const isAlone = list.filter(({ stance }) => stance === motion.stance).length === 1;
		return isAlone ? label : label + ', ' + motion.seconds.toFixed(2) + '\u00a0s';
	}

	// A cell is too narrow for the name of a new motion.
	notes(action: WeaponAction) {
		const texts = this.cells(action).flatMap(({ view, motions }) => {
			const used = receivedMotion(this.chosen(motions));
			const notes = used ? [viewLabels[view] + ': ' + motionName(used)] : [];
			if (this.versionsText(motions) && !this.followed(motions))
				notes.push(...this.versionNotes(action, motions[0]));
			for (const motion of motions) {
				if (view === 'thirdPerson' && motion.views.length > 1)
					notes.push(
						'First person also plays "' +
							this.motionLabel(motion, motions) +
							'" from the third-person list. A new motion changes both views.'
					);
				const uses = otherUses(this.document, motion, action);
				if (uses.length) notes.push(viewLabels[view] + ': also plays for ' + uses.join(', ') + '.');
			}
			return notes;
		});
		return [...new Set(texts)];
	}

	versionNotes(action: WeaponAction, motion: WeaponMotion) {
		const name = timedAction(action);
		const versions = this.replacements(motion.controller);
		const missing = missingVersions(
			this.document,
			name,
			versions.map(({ rounds }) => rounds!)
		);
		const notes = missing ? [missing] : [];
		const byLength = [...versions].sort((a, b) => a.seconds - b.seconds);
		const shortest = byLength[0];
		const longest = byLength[byLength.length - 1];
		const lengthOf = (version: ReceivedMotion) => version.name + ' has ' + version.seconds.toFixed(2) + ' s';
		if (isReload(name) && loadsByRound(this.document) && longest.seconds - shortest.seconds >= 0.01)
			notes.push(
				`${lengthOf(shortest)} and ${lengthOf(longest)}. ` +
					'With different lengths the game cuts the last round that the hands put in. Give all versions the same length in Blender.'
			);
		if (firesAtStart(this.document, name))
			notes.push('The round goes when the shot starts, so a shot can show the version for one round less.');
		return notes;
	}

	// The reload times of the weapon that do not fit the hands, with the fitting ones.
	wrongTimes(action: WeaponAction) {
		const cell = this.cells(action).find(({ motions }) => motions.length && this.versionsText(motions));
		if (!cell || !isReload(timedAction(action)) || !loadsByRound(this.document)) return [];
		const sequence = sequenceOf(this.document, cell.motions[0], cell.view);
		const times = [];
		const hands = repeatedSeconds(sequence);
		const { id, seconds: weapon } = roundTime(this.document);
		if (hands && Math.abs(hands - weapon) >= 0.01) {
			const seconds = hands.toFixed(2) + ' s';
			times.push({
				id,
				seconds: hands,
				text: `The hands put in a round every ${seconds}, the weapon every ${weapon.toFixed(2)} s.`,
				button: 'Set the weapon to ' + seconds
			});
		}
		const late = lateFirstRound(this.document, sequence);
		if (late) {
			const loaded = late.loaded.toFixed(2);
			const next = late.next.toFixed(2);
			times.push({
				id: 'emptyDelay',
				seconds: late.delay,
				text: `From empty, the weapon has the first round after ${loaded} s. The hands go on after ${next} s, so they put in the first round twice.`,
				button: `Set "${weaponField('emptyDelay').label}" to ${late.delay.toFixed(2)} s`
			});
		}
		return times;
	}

	setTime(id: string, seconds: number) {
		const field = weaponField(id);
		const reading = readField(this.document, field)!;
		editWeapon(this.document, reading.owner, reading.field, Math.round(seconds * 1000) / 1000, field.label);
	}

	actionsFor(view: AnimationView): SelectOption[] {
		return this.actions!.filter((action) => motionsOf(action, view).length).map((action) => {
			const { length } = motionsOf(action, view);
			return { value: action.id, label: actionName(action) + (length > 1 ? ' (all ' + length + ')' : '') };
		});
	}

	// With rounds only the version for that number changes.
	choose(action: WeaponAction, list: WeaponMotion[], value: string, rounds?: number) {
		const version = this.replacements(list[0].controller).find((item) => item.rounds === rounds);
		const used = rounds === undefined ? this.chosen(list) : version?.id;
		if (this.building || value === used) return;
		const controllers = list.map(({ controller }) => controller);
		const label = actionName(action);
		const other = this.actions!.find(({ id }) => sameAs + id === value);
		if (other) {
			const [followed] = motionsOf(other, this.viewOf(list[0]));
			followMotion(this.document, controllers, followed.controller, label);
		} else chooseMotion(this.document, controllers, value === original ? undefined : value, label, rounds);
	}

	remove(motion: SentMotion, controllers: string[]) {
		chooseMotion(this.document, controllers, undefined, motionName(motion));
	}

	use(motion: SentMotion, id: string) {
		const action = this.actions!.find((item) => item.id === id)!;
		playMotion(this.document, action, motion.view);
		this.choose(action, motionsOf(action, motion.view), motion.id);
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

@include link;
@include link-hover;

.row {
	display: flex;
	align-items: center;
	min-height: 28px;
	padding: 0 4px;
	border-radius: 2px;
}
.line {
	cursor: pointer;
}
.line:hover {
	background-color: #2d3339;
}
.line.on {
	background-color: #2f4b63;
}
.action {
	flex: 0 0 34%;
	padding: 4px 6px 4px 0;
	box-sizing: border-box;
	line-height: 16px;
}
.version {
	padding-left: 12px;
}
.unused {
	flex: 0 0 50%;
	padding: 4px 6px 4px 0;
	box-sizing: border-box;
	line-height: 16px;
}
.status {
	height: 18px;
	padding: 0 4px;
	line-height: 18px;
}
.cell {
	flex: 1 1 0;
	min-width: 0;
	margin-left: 6px;
}
.several {
	display: block;
	height: 22px;
	box-sizing: border-box;
	line-height: 20px;
	overflow: hidden;
	text-overflow: ellipsis;
}
.off {
	opacity: 0.45;
	pointer-events: none;
}
.list {
	margin: 2px 0 6px 10px;
	padding: 2px 0;
	background-color: #22262a;
	border-radius: 3px;
}
.list ::v-deep .select-value {
	height: auto;
	min-height: 22px;
}
.list ::v-deep .select-label {
	white-space: normal;
}
.section {
	display: flex;
	margin: 10px 0 2px;
	padding: 0 4px;
	font-weight: 700;
	cursor: pointer;
}
.count {
	margin-left: 8px;
	font-weight: 400;
}
.shared {
	margin: 0 4px 4px;
	font-size: 12px;
}
.text {
	margin-top: 8px;
	line-height: 17px;
}
</style>
