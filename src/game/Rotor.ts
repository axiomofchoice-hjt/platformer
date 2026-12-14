import * as THREE from 'three';
import { RoundedBoxGeometry } from 'three/examples/jsm/geometries/RoundedBoxGeometry.js';
import type { Solid } from './World';

/**
 * 绕中心转动的三平台转轮。三块圆盘相隔 120° 跟着轮架一起转，
 * 玩家站在圆盘上会被带着绕中心走。
 */
export interface RotorSpec {
  x: number;
  z: number;
  /** 圆盘上表面的高度。 */
  top: number;
  /** 圆盘中心到转轴的水平距离（米）。 */
  orbitRadius: number;
  /** 单块圆形平台的半径（米）。 */
  platformRadius: number;
  /** 圆盘厚度（米）。 */
  thickness: number;
  /** 每秒转过的弧度。正数从上方看是逆时针，负数顺时针。 */
  angularSpeed: number;
  /** 初始角度（弧度），决定开局时三块平台停在哪儿。 */
  startAngle?: number;
  /** 平台数量，默认 3。 */
  platformCount?: number;
}

const TWO_PI = Math.PI * 2;
const HUB_RADIUS = 0.55;
/** 转轴顶盖比圆盘高出的高度：只是转轴的帽子，不是关卡路线上的落脚点。 */
const HUB_TOP = 0.62;
const HUB_DEPTH = 8;
/** 逆时针用暖金色，顺时针用冷蓝色，让两组转向一眼能分清。 */
const ACCENT_COUNTER_CLOCKWISE = 0xffc46b;
const ACCENT_CLOCKWISE = 0x7fd6ff;

export class Rotor {
  readonly group = new THREE.Group();
  readonly center: THREE.Vector3;
  /** 转轴和每块圆盘各自的碰撞体。 */
  readonly solids: Solid[] = [];
  /** 每块圆盘中心的当前世界坐标，给带人逻辑用。 */
  readonly platformCenters: THREE.Vector3[] = [];
  readonly platformRadius: number;
  /** 镜头遮挡：trigger 参与射线检测，meshes 命中后整组淡出。 */
  readonly occluders: { trigger: THREE.Object3D | THREE.Object3D[]; meshes: THREE.Mesh[] }[] = [];

  private readonly spec: Required<RotorSpec>;
  private readonly wheel = new THREE.Group();
  private readonly pads: { solid: Solid; localX: number; localZ: number }[] = [];
  private angle: number;

  constructor(spec: RotorSpec) {
    this.spec = {
      ...spec,
      platformCount: spec.platformCount ?? 3,
      startAngle: spec.startAngle ?? 0,
    };
    this.platformRadius = spec.platformRadius;
    this.center = new THREE.Vector3(spec.x, spec.top, spec.z);
    this.group.position.copy(this.center);
    this.angle = this.spec.startAngle;
    this.wheel.rotation.y = this.angle;
    this.group.add(this.wheel);

    this.buildHub();
    this.buildWheel();
    this.syncPlatforms();

    this.group.traverse((object) => {
      if (object instanceof THREE.Mesh) {
        object.castShadow = true;
        object.receiveShadow = true;
      }
    });
  }

  /** 推进角度，把站在盘上的玩家一起带着转，再同步圆盘的碰撞体。 */
  update(delta: number, playerPosition: THREE.Vector3, playerGrounded: boolean): void {
    const step = this.spec.angularSpeed * delta;
    this.angle = (this.angle + step) % TWO_PI;
    this.wheel.rotation.y = this.angle;
    this.syncPlatforms();
    if (playerGrounded) this.carry(playerPosition, step);
    // 镜头遮挡的射线检测在渲染前执行，这里先手动刷新一次世界矩阵。
    this.group.updateMatrixWorld(true);
  }

  /** 玩家是否正站在这组转轮的任意一块圆盘上。 */
  isStandingOn(position: THREE.Vector3, grounded: boolean): boolean {
    if (!grounded) return false;
    if (Math.abs(position.y - this.spec.top) > 0.22) return false;

    const reach = this.platformRadius + 0.25;
    return this.platformCenters.some((center) => {
      const dx = position.x - center.x;
      const dz = position.z - center.z;
      return dx * dx + dz * dz <= reach * reach;
    });
  }

