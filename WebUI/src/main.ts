// Before Vue: Gameface events have no timeStamp, which made Vue drop bubbled events (see the file).
import '@/script/hacks/EventTimeStamp';
import Vue from 'vue';
import App from './App.vue';
import store from './store';
// import VTooltip from 'v-tooltip'; // disabled in Gameface (throws) — see Vue.directive below
import '@/script/hacks/DoubleClick';
import '@/script/hacks/HTMLDivElement';
import '@/script/hacks/SelectOnClick';
import '@/script/hacks/TabKey';
import ElementUI from 'element-ui';
import 'element-ui/lib/theme-chalk/index.css';
import './style/types.scss';
import { Log, LogError } from '@/script/modules/Logger';
import VEXTInterface, { inEngine } from '@/script/modules/VEXT';
import Editor from '@/script/Editor';
import TypeDocumentationLink from '@/script/components/EditorComponents/Inspector/EBXComponents/TypeDocumentationLink.vue';
import Property from '@/script/components/EditorComponents/Inspector/EBXComponents/Property.vue';
import Reference from '@/script/components/EditorComponents/Inspector/EBXComponents/ReferenceProperty.vue';
import Partition from '@/script/components/EditorComponents/Inspector/EBXComponents/Partition.vue';
import Instance from '@/script/components/EditorComponents/Inspector/EBXComponents/InstanceProperty.vue';
import { overLevel } from '@/script/modules/LevelView';
import { capitalize, removeExtension } from './filters';

const locale = require('element-ui/lib/locale/lang/en');

const debugMode: boolean = !inEngine;

// Gameface port: console.* is EXPENSIVE in-engine — each call is serialized and
// buffered by the engine logger. The codebase logs on hot paths (every command,
// message, mouse pick, render). Under fast interaction this steady I/O + string
// allocation surfaces as periodic multi-second stalls (the log buffer flushes / GC
// runs, the thread freezes ~1-2s, then recovers). Silence the high-volume levels
// in-engine; keep error/warn (low volume, genuinely useful). The in-game Logs panel
// is fed by window.Log / signals.onLog, NOT console.*, so nothing is lost there.
if (inEngine) {
	const __noop = () => undefined;
	// eslint-disable-next-line no-console
	console.log = __noop;
	// eslint-disable-next-line no-console
	console.info = __noop;
	// eslint-disable-next-line no-console
	console.debug = __noop;
}

window.debug = debugMode;
window.editor = new Editor(debugMode);
window.Log = Log;
window.LogError = LogError;

document.addEventListener('contextmenu', (e) => e.preventDefault());

// Vue stops all updates of the page after an error while it changes the page, and the engine writes no page error to
// its log. So the first errors go to the client log through Lua, each once: a component that throws in every render
// would freeze the game with its log lines.
const reportedErrors = new Set<string>();

function reportError(error: any, source: string) {
	if (!inEngine) {
		// eslint-disable-next-line no-console
		console.error(source, error);
		return;
	}

	const text = source + ': ' + (error?.stack || error);
	if (reportedErrors.has(text) || reportedErrors.size === 50) return;

	reportedErrors.add(text);
	WebUI.Call('DispatchEventLocal', 'MapEditor:PageError', JSON.stringify(text));
}

Vue.config.errorHandler = (error, _vm, info) => reportError(error, 'Vue ' + info);
window.addEventListener('error', (e) => reportError(e.error || e.message, 'Page'));
window.addEventListener('unhandledrejection', (e) => reportError(e.reason, 'Promise'));

Vue.directive('over-level', overLevel);

