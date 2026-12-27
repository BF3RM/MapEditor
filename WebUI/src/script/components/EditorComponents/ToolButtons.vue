<template>
	<div class="tool-buttons">
		<div
			v-for="tool in tools"
			:key="tool"
			v-tooltip="looks[tool].name"
			class="tool"
			:class="{ active: tool === active }"
			@click="$emit('pick', tool)"
		>
			<img class="icon" :src="iconFor(tool)" alt="" />
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';

// A group of buttons for the tools of the level view and of the previews.
@Component
export default class ToolButtons extends Vue {
	@Prop({ required: true }) tools!: string[];
	@Prop({ default: '' }) active!: string;

	looks: Record<string, { name: string; icon: string }> = {
		select: { name: 'Select', icon: 'cursor-default-outline' },
		translate: { name: 'Move', icon: 'cursor-move' },
		rotate: { name: 'Rotate', icon: 'rotate-3d' },
		scale: { name: 'Scale', icon: 'arrow-expand' },
		terrain: { name: 'Terrain (T): sculpt and paint the ground', icon: 'terrain' },
		map: { name: 'Map: border, minimap and water', icon: 'map-outline' },
		world: { name: 'World space', icon: 'earth' },
		local: { name: 'Local space', icon: 'cube-outline' }
	};

	// Gameface port: toolbar gizmo icons are <img> (SVG-in-CSS / -webkit-mask do
	// not render in Gameface; only <img> and <img>-loaded PNGs do).
	iconFor(tool: string): string {
		// eslint-disable-next-line @typescript-eslint/no-var-requires
		return require(`@/icons/editor/${this.looks[tool].icon}.png`);
	}
}
</script>
<style lang="scss" scoped>
.tool-buttons {
	display: flex;
	flex-direction: row;
	border: 1px solid #15181b;
	border-radius: 3px;
	overflow: hidden;
}
.tool {
	width: 30px;
	height: 26px;
	display: flex;
	align-items: center;
	justify-content: center;
	background-color: #1e2125;
	cursor: pointer;
}
.tool:hover {
	background-color: #33383f;
}
.tool.active {
	background-color: #2c4a62;
	border-bottom: 2px solid #65b5ed;
}
.icon {
	width: 17px;
	height: 17px;
	pointer-events: none;
}
</style>