  /** 玩家站着的圆盘转了多少角度，就把玩家绕转轴转同样多，人才不会被盘面甩下去。 */
  private carry(position: THREE.Vector3, step: number): void {
    if (step === 0) return;
    if (!this.isStandingOn(position, true)) return;

    // 和 wheel.rotation.y 同一套旋转矩阵：正角度从上方看是逆时针。
    const x = position.x - this.spec.x;
    const z = position.z - this.spec.z;
    const cos = Math.cos(step);
    const sin = Math.sin(step);
    position.x = this.spec.x + x * cos + z * sin;
    position.z = this.spec.z - x * sin + z * cos;
  }

  private syncPlatforms(): void {
    const cos = Math.cos(this.angle);
    const sin = Math.sin(this.angle);

    this.pads.forEach((pad, index) => {
      const x = this.spec.x + pad.localX * cos + pad.localZ * sin;
      const z = this.spec.z - pad.localX * sin + pad.localZ * cos;
      pad.solid.minX = x - this.platformRadius;
      pad.solid.maxX = x + this.platformRadius;
      pad.solid.minZ = z - this.platformRadius;
      pad.solid.maxZ = z + this.platformRadius;
      if (pad.solid.circle) {
        pad.solid.circle.x = x;
        pad.solid.circle.z = z;
      }
      this.platformCenters[index].set(x, this.spec.top, z);
    });
  }

  /** 中间不动的转轴：一根柱子加顶盖，从下方云海里立起来。 */
  private buildHub(): void {
    const stoneMaterial = new THREE.MeshStandardMaterial({ color: 0x8a7764, roughness: 0.92 });
    const ironMaterial = new THREE.MeshStandardMaterial({
      color: 0x58616c,
      roughness: 0.42,
      metalness: 0.55,
    });
    const beaconMaterial = new THREE.MeshStandardMaterial({
      color: 0xffe4a1,
      emissive: 0xffb43a,
      emissiveIntensity: 1.4,
      roughness: 0.3,
      metalness: 0.2,
    });

    const column = new THREE.Mesh(
      new THREE.CylinderGeometry(HUB_RADIUS, HUB_RADIUS * 1.7, HUB_DEPTH, 18),
      stoneMaterial,
    );
    column.position.y = 0.4 - HUB_DEPTH / 2;
    this.group.add(column);

    const cap = new THREE.Mesh(new THREE.CylinderGeometry(0.9, 1.02, 0.22, 24), ironMaterial);
    cap.position.y = HUB_TOP - 0.11;
    this.group.add(cap);

    const beacon = new THREE.Mesh(new THREE.TorusGeometry(0.62, 0.055, 8, 32), beaconMaterial);
    beacon.rotation.x = Math.PI / 2;
    beacon.position.y = HUB_TOP + 0.01;
    this.group.add(beacon);

    this.solids.push({
      minX: this.spec.x - 1.02,
      maxX: this.spec.x + 1.02,
      minZ: this.spec.z - 1.02,
      maxZ: this.spec.z + 1.02,
      top: this.spec.top + HUB_TOP,
      bottom: this.spec.top + 0.4 - HUB_DEPTH,
      mesh: cap,
    });
    this.occluders.push({ trigger: [column, cap], meshes: [column, cap, beacon] });
  }

