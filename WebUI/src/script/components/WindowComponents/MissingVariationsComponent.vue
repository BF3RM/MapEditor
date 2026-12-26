<template>
	<WindowComponent
		class="compact"
		title="Missing variations"
		:visible="state.open"
		:isDestructible="true"
		@update:visible="close"
	>
		<div class="missing-variations">
			<div class="text">
				A variation is a different paint or material of an object. Each level only includes some of them. These
				objects use ones this level doesn't have, so they show another one for now.
			</div>
			<div class="groups">
				<div v-for="group in state.groups" :key="group.key" class="group">
					<div class="line">
						<strong>{{ group.name }}</strong>
						<div class="muted count">{{ countOf(group) }}</div>
					</div>
					<div class="text">Missing: {{ missingNameOf(group) }}</div>
					<div class="line">
						<SelectMenu
							class="grow"
							:value="choiceOf(group.key, optionsOf(group))"
							:options="optionsOf(group)"
							@input="choose(group.key, $event)"
						/>
						<div v-if="state.importing[group.key]" class="button primary off">Importing...</div>
						<div
							v-else
							class="button primary"
							:class="{ off: isSearching(group) }"
							@click="applyToAll(group)"
						>
							{{ group.guids.length + group.members.length === 1 ? 'Apply' : 'Apply to all' }}
						</div>
					</div>
					<div v-if="state.errors[group.key]" class="error">{{ state.errors[group.key] }}</div>
					<div v-if="hasRows(group)" class="link" @click="toggle(group.key)">
						{{ expanded[group.key] ? 'Hide objects' : 'Show objects' }}
					</div>
					<div v-else-if="group.guids.length === 1" class="link" @click="show(group.guids[0])">
						Show object
					</div>
					<div v-if="hasRows(group) && expanded[group.key]" class="objects">
						<div v-for="row in rowsOf(group)" :key="row.guid" class="line">
							<div class="place" :title="row.object.name" @click="show(row.guid)">{{ row.place }}</div>
							<SelectMenu
								class="grow"
								:value="choiceOf(row.guid, objectOptionsOf(group))"
								:options="objectOptionsOf(group)"
								@input="choose(row.guid, $event)"
							/>
							<div class="button" @click="applyToOne(group, row)">Apply</div>
						</div>
					</div>
				</div>
			</div>
			<div class="line footer">
				<div class="muted grow">Fix these before you build.</div>
				<div class="button" @click="close">Later</div>
			</div>
		</div>
	</WindowComponent>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import SelectMenu, { SelectOption } from '@/script/components/widgets/SelectMenu.vue';
import WindowComponent from './WindowComponent.vue';
import {
	chooseForAll,
	chooseForObject,
	MissingVariation,
	missingNameOf,
	missingVariations,
	ObjectChoice,
	objectOptionsOf,
	objectsOf,
	optionsOf,
	VariationChoice
} from '@/script/modules/MissingVariations';
import { plural } from '@/script/modules/Utils';
import type { GameObject } from '@/script/types/GameObject';
import { Guid } from '@/script/types/Guid';

interface Row {
	guid: string;
	place: string;
	object: GameObject;
}

/** Asks what to do with objects whose variation the level does not have. */
@Component({ components: { WindowComponent, SelectMenu } })
export default class MissingVariationsComponent extends Vue {
	state = missingVariations;
	// By the key of a group or the guid of an object.
	choices: Record<string, VariationChoice> = {};
	expanded: Record<string, boolean> = {};

	missingNameOf = missingNameOf;
	optionsOf = optionsOf;
	objectOptionsOf = objectOptionsOf;

	/** Such as "3 objects, 1 in prefab Street". */
	countOf({ guids, members }: MissingVariation) {
		const prefabs = [...new Set(members.map(({ prefab }) => prefab))].map((prefab) => {
			return `${members.filter((member) => member.prefab === prefab).length} in prefab ${prefab}`;
		});
		const objects = plural(guids.length, 'object');

		return (guids.length > 0 ? [objects, ...prefabs] : prefabs).join(', ');
	}

	choiceOf(key: string, options: SelectOption[]) {
		return this.choices[key] ?? options[0]?.value;
	}

	isSearching(group: MissingVariation) {
		return this.choiceOf(group.key, optionsOf(group)) === 'search';
	}

	choose(key: string, choice: VariationChoice) {
		this.$set(this.choices, key, choice);
	}

	hasRows({ guids, members }: MissingVariation) {
		return guids.length > 0 && guids.length + members.length > 1;
	}

	toggle(key: string) {
		this.$set(this.expanded, key, !this.expanded[key]);
	}

	rowsOf(group: MissingVariation): Row[] {
		return objectsOf(group).map((object) => {
			const { x, y, z } = object.transform.trans;
			const place = [x, y, z].map((value) => Math.round(value)).join(', ');
			return { guid: object.guid.toString(), place: `At ${place}`, object };
		});
	}

	applyToAll(group: MissingVariation) {
		chooseForAll(group, this.choiceOf(group.key, optionsOf(group)));
	}

	applyToOne(group: MissingVariation, row: Row) {
		chooseForObject(row.object, this.choiceOf(row.guid, objectOptionsOf(group)) as ObjectChoice);
	}

	/** Shows an object in the level. The Output Log opens this window again. */
	show(guid: string) {
		this.close();
		window.editor.DeselectAll();
		window.editor.Select(new Guid(guid), false, true);
		window.editor.threeManager.focus();
	}

	close() {
		missingVariations.open = false;
	}
}
</script>
<style lang="scss" scoped>
@import '../EditorComponents/controls';

.missing-variations {
	color: #d4d8dd;
	font-size: 13px;
}
.groups {
	max-height: 460px;
	margin-top: 14px;
	overflow-y: auto;
}
.group {
	margin-bottom: 14px;
}
.text {
	margin-bottom: 8px;
	line-height: 17px;
}
.line {
	display: flex;
	align-items: center;
	margin-bottom: 6px;
}
.line .button {
	margin-left: 8px;
}
.count {
	margin-left: 8px;
	font-size: 12px;
}
.link,
.place {
	color: #65b5ed;
	cursor: pointer;
}
.link:hover,
.place:hover {
	text-decoration: underline;
}
.objects {
	margin-top: 8px;
}
.place {
	flex: 0 0 140px;
	margin-right: 8px;
	overflow: hidden;
	white-space: nowrap;
	text-overflow: ellipsis;
}
.error {
	margin-bottom: 6px;
	color: #ffb3b3;
}
.footer {
	margin: 0;
}
</style>
