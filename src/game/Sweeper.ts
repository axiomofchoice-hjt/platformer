import * as THREE from 'three';
import { RoundedBoxGeometry } from 'three/examples/jsm/geometries/RoundedBoxGeometry.js';
import type { Solid } from './World';

/**
 * 圆盘平台：盘面上一根横跨整个直径、穿过圆心的长棍绕中心顺时针扫过整块圆盘。
 * 左侧（-X）立着一道高墙，把从南边到北边的左半圈封死，玩家只能从右边逆时针绕过去；
 * 扫棍在腰部高度扫过，碰到玩家会一直按它的转向推着走，只能跳起来让脚越过棍子脱身。
 */
export interface SweeperSpec {
  x: number;
  z: number;
  /** 圆盘上表面的高度（米）。 */
  top: number;
  /** 圆盘半径（米）。 */
  radius: number;
  /** 圆盘厚度（米）。 */
  thickness: number;
  /** 每秒转过的弧度。正数从上方看是逆时针，负数顺时针。 */
  angularSpeed: number;
  /** 初始角度（弧度），0 指向 +X。 */
  startAngle?: number;
  /** 中央立柱半径（米），默认 1.1。 */
  hubRadius?: number;
  /** 扫棍离盘面的高度（米），默认 0.7，大约是玩家腰部的位置。 */
  barHeight?: number;
  /** 左侧封挡墙的高度（米），默认 5.4，高过二段跳。 */
  barrierHeight?: number;
}

export interface SweeperHit {
  /** 命中位置（世界坐标），给粒子和音效用。 */
  point: THREE.Vector3;
  /** 推着玩家走的速度（水平，米/秒），方向和大小都来自扫棍的转向与半径。 */
  velocity: THREE.Vector3;
}

const TWO_PI = Math.PI * 2;
const DEFAULT_HUB_RADIUS = 1.1;
const DEFAULT_BAR_HEIGHT = 0.7;
const DEFAULT_BARRIER_HEIGHT = 5.4;
const WALL_THICKNESS = 0.42;
/** 扫棍碰撞用的半粗（米），比视觉半径略大。 */
const BAR_HALF_THICKNESS = 0.17;
/** 扫棍外端离盘边留一点余量，站在盘沿时不会被扫到。 */
const BAR_EDGE_MARGIN = 0.22;
/** 封挡墙给扫棍留出的缝，比棍子本身宽一些。 */
const BAR_SLOT_CLEARANCE = 0.22;

export class Sweeper {
  readonly group = new THREE.Group();
  readonly center: THREE.Vector3;
  /** 圆盘、立柱、封挡墙和扫棍各自的碰撞体。 */
  readonly solids: Solid[] = [];
  readonly radius: number;
  /** 镜头遮挡：trigger 参与射线检测，meshes 命中后整组淡出。 */
  readonly occluders: { trigger: THREE.Object3D | THREE.Object3D[]; meshes: THREE.Mesh[] }[] = [];

  private readonly spec: Required<SweeperSpec>;
  private readonly rotor = new THREE.Group();
  private readonly outerBarRadius: number;
  private angle: number;

  constructor(spec: SweeperSpec) {
    this.spec = {
      ...spec,
      startAngle: spec.startAngle ?? 0,
      hubRadius: spec.hubRadius ?? DEFAULT_HUB_RADIUS,
      barHeight: spec.barHeight ?? DEFAULT_BAR_HEIGHT,
      barrierHeight: spec.barrierHeight ?? DEFAULT_BARRIER_HEIGHT,
    };
    this.radius = spec.radius;
    this.outerBarRadius = spec.radius - BAR_EDGE_MARGIN;
    this.center = new THREE.Vector3(spec.x, spec.top, spec.z);
    this.group.position.copy(this.center);
    this.angle = this.spec.startAngle;
    this.rotor.rotation.y = this.angle;
    this.group.add(this.rotor);

    this.buildDisc();
    this.buildBarrier();
    this.buildRotatingBar();

    this.group.traverse((object) => {
      if (object instanceof THREE.Mesh) {
        object.castShadow = true;
        object.receiveShadow = true;
      }
    });
    this.group.updateMatrixWorld(true);
  }

  /** 当前扫棍角度，调试和断言用。 */
  get currentAngle(): number {
    return this.angle;
  }

  update(delta: number): void {
    this.angle = (this.angle + this.spec.angularSpeed * delta) % TWO_PI;
    this.rotor.rotation.y = this.angle;
    // 镜头遮挡的射线检测在渲染前执行，先刷新一次扫棍的世界矩阵。
    this.group.updateMatrixWorld(true);
  }

