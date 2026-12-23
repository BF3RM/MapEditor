// https://github.com/NicolasDeveloper/guid-typescript/blob/12d4415d770c6ba746cbd85c852acde0eec19f62/lib/guid.ts
// Modified toJSON
export class Guid {
	public static EMPTY = '00000000-0000-0000-0000-000000000000';

	public static isGuid(guid: any) {
		const value: string = guid.toString();
		return guid && (guid instanceof Guid || Guid.validator.test(value));
	}

	public static create(guid?: string): Guid {
		if (!guid) {
			guid = [Guid.gen(2), Guid.gen(1), Guid.gen(1), Guid.gen(1), Guid.gen(3)].join('-');
		}
		return new Guid(guid);
	}

	public static createEmpty(): Guid {
		return new Guid();
	}

	private static validator = /^[a-z0-9]{8}-[a-z0-9]{4}-[a-z0-9]{4}-[a-z0-9]{4}-[a-z0-9]{12}$/i;

	private static gen(count: number) {
		let out: string = '';
		for (let i: number = 0; i < count; i++) {
			out += (((1 + Math.random()) * 0x10000) | 0).toString(16).substring(1);
		}
		return out;
	}

	private value: string = Guid.EMPTY;

	public constructor(guid?: string) {
		if (guid && Guid.validator.test(guid)) {
			this.value = guid.toUpperCase();
		}
	}

	public static parse(guid: string) {
		return new Guid(guid);
	}

	/**
	 * The guid that this part of the object from has in the copy to. The ext makes the guid of a part from the guid of
	 * its object with an exclusive or (OffsetGuid).
	 */
	public inCopy(from: Guid, to: Guid): Guid {
		const digits = [...this.value].map((digit, index) => {
			if (digit === '-') return digit;

			const offset = parseInt(digit, 16) ^ parseInt(from.value[index], 16);
			return (offset ^ parseInt(to.value[index], 16)).toString(16);
		});

		return new Guid(digits.join(''));
	}

	/** Compares one Guid instance with another */
	public equals(other: Guid): boolean {
		return Guid.isGuid(other) && this.value.toUpperCase() === other.toString().toUpperCase();
	}

	public isEmpty(): boolean {
		return this.value === Guid.EMPTY;
	}

	public toString(): string {
		return this.value;
	}

	public toJSON(): any {
		return this.value;
	}
}
