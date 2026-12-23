interface IMenuEntry {
	type: string;
	children: IMenuEntry[];
	entries?: Map<string, IMenuEntry>;
	label?: string;
	callback?: () => void;
	// Returns why the entry is unavailable, or '' when it can be used.
	disabled?: () => string;
}

export default IMenuEntry;
