<template>
	<WindowComponent :visible="state.visible" :title="title" :isDestructible="true" @update:visible="Close">
		<template v-if="showNewSave">
			<div class="container new-container">
				<div class="alert" v-if="hint">
					{{ hint }}
				</div>
				<input placeholder="Project Name" v-model="newSaveName" class="input-large" />
			</div>
			<div class="footer">
				<button @click="showNewSave = false" class="btn btn-lg btn-dark">Cancel</button>
				<button @click="Save(true)" class="btn btn-lg btn-success">Save</button>
			</div>
		</template>
		<template v-else-if="showExportWindow">
			<div class="container export-container">
				<div class="alert alert-success">
					{{ hint }}
				</div>
				<textarea
					class="projectDataInput"
					readonly
					placeholder="Loading..."
					@focus="$event.target.select()"
					v-model="projectData"
				/>
				<div class="build-label">
					Build it into a level a server runs (in the MapEditor folder, where the server's mod.db is):
				</div>
				<textarea class="buildCommands" readonly @focus="$event.target.select()" :value="buildCommands" />
			</div>
			<div class="footer">
				<button @click="CloseExportWindow" class="btn btn-lg btn-dark">Cancel</button>
			</div>
		</template>
		<template v-else>
			<div class="container">
				<div class="alert alert-danger" v-if="loadError">{{ loadError }}</div>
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
								v-bind:key="save.id"
								@click="selectSave(index)"
								:class="{
									selected: selectedSave && selectedSave.id === save.id,
									current: save.id === currentProjectHeader.id
								}"
							>
								<strong>#{{ save.id }}</strong> · {{ FormatTime(save.timeStamp) }} {{ index === 0 ? "· Latest" : "" }}
							</li>
						</ul>
					</div>
				</div>
				<div class="alert alert-success save-info-bar" v-if="selectedSave">
					<span class="save-info-label">Revision #{{ selectedSave.id }}</span>
					<span>Map name: {{ selectedSave.mapName }}</span>
					<span>Gamemode: {{ selectedSave.gameModeName }}</span>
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
	RequestDeleteProjectMessage,
	RequestLoadProjectMessage,
	RequestProjectDataMessage
} from '@/script/messages/MessagesIndex';
import { signals } from '@/script/modules/Signals';
import { Log } from '@/script/modules/Logger';
import { LOGLEVEL } from '@/script/types/Enums';

