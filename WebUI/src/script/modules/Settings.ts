export interface SettingOption {
	value: number;
	label: string;
}

// How a setting is shown and typed. It is a decimal number without a kind.
export interface Setting {
	label: string;
	kind?: 'int' | 'bool';
	options?: SettingOption[];
	unit?: string;
	step?: number;
	min?: number;
	max?: number;
	// A stored value that means something else than its number.
	special?: SettingOption;
	hint?: string;
	// Shows a slider below the number. It reaches from min to three times the value that it was, and not beyond max. A
	// value that was 0 needs max for it.
	slider?: boolean;
}

export function formatSetting({ options, special }: Pick<Setting, 'options' | 'special'>, value: unknown): string {
	if (special && value === special.value) return special.label;
	const option = options?.find((item) => item.value === Number(value));
	if (option) return option.label;
	if (typeof value === 'boolean') return value ? 'Yes' : 'No';
	return typeof value === 'number' ? String(Math.round(value * 10000) / 10000) : String(value);
}
