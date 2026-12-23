import { keyName } from '@/script/modules/Graph';
import { inEngine } from '@/script/modules/VEXT';

// Gameface does not move the focus with Tab. This goes through the inputs of the panel or window that has the focus.
function moveFocus(e: KeyboardEvent) {
	const input = document.activeElement as HTMLInputElement | null;
	if (keyName(e) !== 'tab' || input?.tagName !== 'INPUT') return;

	const panel = input.closest('.dock-view, .window') || document.body;
	const inputs = Array.from(panel.querySelectorAll('input')).filter(
		(other) => !other.disabled && other.getBoundingClientRect().height > 0
	);
	const next = inputs[inputs.indexOf(input) + (e.shiftKey ? -1 : 1)];

	e.preventDefault();
	if (next) {
		next.focus();
		next.select();
	}
}

if (inEngine) document.addEventListener('keydown', moveFocus, true);