  private buildWheel(): void {
    const isCounterClockwise = this.spec.angularSpeed >= 0;
    const accent = isCounterClockwise ? ACCENT_COUNTER_CLOCKWISE : ACCENT_CLOCKWISE;
    const frameMaterial = new THREE.MeshStandardMaterial({
      color: 0x5f5548,
      roughness: 0.55,
      metalness: 0.42,
    });

    const count = Math.max(3, Math.round(this.spec.platformCount));
    const radius = this.spec.platformRadius;
    const arrowRadius = radius * 0.62;
    const arrowAngle = Math.PI * 0.55;
    // 圆盘转起来时箭头沿切向指向前进方向，一眼能看出是逆时针还是顺时针。
    const tangent = isCounterClockwise
      ? new THREE.Vector3(Math.sin(arrowAngle), 0, -Math.cos(arrowAngle))
      : new THREE.Vector3(-Math.sin(arrowAngle), 0, Math.cos(arrowAngle));
    const arrowRotation = new THREE.Quaternion().setFromUnitVectors(
      new THREE.Vector3(0, 1, 0),
      tangent,
    );

    for (let i = 0; i < count; i += 1) {
      const baseAngle = (i / count) * TWO_PI;
      const localX = Math.cos(baseAngle) * this.spec.orbitRadius;
      const localZ = Math.sin(baseAngle) * this.spec.orbitRadius;

      const padGroup = new THREE.Group();
      padGroup.position.set(localX, 0, localZ);
      this.wheel.add(padGroup);

      // 每块圆盘单独一份材质：挡住镜头时只淡这一块，不会把整组转轮一起变透明。
      const deckMaterial = new THREE.MeshStandardMaterial({
        color: 0xc9a273,
        roughness: 0.88,
        metalness: 0,
      });
      const turfMaterial = new THREE.MeshStandardMaterial({ color: 0x86c956, roughness: 0.93 });
      const padFrameMaterial = frameMaterial.clone();
      const accentMaterial = new THREE.MeshStandardMaterial({
        color: accent,
        emissive: accent,
        emissiveIntensity: 1.1,
        roughness: 0.32,
        metalness: 0.38,
      });

      const deck = new THREE.Mesh(
        new THREE.CylinderGeometry(radius, radius * 0.88, this.spec.thickness, 32),
        deckMaterial,
      );
      deck.position.y = -this.spec.thickness / 2;
      padGroup.add(deck);

      const turf = new THREE.Mesh(
        new THREE.CylinderGeometry(radius * 0.98, radius * 0.98, 0.12, 32),
        turfMaterial,
      );
      // 草皮顶面比石面高 5 mm，避免两层圆面重合时 z-fighting 出光盘一样的变色。
      turf.position.y = -0.055;
      padGroup.add(turf);

      const rim = new THREE.Mesh(
        new THREE.TorusGeometry(radius - 0.05, 0.085, 8, 40),
        accentMaterial,
      );
      rim.rotation.x = Math.PI / 2;
      rim.position.y = -0.05;
      padGroup.add(rim);

      const arc = new THREE.Mesh(
        new THREE.TorusGeometry(arrowRadius, 0.045, 6, 24, arrowAngle),
        accentMaterial,
      );
      arc.rotation.x = Math.PI / 2;
      arc.position.y = 0.02;
      padGroup.add(arc);

      const arrowHead = new THREE.Mesh(new THREE.ConeGeometry(0.16, 0.34, 8), accentMaterial);
      arrowHead.position.set(
        Math.cos(arrowAngle) * arrowRadius + tangent.x * 0.2,
        0.02,
        Math.sin(arrowAngle) * arrowRadius + tangent.z * 0.2,
      );
      arrowHead.quaternion.copy(arrowRotation);
      padGroup.add(arrowHead);

      // 圆盘底下吊一块石头，和浮空平台一样不是贴在地面上的。
      const keel = new THREE.Mesh(
        new THREE.ConeGeometry(radius * 0.55, 1.15, 10),
        padFrameMaterial,
      );
      keel.rotation.x = Math.PI;
      keel.position.y = -this.spec.thickness - 0.55;
      padGroup.add(keel);

      const solid: Solid = {
        minX: 0,
        maxX: 0,
        minZ: 0,
        maxZ: 0,
        top: this.spec.top,
        bottom: this.spec.top - this.spec.thickness,
        mesh: deck,
        circle: { x: this.spec.x, z: this.spec.z, radius },
      };
      this.pads.push({ solid, localX, localZ });
      this.platformCenters.push(new THREE.Vector3());
      this.solids.push(solid);
      this.occluders.push({ trigger: deck, meshes: [deck, turf, rim, arc, arrowHead, keel] });
    }

    const spokeLength = this.spec.orbitRadius - radius * 0.55;
    const frameY = -this.spec.thickness - 0.18;
    for (let i = 0; i < count; i += 1) {
      const baseAngle = (i / count) * TWO_PI;
      const spoke = new THREE.Mesh(
        new RoundedBoxGeometry(spokeLength, 0.3, 0.42, 2, 0.06),
        frameMaterial,
      );
      spoke.position.set(
        Math.cos(baseAngle) * spokeLength * 0.5,
        frameY,
        Math.sin(baseAngle) * spokeLength * 0.5,
      );
      spoke.rotation.y = -baseAngle;
      this.wheel.add(spoke);
    }

    const hubRing = new THREE.Mesh(new THREE.TorusGeometry(1.15, 0.14, 8, 36), frameMaterial);
    hubRing.rotation.x = Math.PI / 2;
    hubRing.position.y = frameY;
    this.wheel.add(hubRing);
  }
}
