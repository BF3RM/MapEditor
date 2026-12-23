// The click that enters an input selects its text, so that typing replaces it. The next click sets the cursor. A drag
// keeps the part that it selected.
function selectText(e: MouseEvent) {
	const input = e.target as HTMLInputElement;
	if (input.tagName !== 'INPUT' || input === document.activeElement) return;

	// The press moves the focus and sets the cursor, so the selection waits for the release.
	const release = () => {
		document.removeEventListener('mouseup', release, true);
		if (input === document.activeElement && input.selectionStart === input.selectionEnd) input.select();
	};
	document.addEventListener('mouseup', release, true);
}

document.addEventListener('mousedown', selectText, true);
