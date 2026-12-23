import type { AnimationInspection, AnimationWeapon } from '@/script/modules/RimeRequests';

export interface WeaponMotion {
	// The node id of the clip controller, which is what a new motion takes the place of.
	controller: string;
	// The packed id of the clip controller. null when the preview cannot play it.
	assetId: number | null;
	// Its name in the game's files.
	name: string;
	// A motion that both views play has both.
	views: string[];
	stance: string | null;
	seconds: number;
	// Whether it can have versions by loaded rounds. The game holds some motions as a pose, and it does more than play the
	// third-person ones and those that no sequence plays.
	canHaveVersions: boolean;
	additive: boolean;
	// Whether Rime can read the motion, for the Blender reference scene. A motion can be replaced either way.
	readable: boolean;
}

export interface WeaponAction {
	id: string;
	label: string;
	// The attachment that the action is for, empty for the weapon itself.
	attachment: string;
	// Whether the soldier's own movement plays it, such as a jump, and not what the weapon does.
	isMovement: boolean;
	firstPerson: WeaponMotion[];
	thirdPerson: WeaponMotion[];
}

// The shortest time between two poses of the game.
const tick = 1 / 60;

// The actions of a weapon with the motions each view can play for them, from an inspect_animation report. An action can
// have several motions for one stance: the report follows the weapon and not the state that selects between them.
export function weaponActions(report: AnimationInspection, weapon: AnimationWeapon): WeaponAction[] {
	const actions = new Map<string, WeaponAction>();
	// Rime gives the words in the order to list them.
	const words = report.weaponWords!;

	for (const clip of weapon.clips) {
		const node = report.nodes[clip.controller];
		const name = node?.name || clip.controller;
		const attachment = clip.attachment ? words.attachments[clip.attachment] || clip.attachment : '';
		const id = (clip.attachment || '') + ':' + (clip.action || name);
		let action = actions.get(id);
		if (!action) {
			const label = (clip.action && words.actions[clip.action]) || clip.action || name;
			const isMovement = words.movements.includes(clip.action!);
			action = { id, label, attachment, isMovement, firstPerson: [], thirdPerson: [] };
			actions.set(id, action);
		}

		const animation = node?.refs.find((link) => link.field === 'Anim')?.resolution.nodes[0];
		const header = animation ? report.nodes[animation]?.clip : null;
		const motion: WeaponMotion = {
			controller: clip.controller,
			assetId: clip.assetId,
			name,
			views: clip.views,
			stance: clip.stance,
			seconds: clip.seconds,
			canHaveVersions: clip.views.includes('firstPerson') && clip.seconds > tick && clip.sequences.length > 0,
			additive: !!header?.additive,
			readable: header?.payload === 'decoded'
		};
		if (clip.views.includes('firstPerson')) action.firstPerson.push(motion);
		if (clip.views.includes('thirdPerson')) action.thirdPerson.push(motion);
	}

	const order = Object.values(words.actions);
	const position = (action: WeaponAction) => (order.indexOf(action.label) + order.length + 1) % (order.length + 1);
	return [...actions.values()].sort(
		(a, b) => a.attachment.localeCompare(b.attachment) || position(a) - position(b) || a.id.localeCompare(b.id)
	);
}