  /**
   * 检测玩家有没有被扫棍扫到。扫棍只在离盘面一小段高度内，玩家跳起来就能让脚越过它。
   */
  hitTest(position: THREE.Vector3, playerRadius: number, playerHeight: number): SweeperHit | null {
    const barCenterY = this.spec.top + this.spec.barHeight;
    const barTop = barCenterY + BAR_HALF_THICKNESS;
    const barBottom = barCenterY - BAR_HALF_THICKNESS;
    if (position.y >= barTop - 0.01) return null;
    if (position.y + playerHeight <= barBottom + 0.01) return null;

    const dirX = Math.cos(this.angle);
    const dirZ = -Math.sin(this.angle);
    const offsetX = position.x - this.spec.x;
    const offsetZ = position.z - this.spec.z;
    // 棍子横跨整条直径，从 -outer 扫到 +outer，中间穿过立柱。
    let along = offsetX * dirX + offsetZ * dirZ;
    along = THREE.MathUtils.clamp(along, -this.outerBarRadius, this.outerBarRadius);
    const closestX = this.spec.x + dirX * along;
    const closestZ = this.spec.z + dirZ * along;

    const deltaX = position.x - closestX;
    const deltaZ = position.z - closestZ;
    const reach = playerRadius + BAR_HALF_THICKNESS;
    if (deltaX * deltaX + deltaZ * deltaZ > reach * reach) return null;

    // 扫棍带着玩家往它转的方向推：正角度是逆时针，负角度是顺时针。
    // 离中心越远，棍子在那里的线速度越快；正角度逆时针，负角度顺时针。
    const radialLength = Math.hypot(offsetX, offsetZ) || 1;
    const direction = this.spec.angularSpeed >= 0 ? 1 : -1;
    const pushSpeed = Math.abs(this.spec.angularSpeed) * radialLength;
    const velocity = new THREE.Vector3(
      (offsetZ / radialLength) * direction * pushSpeed,
      0,
      (-offsetX / radialLength) * direction * pushSpeed,
    );

    return {
      point: new THREE.Vector3(closestX, barCenterY, closestZ),
      velocity,
    };
  }

  private buildDisc(): void {
    const radius = this.spec.radius;
    const thickness = this.spec.thickness;
    const deckMaterial = new THREE.MeshStandardMaterial({
      color: 0xd4aa78,
      roughness: 0.9,
      metalness: 0,
    });
    const turfMaterial = new THREE.MeshStandardMaterial({ color: 0x86c956, roughness: 0.93 });
    const rimMaterial = new THREE.MeshStandardMaterial({
      color: 0x6f5c49,
      roughness: 0.86,
      metalness: 0.08,
    });
    const ringMaterial = new THREE.MeshStandardMaterial({ color: 0xe6d5ae, roughness: 0.9 });
    const rockMaterial = new THREE.MeshStandardMaterial({
      color: 0x93806b,
      roughness: 1,
      flatShading: true,
    });

    const deck = new THREE.Mesh(
      new THREE.CylinderGeometry(radius, radius * 0.94, thickness, 64),
      deckMaterial,
    );
    deck.position.y = -thickness / 2;
    this.group.add(deck);

    const turf = new THREE.Mesh(
      new THREE.CylinderGeometry(radius * 0.995, radius * 0.995, 0.16, 64),
      turfMaterial,
    );
    // 草皮顶面比石面高 5 mm，和普通平台一致；两层圆面完全齐平时会 z-fighting，看起来像光盘一样变色。
    turf.position.y = -0.075;
    this.group.add(turf);

    const rim = new THREE.Mesh(new THREE.TorusGeometry(radius - 0.06, 0.14, 8, 80), rimMaterial);
    rim.rotation.x = Math.PI / 2;
    rim.position.y = -0.06;
    this.group.add(rim);

    // 盘面上的两道浅色圆环，让「绕盘走」有可以参照的跑道。
    const inlays: THREE.Mesh[] = [];
    for (const scale of [0.38, 0.68]) {
      const inlay = new THREE.Mesh(
        new THREE.TorusGeometry(radius * scale, 0.045, 6, 64),
        ringMaterial,
      );
      inlay.rotation.x = Math.PI / 2;
      inlay.position.y = 0.012;
      inlay.receiveShadow = true;
      this.group.add(inlay);
      inlays.push(inlay);
    }

    // 圆盘下面的浮岩，和岛上其它浮空平台保持同一种「悬在天上」的感觉。
    const rock = new THREE.Mesh(
      new THREE.CylinderGeometry(radius * 0.84, radius * 0.42, 3.4, 28),
      rockMaterial,
    );
    rock.position.y = -thickness - 1.7;
    this.group.add(rock);

    const tip = new THREE.Mesh(new THREE.ConeGeometry(radius * 0.36, 2.6, 14), rockMaterial);
    tip.rotation.x = Math.PI;
    tip.position.y = -thickness - 3.4 - 1.3;
    this.group.add(tip);

    this.solids.push({
      minX: this.spec.x - radius,
      maxX: this.spec.x + radius,
      minZ: this.spec.z - radius,
      maxZ: this.spec.z + radius,
      top: this.spec.top,
      bottom: this.spec.top - thickness,
      mesh: deck,
      circle: { x: this.spec.x, z: this.spec.z, radius },
    });
    this.occluders.push({
      trigger: deck,
      meshes: [deck, turf, rim, rock, tip, ...inlays],
    });
  }

