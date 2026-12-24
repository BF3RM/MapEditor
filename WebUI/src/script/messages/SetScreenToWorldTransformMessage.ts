import { Message } from '@/script/messages/Message';
import { Vec3 } from '@/script/types/primitives/Vec3';
import { Vec2 } from '@/script/types/primitives/Vec2';

let lastRayId = 0;

/** A new `id` for a ray whose answer matters. */
export function nextRayId(): number {
	return ++lastRayId;
}

export class SetScreenToWorldTransformMessage extends Message {
	/** `id` comes back with the answer, to tell which ray it belongs to. */
	constructor(
		public direction: Vec3,
		public coordinates: Vec2,
		public position: Vec3 = Vec3.Zero,
		public id?: number
	) {
		super('SetScreenToWorldPositionMessage');
	}
}
