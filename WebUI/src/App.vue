<template>
	<div id="page" :style="pageStyle">
		<ActiveView />
		<v-popover></v-popover>
	</div>
</template>
<script lang="ts">
import { defineComponent } from '@vue/composition-api';
import '@/style/reset.scss';
import '@/style/style.scss';

import 'perfect-scrollbar/css/perfect-scrollbar.css';
import './style/icons.scss';

import ActiveView from '@/script/components/Views/ActiveView.vue';
import { desktopWindows } from '@/script/modules/DesktopWindows';

export default defineComponent({
    name: 'App',
    components: {
        ActiveView
    },
    computed: {
        // The editor fills the game area. Desktop windows show docked views placed outside it.
        pageStyle(): Record<string, string> {
            return { width: desktopWindows.width + 'px', height: desktopWindows.height + 'px' };
        }
    },
    mounted() {
        console.log('UI RELOADED');
        this.$nextTick(() => {
            window.vext.SendEvent('UIReloaded');
        });
    },
    beforeDestroy() {
        console.log('Reloading UI');
        // Hack to force a complete UI reload when a component is destroyed because we did a hot-reload

        // eslint-disable-next-line no-self-assign
        window.location = window.location;
    }
});
</script>

<style scoped>
#viewport-component * {
	background: none !important;
}
</style>
<style>
.lm_splitter {
	position: relative;
	z-index: 0;
	opacity: 0.5;
}
.lm_drag_handle:hover {
	opacity: 0;
}
.lm_splitter:hover,
.lm_splitter.lm_dragging {
	background: #409eff;
}
.lm_header {
	overflow: visible;
	position: relative;
	z-index: 0;
}
.selectBox {
	border: 1px solid #55aaff;
	background-color: rgba(75, 160, 255, 0.3);
	position: fixed;
}
</style>
