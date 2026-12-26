<template>
	<div id="loading-view">
		<div class="panel">
			<div class="title">{{ info.title }}</div>
			<div class="step">{{ info.step }}</div>
			<div class="track"><div class="runner" /></div>
		</div>
	</div>
</template>

<script lang="ts">
import { defineComponent } from '@vue/composition-api';
import { LoadingInfo, signals } from '@/script/modules/Signals';

export default defineComponent({
	name: 'LoadingView',
	data() {
		return {
			info: { title: '', step: 'Loading resources' } as LoadingInfo
		};
	},
	mounted() {
		signals.setLoadingInfo.connect((info) => {
			this.info = info;
		});
	}
});
</script>

<style lang="scss" scoped>
#loading-view {
	width: 100%;
	height: 100%;
	display: flex;
	align-items: center;
	justify-content: center;

	.panel {
		width: 480px;
		padding: 22px 24px 24px;
		border-radius: 6px;
		background: rgba(31, 38, 51, 0.98);
	}

	.title {
		color: #fff;
		font-size: 20px;
		font-weight: 700;
	}

	.step {
		margin-top: 8px;
		color: #8fa6c0;
		font-size: 13px;
		line-height: 1.5;
		white-space: nowrap;
		overflow: hidden;
		text-overflow: ellipsis;
	}

	.track {
		height: 4px;
		margin-top: 18px;
		border-radius: 2px;
		overflow: hidden;
		background: rgba(22, 25, 36, 1);
	}

	.runner {
		width: 25%;
		height: 100%;
		border-radius: 2px;
		background: #0774e5;
		animation: run 1.6s linear infinite;
	}

	@keyframes run {
		from {
			transform: translateX(-100%);
		}

		to {
			transform: translateX(400%);
		}
	}
}
</style>
