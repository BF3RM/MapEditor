<template>
	<div>
		<div v-if="problem" class="note">{{ problem }}</div>
		<template v-if="area">
			<div v-if="stages.length > 1" class="line">
				<div class="label short">Stage</div>
				<div
					v-for="item in stages"
					:key="item"
					class="button choice"
					:class="{ on: item === area.stage }"
					@click="choose({ stage: item })"
				>
					{{ item }}
				</div>
			</div>
			<div v-if="teams.length > 1" class="line">
				<div class="label short">Border of</div>
				<div
					v-for="item in teams"
					:key="item"
					class="button choice"
					:class="{ on: item === area.team }"
					@click="choose({ team: item })"
				>
					{{ teamName(item) }}
				</div>
			</div>
			<div v-if="hasAircraft" class="line">
				<div class="label short">For</div>
				<div class="button choice" :class="{ on: !area.isAircraft }" @click="choose({ isAircraft: false })">
					Soldiers
				</div>
				<div
					class="button choice"
					:class="{ on: area.isAircraft }"
					title="Vehicles from some spawns, mostly aircraft, have a larger border."
					@click="choose({ isAircraft: true })"
				>
					Aircraft
				</div>
			</div>
			<div v-if="equal.length" class="line">
				<div class="check" :class="{ on: together }" :title="equalNames" @click="together = !together">
					<div class="box"></div>
					Change matching borders together
				</div>
			</div>
			<div class="text">Drag corners. Click a side to add one, Delete removes it.</div>
			<template v-if="corner">
				<div v-for="axis in ['x', 'z']" :key="axis" class="line">
					<div class="label" :title="`Corner ${selected + 1}`">{{ axis.toUpperCase() }}</div>
					<NumberInput
						:value="Math.round(corner[axis] * 10) / 10"
						unit="m"
						@commit="moveCorner(axis, $event)"
					/>
				</div>
			</template>
			<div class="line">
				<div
					class="button"
					:class="{ on: drawing }"
					title="Click the corners in the level. Enter closes the border, Escape cancels."
					@click="drawing = !drawing"
				>
					Draw new
				</div>
				<div class="button" title="Use it for another team, game mode or level." @click="copy">Copy</div>
				<div
					class="button"
					:class="{ off: !copied.length }"
					@click="copied.length && set(copied, 'Paste a border')"
				>
					Paste
				</div>
			</div>
			<div v-if="outside.length" class="note">
				Outside the border:
				<div v-for="group in outside" :key="group.name" class="link" title="Show it" @click="show(group)">
					{{ group.name }}
				</div>
			</div>
			<div class="line">
				<div class="label" title="How long players can stay outside before they die.">
					<span class="explained">Time to return</span>
				</div>
				<NumberInput
					class="value"
					:value="borders.returnTime"
					:min="1"
					:max="120"
					:integer="true"
					unit="s"
					@commit="run('Change the time to return', 'setReturnTime', { seconds: $event })"
				/>
			</div>
		</template>
		<div v-if="borders" class="line">
			<div class="label" title="Aircraft start to lose power at this height, and have none 50 m above it.">
				<span class="explained">Flight height</span>
			</div>
			<NumberInput
				class="value"
				:value="borders.flightHeight"
				unit="m"
				@commit="run('Change the flight height', 'setFlightHeight', { height: $event })"
			/>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import * as THREE from 'three';
import NumberInput from '@/script/components/widgets/NumberInput.vue';
import { errorOf, gameplay, onGameplayPush, request, requestBuild, runOp, settle } from '@/script/modules/Gameplay';
import { isSameOutline, placesOutside } from '@/script/modules/MapBorder';
import type { BorderArea, BorderPlace, MapBorders } from '@/script/modules/MapBorder';
import type { RecordRef } from '@/script/modules/Gameplay';
import type { Outline, OutlinePoint } from '@/script/modules/OutlineEditor';
import { signals } from '@/script/modules/Signals';
import { asList } from '@/script/modules/VEXT';

type Color = [number, number, number];

