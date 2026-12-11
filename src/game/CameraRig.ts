import * as THREE from 'three';
import type { CameraOcclusion } from './CameraOcclusion';

const MIN_PITCH = 0.06;
// 接近 90° 时 lookAt 的上方向会退化，留一点余量，允许几乎垂直的俯视。
const MAX_PITCH = 1.5;
const BASE_DISTANCE = 11.4;
const CAMERA_HEIGHT_OFFSET = 1.55;
const DEFAULT_PITCH = 0.3;

const TARGET_LERP_RATE = 15;
const ORBIT_LERP_RATE = 16;

// 镜头位置按「绕目标的球面坐标」插值，而不是直接对世界坐标做线性插值：
// 快速转动视角时，两点之间的直线会切进球面内部，镜头就会明显贴近玩家。
export class CameraRig {
  readonly yaw = { value: 0.1 };
  private pitch = DEFAULT_PITCH;
  private renderYaw = 0.1;
  private renderPitch = DEFAULT_PITCH;
  private shake = 0;
  private shakeTime = 0;

  private readonly smoothTarget = new THREE.Vector3();
  private readonly desiredTarget = new THREE.Vector3();
  private readonly currentPosition = new THREE.Vector3();
  private readonly direction = new THREE.Vector3();
  private readonly camera: THREE.PerspectiveCamera;

  constructor(camera: THREE.PerspectiveCamera) {
    this.camera = camera;
  }

  get yawAngle(): number {
    return this.yaw.value;
  }

  /** 被扇叶扫中时给镜头一点冲击，强度 0–1。 */
  kick(strength: number): void {
    this.shake = Math.min(1, Math.max(this.shake, strength));
  }

  update(
    delta: number,
    playerPosition: THREE.Vector3,
    cameraDelta: THREE.Vector2,
    occlusion: CameraOcclusion,
    immediate = false,
  ): void {
    this.yaw.value -= cameraDelta.x;
    this.pitch = THREE.MathUtils.clamp(this.pitch + cameraDelta.y, MIN_PITCH, MAX_PITCH);

    this.desiredTarget.set(
      playerPosition.x,
      playerPosition.y + CAMERA_HEIGHT_OFFSET,
      playerPosition.z,
    );

    if (immediate) {
      this.smoothTarget.copy(this.desiredTarget);
      this.renderYaw = this.yaw.value;
      this.renderPitch = this.pitch;
    } else {
      const targetLerp = 1 - Math.exp(-TARGET_LERP_RATE * delta);
      this.smoothTarget.lerp(this.desiredTarget, targetLerp);

      const orbitLerp = 1 - Math.exp(-ORBIT_LERP_RATE * delta);
      this.renderYaw += (this.yaw.value - this.renderYaw) * orbitLerp;
      this.renderPitch += (this.pitch - this.renderPitch) * orbitLerp;
    }

    this.setDirection();
    this.currentPosition.copy(this.smoothTarget).addScaledVector(this.direction, BASE_DISTANCE);

    this.camera.position.copy(this.currentPosition);
    this.camera.lookAt(this.smoothTarget);

    // 不再因为挡路把镜头拉近：距离固定，挡在中间的东西自己淡成半透明。
    occlusion.update(delta, this.smoothTarget, this.direction, BASE_DISTANCE);

    this.shakeTime += delta;
    if (this.shake > 0.001) {
      this.shake = Math.max(0, this.shake - delta * 2.6);
      const amplitude = this.shake * 0.4;
      this.camera.position.x += Math.sin(this.shakeTime * 63) * amplitude;
      this.camera.position.y += Math.cos(this.shakeTime * 87 + 0.6) * amplitude * 0.7;
    }
  }

  private setDirection(): void {
    const cosPitch = Math.cos(this.renderPitch);
    this.direction.set(
      Math.sin(this.renderYaw) * cosPitch,
      Math.sin(this.renderPitch),
      Math.cos(this.renderYaw) * cosPitch,
    );
  }

  reset(playerPosition: THREE.Vector3, occlusion: CameraOcclusion, yaw = this.yaw.value): void {
    this.yaw.value = yaw;
    this.pitch = DEFAULT_PITCH;
    this.shake = 0;
    this.update(0, playerPosition, new THREE.Vector2(), occlusion, true);
  }
}
