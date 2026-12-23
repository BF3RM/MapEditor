// Offline test: undo and redo put objects back where they were in the scene tree (GH #26).
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const { TreeOrder } = createRequire(import.meta.url)(process.argv[2]);

function tree() {
	const order = new TreeOrder();
	const list = [];
	return {
		list,
		add: (...ids) => order.place(ids, list).forEach((g) => list.splice(g.index, 0, ...g.ids)),
		remove: (...ids) => ids.forEach((id) => list.splice(list.indexOf(id), 1)),
		calls: (...ids) => order.place(ids, list).length
	};
}

const t = tree();
t.add('a', 'b', 'c', 'd', 'e');
t.add('f');
assert.equal(t.list.join(''), 'abcdef');

for (const id of ['a', 'c', 'f']) {
	t.remove(id);
	t.add(id);
	assert.equal(t.list.join(''), 'abcdef', id);
}

// Several at once, together or one by one, in any order.
t.remove('b', 'c', 'e');
t.add('b', 'c', 'e');
assert.equal(t.list.join(''), 'abcdef');
t.remove('b', 'c', 'd');
for (const id of ['d', 'b', 'c']) t.add(id);
assert.equal(t.list.join(''), 'abcdef');
t.remove('a', 'b', 'c', 'd', 'e', 'f');
t.add('f', 'c', 'a', 'b', 'e', 'd');
assert.equal(t.list.join(''), 'abcdef');

// A neighbour that is still gone does not matter, and new objects still go last.
t.remove('b', 'c');
t.add('g');
t.add('c');
assert.equal(t.list.join(''), 'acdefg');
t.add('b', 'h');
assert.equal(t.list.join(''), 'abcdefgh');

// Objects next to each other are added in one go: each add redraws the tree.
t.remove('b', 'c', 'd');
assert.equal(t.calls('b', 'c', 'd'), 1);

// Children that come with their parent keep their order, and can be put back one by one later.
const order = new TreeOrder();
const node = (id) => ({ id });
const names = (nodes) => nodes.map((n) => n.id).join('');
assert.equal(names(order.sort([node('x'), node('y'), node('z')])), 'xyz');
assert.equal(names(order.sort([node('z'), node('new'), node('x'), node('y')])), 'xyznew');
assert.deepEqual(order.place(['y'], ['x', 'z']), [{ index: 1, ids: ['y'] }]);

console.log('tree_order: all passed');
