<template>
	<WindowComponent
		:visible="state.visible"
		:title="title"
		:class="{ compact: showBuild || showNewSave || copies }"
		:isDestructible="true"
		@update:visible="Close"
	>
		<template v-if="copies">
			<div class="container build-container copies">
				<div class="build-line">{{ copies.message }}</div>
				<div class="build-line" v-if="copies.files.length">Admin/Authoring/projects</div>
				<div class="project-list" v-if="copies.files.length && !copies.conflict">
					<div v-for="file in copies.files" :key="file" class="button" @click="importCopy(file)">
						{{ file }}
					</div>
				</div>
			</div>
			<div class="footer">
				<button class="btn btn-lg btn-dark" @click="Close">{{ copies.conflict ? 'Cancel' : 'Close' }}</button>
				<button
					v-if="copies.conflict"
					class="btn btn-lg btn-success"
					@click="importCopy(copies.conflict, true)"
				>
					Replace
				</button>
			</div>
		</template>
		<template v-else-if="showBuild">
			<div class="container build-container">
				<div class="alert" :class="buildAlertClass" v-if="build.status">
					<div class="build-title">{{ buildTitle }}{{ build.status === 'building' ? elapsed : '' }}</div>
					<div class="build-line">Project: {{ build.projectName }}</div>
					<div class="build-line" v-if="build.path">Output folder: {{ build.path }}</div>
					<div class="build-line" v-if="build.message">{{ build.message }}</div>
				</div>
				<div class="alert" :class="testAlertClass" v-if="test.status">
					<div class="build-title">{{ testTitle }}{{ elapsed }}</div>
					<div class="build-line" v-if="test.message">{{ test.message }}</div>
				</div>
			</div>
			<div class="container build-container light" v-if="showsLight">
				<div class="check" :class="{ on: bakesLight }" :title="lightHint" @click="toggleLight">
					<div class="box"></div>
					Bake the light
				</div>
				<div class="build-line light-hint" v-if="!light.status">{{ lightNote }}</div>
				<div class="alert" :class="lightView.style" v-else>
					<div class="build-title">{{ lightView.title }}</div>
					<div class="build-line">{{ lightView.text }}</div>
				</div>
			</div>
			<div class="footer">
				<button @click="Close" class="btn btn-lg btn-dark">Close</button>
				<button
					v-if="build.status === 'error' && build.retry && canBuild && !testRunning"
					@click="Build(build.projectName)"
					class="btn btn-lg btn-success"
				>
					Retry
				</button>
				<button
					v-if="light.status === 'error' && canTest"
					@click="bakeLight(true)"
					class="btn btn-lg btn-success"
				>
					Bake Again
				</button>
				<button v-if="canTest" @click="TestBuild('start')" class="btn btn-lg btn-success">Test Build</button>
				<button
					v-if="test.status === 'testing' || (test.status === 'error' && test.canReturn)"
					@click="TestBuild('return')"
					class="btn btn-lg btn-success"
				>
					Return to Editing
				</button>
			</div>
		</template>
		<template v-else-if="showNewSave">
			<div class="container new-container">
				<div class="alert" v-if="hint">
					{{ hint }}
				</div>
				<div class="name-label">Project name</div>
				<input
					ref="projectName"
					v-model="newSaveName"
					class="input-large"
					@keydown.enter.prevent="
						buildAfterName ? BuildNamed() : reloadAfterName ? SaveAndReload() : Save(true)
					"
					@keydown.esc.prevent="Close"
				/>
				<div class="build-help" v-if="buildAfterName">
					Saves the project and builds a mod in Admin/Authoring/builds on the server.
				</div>
				<div class="build-help" v-if="reloadAfterName">
					Saves the project and loads the level again. The editor closes for everyone (F1 opens it again), and
					you can't undo earlier changes.
				</div>
			</div>
			<div class="footer">
				<button @click="Close" class="btn btn-lg btn-dark">Cancel</button>
				<button v-if="buildAfterName" @click="BuildNamed" class="btn btn-lg btn-success">Save and Build</button>
				<button v-else-if="reloadAfterName" @click="SaveAndReload" class="btn btn-lg btn-success">
					Save and Reload
				</button>
				<button v-else @click="Save(true)" class="btn btn-lg btn-success">Save</button>
			</div>
		</template>
		<template v-else-if="showExportWindow">
			<div class="container export-container">
				<div class="alert alert-success">
					{{ hint }}
				</div>
				<div class="alert" v-if="exportHasFiles">
					Models, motions, sounds and pictures of weapons aren't in this text. To use them on another server,
					build the project and copy the mod.
				</div>
				<InputPlaceholder :value="projectData" text="Loading..." multiline>
					<textarea class="projectDataInput" readonly @focus="$event.target.select()" v-model="projectData" />
				</InputPlaceholder>
			</div>
			<div class="footer">
				<button @click="CloseExportWindow" class="btn btn-lg btn-dark">Cancel</button>
			</div>
		</template>
		<template v-else>
			<div class="container">
				<div class="alert" :class="{ 'build-pending': pending }" v-if="hint">
					{{ hint }}{{ pending === 'load' ? elapsed : '' }}
				</div>
				<div class="saves-wrapper">
					<div class="list-wrapper">
						<ul class="project-list">
							<li v-if="projectsArray.length === 0">No saved projects</li>
							<li
								v-else
								v-for="(project, projectName) in projects"
								v-bind:key="projectName"
								@click="onSelectProject(projectName)"
								:class="{
									selected: selectedProjectName === projectName,
									current: currentProjectHeader.projectName === projectName
								}"
							>
								{{ projectName }}
							</li>
						</ul>
					</div>
					<div class="list-wrapper">
						<ul v-if="selectedProject" class="save-list">
							<li
								v-for="(save, index) in selectedProject"
								v-bind:key="save.timeStamp"
								@click="selectSave(index)"
								:class="{
									selected: selectedSave && selectedSave.timeStamp === save.timeStamp,
									current: save.timeStamp === currentProjectHeader.timeStamp
								}"
							>
								{{ FormatTime(save.timeStamp) }}
							</li>
						</ul>
					</div>
				</div>
				<div class="alert alert-success save-info-bar" v-if="selectedSave">
					<span class="save-info-label">Selected save</span>
					<span>Map: {{ selectedSave.mapTitle }}</span>
					<span>Game mode: {{ selectedSave.gameModeTitle }}</span>
					<!--<span v-if="selectedSave">Bundles: {{selectedSave.requiredBundles}}</span>-->
				</div>
			</div>
			<div class="footer">
				<button @click="Close" class="btn btn-lg btn-dark">Close</button>
				<button
					:disabled="buttonsDisabled"
					:class="{ disabled: buttonsDisabled }"
					@click="Export"
					class="btn btn-lg btn-dark"
				>
					Export
				</button>
				<button
					:disabled="buttonsDisabled"
					:class="{ disabled: buttonsDisabled }"
					@click="Delete"
					class="btn btn-lg btn-danger"
				>
					Delete
				</button>
				<button @click="NewMap" class="btn btn-lg btn-dark">New Map</button>
				<button v-if="hasOwnMap" @click="MapSettings" class="btn btn-lg btn-dark">Map Settings</button>
				<button @click="NewSave()" class="btn btn-lg btn-dark">New Save</button>
				<button
					:disabled="buttonsDisabled"
					:class="{ disabled: buttonsDisabled }"
					@click="loadSave()"
					class="btn btn-lg btn-success"
				>
					Load
				</button>
			</div>
		</template>
	</WindowComponent>
