import Vue from 'vue';
import { trackDrag } from './Drag';
import type { AnimationView } from './InspectionGraph';
import { recordKey } from './Gameplay';
import type { GameplayAsset } from './Gameplay';
import type { AnimationClipLayer } from './RimeRequests';

// The animation state a gameplay document shares with its Details window: Details lists the clips and picks one, and
// the document plays it under the preview with the timeline.

// The soldier whose view animatables Rime walks for the weapon clips. It is the team soldier of every
// multiplayer level, and the preview finds its animatables by the guids Rime reports.
export const weaponCharacter = 'characters/soldiers/mpsoldier';

// The layers of one layers controller that play a clip in game.
export interface AnimationClipLayers {
	assetId: number;
	indices: number[];
}

export interface AnimationClip {
	controller: string;
	// The packed id of the weapon asset whose chooser branch reaches the clip. The preview soldier holds that weapon.
	weapon: number;
	// The guid of the view's AntAnimatableComponentData that plays the clip.
	actor: string;
	assetId: number;
	seconds: number;
	layers: AnimationClipLayers[];
	// The loaded rounds that choose the version of the clip.
	rounds?: number;
}

export type PreviewStance = 'stand' | 'crouch' | 'prone';
export type PreviewMove = 'none' | 'walk' | 'sprint';

// A trigger press or a reload. Times are in seconds. rounds is what the weapon has loaded from that time on.
export interface WeaponRun {
	id: number;
	reload: boolean;
	seconds: number;
	events: { time: number; name?: string; rounds?: number }[];
}

// What the soldier does that holds the weapon. Without rounds the magazine is full.
export interface WeaponInputs {
	aiming: boolean;
	stance?: PreviewStance;
	move?: PreviewMove;
	rounds?: number;
	run?: WeaponRun;
}

export interface AssetAnimation {
	// The document's current section.
	section: string;
	view: AnimationView;
	// Looks through the soldier's first person camera.
	eye: boolean;
	clip: AnimationClip | null;
	// Set while the author tries the weapon. The game then chooses the motions in place of the clip.
	inputs: WeaponInputs | null;
	loop: boolean;
	playing: boolean;
	// Where play starts, or the frame that holds while paused, in seconds.
	time: number;
	// The time of the playing clip as the engine last reported it, in seconds.
	playedTime: number;
}

const states: Record<string, AssetAnimation> = Vue.observable({});

export function assetAnimation(asset: GameplayAsset): AssetAnimation {
	const key = recordKey(asset.row);
	if (!states[key]) {
		Vue.set(states, key, {
			section: '',
			view: 'firstPerson',
			eye: false,
			clip: null,
			inputs: null,
			loop: true,
			playing: false,
			time: 0,
			playedTime: 0
		});
	}
	return states[key];
}

export function playClip(animation: AssetAnimation, clip: AnimationClip | null) {
	animation.clip = clip;
	animation.time = 0;
	animation.playedTime = 0;
	animation.playing = !!clip;
}

// The layers that play a clip, by layers controller.
export function clipLayers(layers: AnimationClipLayer[]): AnimationClipLayers[] {
	const byLayers = new Map<number, AnimationClipLayers>();
	for (const layer of layers) {
		if (layer.layersAssetId === null) continue;
		let entry = byLayers.get(layer.layersAssetId);
		if (!entry) {
			entry = { assetId: layer.layersAssetId, indices: [] };
			byLayers.set(layer.layersAssetId, entry);
		}
		if (!entry.indices.includes(layer.index)) entry.indices.push(layer.index);
	}
	return [...byLayers.values()];
}

// A controller for the level soldier to play while it holds the weapon. weapon is the packed id of the Ant weapon asset
// the soldier holds, actor the guid of the view's AntAnimatableComponentData. It plays from time in seconds, or holds
// the frame at time while not playing.
export interface PreviewAnimation {
	weapon: number;
	actor: string;
	assetId: number;
	view: 'first' | 'third';
	loop: boolean;
	time: number;
	playing: boolean;
	layers: AnimationClipLayers[];
	rounds?: number;
	eye: boolean;
}

// What GameplayPreview plays for the state. null without a clip.
export function previewAnimation(animation: AssetAnimation): PreviewAnimation | null {
	const { clip } = animation;
	if (!clip || animation.inputs) return null;
	return {
		weapon: clip.weapon,
		actor: clip.actor,
		assetId: clip.assetId,
		view: animation.view === 'firstPerson' ? 'first' : 'third',
		loop: animation.loop,
		time: animation.time,
		playing: animation.playing,
		layers: clip.layers,
		rounds: clip.rounds,
		eye: animation.eye
	};
}

// The soldier that tries the weapon in the preview.
export interface PreviewInputs extends WeaponInputs {
	view: 'first' | 'third';
	eye: boolean;
}

export function previewInputs({ inputs, view, eye }: AssetAnimation): PreviewInputs | null {
	return inputs && { ...inputs, view: view === 'firstPerson' ? 'first' : 'third', eye };
}

export function togglePlay(animation: AssetAnimation) {
	if (animation.playing) {
		animation.time = animation.playedTime;
		animation.playing = false;
		return;
	}
	if (animation.time >= animation.clip!.seconds) animation.time = 0;
	animation.playedTime = animation.time;
	animation.playing = true;
}

// A clip that does not loop holds its last frame once it ends. The engine reports the start of the last frame.
export function holdAtEnd(animation: AssetAnimation) {
	const { clip, loop, playing, playedTime } = animation;
	if (!clip || !playing || loop || playedTime < clip.seconds - 1 / 30) return;
	animation.playing = false;
	animation.time = clip.seconds;
}

// Holds the frame under the pointer from a mouse press on a ruler until the button is let go. Play then goes on from
// there. span is the time in seconds that the ruler is long.
export function scrub(animation: AssetAnimation, press: MouseEvent, ruler: Element, span: number) {
	const resume = animation.playing;
	const seek = (x: number) => {
		const rect = ruler.getBoundingClientRect();
		const time = ((x - rect.left) / rect.width) * span;
		animation.time = Math.min(animation.clip!.seconds, Math.max(0, time));
	};
	const letGo = () => {
		if (!resume) return;
		animation.playedTime = animation.time;
		animation.playing = true;
	};
	animation.playing = false;
	seek(press.clientX);
	trackDrag(press, (dx) => seek(press.clientX + dx), letGo);
}
