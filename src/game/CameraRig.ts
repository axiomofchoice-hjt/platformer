import * as THREE from 'three';

const MIN_PITCH = 0.06;
const MAX_PITCH = 0.86;
const BASE_DISTANCE = 11.4;
const CAMERA_HEIGHT_OFFSET = 1.55;
const MIN_COLLISION_DISTANCE = 2.9;
const DEFAULT_PITCH = 0.3;

export class CameraRig {
  readonly yaw = { value: 0.1 };
  private pitch = DEFAULT_PITCH;
  private distance = BASE_DISTANCE;

  private readonly smoothTarget = new THREE.Vector3();
  private readonly desiredTarget = new THREE.Vector3();
  private readonly desiredPosition = new THREE.Vector3();
  private readonly currentPosition = new THREE.Vector3();
  private readonly direction = new THREE.Vector3();
  private readonly raycaster = new THREE.Raycaster();
  private readonly camera: THREE.PerspectiveCamera;

  constructor(camera: THREE.PerspectiveCamera) {
    this.camera = camera;
  }

  get yawAngle(): number {
    return this.yaw.value;
  }

  update(
    delta: number,
    playerPosition: THREE.Vector3,
    cameraDelta: THREE.Vector2,
    blockers: THREE.Mesh[],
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
      this.currentPosition.copy(this.computeDesiredPosition(blockers));
    } else {
      const targetLerp = 1 - Math.exp(-15 * delta);
      this.smoothTarget.lerp(this.desiredTarget, targetLerp);

      const desired = this.computeDesiredPosition(blockers);
      const positionLerp = 1 - Math.exp(-11.5 * delta);
      this.currentPosition.lerp(desired, positionLerp);
    }

    this.camera.position.copy(this.currentPosition);
    this.camera.lookAt(this.smoothTarget);
  }

  private computeDesiredPosition(blockers: THREE.Mesh[]): THREE.Vector3 {
    const cosPitch = Math.cos(this.pitch);
    const offsetX = Math.sin(this.yaw.value) * cosPitch * this.distance;
    const offsetY = Math.sin(this.pitch) * this.distance;
    const offsetZ = Math.cos(this.yaw.value) * cosPitch * this.distance;

    this.direction
      .set(offsetX, offsetY, offsetZ)
      .normalize();
    this.raycaster.set(this.smoothTarget, this.direction);
    this.raycaster.far = this.distance + 0.2;
    const hits = this.raycaster.intersectObjects(blockers, false);

    let allowedDistance = this.distance;
    if (hits.length > 0) {
      allowedDistance = Math.max(MIN_COLLISION_DISTANCE, hits[0].distance - 0.36);
    }

    return this.desiredPosition.set(
      this.smoothTarget.x + Math.sin(this.yaw.value) * cosPitch * allowedDistance,
      this.smoothTarget.y + Math.sin(this.pitch) * allowedDistance,
      this.smoothTarget.z + Math.cos(this.yaw.value) * cosPitch * allowedDistance,
    );
  }

  reset(playerPosition: THREE.Vector3, blockers: THREE.Mesh[], yaw = this.yaw.value): void {
    this.yaw.value = yaw;
    this.pitch = DEFAULT_PITCH;
    this.update(0, playerPosition, new THREE.Vector2(), blockers, true);
  }
}
