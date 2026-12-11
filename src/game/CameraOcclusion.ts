import * as THREE from 'three';

/** 被挡住时淡到原透明度的这个比例。 */
const FADED_OPACITY = 0.22;
/** 淡入淡出的收敛速度，越大越跟手。 */
const FADE_RATE = 10;
/** 命中点离镜头太近（几乎贴着镜头）也算遮挡，留一点余量避免边缘闪烁。 */
const CAMERA_MARGIN = 0.05;

interface MaterialState {
  material: THREE.Material;
  opacity: number;
}

interface OccluderEntry {
  readonly triggers: THREE.Object3D[];
  readonly materials: MaterialState[];
  readonly persistent: boolean;
  target: number;
  value: number;
}

export interface OccluderOptions {
  /** 关卡重建时保留（云这类跨关卡的东西）。 */
  persistent?: boolean;
}

/** 收集一棵子树里的所有网格，用来整组淡出。 */
export function collectMeshes(root: THREE.Object3D): THREE.Mesh[] {
  const meshes: THREE.Mesh[] = [];
  root.traverse((object) => {
    if ((object as THREE.Mesh).isMesh) meshes.push(object as THREE.Mesh);
  });
  return meshes;
}

/**
 * 镜头和玩家之间有东西挡着时，把挡路的物件整组淡成半透明，而不是把镜头拉近。
 * 每帧从玩家头部往镜头打一条射线：命中的物件淡出，离开这条线之后再淡回原样。
 * 镜头距离因此始终固定，画面不会因为贴近玩家而突然变焦。
 */
export class CameraOcclusion {
  private readonly entries: OccluderEntry[] = [];
  private readonly triggers: THREE.Object3D[] = [];
  private readonly owner = new Map<THREE.Object3D, OccluderEntry>();
  private readonly raycaster = new THREE.Raycaster();

  /**
   * 注册一组遮挡物。
   * @param triggers 参与射线检测的网格（通常是物件的碰撞体）
   * @param meshes 命中后一起淡出的网格（整块平台、整朵云）
   */
  add(
    triggers: THREE.Object3D | THREE.Object3D[],
    meshes: THREE.Mesh[],
    options: OccluderOptions = {},
  ): void {
    const triggerList = Array.isArray(triggers) ? triggers : [triggers];
    const materials = collectMaterials(meshes);
    if (triggerList.length === 0 || materials.length === 0) return;

    const entry: OccluderEntry = {
      triggers: triggerList,
      materials,
      persistent: options.persistent ?? false,
      target: 0,
      value: 0,
    };
    for (const trigger of triggerList) {
      this.triggers.push(trigger);
      this.owner.set(trigger, entry);
    }
    this.entries.push(entry);
  }

  /** 当前正被淡出的物件组数，调试用。 */
  get fadedCount(): number {
    let count = 0;
    for (const entry of this.entries) {
      if (entry.value > 0.01) count += 1;
    }
    return count;
  }

  /** 关卡重建前调用：丢掉旧关卡的遮挡物，保留云这类跨关卡的。 */
  clearLevel(): void {
    let write = 0;
    for (const entry of this.entries) {
      if (entry.persistent) {
        this.entries[write] = entry;
        write += 1;
        continue;
      }
      for (const trigger of entry.triggers) {
        this.owner.delete(trigger);
      }
    }
    this.entries.length = write;

    this.triggers.length = 0;
    for (const entry of this.entries) {
      this.triggers.push(...entry.triggers);
    }
  }

  /**
   * @param origin 玩家头部
   * @param direction 由玩家指向镜头的单位向量
   * @param distance 玩家到镜头的距离
   */
  update(
    delta: number,
    origin: THREE.Vector3,
    direction: THREE.Vector3,
    distance: number,
  ): void {
    for (const entry of this.entries) entry.target = 0;

    if (this.triggers.length > 0) {
      this.raycaster.set(origin, direction);
      this.raycaster.near = 0;
      this.raycaster.far = distance;
      const hits = this.raycaster.intersectObjects(this.triggers, false);
      const limit = distance - CAMERA_MARGIN;
      for (const hit of hits) {
        if (hit.distance > limit) continue;
        const entry = this.owner.get(hit.object);
        if (entry) entry.target = 1;
      }
    }

    for (const entry of this.entries) {
      if (delta > 0) {
        const lerp = 1 - Math.exp(-FADE_RATE * delta);
        entry.value += (entry.target - entry.value) * lerp;
        if (entry.target === 0 && entry.value < 0.002) entry.value = 0;
      }
      applyOpacities(entry);
    }
  }
}

function collectMaterials(meshes: THREE.Mesh[]): MaterialState[] {
  const seen = new Set<THREE.Material>();
  const states: MaterialState[] = [];
  for (const mesh of meshes) {
    const materials = Array.isArray(mesh.material) ? mesh.material : [mesh.material];
    for (const material of materials) {
      if (!material || seen.has(material)) continue;
      seen.add(material);
      // 一开始就走透明通道，第一次被挡时不用临时编译着色器，手机上不会卡一下。
      material.transparent = true;
      states.push({ material, opacity: material.opacity });
    }
  }
  return states;
}

function applyOpacities(entry: OccluderEntry): void {
  const scale = 1 - entry.value * (1 - FADED_OPACITY);
  for (const state of entry.materials) {
    state.material.opacity = state.opacity * scale;
  }
}