</template>
<script lang="ts">
import { defineComponent } from '@vue/composition-api';
import WindowComponent from './WindowComponent.vue';
import {
	GetProjectsMessage,
	RequestSaveProjectMessage,
	RequestSaveAndLoadProjectMessage,
	RequestDeleteProjectMessage,
	RequestLoadProjectMessage,
	RequestProjectDataMessage
} from '@/script/messages/MessagesIndex';
import { ProjectLight, ProjectTest, signals } from '@/script/modules/Signals';
import { gameplay, request, settleGameplayEdits } from '@/script/modules/Gameplay';
import { renewMotions } from '@/script/components/EditorComponents/Weapon/WeaponMotions';
import { takeChangedFiles } from '@/script/components/EditorComponents/Weapon/WeaponSounds';
import { settleLevelConnections } from '@/script/modules/LevelConnections';
import { IDependencyResult } from '@/script/messages/DependencyMessages';
import { Log } from '@/script/modules/Logger';
import { LOGLEVEL } from '@/script/types/Enums';
import { asList, inEngine, on } from '@/script/modules/VEXT';
import { afterLayout } from '@/script/modules/Utils';
import InputPlaceholder from '@/script/components/widgets/InputPlaceholder.vue';

// Gameface keeps localStorage for the client run.
const BAKES_LIGHT_KEY = 'mapeditor.bakes-light';
const LIGHT_STEPS = ['reading the level', 'calculating the light', 'packing it'];

