// Alt+drag turns the camera by the whole drag, although the game reports its camera a little late (GH #8).
// Runs the real methods of THREEManager. Needs Node 22.15+ and three: WebUI/node_modules, or THREE_DIR.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const SRC = fileURLToPath(new URL('../src/', import.meta.url));
const THREE_DIR = resolve(process.env.THREE_DIR ?? join(SRC, '../node_modules/three'));
const THREE = await import(pathToFileURL(join(THREE_DIR, 'build/three.module.js')).href);

const source = readFileSync(join(SRC, 'script/modules/THREEManager.ts'), 'utf8');
const method = (name) => {
	const found = source.match(new RegExp(`\\n\\t(?:public|private) ${name}\\([\\s\\S]*?\\n\\t}\\n`));
	assert.ok(found, name + ' is in THREEManager.ts');
	return found[0];
};
const names = ['updateOrbit', 'endOrbit', 'updateDolly', 'endDolly', 'updateCameraTransform'];
const code = stripTypeScriptTypes(`class Camera {${names.map(method).join('')}}`);

const sent = [];
const window = { vext: { SendEvent: (name, data) => data && sent.push(data.transform) } };
class LinearTransform {
	setFromMatrix(matrix) {
		return matrix.clone();
	}
}
const Camera = new Function('THREE', 'window', 'LinearTransform', code + '; return Camera;')(THREE, window, LinearTransform);

function drag(kind) {
	sent.length = 0;
	const manager = new Camera();
	manager.camera = new THREE.PerspectiveCamera();
	manager.camera.position.set(0, 0, 10);
	manager.camera.updateMatrixWorld();
	manager.focalPoint = new THREE.Vector3();
	manager.setPendingRender = manager.syncCameraControls = manager.setFov = () => {};
	manager.cameraControls = {
		updateCameraTransform: (matrix) => manager.camera.position.setFromMatrixPosition(matrix)
	};
	manager[kind + 'Active'] = true;
	manager[kind + 'LastX'] = manager[kind + 'LastY'] = 0;
	const update = kind === 'orbit' ? 'updateOrbit' : 'updateDolly';
	for (let x = 10; x <= 100; x += 10) {
		manager[update]({ buttons: 1, clientX: x, clientY: 0 });
		// The camera of the game is one step behind.
		if (sent.length > 1) manager.updateCameraTransform(sent[sent.length - 2]);
	}
	const last = manager.camera.position.clone();
	manager[kind === 'orbit' ? 'endOrbit' : 'endDolly']();
	manager.updateCameraTransform(new THREE.Matrix4().makeTranslation(1, 2, 3));
	assert.equal(manager.camera.position.y, 2, 'after the drag the page follows the game again');
	return last;
}

const orbit = drag('orbit');
assert.ok(Math.abs(Math.atan2(orbit.x, orbit.z) + 1) < 1e-6, '100 pixels turn 1 radian, got ' + Math.atan2(orbit.x, orbit.z));

const dolly = drag('dolly').length();
let expected = null;
{
	const update = Camera.prototype.updateCameraTransform;
	Camera.prototype.updateCameraTransform = function (matrix) {
		if (!this.dollyActive) update.call(this, matrix);
	};
	expected = drag('dolly').length();
}
assert.ok(Math.abs(dolly - expected) < 1e-6, 'a zoom is as far as without the late reports');

console.log('orbit: ok');