export default defineComponent({
	name: 'ProjectSettingsComponent',
	components: {
		WindowComponent
	},
	data() {
		return {
			title: 'Project Settings',
			projects: {} as Record<string, any[]>,
			selectedProjectName: '',
			selectedSaveIndex: 0,
			showNewSave: false,
			showExportWindow: false,
			projectData: '',
			hint: '',
			loadError: '',
			// 'save' / 'load' while this window waits for the server to confirm one it sent: the confirmation (a new
			// current project header) closes the window. Any other header update must not: the server sends the
			// current header with EVERY project list (ProjectManager:OnRequestProjectHeaders), so once a project
			// had been saved or loaded, opening Project Settings closed it again at once.
			pending: '' as '' | 'save' | 'load',
			state: {
				visible: false
			},
			currentProjectHeader: {
				id: 0,
				projectName: '',
				timeStamp: 0
			},
			saveMenuRegistered: false,
			// the name typed into New Save (its own field: typing must not rename the loaded project's header)
			newSaveName: ''
		};
	},
	computed: {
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
		/** The shell commands that turn the selected save into a level loader mod (docs/bake-pipeline.md): a game
		 * client cannot write files, so the build runs where the server's mod.db is. */
		buildCommands(): string {
			const save = this.selectedSave;
			if (!save) {
				return '';
			}
			const quote = (v: string) => "'" + String(v).replace(/'/g, "'\\''") + "'";
			const file = quote(save.mapName + '_' + save.projectName + '.json');
			const manifest = save.bundleManifest || {};
			const content =
				(manifest.packs && manifest.packs.length) || (manifest.mounts && manifest.mounts.length)
					? '# its Bundle Manager content is built into the same mod\n'
					: '';
			return (
				'# one mod for this map (<map>-<project>), installed and enabled in ModList.txt:\n' +
				'tools/level.py ship --id ' + save.id + ' --server <Server>\n' +
				content +
				'# or step by step:\n' +
				'#   tools/level.py export --id ' + save.id + ' --db <Server>/Admin/Mods/MapEditor/mod.db -o ' + file + '\n' +
				'#   tools/level.py build ' + file + ' -o mods/rm-levelloader\n' +
				'#   tools/level.py install mods/rm-levelloader <Server>/Admin/Mods\n'
			);
		},
		buttonsDisabled(): boolean {
			return this.projectsArray.length === 0 || this.selectedProject === null || this.selectedSave == null;
		}
	},
	mounted() {
		signals.saveRequested.connect(this.Save.bind(this));
		signals.setProjectHeaders.connect(this.onGetProjects.bind(this));

		signals.menuRegistered.emit(['File', 'Save as'], () => {
			this.NewSave();
			this.title = 'New Project';
			this.state.visible = true;
		});

		signals.menuRegistered.emit(['File', 'Project Settings'], () => {
			window.vext.SendMessage(new GetProjectsMessage());
			// open on the loaded project, not on whatever was clicked last time (it may since have been deleted)
			const current = this.currentProjectHeader.projectName;
			if (current && current !== 'Untitled Project') {
				this.selectedProjectName = current;
				this.selectCurrentSave();
			}
			this.showNewSave = false;
			this.title = 'Project Settings';
			this.loadError = '';
			this.state.visible = true;
		});

		// The server refused the load: its level cannot load with the project's content.
		signals.bundleStatus.connect((status: any) => {
			if (this.pending === 'load' && status && status.error) {
				this.loadError = status.error;
				this.pending = '';
			}
		});

		signals.setCurrentProjectHeader.connect((projectHeader) => {
			this.currentProjectHeader = projectHeader;
			if (!this.selectedProjectName || this.pending !== '') {
				this.selectedProjectName = projectHeader.projectName;
				this.selectCurrentSave();
			}
			if (projectHeader.projectName !== 'Untitled Project' && !this.saveMenuRegistered) {
				this.saveMenuRegistered = true;
				signals.menuRegistered.emit(['File', 'Save'], () => {
					this.Save();
				});
			}
			if (this.pending !== '') {
				Log(LOGLEVEL.INFO, (this.pending === 'save' ? 'Saved' : 'Loaded') + ' project: ' + projectHeader.projectName);
				this.pending = '';
				this.hint = '';
				this.showNewSave = false;
				this.state.visible = false;
			}
		});

		signals.setProjectData.connect((projectDataJSON: any) => {
			this.hint = 'Select all and copy (CTRL+C)';
			let beautifiedJSONString = JSON.stringify(projectDataJSON, null, '\t');
			beautifiedJSONString = beautifiedJSONString.replace(/("[xyz]":\s*)([-]?\d+\.\d+)/g, (str, prefix, n) => {
				return prefix + Number(n).toFixed(3).toString();
			});
			this.projectData = beautifiedJSONString;
			Log(LOGLEVEL.INFO, 'Received project data successfully');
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
				this.loadError = '';
				window.vext.SendMessage(new RequestLoadProjectMessage(this.selectedSave.id));
			}
		},
		/** Select the save that is loaded now, when it belongs to the selected project. */
		selectCurrentSave() {
			const saves = this.projects[this.selectedProjectName] || [];
			const index = saves.findIndex((save: any) => save.id === this.currentProjectHeader.id);
			this.selectedSaveIndex = index >= 0 ? index : 0;
		},
		NewSave() {
			const name = this.currentProjectHeader.projectName;
			this.newSaveName = name && name !== 'Untitled Project' ? name : '';
			this.hint = '';
			this.showNewSave = true;
		},
		/** File > Save adds a revision to the LOADED project (not whichever one is selected in the list); New Save names it. */
		Save(newSave: boolean = false) {
			const projectHeader = { ...this.currentProjectHeader };
			projectHeader.projectName = newSave ? this.newSaveName.trim() : this.currentProjectHeader.projectName;
			if (!newSave && (!projectHeader.projectName || projectHeader.projectName === 'Untitled Project')) {
				this.NewSave();
				this.state.visible = true;
				return;
			}
			if (!projectHeader.projectName) {
				this.hint = 'Name the project first';
				return;
			}
			this.pending = 'save';
			window.vext.SendMessage(new RequestSaveProjectMessage(JSON.stringify(projectHeader)));
			this.hint = 'Saving...';
			Log(LOGLEVEL.INFO, 'Saving project: ' + projectHeader.projectName);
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
		},
		onSelectProject(projectName: string) {
			this.selectedProjectName = projectName;
			this.selectedSaveIndex = 0;
		},
		onGetProjects(availableProjects: any) {
			console.log(availableProjects);
			const projectsObj: any = Object.create(null);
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
				projectsObj[name].sort((a: any, b: any) => b.id - a.id);
			}
			this.projects = projectsObj;
			if (!projectsObj[this.selectedProjectName]) {
				// the selected project is gone (deleted): fall back to the loaded one
				this.selectedProjectName = projectsObj[this.currentProjectHeader.projectName] ? this.currentProjectHeader.projectName : '';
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
			this.state.visible = false;
		}
	}
});
</script>
<style lang="scss" scoped>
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

	&.export-container {
		.build-label {
			margin: 7px 0 4px 0;
			color: #dfe4ea;
		}

		.buildCommands {
			flex: 0 0 auto;
			height: 80px;
			font-family: monospace;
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