export default defineComponent({
	name: 'ProjectSettingsComponent',
	components: {
		InputPlaceholder,
		WindowComponent
	},
	data() {
		return {
			title: 'Open Project',
			projects: {} as Record<string, any[]>,
			selectedProjectName: '',
			selectedSaveIndex: 0,
			showNewSave: false,
			showExportWindow: false,
			projectData: '',
			exportHasFiles: false,
			hint: '',
			// 'save' / 'load' while this window waits for the server to confirm one it sent: the confirmation (a new
			// current project header) closes the window. Any other header update must not: the server sends the
			// current header with EVERY project list (ProjectManager:OnRequestProjectHeaders), so once a project
			// had been saved or loaded, opening this window closed it again at once.
			pending: '' as '' | 'save' | 'load' | 'reload',
			state: {
				visible: false
			},
			currentProjectHeader: {
				mapName: '',
				projectName: '',
				timeStamp: 0
			},
			// the name typed into New Save (its own field: typing must not rename the loaded project's header)
			newSaveName: '',
			// File > Save and Build Mod: the server saves the named project, then builds it and answers
			// through ProjectBuild
			showBuild: false,
			buildAfterName: false,
			// Import Copy and Export Copy. conflict is the file that would replace an item of the project.
			copies: null as { message: string; files: string[]; conflict: string } | null,
			// The weapon or vehicle that is built by itself
			buildAsset: null as { name: string; instance: string } | null,
			// Content Browser > Save and Reload: the server saves the named project, then loads that revision
			reloadAfterName: false,
			beforeReload: null as (() => void) | null,
			build: {
				status: '' as '' | 'building' | 'success' | 'error',
				message: '',
				path: '',
				projectName: '',
				// the server marks a failure that can pass without changes, such as a build already running
				retry: false
			},
			// Test Build plays the latest successful build on the loaded level until Return to Editing.
			test: { status: '', message: '', canReturn: false } as Required<ProjectTest>,
			// Test Build saves and builds first when the server has no build of the project as it is now. A new map is
			// only saved.
			testAfterBuild: false,
			// The server bakes the light into the mod after a build.
			bakesLight: window.localStorage.getItem(BAKES_LIGHT_KEY) === 'yes',
			light: { status: '' } as ProjectLight,
			// The author stopped the bake of this build.
			lightStopped: false,
			lightSeconds: 0,
			lightClock: 0,
			// Counts while this window shows work of the server
			seconds: 0,
			clock: 0
		};
	},
	computed: {
		canBuild(): boolean {
			return inEngine;
		},
		hasOwnMap(): boolean {
			return this.currentProjectHeader?.mapName === 'EditorMap';
		},
		projectsArray(): any[] {
			return Object.values(this.projects);
		},
		selectedProject(): any[] | null {
			return this.projects[this.selectedProjectName] || null;
		},
		selectedSave(): any | null {
			const project = this.selectedProject;
			if (project) {
				return project[this.selectedSaveIndex] || null;
			}
			return null;
		},
		buttonsDisabled(): boolean {
			return this.projectsArray.length === 0 || this.selectedProject === null || this.selectedSave == null;
		},
		/** The menu entry that started the build. */
		buildWindowTitle(): string {
			if (this.buildAsset) return 'Build Mod: ' + this.buildAsset.name;
			return this.testAfterBuild ? 'Test Build' : 'Save and Build Mod';
		},
		buildTitle(): string {
			switch (this.build.status) {
				case 'building':
					return 'Building the mod...';
				case 'success':
					return this.build.path ? 'Mod built' : 'Project saved';
				case 'error':
					return 'Build failed';
				default:
					return '';
			}
		},
		buildAlertClass(): string {
			switch (this.build.status) {
				case 'success':
					return 'alert-success';
				case 'building':
					return 'build-pending';
				default:
					return '';
			}
		},
		/** From Test Build until the saved project is back. The server refuses saves, builds and edits meanwhile. */
		testRunning(): boolean {
			return this.test.status !== '' && (this.test.status !== 'error' || this.test.canReturn);
		},
		/** The server keeps the latest successful build and explains when it cannot be tested. */
		canTest(): boolean {
			return this.canBuild && !this.buildAsset && this.build.status !== 'building' && !this.testRunning;
		},
		testTitle(): string {
			switch (this.test.status) {
				case 'starting':
					return 'Loading the level with your mod...';
				case 'testing':
					return 'Test Build is running. Editing is paused.';
				case 'returning':
					return 'Loading the saved project...';
				case 'error':
					return 'Test Build failed';
				default:
					return '';
			}
		},
		isWaiting(): boolean {
			return (
				this.build.status === 'building' ||
				this.test.status === 'starting' ||
				this.test.status === 'returning' ||
				this.pending === 'load'
			);
		},
		elapsed(): string {
			return this.isWaiting ? ` ${this.seconds} s` : '';
		},
		testAlertClass(): string {
			return this.test.status === 'error' ? '' : 'build-pending';
		},
		/** Test Build of a new map only saves the project, so there is no mod for the light. */
		showsLight(): boolean {
			return (
				this.canBuild &&
				!this.buildAsset &&
				!this.testRunning &&
				(this.build.path !== '' || this.build.status !== 'success')
			);
		},
		lightHint(): string {
			return (
				'Bakes the light that bounces into shade and rooms. Takes 30 seconds to 8 minutes ' +
				'on a fast ray tracing card, and much longer on an older card or without one. You can keep editing. ' +
				"The mod gets the light when it's done."
			);
		},
		lightNote(): string {
			return this.lightStopped
				? this.lightMissing
				: 'Takes 30 seconds to 8 minutes on a fast ray tracing card, much longer on others. You can keep editing.';
		},
		/** What the level looks like without a bake. */
		lightMissing(): string {
			return this.hasOwnMap
				? 'The mod has no baked light. All shade gets the same sky light.'
				: 'The mod has no baked light. The level keeps its original light.';
		},
		lightView(): { title: string; text: string; style: string } {
			const message = this.light.message || '';
			if (this.light.status === 'baking') {
				const seconds = String(this.lightSeconds % 60).padStart(2, '0');
				const step = this.light.step || 1;
				return {
					title: `Baking the light... ${Math.floor(this.lightSeconds / 60)}:${seconds}`,
					text:
						`Step ${step} of 3: ${LIGHT_STEPS[step - 1]}\n` +
						'Copy the mod when the light is done. Until then, Test Build has no baked light.\nYou can keep editing. Clear the box to stop.',
					style: 'build-pending'
				};
			}
			if (this.light.status === 'success') {
				return { title: 'The light is in the mod', text: message, style: 'alert-success' };
			}
			return { title: 'Light bake failed', text: message + '\n' + this.lightMissing, style: '' };
		}
	},
	watch: {
		isWaiting(isWaiting: boolean) {
			window.clearInterval(this.clock);
			this.seconds = 0;
			if (isWaiting) this.clock = window.setInterval(() => this.seconds++, 1000);
		},
		'light.status'(status: string) {
			window.clearInterval(this.lightClock);
			if (status === 'baking') {
				this.lightSeconds = 0;
				this.lightClock = window.setInterval(() => this.lightSeconds++, 1000);
			}
		}
	},
	mounted() {
		signals.saveRequested.connect(this.Save.bind(this));
		signals.setProjectHeaders.connect(this.onGetProjects.bind(this));

		signals.menuRegistered.emit(['File', 'Save'], () => {
			this.Save();
		});

		signals.menuRegistered.emit(['File', 'Save as'], () => {
			this.showBuild = false;
			this.NewSave();
			this.title = 'New Project';
			this.state.visible = true;
		});

		signals.menuRegistered.emit(['File', 'Open Project'], () => {
			window.vext.SendMessage(new GetProjectsMessage());
			// open on the loaded project, not on whatever was clicked last time (it may since have been deleted)
			const current = this.currentProjectHeader.projectName;
			if (current && current !== 'Untitled Project') {
				this.selectedProjectName = current;
				this.selectCurrentSave();
			}
			this.hint = '';
			this.showNewSave = false;
			this.showBuild = false;
			this.copies = null;
			this.title = 'Open Project';
			this.state.visible = true;
		});

		signals.menuRegistered.emit(['File', 'Save and Build Mod'], () => {
			this.testAfterBuild = false;
			this.SaveAndBuild();
		});

		on(
			'ProjectBuild',
			(result: { status: 'building' | 'success' | 'error'; message: string; path?: string; retry?: boolean }) => {
				this.build.status = result.status;
				this.build.message = result.message || '';
				this.build.path = result.path || '';
				this.build.retry = Boolean(result.retry);
				if (result.status !== 'building') {
					const succeeded = result.status === 'success';
					const text = 'Build of ' + this.build.projectName + (succeeded ? ' succeeded' : ' failed');
					const details = [text, result.message, result.path].filter(Boolean).join(': ');
					Log(succeeded ? LOGLEVEL.INFO : LOGLEVEL.ERROR, details);
				}
				if (result.path && !this.buildAsset && this.bakesLight) this.bakeLight(true);
				if (result.status === 'success' && this.testAfterBuild) this.TestBuild('start');
				if (result.status === 'error') this.testAfterBuild = false;
			}
		);

		signals.exportCopyRequested.connect((instance) => this.exportCopy(instance));
		signals.menuRegistered.emit(['File', 'Import Copy'], () => this.listCopies());
		signals.buildAssetRequested.connect((asset) => this.SaveAndBuild(asset));
		signals.buildShowRequested.connect(() => this.showBuildWindow(this.buildWindowTitle));
		signals.setProjectLight.connect((light) => {
			this.light = light;
			if (light.status === 'success') {
				Log(LOGLEVEL.INFO, 'The light of ' + this.build.projectName + ' is baked: ' + light.message);
			} else if (light.status === 'error') {
				Log(LOGLEVEL.ERROR, 'Light bake failed: ' + light.message);
				if (!this.testRunning) this.showBuildWindow(this.buildWindowTitle);
			}
		});
		signals.saveAndReloadRequested.connect((beforeReload: () => void) => {
			this.showBuild = false;
			this.NewSave();
			this.reloadAfterName = true;
			this.beforeReload = beforeReload;
			this.title = 'Save and Reload';
			this.state.visible = true;
		});

		signals.dependencyResult.connect((result: IDependencyResult) => {
			if (result.ok || (result.op !== 'reload' && result.op !== 'save')) {
				return;
			}
			Log(LOGLEVEL.ERROR, result.reason || 'Save failed');
			if (this.pending === result.op) {
				this.pending = '';
				this.showRefusal(result.reason || 'The server refused');
			}
		});

		signals.menuRegistered.emit(
			['File', 'Test Build'],
			() => {
				if (this.buildAsset && this.build.status === 'building') {
					this.showBuildWindow(this.buildWindowTitle);
					return;
				}
				this.testAfterBuild = this.build.status === 'building';
				if (this.testAfterBuild) this.showBuildWindow('Test Build');
				else this.TestBuild('start');
			},
			() => (this.testRunning ? 'A Test Build is already running.' : '')
		);

		signals.menuRegistered.emit(
			['File', 'Return to Editing'],
			() => this.TestBuild('return'),
			() => (this.test.canReturn ? '' : 'No Test Build is running.')
		);

		signals.setMapStatus.connect(({ status, message }) => {
			if (this.pending !== 'load') return;
			if (status === 'making') this.hint = 'Making the map. This only happens the first time.';
			if (status === 'loading') this.hint = 'Loading the level.';
			if (status === 'error') {
				this.pending = '';
				this.hint = message;
			}
		});

		signals.setProjectTest.connect(({ status, message, canReturn }) => {
			if (status === 'unbuilt' && !this.testAfterBuild) {
				this.testAfterBuild = true;
				this.test.status = '';
				this.SaveAndBuild();
				return;
			}
			this.testAfterBuild = false;
			this.test.status = status === 'unbuilt' ? 'error' : status;
			this.test.message = message || '';
			this.test.canReturn = Boolean(canReturn);
			if (this.test.status === 'error') {
				Log(LOGLEVEL.ERROR, 'Test Build: ' + this.test.message);
				this.showBuildWindow('Test Build');
			} else if (status === 'testing') {
				Log(
					LOGLEVEL.INFO,
					'Test Build is running. To stop it, choose Return to Editing at the top or in the File menu.'
				);
				if (this.showBuild) this.Close();
			} else if (status === '') {
				Log(LOGLEVEL.INFO, 'Test Build ended: ' + (this.test.message || 'back to editing'));
				if (this.showBuild) this.Close();
			}
		});

		signals.setCurrentProjectHeader.connect((projectHeader) => {
			this.currentProjectHeader = projectHeader;
			if (!this.selectedProjectName || this.pending !== '') {
				this.selectedProjectName = projectHeader.projectName;
				this.selectCurrentSave();
			}
			if (this.pending !== '') {
				Log(
					LOGLEVEL.INFO,
					(this.pending === 'load' ? 'Loaded' : 'Saved') + ' project: ' + projectHeader.projectName
				);
				this.pending = '';
				this.hint = '';
				this.showNewSave = false;
				this.state.visible = false;
			}
		});

		signals.setProjectData.connect((projectDataJSON: any) => {
			this.hint =
				'Select all and copy (Ctrl+C). To get a file, run tools/level.py export "' +
				projectDataJSON.header.projectName +
				'" of the MapEditor folder on the computer of the server.';
			let beautifiedJSONString = JSON.stringify(projectDataJSON, null, '\t');
			beautifiedJSONString = beautifiedJSONString.replace(/("[xyz]":\s*)([-]?\d+\.\d+)/g, (str, prefix, n) => {
				return prefix + Number(n).toFixed(3).toString();
			});
			this.projectData = beautifiedJSONString;
			// Records that name a bundle or a picture of the author.
			const { weaponModels, weaponMotions, gameplayEdits } = projectDataJSON;
			this.exportHasFiles = /"(toc|image)":/.test(JSON.stringify([weaponModels, weaponMotions, gameplayEdits]));
			Log(LOGLEVEL.INFO, 'Project received');
		});
	},
	methods: {
		selectSave(index: number) {
			this.selectedSaveIndex = index;
		},
		loadSave() {
			if (this.selectedSave) {
				console.log('Loading save: ' + this.selectedSave.projectName);
				this.pending = 'load';
				this.hint = 'Loading the project.';
				window.vext.SendMessage(new RequestLoadProjectMessage(this.selectedSave.id));
			}
		},
		/** Select the save that is loaded now, when it belongs to the selected project. */
		selectCurrentSave() {
			const saves = this.projects[this.selectedProjectName] || [];
			const index = saves.findIndex((save: any) => save.timeStamp === this.currentProjectHeader.timeStamp);
			this.selectedSaveIndex = index >= 0 ? index : 0;
		},
		NewMap() {
			this.Close();
			signals.newMapRequested.emit();
		},
		MapSettings() {
			this.Close();
			signals.mapSettingsRequested.emit();
		},
		NewSave() {
			const name = this.currentProjectHeader.projectName;
			this.newSaveName = name && name !== 'Untitled Project' ? name : '';
			this.hint = '';
			this.buildAfterName = false;
			this.reloadAfterName = false;
			this.copies = null;
			this.showNewSave = true;
			// Gameface ignores focus on an input until a frame has shown its window.
			afterLayout(() => (this.$refs.projectName as HTMLInputElement)?.focus());
		},
		/** Waits for first and until the server answered this client's edits, so the save includes them. '' when they are stored. */
		async editsProblem(first?: Promise<void>): Promise<string> {
			if (gameplay.busy) this.hint = this.build.message = 'Waiting for the server...';
			try {
				await first;
				await Promise.all([settleLevelConnections(), settleGameplayEdits()]);
				this.hint = this.build.message = '';
				return '';
			} catch (error) {
				Log(LOGLEVEL.ERROR, (error as Error).message);
				return (error as Error).message.replace(/\.$/, '');
			}
		},
		/** Takes the files again that the author changed, and builds the motions again that another Rime built. */
		async renewAssets() {
			await takeChangedFiles();
			await renewMotions((name) => {
				this.build.message = 'Building the motions of ' + name + ' again...';
			});
		},
		showBuildWindow(title: string) {
			this.showNewSave = false;
			this.copies = null;
			this.showBuild = true;
			this.title = title;
			this.state.visible = true;
		},
		/** Shows the window of a copy and runs its request, which needs a saved project. */
		async runCopy(title: string, message: string, run: (projectName: string) => Promise<any>): Promise<void> {
			const copies = { message, files: [] as string[], conflict: '' };
			this.copies = copies;
			this.title = title;
			this.state.visible = true;

			const { projectName } = this.currentProjectHeader;
			if (!projectName || projectName === 'Untitled Project') {
				copies.message = 'Choose File > Save and name your project first.';
				return;
			}

			try {
				Object.assign(copies, await run(projectName));
			} catch (error) {
				copies.message = (error as Error).message;
			}
		},
		listCopies(): Promise<void> {
			return this.runCopy('Import Copy', 'Reading files...', async () => {
				const files = asList<string>((await request('assetCopy', { action: 'list' })).files);
				const message = files.length
					? 'Choose a copy. The editor saves this project and reloads the level for everyone.'
					: 'Put the zip on the server in Admin/Authoring/projects.';
				return { files, message };
			});
		},
		exportCopy(instance: string): Promise<void> {
			return this.runCopy('Export Copy', 'Exporting the copy...', async (projectName) => {
				const problem = await this.editsProblem(this.renewAssets());
				if (problem) return { message: problem };
				return request('assetCopy', { action: 'export', instance, projectName });
			});
		},
		importCopy(file: string, replace = false): Promise<void> {
			return this.runCopy('Import Copy', 'Importing the copy...', async (projectName) => {
				const problem = await this.editsProblem();
				if (problem) return { message: problem };
				const result = await request('assetCopy', { action: 'import', file, replace, projectName });
				if (!result.conflict) return result;
				return {
					message: 'Replace ' + result.conflict + ' in this project? This discards your changes to it.',
					conflict: file
				};
			});
		},
		SaveAndBuild(asset?: { name: string; instance: string }) {
			if (this.build.status === 'building') {
				this.showBuildWindow(this.buildWindowTitle);
				return;
			}
			this.buildAsset = asset || null;
			if (asset) this.testAfterBuild = false;
			const name = this.currentProjectHeader.projectName;
			if (name && name !== 'Untitled Project') {
				this.Build(name);
				return;
			}
			this.showBuild = false;
			this.NewSave();
			this.buildAfterName = true;
			this.title = this.buildWindowTitle;
			this.state.visible = true;
		},
		/** The server saves the named project and builds that saved revision. */
		async Build(projectName: string) {
			this.build.status = 'building';
			this.build.message = '';
			this.build.path = '';
			this.build.retry = false;
			this.build.projectName = projectName;
			this.lightStopped = false;
			this.showBuildWindow(this.buildWindowTitle);
			if (!this.canBuild) {
				this.build.status = 'error';
				this.build.message = 'You can only build in the game. Nothing was saved or built.';
				return;
			}
			if (this.testRunning) {
				this.build.status = 'error';
				this.build.message =
					'A Test Build is running. Choose File > Return to Editing first. Nothing was saved or built.';
				return;
			}
			const problem = await this.editsProblem(this.renewAssets());
			if (problem) {
				this.build.status = 'error';
				this.build.message = problem + '. Nothing was saved or built.';
				return;
			}
			Log(LOGLEVEL.INFO, 'Saving and building project: ' + projectName);
			window.vext.SendEvent('BuildProject', {
				name: projectName,
				isForTest: this.testAfterBuild,
				instance: this.buildAsset?.instance
			});
		},
		/** 'start' plays the project on the loaded level, after a build when it needs one. 'return' reloads the project. */
		TestBuild(action: 'start' | 'return') {
			this.showBuildWindow('Test Build');
			this.test.status = action === 'start' ? 'starting' : 'returning';
			this.test.message = '';
			Log(LOGLEVEL.INFO, action === 'start' ? 'Starting Test Build' : 'Returning to editing');
			window.vext.SendEvent('TestBuild', action);
		},
		bakeLight(isWanted: boolean) {
			this.lightStopped = !isWanted;
			window.vext.SendEvent('BakeLight', isWanted);
		},
		/** Also starts the bake of a mod that is built, or stops the one that runs. */
		toggleLight() {
			this.bakesLight = !this.bakesLight;
			window.localStorage.setItem(BAKES_LIGHT_KEY, this.bakesLight ? 'yes' : 'no');
			if (this.bakesLight ? this.build.path : this.light.status === 'baking') this.bakeLight(this.bakesLight);
		},
		BuildNamed() {
			const name = this.newSaveName.trim();
			if (!name || name === 'Untitled Project') {
				this.hint = 'Name the project first';
				return;
			}
			this.Build(name);
		},
		/** File > Save has no window of its own: a refusal opens one. */
		showRefusal(reason: string) {
			this.hint = reason;
			if (!this.state.visible) {
				this.showNewSave = false;
				this.showBuild = false;
				this.title = 'Project not saved';
				this.state.visible = true;
			}
		},
		/** File > Save saves over the LOADED project (not whichever one is selected in the list); New Save names it. */
		async Save(newSave: boolean = false) {
			if (this.testRunning) {
				Log(LOGLEVEL.WARNING, 'A Test Build is running. Choose Return to Editing before you save.');
				this.showBuildWindow('Test Build');
				return;
			}
			const projectHeader = { ...this.currentProjectHeader };
			projectHeader.projectName = newSave ? this.newSaveName.trim() : this.currentProjectHeader.projectName;
			if (!newSave && (!projectHeader.projectName || projectHeader.projectName === 'Untitled Project')) {
				this.showBuild = false;
				this.NewSave();
				this.title = 'New Project';
				this.state.visible = true;
				return;
			}
			if (!projectHeader.projectName) {
				this.hint = 'Name the project first';
				return;
			}
			if (
				newSave &&
				projectHeader.projectName !== 'Untitled Project' &&
				projectHeader.projectName === this.currentProjectHeader.projectName
			) {
				this.hint = 'Choose a different name for the copy.';
				return;
			}
			const problem = await this.editsProblem();
			if (problem) {
				this.showRefusal(problem + '. Nothing was saved.');
				return;
			}
			this.pending = 'save';
			window.vext.SendMessage(new RequestSaveProjectMessage(JSON.stringify(projectHeader)));
			this.hint = 'Saving...';
			Log(LOGLEVEL.INFO, 'Saving project: ' + projectHeader.projectName);
		},
		/** The server saves the named project and loads that revision only if the save succeeded. */
		async SaveAndReload() {
			const name = this.newSaveName.trim();
			if (!name || name === 'Untitled Project') {
				this.hint = 'Name the project first';
				return;
			}
			const problem = await this.editsProblem();
			if (problem) {
				this.hint = problem + '. Nothing was saved or reloaded.';
				return;
			}
			if (this.beforeReload) {
				this.beforeReload();
			}
			const projectHeader = { ...this.currentProjectHeader, projectName: name };
			this.pending = 'reload';
			window.vext.SendMessage(new RequestSaveAndLoadProjectMessage(JSON.stringify(projectHeader)));
			this.hint = 'Saving and reloading...';
			Log(LOGLEVEL.INFO, 'Saving and reloading project: ' + name);
		},
		Export() {
			this.hint = 'Retrieving save...';
			this.showExportWindow = true;
			window.vext.SendMessage(new RequestProjectDataMessage(this.selectedSave.id));
		},
		Delete() {
			window.vext.SendMessage(new RequestDeleteProjectMessage(this.selectedSave.id));
		},
		CloseExportWindow() {
			this.hint = '';
			this.showExportWindow = false;
			this.projectData = '';
			this.exportHasFiles = false;
		},
		onSelectProject(projectName: string) {
			this.selectedProjectName = projectName;
			this.selectedSaveIndex = 0;
		},
		onGetProjects(availableProjects: any) {
			console.log(availableProjects);
			const projectsObj: any = {};
			if (Object.keys(availableProjects).length !== 0) {
				for (const project of availableProjects) {
					if (projectsObj[project.projectName] === undefined) {
						projectsObj[project.projectName] = [];
					}
					projectsObj[project.projectName].push(project);
				}
			}
			// newest save first: the list offers the latest one by default
			for (const name of Object.keys(projectsObj)) {
				projectsObj[name].sort((a: any, b: any) => (b.timeStamp || 0) - (a.timeStamp || 0));
			}
			this.projects = projectsObj;
			if (!projectsObj[this.selectedProjectName]) {
				// the selected project is gone (deleted): fall back to the loaded one
				this.selectedProjectName = projectsObj[this.currentProjectHeader.projectName]
					? this.currentProjectHeader.projectName
					: '';
			}
			this.selectCurrentSave();
		},
		FormatTime(unixTimestamp: number, type: string = 'timestamp') {
			if (type === 'since') {
				unixTimestamp = Date.now() - unixTimestamp;
			}
			const date = new Date(unixTimestamp);
			const hours = date.getHours();
			const minutes = '0' + date.getMinutes();
			const seconds = '0' + date.getSeconds();
			const formattedTime = hours + ':' + minutes.substr(-2) + ':' + seconds.substr(-2);
			return date.toDateString() + ' - ' + formattedTime;
		},
		Close() {
			this.copies = null;
			this.state.visible = false;
		}
	}
});
</script>
<style lang="scss" scoped>
@use '../EditorComponents/rows';

