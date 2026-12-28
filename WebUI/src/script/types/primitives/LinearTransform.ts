import { Euler, Matrix4, Quaternion, Vector3 } from 'three';
import { IVec3, Vec3 } from '@/script/types/primitives/Vec3';
import { Quat } from '@/script/types/primitives/Quat';

export interface ILinearTransform {
	forward: IVec3;
	left: IVec3;
	trans: IVec3;
	up: IVec3;
}

const MIRRORED_AXES = [new Vector3(-1, 1, 1), new Vector3(1, -1, 1), new Vector3(1, 1, -1)];

/**
 * Splits a matrix into position, rotation and scale. The matrix of a mirrored object fits a negative scale on any of its
 * axes, each with another rotation. The signs of `scale` stay when they fit. If not, the axis that changes `rotation` least
 * becomes negative.
 */
export function decompose(matrix: Matrix4, position: Vector3, rotation: Quaternion, scale: Vector3) {
	const oldRotation = rotation.clone();
	const split = (signs: Vector3) => {
		matrix.clone().scale(signs).decompose(position, rotation, scale);
		scale.multiply(signs);
		return Math.abs(rotation.dot(oldRotation));
	};

	const isMirrored = matrix.determinant() < 0;
	const signs = new Vector3(scale.x < 0 ? -1 : 1, scale.y < 0 ? -1 : 1, scale.z < 0 ? -1 : 1);

	if (signs.x * signs.y * signs.z < 0 === isMirrored) {
		split(signs);
	} else if (isMirrored) {
		split(MIRRORED_AXES.reduce((best, axis) => (split(axis) > split(best) ? axis : best)));
	} else {
		matrix.decompose(position, rotation, scale);
	}
}

export class LinearTransform {
	public forward: Vec3;
	public left: Vec3;
	public trans: Vec3;
	public up: Vec3;
	public _rotation: Quat = new Quat();
	public _scale: Vec3 = new Vec3(1, 1, 1);

	constructor(
		left: Vec3 = new Vec3().left,
		up: Vec3 = new Vec3().up,
		forward: Vec3 = new Vec3().forward,
		trans: Vec3 = new Vec3()
	) {
		this.left = left;
		this.up = up;
		this.forward = forward;
		this.trans = trans;
		this.UpdateMeta();
		return this;
	}

	public toMatrix() {
		const matrix = new Matrix4();
		matrix.elements = [
			this.left.x,
			this.left.y,
			this.left.z,
			0,
			this.up.x,
			this.up.y,
			this.up.z,
			0,
			this.forward.x,
			this.forward.y,
			this.forward.z,
			0,
			this.trans.x,
			this.trans.y,
			this.trans.z,
			1
		];
		return matrix;
	}

	public toString() {
		return (
			'(' +
			this.left.x +
			', ' +
			this.left.y +
			', ' +
			this.left.z +
			')' +
			'(' +
			this.up.x +
			', ' +
			this.up.y +
			', ' +
			this.up.z +
			')' +
			'(' +
			this.forward.x +
			', ' +
			this.forward.y +
			', ' +
			this.forward.z +
			')' +
			'(' +
			this.trans.x +
			', ' +
			this.trans.y +
			', ' +
			this.trans.z +
			')'
		);
	}

	public toTable() {
		return {
			left: this.left.toTable(),
			up: this.up.toTable(),
			forward: this.forward.toTable(),
			trans: this.trans.toTable()
		};
	}

	public setFromString(matrixString: string) {
		matrixString = matrixString.replace(/[(]/g, '');
		matrixString = matrixString.replace(/[)]/g, ', ');
		const matrix = matrixString.split(',');
		this.left = new Vec3(Number(matrix[0]), Number(matrix[1]), Number(matrix[2]));

		this.up = new Vec3(Number(matrix[3]), Number(matrix[4]), Number(matrix[5]));

		this.forward = new Vec3(Number(matrix[6]), Number(matrix[7]), Number(matrix[8]));

		this.trans = new Vec3(Number(matrix[9]), Number(matrix[10]), Number(matrix[11]));
		this.UpdateMeta();
		return this;
	}

	// TODO: change to static
	/** The scale keeps the signs of `scale` when they fit the matrix. */
	public setFromMatrix(matrix: Matrix4, scale: Vector3 = this.scale) {
		this.left.set(matrix.elements[0], matrix.elements[1], matrix.elements[2]);

		this.up.set(matrix.elements[4], matrix.elements[5], matrix.elements[6]);

		this.forward.set(matrix.elements[8], matrix.elements[9], matrix.elements[10]);

		this.trans.set(matrix.elements[12], matrix.elements[13], matrix.elements[14]);
		this.scale.copy(scale);
		this.UpdateMeta();
		return this;
	}

	public set(linearTransform: LinearTransform) {
		this.left.x = linearTransform.left.x;
		this.left.y = linearTransform.left.y;
		this.left.z = linearTransform.left.z;

		this.up.x = linearTransform.up.x;
		this.up.y = linearTransform.up.y;
		this.up.z = linearTransform.up.z;

		this.forward.x = linearTransform.forward.x;
		this.forward.y = linearTransform.forward.y;
		this.forward.z = linearTransform.forward.z;

		this.trans.x = linearTransform.trans.x;
		this.trans.y = linearTransform.trans.y;
		this.trans.z = linearTransform.trans.z;
		this.UpdateMeta();
		return this;
	}

	public static setFromTable(table: ILinearTransform) {
		const left = Vec3.setFromTable(table.left);
		const up = Vec3.setFromTable(table.up);
		const forward = Vec3.setFromTable(table.forward);
		const trans = Vec3.setFromTable(table.trans);
		return new this(left, up, forward, trans);
	}

	public clone() {
		return new LinearTransform().setFromMatrix(this.toMatrix(), this.scale);
	}

	public UpdateMeta() {
		decompose(this.toMatrix(), this.position, this.rotation, this.scale);
	}

	get position(): Vec3 {
		return this.trans;
	}

	set position(value: Vec3) {
		const matrix = new Matrix4();
		this.trans = value;
		this.setFromMatrix(matrix.compose(this.trans, this.rotation, this.scale));
	}

	get scale(): Vec3 {
		return this._scale;
	}

	set scale(value: Vec3) {
		const matrix = new Matrix4();
		this._scale = value;
		this.setFromMatrix(matrix.compose(this.position, this.rotation, this._scale));
	}

	get rotation(): Quat {
		return this._rotation;
	}

	set rotation(value: Quat) {
		const matrix = new Matrix4();
		this._rotation = value;
		this.setFromMatrix(matrix.compose(this.position, this._rotation, this.scale));
	}

	// get elements(): object[] {
	// 	const matrix = this.toMatrix();
	// 	return matrix.decompose();
	// }

	set elements(value: object[]) {
		this.position = value[0] as Vec3;
		this.rotation = value[1] as Quat;
		this.scale = value[2] as Vec3;
	}

	get elements() {
		return [this.position, this.rotation, this.scale];
	}

	static fromJSON(json: EBX.JSON.LinearTransform): LinearTransform {
		const transform = new LinearTransform();
		if (json.right) {
			transform.left.copy(Vec3.fromJSON(json.right.$value)); // TODO: Confirm this
		}
		if (json.up) {
			transform.up.copy(Vec3.fromJSON(json.up.$value));
		}
		if (json.forward) {
			transform.forward.copy(Vec3.fromJSON(json.forward.$value));
		}
		if (json.trans) {
			transform.trans.copy(Vec3.fromJSON(json.trans.$value));
		}
		return transform;
	}
}
