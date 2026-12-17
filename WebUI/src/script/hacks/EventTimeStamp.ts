/**
 * Gameface (Cohtml 2.2.7) events have no `timeStamp`: it is undefined on every Event.
 *
 * Vue 2.6+ wraps each DOM listener in a guard against an event that started before the listener was attached
 * (vue/src/platforms/web/runtime/modules/events.ts, `useMicrotaskFix`): a bubbled event (target !== currentTarget)
 * only reaches the handler when `e.timeStamp >= attachedTimestamp` or `e.timeStamp <= 0`. With undefined both are
 * false, so every listener on a PARENT of the element actually clicked was skipped, silently. Measured in game on
 * the terrain toolbar (2026-12-17): a press on a slider's track ran its @mousedown, a press on the filled part or
 * the thumb (children of the slider) did nothing -- "the slider sometimes doesn't respond". Any Vue listener on a
 * container with child elements had the same hole.
 *
 * 0 is the value Vue itself treats as "this environment's timeStamp is unusable, always fire" (#9462, #9681).
 * Browsers that have a real timeStamp are untouched.
 */
if (
	typeof Event !== 'undefined' &&
	!('timeStamp' in Event.prototype) &&
	document.createEvent('Event').timeStamp === undefined
) {
	Object.defineProperty(Event.prototype, 'timeStamp', {
		configurable: true,
		get() {
			return 0;
		}
	});
}

export {};