/*.Container{
		display: grid;
		min-width: 30vmin;
		min-height: 20vmin;

		.projectDataInput {
			height: 100%;
		}
	}
	.projectList {
		grid-column: 1;
		padding: 5px;

	}
	.saveList {
		grid-column: 2;
		padding: 5px;
	}

	.saveInfo{
		background-color: #2e2e2e;
		padding: 8px;
		width: available;
		display: flex;
		flex-direction: column;
	}

	.selected {
		background-color: #404040;
		color: #FAB91E;
	}

	.current {
		background-color: #404040;
	}*/

.compact {
	.name-label {
		color: #dce1e6;
		margin-bottom: 6px;
	}

	.input-large {
		height: 32px;
		line-height: 22px;
		border: 1px solid #555d65;
		border-radius: 2px;
		background: #15181b;
		color: #e6eaef;

		&:focus {
			border-color: #65b5ed;
		}
	}

	.build-help {
		margin-top: 9px;
		line-height: 18px;
		color: #b7bec6;
	}

	.footer .btn {
		height: 28px;
		border-radius: 2px;
		background: #373d42;

		&.btn-success {
			background: #28618c;
		}
	}

	.build-container {
		max-height: 300px;
		overflow-y: auto;
	}
}

.container {
	display: flex;
	flex-direction: column;
	flex: 1 1 auto;
	min-height: 0;

	&.new-container,
	&.export-container {
		.alert {
			margin-bottom: 7px;
		}
	}

	.alert.build-pending {
		background: rgba(101, 181, 237, 0.22);
		border-left: 3px solid #65b5ed;
	}

	&.build-container {
		.build-title {
			font-weight: 700;
			margin-bottom: 6px;
		}

		&.copies {
			color: #dce1e6;
		}

		&.light {
			flex: 0 0 auto;
			margin-top: 6px;
			color: #dce1e6;
			.alert {
				margin: 6px 0 0 16px;
			}
		}
		.light-hint {
			margin-left: 16px;
			color: #b7bec6;
		}
		.check {
			height: 22px;
		}
		.box {
			flex: 0 0 10px;
			height: 10px;
			margin-right: 6px;
			border: 1px solid #6b737c;
			border-radius: 2px;
		}
		@include rows.check;
		@include rows.check-on;
		.build-line {
			margin-top: 3px;
			line-height: 18px;
			white-space: pre-wrap;
			user-select: text;
			word-break: break-all;
		}
	}

	/* Gameface port: CSS Grid doesn't work -> flex-row for the two lists. Fixed height
	   (like the original) so they sit at the top, not stretched to the whole window. */
	.saves-wrapper {
		flex: 0 0 auto;
		display: flex;
		flex-direction: row;
		gap: 7px;

		.list-wrapper {
			flex-grow: 1;
			flex-shrink: 1;
			flex-basis: 0px;
			min-width: 0;
			height: 260px;
			overflow-y: auto;
			background: #161924;
			padding: 7px;
			border-radius: 6px;
		}

		.save-list,
		.project-list {
			li {
				display: flex;
				font-family: sans-serif;
				flex-direction: row;
				align-content: center;
				align-items: center;
				height: 25px;
				color: #dfe4ea;
				background-color: transparent;
				border-radius: 6px;
				padding: 0 7px;
				cursor: pointer;

				/* Selected entry: blue text (like the original). */
				&.selected {
					background-color: #313848;
					color: #037fff;
				}

				&.current {
					color: #037fff;
				}
			}
		}
	}

	.save-info {
		background: #161924;
		padding: 7px;
		border-radius: 6px;
		margin-top: 7px;
	}

	/* "Selected save info" bar: horizontal (Gameface stacked it) and pushed to the bottom
	   of the content, like the original. */
	.save-info-bar {
		margin-top: auto;
		display: flex;
		flex-direction: row;
		align-items: center;
		gap: 16px;

		.save-info-label {
			font-weight: 700;
		}
	}
}

/* Gameface port: pin the footer to natural height + center the buttons so they don't
   stretch to full window height (were rendering as tall vertical bars). */
.footer {
	flex: 0 0 auto;
	display: flex;
	flex-direction: row;
	align-items: center;
	justify-content: flex-end;
	gap: 6px;
	margin-top: 10px;

	.btn {
		flex: 0 0 auto;
		height: 34px;
		padding: 0 16px;
		display: flex;
		align-items: center;
		justify-content: center;
		border-radius: 6px;
		cursor: pointer;
		white-space: nowrap;
	}
}
</style>