// Gameface port: the v-tooltip LIBRARY uses document.createRange() (missing in Gameface)
// and `instanceof` on undefined globals -> it THREW on every bind/unbind/hover, spamming
// exceptions and dropping clicks. Replace it with a tiny hand-rolled `v-tooltip` that
// shows a single floating <div> above the hovered element. position:fixed + appended to
// <body> so it's never clipped by a panel's overflow.
// Vue.use(VTooltip);
const __TIP_WIDTH = 360;
let __tipEl: HTMLElement | null = null;
function __getTip(): HTMLElement {
	if (!__tipEl) {
		__tipEl = document.createElement('div');
		__tipEl.style.cssText =
			'position:fixed;z-index:2147483647;pointer-events:none;background:#0b0e16;' +
			'color:#dfe4ea;font-size:12px;line-height:1.4;font-family:sans-serif;padding:4px 8px;border-radius:4px;' +
			`border:1px solid #05070b;max-width:${__TIP_WIDTH}px;` +
			'white-space:pre-wrap;display:none;box-shadow:0 2px 8px rgba(0,0,0,0.5);';
		document.body.appendChild(__tipEl);
	}
	return __tipEl;
}
// Gameface lays the box out later, so its size cannot be measured here.
function __showTip(el: HTMLElement, text: string) {
	if (!text) return;
	const tip = __getTip();
	tip.textContent = text;
	const r = el.getBoundingClientRect();
	const center = r.left + r.width / 2;
	const half = __TIP_WIDTH / 2;
	const atLeft = center < half;
	const atRight = center > window.innerWidth - half;
	const below = r.top < 100;

	tip.style.left = atRight ? 'auto' : (atLeft ? r.left : center) + 'px';
	tip.style.right = atRight ? window.innerWidth - r.right + 'px' : 'auto';
	tip.style.transform = atLeft || atRight ? 'none' : 'translateX(-50%)';
	tip.style.top = below ? r.bottom + 6 + 'px' : 'auto';
	tip.style.bottom = below ? 'auto' : window.innerHeight - r.top + 6 + 'px';
	tip.style.display = 'block';
}
function __hideTip() {
	if (__tipEl) __tipEl.style.display = 'none';
}
Vue.directive('tooltip', {
	bind(el, binding) {
		const anyEl = el as any;
		anyEl.__tipText = binding.value;
		anyEl.__tipEnter = () => __showTip(el as HTMLElement, anyEl.__tipText);
		anyEl.__tipLeave = () => __hideTip();
		el.addEventListener('mouseenter', anyEl.__tipEnter);
		el.addEventListener('mouseleave', anyEl.__tipLeave);
		el.addEventListener('mousedown', anyEl.__tipLeave);
	},
	update(el, binding) {
		(el as any).__tipText = binding.value;
	},
	unbind(el) {
		const anyEl = el as any;
		if (anyEl.__tipEnter) el.removeEventListener('mouseenter', anyEl.__tipEnter);
		if (anyEl.__tipLeave) {
			el.removeEventListener('mouseleave', anyEl.__tipLeave);
			el.removeEventListener('mousedown', anyEl.__tipLeave);
		}
		__hideTip();
	}
});

// Gameface does not draw the title attribute.
if (inEngine) {
	let hovered: HTMLElement | null = null;
	let delay = 0;

	const leave = () => {
		if (!hovered) return;
		window.clearTimeout(delay);
		__hideTip();
		hovered = null;
	};

	document.addEventListener('mouseover', (e) => {
		const el = (e.target as HTMLElement).closest('[title]') as HTMLElement | null;
		if (el === hovered) return;

		leave();
		if (!el) return;

		hovered = el;
		delay = window.setTimeout(() => __showTip(el, el.getAttribute('title')!), 500);
	});
	document.addEventListener('mousedown', leave);
}

Vue.use(ElementUI, { locale });
Vue.component('TypeDocumentationLink', TypeDocumentationLink);
Vue.component('Property', Property);
Vue.component('Reference', Reference);
Vue.component('Partition', Partition);
Vue.component('Instance', Instance);

Vue.filter('capitalize', capitalize);
Vue.filter('removeExt', removeExtension);

function start(vext: VEXTInterface) {
	window.vext = vext;
	new Vue({
		render: (h) => h(App),
		store
	}).$mount('#app');
}

// Browser mode is for development builds only: the game build carries neither the emulator nor its sample data.
if (inEngine) {
	start(new VEXTInterface(null));
} else if (process.env.NODE_ENV !== 'production') {
	import('@/script/modules/VEXTemulator').then(({ VEXTemulator }) => {
		// Swap levels without a rebuild, e.g. loadLevel('Levels/MP_007/MP_007').
		(window as any).loadLevel = (path?: string, game?: string) => VEXTemulator.LoadWebXLevel(path, game);
		start(new VEXTInterface(new VEXTemulator()));
	});
}