const colors: Record<number, Color> = { 0: [1, 0.82, 0.3], 1: [0.4, 0.7, 1], 2: [1, 0.55, 0.2] };

const placeNames: Record<BorderPlace['kind'], [string, string]> = {
	flag: ['flag', 'flags'],
	spawn: ['spawn', 'spawns'],
	vehicle: ['vehicle spawn', 'vehicle spawns']
};

onGameplayPush('mapBorderBuilt', (result) => settle(result.id, result));

// Another level or game mode builds the page again, but Gameface keeps localStorage for the client run.
const CLIPBOARD_KEY = 'mapeditor.copiedBorder';
const clipboard = Vue.observable({ points: [] as OutlinePoint[] });

try {
	clipboard.points = JSON.parse(window.localStorage.getItem(CLIPBOARD_KEY) || '[]');
} catch {
	// Gameface can disable local storage.
}

// The borders of the loaded game mode, and the height limit of aircraft.
@Component({ components: { NumberInput } })
export default class MapBorder extends Vue {
	@Prop({ default: false }) visible!: boolean;

	borders: MapBorders | null = null;
	chosen = '';
	together = true;
	drawing = false;
	selected: number | null = null;
	shown = 0;
	// Changes that the server has not answered.
	waiting = 0;
	connection: { disconnect(): void } | null = null;

	mounted() {
		this.connection = signals.levelLoaded.connect(() => {
			this.borders = null;
			this.read();
		});
	}

	beforeDestroy() {
		this.connection!.disconnect();
		window.editor.outlineEditor.hide(this);
	}

	get changes() {
		return gameplay.changes;
	}

	@Watch('visible', { immediate: true })
	@Watch('changes')
	async read() {
		if (!this.visible) {
			window.editor.outlineEditor.hide(this);
			this.drawing = false;
			return;
		}
		const borders = await request<MapBorders>('mapBorders');
		const areas = asList<BorderArea>(borders.areas);
		this.borders = { ...borders, areas, places: asList<BorderPlace>(borders.places) };
		if (!this.area) this.chosen = (areas.find((area) => area.isActive) || areas[0] || { id: '' }).id;
		this.draw();
	}

	get problem() {
		if (this.borders && !this.borders.areas.length) return "You can't change the border of this game mode.";
		return errorOf('map');
	}

	get areas() {
		return this.borders ? this.borders.areas : [];
	}

	get area() {
		return this.areas.find((area) => area.id === this.chosen);
	}

	get stages() {
		return [...new Set(this.areas.map((area) => area.stage || 0))].sort();
	}

	// The borders of the same stage.
	get near() {
		return this.areas.filter((area) => area.stage === this.area!.stage);
	}

	get teams() {
		return [...new Set(this.near.map((area) => area.team || 0))].sort();
	}

	get hasAircraft() {
		return this.near.some((area) => area.isAircraft && area.team === this.area!.team);
	}

	get equal() {
		const { id, points } = this.area!;
		return this.areas.filter((area) => area.id !== id && isSameOutline(area.points, points));
	}

	get equalNames() {
		return 'Same border: ' + this.equal.map(this.areaName).join(', ');
	}

	get corner() {
		return this.selected === null ? undefined : this.area!.points[this.selected];
	}

	get copied() {
		return clipboard.points;
	}

	get outside() {
		const groups = new Map<string, BorderPlace[]>();
		for (const place of placesOutside(this.borders!)) {
			const key = place.kind + (place.team || '');
			groups.set(key, [...(groups.get(key) || []), place]);
		}
		return [...groups.values()].map((places) => {
			const [{ kind, team }] = places;
			const name = `${places.length} ${placeNames[kind][places.length === 1 ? 0 : 1]}`;
			return { name: team ? `${name} of ${this.teamName(team)}` : name, places };
		});
	}

	teamName(team: number) {
		return (this.borders!.isRush ? ['All', 'Attackers', 'Defenders'] : ['All', 'US', 'RU'])[team];
	}

