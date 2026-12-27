<template>
	<!-- Gameface does not render <select>: it stacks every option and never selects one. -->
	<div class="select-menu" :class="{ open }">
		<div class="select-value" :title="currentLabel" @click="toggle">
			<div class="select-label" :class="{ placeholder: !current }">{{ currentLabel }}</div>
			<span class="select-caret"></span>
		</div>
		<div v-if="open" ref="dropdown" v-over-level class="select-dropdown" :style="dropdownStyle">
			<div
				v-for="option in choices"
				:key="String(option.value)"
				class="select-option"
				:class="{ active: option.value === value, pictured: option.picture }"
				:title="option.label"
				@click="pick(option.value)"
			>
				<img v-if="option.picture" :src="option.picture" />
				{{ option.label }}
			</div>
		</div>
	</div>
</template>

<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { desktopBounds } from '@/script/modules/DesktopWindows';

export interface SelectOption {
	value: any;
	label: string;
	picture?: string;
}

const optionHeight = 22;
// Of an option with a picture.
const picturedHeight = 42;
const maxHeight = 320;

@Component
export default class SelectMenu extends Vue {
	@Prop({ default: undefined }) value!: any;
	// A string is its own label.
	@Prop({ default: () => [] }) options!: (SelectOption | string)[];
	@Prop({ default: '' }) placeholder!: string;

	open = false;
	dropdownStyle: Record<string, string> = {};
	shownTop = 0;

	$refs!: {
		dropdown?: HTMLElement;
	};

	get choices(): SelectOption[] {
		return this.options.map((option) => (typeof option === 'string' ? { value: option, label: option } : option));
	}

	get current(): SelectOption | undefined {
		return this.choices.find((option) => option.value === this.value);
	}

	get currentLabel(): string {
		return this.current ? this.current.label : this.placeholder;
	}

	toggle() {
		if (this.open) {
			this.close();
		} else {
			this.show();
		}
	}

	show() {
		const rect = this.$el.getBoundingClientRect();
		this.shownTop = rect.top;
		const area = desktopBounds(rect.left, rect.top);
		const below = area.y + area.height - rect.bottom;
		const above = rect.top - area.y;
		const heights = this.choices.map(({ picture }) => (picture ? picturedHeight : optionHeight));
		const wanted = Math.min(
			heights.reduce((sum, height) => sum + height, 10),
			maxHeight
		);
		const up = below < wanted && above > below;
		const height = Math.min(wanted, up ? above : below);

		// The options can be wider than the menu, so near the right edge they grow to the left.
		const isRight = rect.left + rect.right > 2 * area.x + area.width;

		this.dropdownStyle = {
			...(isRight ? { right: window.innerWidth - rect.right + 'px' } : { left: rect.left + 'px' }),
			minWidth: rect.width + 'px',
			maxHeight: height + 'px',
			top: (up ? rect.top - height : rect.bottom) + 'px'
		};
		this.open = true;

		document.addEventListener('mousedown', this.onOutside, true);
		document.addEventListener('scroll', this.onScroll, true);
		document.addEventListener('keydown', this.onKey);
		window.addEventListener('resize', this.close);

		this.$nextTick(this.moveToBody);
	}

	// Gameface clips fixed elements to a scrolling ancestor.
	moveToBody() {
		if (this.$refs.dropdown) {
			document.body.appendChild(this.$refs.dropdown);
		}
	}

	close() {
		if (this.$refs.dropdown) {
			this.$el.appendChild(this.$refs.dropdown);
		}

		this.open = false;

		document.removeEventListener('mousedown', this.onOutside, true);
		document.removeEventListener('scroll', this.onScroll, true);
		document.removeEventListener('keydown', this.onKey);
		window.removeEventListener('resize', this.close);
	}

	pick(value: any) {
		this.close();
		this.$emit('input', value);
	}

	onOutside(event: Event) {
		const target = event.target as Node;

		if (!this.$el.contains(target) && !this.$refs.dropdown?.contains(target)) {
			this.close();
		}
	}

	// The list itself scrolls too.
	onScroll() {
		if (this.$el.getBoundingClientRect().top !== this.shownTop) this.close();
	}

	onKey(event: KeyboardEvent) {
		if (event.key === 'Escape' || event.keyCode === 27) {
			this.close();
		}
	}

	beforeDestroy() {
		this.close();
	}
}
</script>

<style lang="scss" scoped>
.select-menu {
	position: relative;
	min-width: 0;
}

.select-value {
	display: flex;
	align-items: center;
	height: 22px;
	padding: 0 6px;
	box-sizing: border-box;
	background-color: #1e2125;
	border: 1px solid #15181b;
	border-radius: 3px;
	color: #dfe3e8;
	cursor: pointer;
	user-select: none;
}

.select-value:hover,
.open .select-value {
	border-color: #65b5ed;
}

.select-label {
	flex: 1 1 auto;
	min-width: 0;
	line-height: 20px;
	overflow: hidden;
	white-space: nowrap;
	text-overflow: ellipsis;
}

.select-label.placeholder {
	color: #abb3bd;
}

/* CSS triangle: glyph arrows are not in the packaged font. */
.select-caret {
	flex: 0 0 auto;
	width: 0;
	height: 0;
	margin-left: 6px;
	border-top: 5px solid #abb3bd;
	border-left: 4px solid transparent;
	border-right: 4px solid transparent;
}

.select-dropdown {
	position: fixed;
	padding: 4px;
	box-sizing: border-box;
	overflow-y: auto;
	background-color: #292d32;
	border: 1px solid #15181b;
	border-radius: 4px;
	box-shadow: 0 5px 18px rgba(0, 0, 0, 0.45);
	z-index: 1000;
}

.select-option {
	height: 22px;
	line-height: 22px;
	padding: 0 8px;
	border-radius: 2px;
	color: #dfe4ea;
	white-space: nowrap;
	cursor: pointer;
	user-select: none;
}

.select-option.pictured {
	display: flex;
	align-items: center;
	height: 42px;
}

.select-option img {
	width: 64px;
	height: 36px;
	margin-right: 8px;
	border-radius: 2px;
}

.select-option:hover {
	background-color: #65b5ed;
	color: #1b1e22;
}

.select-option.active {
	color: #65b5ed;
}

.select-option.active:hover {
	color: #1b1e22;
}
</style>
