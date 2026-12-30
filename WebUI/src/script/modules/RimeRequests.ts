// Written by Rime: write_typescript WebUI/src/script/modules/RimeRequests.ts. Do not edit.

export interface ShaderInspectionRequest {
	surface?: string;
	surfaceKey?: string;
	database?: string;
	path?: string;
	poolIndex?: number;
	state?: string;
	stages?: string[];
	recover?: boolean;
}

export interface SurfaceGenerationRequest {
	programs: ProgramEdits[];
	surface?: string;
	surfaceKey?: string;
	database?: string;
	seeds?: number;
	name?: string;
}

export interface AnimationInspectionRequest {
	level: string;
	subject: string;
	depth?: number;
	packages?: string[];
	configuration?: string;
	character?: string;
}

export interface CatalogRequest {
	cache?: string;
	search?: string;
	category?: string;
	type?: string;
	meshes?: string[];
	map?: string;
	partitions?: string[];
	offset?: number;
	limit?: number;
}

export interface ProgramEdits {
	program: string;
	edits?: ShaderEdit[];
	additions?: ShaderNodeAddition[];
	textures?: Record<string, string>;
}

export interface ShaderEdit {
	node: string;
	pin?: string;
	values?: number[];
	opcode?: string;
	saturate?: boolean;
	negate?: boolean;
	absolute?: boolean;
	sources?: string[];
	register?: string;
	channels?: number[];
}

export interface ShaderNodeAddition {
	id: string;
	opcode: string;
	lanes: string[];
	arguments: GraphArgument[];
	saturate?: boolean;
	channels?: number[];
	offsets?: number[];
	result?: number;
}

export interface GraphArgument {
	pin: string;
	operand: number;
	sources: string[];
	negate: boolean;
	absolute: boolean;
	register?: string;
}

export interface AnimationInspection {
	request: {
		level: string;
		subject: string;
		depth: number;
		packages: string[] | null;
		configuration: string | null;
		character: string | null;
	};
	projects: AnimationProject[];
	packages: AnimationPackage[];
	references: AnimationReference[];
	nodes: Record<string, AnimationNode>;
	actors: AnimationActor[];
	weapons: AnimationWeapon[];
	weaponWords: WeaponWords | null;
	notes: string[];
}

export interface AnimationProject {
	projectId: number;
	partition: string;
	name: string;
	sceneOpAssetId: number;
	slots: number;
	active: boolean;
}

export interface AnimationPackage {
	projectId: number;
	slot: number;
	name: string;
	packagingType: string;
	partitionFound: boolean;
	source: string | null;
	loaded: boolean;
	error: string | null;
	staticBank: boolean;
	objects: number;
	ordinalLimit: number | null;
	ordinalNote: string | null;
	contents: string[];
}

export interface AnimationReference {
	instance: string;
	instanceType: string;
	path: string;
	kind: string;
	assetId: number | null;
	projectId: number | null;
	slot: number | null;
	index: number | null;
	enumerationValue: number | null;
	enumerator: string | null;
	package: string | null;
	owners: AnimationOwner[];
	resolution: AnimationResolution;
}

export interface AnimationNode {
	projectId: number;
	slot: number;
	package: string;
	index: number;
	key: string;
	type: string;
	name: string | null;
	clip: AnimationClip | null;
	refs: AnimationLink[];
	userCount: number;
	users: AnimationLink[];
}

export interface AnimationActor {
	view: string;
	instance: string;
	assetId: number;
	actor: string | null;
	root: string | null;
}

export interface AnimationWeapon {
	node: string;
	assetId: number | null;
	value: number | null;
	classValue: number | null;
	clips: AnimationWeaponClip[];
}

export interface WeaponWords {
	actions: Record<string, string>;
	attachments: Record<string, string>;
	movements: string[];
}

export interface AnimationOwner {
	instance: string;
	instanceType: string;
	path: string;
}

export interface AnimationResolution {
	status: string;
	via: string | null;
	reason: string | null;
	nodes: string[];
}

export interface AnimationClip {
	codec: string;
	animId: number;
	endFrame: number;
	trimOffset: number;
	additive: boolean;
	cycle: boolean | null;
	payload: string;
	payloadDetail: string | null;
	frames: number | null;
}

export interface AnimationLink {
	field: string;
	key: string;
	expects: string | null;
	type: string | null;
	name: string | null;
	resolution: AnimationResolution;
}

export interface AnimationWeaponClip {
	controller: string;
	assetId: number | null;
	chooser: string;
	seconds: number;
	views: string[];
	layers: AnimationClipLayer[];
	action: string | null;
	attachment: string | null;
	stance: string | null;
	sequences: AnimationSequence[];
	addedIn: number | null;
}

export interface AnimationClipLayer {
	view: string;
	layers: string;
	layersAssetId: number | null;
	index: number;
	node: string;
}

export interface AnimationSequence {
	id: string;
	start: number;
	end: number;
	enter: AnimationBranch[];
	leave: AnimationBranch[];
	aimFrom: number | null;
	assetId: number | null;
}

export interface AnimationBranch {
	name: string;
	seconds: number;
	length: number;
	into: number | null;
}