	areaName({ stage, team, isAircraft }: BorderArea) {
		return [stage && `stage ${stage}`, this.teamName(team || 0), isAircraft && 'aircraft']
			.filter(Boolean)
			.join(' ');
	}

	choose(part: Partial<BorderArea>) {
		const { stage, team, isAircraft } = { ...this.area!, ...part };
		const near = this.areas.filter((area) => area.stage === stage && (area.team || 0) === (team || 0));
		const area =
			near.find((item) => !!item.isAircraft === !!isAircraft) ||
			near[0] ||
			this.areas.find((item) => item.stage === stage);
		this.chosen = area!.id;
		this.drawing = false;
		this.draw();
	}

	@Watch('drawing')
	draw() {
		// Until the server has the new corners, the level shows them as the author left them.
		if (!this.visible || !this.borders || this.waiting) return;
		const { area, equal } = this;
		const color = colors[area?.team || 0];
		const thin = area ? this.near.filter((item) => item !== area && !equal.includes(item)) : [];
		const outlines: Outline[] = thin.map(({ id, points, team }) => ({ id, points, color: colors[team || 0] }));
		if (area && !this.drawing) {
			outlines.push({ id: area.id, points: area.points, color, ceiling: this.borders.flightHeight });
		}
		window.editor.outlineEditor.show(this, {
			outlines,
			edited: this.drawing ? undefined : area?.id,
			onChange: (_, points) => this.set(points, 'Change the border'),
			onSelect: (corner) => (this.selected = corner),
			draw: this.drawing
				? {
						color,
						onDone: (points) => {
							this.drawing = false;
							this.set(points, 'Draw a border');
						},
						onCancel: () => (this.drawing = false)
				  }
				: undefined
		});
	}

	set(points: OutlinePoint[], name: string) {
		const areas = [this.area!, ...(this.together ? this.equal : [])];
		// Several borders can use one shape.
		const shapes = new Map(areas.map(({ shape }) => [shape.instance, shape]));
		const pictures = areas.flatMap((area) => asList<RecordRef>(area.pictures));
		const args: Record<string, unknown> = { shapes: [...shapes.values()], points, pictures };
		return this.run(name, 'setMapBorder', args, async () => {
			if (pictures.length) args.picture = (await requestBuild('buildMapBorder', { points })).picture;
		});
	}

	moveCorner(axis: 'x' | 'z', value: number) {
		const points = this.area!.points.map((point, i) => (i === this.selected ? { ...point, [axis]: value } : point));
		this.set(points, 'Change the border');
	}

	run(name: string, op: string, args: Record<string, unknown>, prepare?: () => Promise<void>) {
		this.waiting++;
		const change = runOp(
			name,
			op,
			() => ({ ...args, path: 'map' }),
			'map',
			undefined,
			async (send) => {
				await prepare?.();
				return send();
			}
		);
		const read = () => {
			this.waiting--;
			return this.read();
		};
		return change.then(read, read);
	}

	copy() {
		clipboard.points = this.area!.points;

		try {
			window.localStorage.setItem(CLIPBOARD_KEY, JSON.stringify(clipboard.points));
		} catch {
			// Gameface can disable local storage.
		}
	}

	show({ places }: { places: BorderPlace[] }) {
		const { x, y, z } = places[this.shown++ % places.length];
		window.editor.threeManager.frame(new THREE.Vector3(x, y, z), 15);
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

@include line;
@include text;
@include check;
@include check-on;
@include link;
@include link-hover;
.label {
	flex: 0 0 100px;
	color: #abb3bd;
}
.label.short {
	flex-basis: 60px;
}
.text {
	color: #abb3bd;
	font-size: 12px;
}
.value {
	margin-right: 6px;
}
.button {
	margin-right: 4px;
}
.choice {
	min-width: 26px;
	padding: 0 7px;
	justify-content: center;
}
.box {
	flex: 0 0 10px;
	height: 10px;
	margin-right: 6px;
	border: 1px solid #6b737c;
	border-radius: 2px;
}
</style>
