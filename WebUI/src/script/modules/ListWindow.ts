// Scroll maths for the virtualised lists. Imports nothing, so tests/run.sh can test it offline.

export function maxScroll(contentHeight: number, viewportHeight: number): number {
	return Math.max(0, contentHeight - viewportHeight);
}

export function clampScroll(scrollTop: number, contentHeight: number, viewportHeight: number): number {
	return Math.min(Math.max(0, scrollTop || 0), maxScroll(contentHeight, viewportHeight));
}

/**
 * Rows to render: [start, end). The scroll position is clamped first: right after the list got
 * shorter, or was scrolled before its new height was laid out, the position can lie past the end.
 */
export function visibleRange(
	scrollTop: number,
	viewportHeight: number,
	rowHeight: number,
	rowCount: number,
	buffer: number
): { start: number; end: number } {
	const top = clampScroll(scrollTop, rowCount * rowHeight, viewportHeight);
	return {
		start: Math.max(0, Math.floor(top / rowHeight) - buffer),
		end: Math.min(rowCount, Math.ceil((top + viewportHeight) / rowHeight) + buffer)
	};
}

/** Scroll position that shows the row a quarter down the viewport, or null if it is in view already. */
export function scrollToReveal(
	index: number,
	scrollTop: number,
	viewportHeight: number,
	rowHeight: number,
	rowCount: number
): number | null {
	const contentHeight = rowCount * rowHeight;
	const current = clampScroll(scrollTop, contentHeight, viewportHeight);
	const rowTop = index * rowHeight;
	if (rowTop >= current && rowTop + rowHeight <= current + viewportHeight) {
		return null;
	}
	return clampScroll(rowTop - 0.25 * viewportHeight, contentHeight, viewportHeight);
}

export const MIN_THUMB = 24;

/** Scrollbar thumb in track pixels, or null when everything fits. */
export function thumbFor(
	scrollTop: number,
	contentHeight: number,
	viewportHeight: number,
	trackHeight: number
): { top: number; height: number } | null {
	const max = maxScroll(contentHeight, viewportHeight);
	if (max <= 0 || trackHeight <= 0) {
		return null;
	}
	const height = Math.min(trackHeight, Math.max(MIN_THUMB, (trackHeight * viewportHeight) / contentHeight));
	const top = ((trackHeight - height) * clampScroll(scrollTop, contentHeight, viewportHeight)) / max;
	return { top, height };
}

/** Scroll position for a thumb whose upper edge is at `thumbTop` track pixels. */
export function scrollForThumb(
	thumbTop: number,
	contentHeight: number,
	viewportHeight: number,
	trackHeight: number
): number {
	const thumb = thumbFor(0, contentHeight, viewportHeight, trackHeight);
	if (!thumb || trackHeight <= thumb.height) {
		return 0;
	}
	const max = maxScroll(contentHeight, viewportHeight);
	return clampScroll((thumbTop / (trackHeight - thumb.height)) * max, contentHeight, viewportHeight);
}