  /** 左侧（-X）从中央立柱一直封到盘边的墙，把左半圈的路挡死。 */
  private buildBarrier(): void {
    const hubRadius = this.spec.hubRadius;
    const barrierHeight = this.spec.barrierHeight;
    const slotBottom = this.spec.barHeight - BAR_SLOT_CLEARANCE;
    const slotTop = this.spec.barHeight + BAR_SLOT_CLEARANCE;
    const wallInner = hubRadius * 0.9;
    const wallOuter = this.spec.radius - 0.1;
    const wallLength = wallOuter - wallInner;
    const wallCenterX = -(wallOuter + wallInner) / 2;

    const stoneMaterial = new THREE.MeshStandardMaterial({
      color: 0x6d5e50,
      roughness: 1,
      metalness: 0.04,
    });
    const ironMaterial = new THREE.MeshStandardMaterial({
      color: 0x39424c,
      roughness: 0.52,
      metalness: 0.5,
    });
    const accentMaterial = new THREE.MeshStandardMaterial({
      color: this.isCounterClockwise() ? 0xffc46b : 0x7fd6ff,
      emissive: this.isCounterClockwise() ? 0xffa62e : 0x2f9edb,
      emissiveIntensity: 0.9,
      roughness: 0.4,
      metalness: 0.3,
    });

    const upperHeight = barrierHeight - slotTop;
    const curb = new THREE.Mesh(
      new THREE.BoxGeometry(wallLength, slotBottom, WALL_THICKNESS),
      stoneMaterial,
    );
    curb.position.set(wallCenterX, slotBottom / 2, 0);
    this.group.add(curb);

    const wall = new THREE.Mesh(
      new RoundedBoxGeometry(wallLength, upperHeight, WALL_THICKNESS, 3, 0.12),
      stoneMaterial,
    );
    wall.position.set(wallCenterX, slotTop + upperHeight / 2, 0);
    this.group.add(wall);

    const cap = new THREE.Mesh(
      new RoundedBoxGeometry(wallLength + 0.16, 0.2, WALL_THICKNESS + 0.18, 3, 0.07),
      ironMaterial,
    );
    cap.position.set(wallCenterX, barrierHeight + 0.1, 0);
    this.group.add(cap);

    const wallMeshes: THREE.Mesh[] = [curb, wall, cap];
    const ribCount = Math.max(2, Math.floor(wallLength / 2.2));
    for (let index = 0; index < ribCount; index += 1) {
      const t = (index + 0.5) / ribCount;
      const rib = new THREE.Mesh(
        new THREE.BoxGeometry(0.18, upperHeight * 0.96, WALL_THICKNESS + 0.08),
        ironMaterial,
      );
      rib.position.set(-(wallInner + wallLength * t), slotTop + upperHeight * 0.48, 0);
      this.group.add(rib);
      wallMeshes.push(rib);
    }

    // 贴着扫棍缝的上沿亮一道细线，远远就能看出这边是封死的。
    const slotEdge = new THREE.Mesh(
      new THREE.BoxGeometry(wallLength, 0.07, WALL_THICKNESS + 0.12),
      accentMaterial,
    );
    slotEdge.position.set(wallCenterX, slotTop + 0.035, 0);
    this.group.add(slotEdge);
    wallMeshes.push(slotEdge);

    this.solids.push({
      minX: this.spec.x - wallOuter,
      maxX: this.spec.x - wallInner,
      minZ: this.spec.z - WALL_THICKNESS / 2,
      maxZ: this.spec.z + WALL_THICKNESS / 2,
      top: this.spec.top + barrierHeight + 0.2,
      bottom: this.spec.top,
      mesh: wall,
    });
    this.occluders.push({ trigger: wall, meshes: wallMeshes });
  }

