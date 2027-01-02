<template>
	<!-- Uses the styles of the overlay menu next to it (ViewportComponent). -->
	<span class="overlay-menu lighting-menu">
		<span class="overlay-button" :class="{ open, off: previewing }" @click="$emit('toggle')">
			Lighting<span class="caret">▾</span>
		</span>
		<span v-if="open" class="overlay-popover lighting-popover">
			<span v-if="!ready" class="note">
				No presets. They come from the VEManager mod, which is not running on this server.
			</span>
			<template v-else>
				<span class="row master" :class="{ muted: !previewing }" @click="restore">
					<span class="label">Back to the lighting of the game</span>
				</span>
				<span class="sep" />
				<span class="presets">
					<template v-for="group in groups">
						<span :key="group.title" class="note">{{ group.title }}</span>
						<span v-for="name in group.names" :key="group.title + name" class="row" @click="show(name)">
							<span class="box" :class="{ checked: name === shown }"><span class="tick" /></span>
							<span class="label">{{ name }}</span>
						</span>
					</template>
				</span>
				<span class="sep" />
				<span class="note">Only you see the change. It is not saved.</span>
			</template>
		</span>
	</span>
</template>

<script lang="ts">
import { defineComponent } from 'vue';
import { signals } from '@/script/modules/Signals';

/** An empty Lua table arrives as {}. */
const list = (value: any): string[] => (Array.isArray(value) ? value : []);

/** The lighting presets of the level (ext/Client/LightingPresets.lua). A click shows one at once, the list stays open. */
export default defineComponent({
	name: 'LightingMenu',
	props: { open: { type: Boolean, default: false } },
	data() {
		return {
			ready: false,
			previewing: false,
			shown: '',
			level: [] as string[],
			map: [] as string[],
			builtIn: [] as string[]
		};
	},
	computed: {
		groups(): { title: string; names: string[] }[] {
			return [
				{ title: 'Presets of this map', names: this.map },
				{ title: 'The level itself', names: this.level },
				{ title: 'From VEManager', names: this.builtIn }
			].filter((group) => group.names.length > 0);
		}
	},
	watch: {
		open(open: boolean) {
			if (open) {
				window.vext.SendEvent('RequestLightingPresets', null);
			}
		}
	},
	mounted() {
		signals.setLightingPresets.connect((presets: any) => {
			this.ready = presets.ready === true;
			this.previewing = presets.previewing === true;
			this.shown = presets.shown || '';
			this.level = presets.level ? [presets.level] : [];
			this.map = list(presets.map);
			this.builtIn = list(presets.builtIn);
		});
	},
	methods: {
		show(name: string) {
			window.vext.SendEvent('ShowLightingPreset', name);
		},
		restore() {
			if (this.previewing) {
				window.vext.SendEvent('RestoreLighting', null);
			}
		}
	}
});
</script>

<style lang="scss">
.lighting-menu {
	margin-right: 6px;
}
.lighting-popover {
	width: 240px;
}
/* A map can have more than twenty presets. */
.lighting-popover .presets {
	display: block;
	max-height: 320px;
	overflow-y: auto;
}
.lighting-popover .note {
	display: block;
	padding: 4px 10px;
	font-size: 11px;
	color: #6f8298;
}
</style>
