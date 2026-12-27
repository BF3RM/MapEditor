export interface ChartData {
	// The x axis runs from 0 to xMax, in metres without xUnit.
	xMax: number;
	xUnit?: string;
	// [x, y] vertices of the curve, joined with straight lines.
	points: [number, number][];
	// A second curve on the same axes, in compareColor.
	compare?: [number, number][];
	// The y axis covers the points and these bounds when they are given.
	yMin?: number;
	yMax?: number;
	yUnit?: string;
	marker?: [number, number];
}

export const curveColor = '#65b5ed';
export const compareColor = '#e08a4f';

// Space around the plot in canvas pixels.
export const chartLeft = 64;
export const chartRight = 40;
const chartTop = 16;
const chartBottom = 38;
// The room that a label of an axis needs, in canvas pixels.
const labelWidth = 60;
const labelHeight = 16;

// 1, 2 or 5 times a power of ten, so that the span has about five steps, or as many as there is room for.
function niceStep(span: number, room: number) {
	const rough = span / Math.min(5, room);
	const power = Math.pow(10, Math.floor(Math.log(rough) / Math.LN10));
	const scaled = rough / power;
	// The margin absorbs rounding, such as 0.2 / 0.1 giving 2.0000000000000004.
	return (scaled <= 1.001 ? 1 : scaled <= 2.001 ? 2 : scaled <= 5.001 ? 5 : 10) * power;
}

function label(value: number) {
	return String(Number(value.toPrecision(6)));
}

const drawn = new WeakMap<Element, ChartData>();
const observer =
	typeof ResizeObserver === 'undefined'
		? null
		: new ResizeObserver((entries) =>
				entries.forEach(({ target }) => paint(target as HTMLCanvasElement, drawn.get(target)!))
		  );

/** Draws a chart, and again when its canvas gets another size. */
export function drawChart(canvas: HTMLCanvasElement, chart: ChartData) {
	drawn.set(canvas, chart);
	observer?.observe(canvas);
	paint(canvas, chart);
}

function paint(canvas: HTMLCanvasElement, chart: ChartData) {
	// With another size than on the page the text would be stretched. A hidden canvas has none.
	if (canvas.clientWidth && canvas.clientHeight) {
		canvas.width = canvas.clientWidth;
		canvas.height = canvas.clientHeight;
	}
	const context = canvas.getContext('2d')!;
	const right = canvas.width - chartRight;
	const bottom = canvas.height - chartBottom;

	let low = chart.yMin !== undefined ? chart.yMin : Infinity;
	let high = chart.yMax !== undefined ? chart.yMax : -Infinity;
	const curves = [chart.compare || [], chart.points];
	for (const point of curves.flat()) {
		low = Math.min(low, point[1]);
		high = Math.max(high, point[1]);
	}
	if (!(high - low > 0.001)) {
		low -= 0.1;
		high += 0.1;
	}
	const yStep = niceStep(high - low, (bottom - chartTop) / labelHeight);
	const firstLine = Math.floor(low / yStep + 0.001);
	const lastLine = Math.ceil(high / yStep - 0.001);
	low = firstLine * yStep;
	high = lastLine * yStep;
	const xStep = niceStep(chart.xMax, (right - chartLeft) / labelWidth);

	const x = (value: number) => chartLeft + ((right - chartLeft) * value) / chart.xMax;
	const y = (value: number) => bottom - ((bottom - chartTop) * (value - low)) / (high - low);

	context.clearRect(0, 0, canvas.width, canvas.height);
	context.font = '14px sans-serif';
	context.textAlign = 'right';
	for (let line = firstLine; line <= lastLine; line++) {
		const value = line * yStep;
		context.fillStyle = line === 0 ? '#5a626c' : '#3b4148';
		context.fillRect(chartLeft, Math.round(y(value)), right - chartLeft, 1);
		context.fillStyle = '#abb3bd';
		context.fillText(label(value) + (chart.yUnit || ''), chartLeft - 8, y(value) + 5);
	}
	context.textAlign = 'center';
	for (let i = 0; i * xStep <= chart.xMax * 1.0001; i++) {
		const value = i * xStep;
		context.fillStyle = '#3b4148';
		context.fillRect(Math.round(x(value)), chartTop, 1, bottom - chartTop);
		context.fillStyle = '#abb3bd';
		context.fillText(label(value) + (chart.xUnit || ' m'), x(value), bottom + 24);
	}
	context.textAlign = 'start';

	context.lineWidth = 3;
	curves.forEach((points, curve) => {
		context.strokeStyle = curve === 0 ? compareColor : curveColor;
		context.beginPath();
		// Gameface draws nothing for a path that starts with lineTo.
		points.forEach((point, i) =>
			i ? context.lineTo(x(point[0]), y(point[1])) : context.moveTo(x(point[0]), y(point[1]))
		);
		context.stroke();
	});

	if (chart.marker) {
		const [markerX, markerY] = chart.marker;
		context.fillStyle = '#f2b354';
		context.fillRect(Math.round(x(markerX)), chartTop, 1, bottom - chartTop);
		context.fillRect(x(markerX) - 4, y(markerY) - 4, 9, 9);
	}
}