  private buildRotatingBar(): void {
    const hubRadius = this.spec.hubRadius;
    const barHeight = this.spec.barHeight;
    const outer = this.outerBarRadius;
    const barLength = outer * 2;
    const isCounterClockwise = this.isCounterClockwise();

    const woodMaterial = new THREE.MeshStandardMaterial({ color: 0x9c6b3f, roughness: 0.8 });
    const ironMaterial = new THREE.MeshStandardMaterial({
      color: 0x434d57,
      roughness: 0.5,
      metalness: 0.45,
    });
    const accentMaterial = new THREE.MeshStandardMaterial({
      color: isCounterClockwise ? 0xffc46b : 0x7fd6ff,
      emissive: isCounterClockwise ? 0xffa62e : 0x2f9edb,
      emissiveIntensity: 1.1,
      roughness: 0.34,
      metalness: 0.35,
    });

    const bar = new THREE.Mesh(new THREE.CylinderGeometry(0.12, 0.14, barLength, 12), woodMaterial);
    bar.rotation.z = Math.PI / 2;
    bar.position.set(0, barHeight, 0);
    this.rotor.add(bar);

    const bands: THREE.Mesh[] = [];
    for (const side of [-1, 1]) {
      for (const t of [0.34, 0.68]) {
        const band = new THREE.Mesh(new THREE.CylinderGeometry(0.15, 0.15, 0.14, 12), ironMaterial);
        band.rotation.z = Math.PI / 2;
        band.position.set(side * outer * t, barHeight, 0);
        this.rotor.add(band);
        bands.push(band);
      }

      const tip = new THREE.Mesh(new THREE.SphereGeometry(0.2, 14, 10), accentMaterial);
      tip.position.set(side * (outer + 0.02), barHeight, 0);
      this.rotor.add(tip);
      bands.push(tip);
    }

    // 中央转轴和立柱：立柱本身是静止的，扫棍绕着它转。
    const mastMaterial = new THREE.MeshStandardMaterial({
      color: 0x8a7764,
      roughness: 0.94,
    });
    const mast = new THREE.Mesh(
      new THREE.CylinderGeometry(hubRadius * 0.82, hubRadius, this.spec.barrierHeight, 28),
      mastMaterial,
    );
    mast.position.y = this.spec.barrierHeight / 2;
    this.group.add(mast);

    const mastMeshes: THREE.Mesh[] = [mast];
    const mastCap = new THREE.Mesh(
      new THREE.CylinderGeometry(hubRadius * 0.95, hubRadius * 0.9, 0.2, 24),
      ironMaterial,
    );
    mastCap.position.y = this.spec.barrierHeight + 0.1;
    this.group.add(mastCap);
    mastMeshes.push(mastCap);

    for (const height of [1.5, 3.0, 4.5]) {
      if (height >= this.spec.barrierHeight) continue;
      const radius = hubRadius * (1 - (0.18 * height) / this.spec.barrierHeight) + 0.02;
      const band = new THREE.Mesh(new THREE.TorusGeometry(radius, 0.075, 8, 36), ironMaterial);
      band.rotation.x = Math.PI / 2;
      band.position.y = height;
      this.group.add(band);
      mastMeshes.push(band);
    }

    const beacon = new THREE.Mesh(
      new THREE.TorusGeometry(hubRadius * 0.8, 0.07, 8, 36),
      accentMaterial,
    );
    beacon.rotation.x = Math.PI / 2;
    beacon.position.y = this.spec.barrierHeight - 0.45;
    this.group.add(beacon);
    mastMeshes.push(beacon);

    this.solids.push({
      minX: this.spec.x - hubRadius,
      maxX: this.spec.x + hubRadius,
      minZ: this.spec.z - hubRadius,
      maxZ: this.spec.z + hubRadius,
      top: this.spec.top + this.spec.barrierHeight + 0.2,
      bottom: this.spec.top,
      mesh: mast,
    });
    this.occluders.push({ trigger: mast, meshes: mastMeshes });
    this.occluders.push({ trigger: bar, meshes: [bar, ...bands] });
  }

  private isCounterClockwise(): boolean {
    return this.spec.angularSpeed >= 0;
  }
}
