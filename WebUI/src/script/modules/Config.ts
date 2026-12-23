import { Guid } from '@/script/types/Guid';

export class Config {
	public PreviewGameObjectGuid: Guid;
	/**
	 * Component types "Add component" may build at runtime, by exact type name. Pushed by the ext
	 * (SetEditorConfig, from ME_CONFIG.COMPONENT_ADD_ALLOWED) so the inspector offers what the realm
	 * will actually build; the ext refuses anything else. Empty until the ext has spoken.
	 */
	public componentAddAllowed: string[] = [];
	public assetMemberAllowed: string[] = [];
	/** Dev knob: the ext builds any type (ME_CONFIG.COMPONENT_ADD_UNRESTRICTED); the picker allows free text. */
	public componentAddUnrestricted = false;
	/** The realm a new component of a type gets, by type name or '*' (SetEditorConfig componentAddDefaultRealm). */
	public componentAddDefaultRealm: { [type: string]: number } = {};

	constructor() {
		this.PreviewGameObjectGuid = Guid.parse('ED170120-0000-0000-0000-000000000000');
	}

	// 2 is Realm_ClientAndServer.
	public componentRealm(type: string): number {
		return this.componentAddDefaultRealm[type] ?? this.componentAddDefaultRealm['*'] ?? 2;
	}
}
