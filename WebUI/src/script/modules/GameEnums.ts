import { asList, inEngine } from '@/script/modules/VEXT';

export interface EnumMember {
	name: string;
	value: number;
}

const members: Record<string, Promise<EnumMember[]>> = {};

// The members of an enum, sorted by value, as the running game defines them. Empty outside the game or for an
// unknown enum. One request per type.
export function enumMembers(type: string): Promise<EnumMember[]> {
	if (!inEngine) {
		return Promise.resolve([]);
	}
	if (!members[type]) {
		members[type] = window.vext
			.request('EnumValues', { type })
			.then(asList)
			.catch(() => {
				delete members[type];
				return [];
			});
	}
	return members[type];
}
