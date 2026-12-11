import * as THREE from 'three';

export interface WindmillSpec {
  x: number;
  z: number;
  /** 塔基所在的平台面高度 */
  baseY: number;
  /** 风车转向：0 表示叶片平面朝 +Z，正值绕 Y 逆时针 */
  yaw: number;
  /** 轮毂中心相对塔基的高度 */
  hubHeight: number;
  /** 叶片长度（轮毂中心到叶尖） */
  radius: number;
  bladeCount: number;
  /** 每秒转过的弧度 */
  angularSpeed: number;
  phase?: number;
  /** 浮在空中的风车：底座是一块浮岩，塔身不参与碰撞 */
  floating?: boolean;
}

export interface WindmillHit {
  /** 命中位置（世界坐标），给粒子和音效用 */
  point: THREE.Vector3;
  /** 把玩家推开的水平方向（单位向量） */
  push: THREE.Vector3;
}

/** 叶片从轮毂外这段距离才开始，避免根部和塔身打架 */
const BLADE_ROOT = 0.5;
/** 叶根处的叶片半宽 */
const BLADE_ROOT_HALF_WIDTH = 0.24;
/** 叶尖处的叶片半宽，也是碰撞用的半宽 */
const BLADE_HALF_WIDTH = 0.78;
/** 塔身在叶片平面后方多远，给风车转子留出转轴 */
const WINDMILL_ROTOR_OFFSET = 0.76;

const HIT_SAMPLE_STEP = 0.32;

/**
 * 风车：叶片在竖直平面里旋转，扫过平台上方或平台之间的空中。
 * 玩家想从叶片平面穿过去，只能等两片叶子之间的空档。
 */
export class Windmill {
  readonly group = new THREE.Group();
  /** 轮毂中心（世界坐标） */
  readonly hub = new THREE.Vector3();
  /** 叶片平面的法线（水平，指向叶片正面） */
  readonly normal = new THREE.Vector3();
  /** 叶片平面内的水平轴 */
  readonly side = new THREE.Vector3();
  readonly radius: number;
  /** 塔身碰撞半径（方形碰撞体的半宽） */
  readonly footprint = 0.74;
  /** 塔基中心（世界坐标），碰撞体和镜头遮挡用它 */
  readonly towerCenter = new THREE.Vector3();
  /** 塔身网格，用来做镜头遮挡 */
  bodyMesh!: THREE.Mesh;
  /** 三片叶片，挡住镜头时按片淡出，不影响另外两片。 */
  readonly blades: THREE.Group[] = [];
  /** 每片叶片的遮光布，作为镜头遮挡的射线检测目标。 */
  readonly sails: THREE.Mesh[] = [];

  private readonly bladeCount: number;
  private readonly angularSpeed: number;
  private readonly floating: boolean;
  private readonly rotor = new THREE.Group();
  private readonly initialPhase: number;
  private readonly closestPoint = new THREE.Vector3();
  private phase: number;

  constructor(spec: WindmillSpec) {
    this.radius = spec.radius;
    this.bladeCount = Math.max(2, Math.round(spec.bladeCount));
    this.angularSpeed = spec.angularSpeed;
    this.floating = spec.floating ?? false;
    this.initialPhase = spec.phase ?? 0;
    this.phase = this.initialPhase;

    this.group.position.set(spec.x, spec.baseY, spec.z);
    this.group.rotation.y = spec.yaw;

    this.normal.set(Math.sin(spec.yaw), 0, Math.cos(spec.yaw));
    this.side.set(Math.cos(spec.yaw), 0, -Math.sin(spec.yaw));
    // 叶片平面正好落在 spec 的位置，塔身退到它后面
    this.hub.set(spec.x, spec.baseY + spec.hubHeight, spec.z);
    this.towerCenter.set(
      spec.x - this.normal.x * WINDMILL_ROTOR_OFFSET,
      spec.baseY,
      spec.z - this.normal.z * WINDMILL_ROTOR_OFFSET,
    );

    this.buildTower(spec);
    this.buildRotor(spec);
    this.group.add(this.rotor);

    this.group.traverse((object) => {
      if (object instanceof THREE.Mesh) {
        object.castShadow = true;
        object.receiveShadow = true;
      }
    });

    this.applyPhase();
  }

  update(delta: number): void {
    this.phase = (this.phase + this.angularSpeed * delta) % (Math.PI * 2);
    this.applyPhase();
  }

  reset(): void {
    this.phase = this.initialPhase;
    this.applyPhase();
  }

  /**
   * 检测玩家（竖直胶囊）有没有碰到任意一片叶子。
   * previous 是上一帧的位置，用来判断玩家原本站在叶片平面的哪一侧，
   * 保证被扇到时会往后退、而不是被叶片推着穿过去。
   */
  hitTest(
    position: THREE.Vector3,
    previous: THREE.Vector3,
    playerRadius: number,
    playerHeight: number,
  ): WindmillHit | null {
    const offsetX = position.x - this.hub.x;
    const offsetZ = position.z - this.hub.z;
    const planeDistance = offsetX * this.normal.x + offsetZ * this.normal.z;
    const reach = playerRadius + BLADE_HALF_WIDTH;
    if (Math.abs(planeDistance) > reach) return null;

    const step = (Math.PI * 2) / this.bladeCount;
    const sampleCount = Math.max(2, Math.ceil(playerHeight / HIT_SAMPLE_STEP));
    const thresholdSq = reach * reach;

    for (let index = 0; index < this.bladeCount; index += 1) {
      const angle = this.phase + index * step;
      const sin = Math.sin(angle);
      const cos = Math.cos(angle);
      // 叶片方向：本地 +Y 绕 Z 轴转 angle 之后的朝向
      const dirX = -this.side.x * sin;
      const dirY = cos;
      const dirZ = -this.side.z * sin;

      const startX = this.hub.x + dirX * BLADE_ROOT;
      const startY = this.hub.y + dirY * BLADE_ROOT;
      const startZ = this.hub.z + dirZ * BLADE_ROOT;
      const endX = this.hub.x + dirX * this.radius;
      const endY = this.hub.y + dirY * this.radius;
      const endZ = this.hub.z + dirZ * this.radius;

      for (let sample = 0; sample < sampleCount; sample += 1) {
        const sampleY = position.y + (playerHeight * (sample + 0.5)) / sampleCount;
        const distanceSq = this.closestPointOnBlade(
          position.x,
          sampleY,
          position.z,
          startX,
          startY,
          startZ,
          endX,
          endY,
          endZ,
        );
        if (distanceSq > thresholdSq) continue;

        const previousSide =
          (previous.x - this.hub.x) * this.normal.x +
          (previous.z - this.hub.z) * this.normal.z;
        let side = Math.sign(previousSide);
        if (side === 0) side = Math.sign(planeDistance) || 1;

        return {
          point: this.closestPoint.clone(),
          push: this.normal.clone().multiplyScalar(side),
        };
      }
    }

    return null;
  }

  private applyPhase(): void {
    this.rotor.rotation.z = this.phase;
  }

  private closestPointOnBlade(
    px: number,
    py: number,
    pz: number,
    ax: number,
    ay: number,
    az: number,
    bx: number,
    by: number,
    bz: number,
  ): number {
    const abx = bx - ax;
    const aby = by - ay;
    const abz = bz - az;
    const lengthSq = abx * abx + aby * aby + abz * abz;
    let t = 0;
    if (lengthSq > 0.000001) {
      t = ((px - ax) * abx + (py - ay) * aby + (pz - az) * abz) / lengthSq;
      t = THREE.MathUtils.clamp(t, 0, 1);
    }
    const cx = ax + abx * t;
    const cy = ay + aby * t;
    const cz = az + abz * t;
    this.closestPoint.set(cx, cy, cz);
    const dx = px - cx;
    const dy = py - cy;
    const dz = pz - cz;
    return dx * dx + dy * dy + dz * dz;
  }

  private buildTower(spec: WindmillSpec): void {
    const stone = new THREE.MeshStandardMaterial({ color: 0xb7a58a, roughness: 0.95 });
    const wood = new THREE.MeshStandardMaterial({ color: 0xa06f44, roughness: 0.82 });
    const woodDark = new THREE.MeshStandardMaterial({ color: 0x6c4a2e, roughness: 0.88 });
    const gold = new THREE.MeshStandardMaterial({
      color: 0xffc95f,
      roughness: 0.35,
      metalness: 0.35,
      emissive: 0x6b3a08,
      emissiveIntensity: 0.22,
    });

    const tower = new THREE.Group();
    tower.position.z = -WINDMILL_ROTOR_OFFSET;
    this.group.add(tower);

    if (this.floating) {
      const rockMaterial = new THREE.MeshStandardMaterial({
        color: 0x8c7864,
        roughness: 1,
        flatShading: true,
      });
      const grassMaterial = new THREE.MeshStandardMaterial({ color: 0x7fbd56, roughness: 1 });
      const crown = new THREE.Mesh(new THREE.CylinderGeometry(1.7, 1.55, 0.32, 8), grassMaterial);
      crown.position.y = -0.06;
      const rock = new THREE.Mesh(new THREE.CylinderGeometry(1.55, 0.5, 3.4, 8), rockMaterial);
      rock.position.y = -1.9;
      const tip = new THREE.Mesh(new THREE.ConeGeometry(0.5, 1.8, 7), rockMaterial);
      tip.rotation.x = Math.PI;
      tip.position.y = -4.5;
      tower.add(crown, rock, tip);
    }

    const plinth = new THREE.Mesh(new THREE.CylinderGeometry(0.6, 0.72, 0.3, 12), stone);
    plinth.position.y = 0.15;
    tower.add(plinth);

    const towerTop = this.floating ? spec.hubHeight - 1.5 : spec.hubHeight;
    const bodyHeight = towerTop - 0.4;
    const body = new THREE.Mesh(new THREE.CylinderGeometry(0.38, 0.5, bodyHeight, 12), wood);
    body.position.y = 0.26 + bodyHeight / 2;
    tower.add(body);
    this.bodyMesh = body;

    const bands: Array<[number, number]> = [
      [0.3, 0.464],
      [0.66, 0.421],
    ];
    for (const [t, radius] of bands) {
      const band = new THREE.Mesh(new THREE.TorusGeometry(radius, 0.035, 6, 18), woodDark);
      band.rotation.x = Math.PI / 2;
      band.position.y = 0.26 + bodyHeight * t;
      tower.add(band);
    }

    const door = new THREE.Mesh(new THREE.BoxGeometry(0.34, 0.62, 0.06), woodDark);
    door.position.set(0, 0.61, -0.44);
    tower.add(door);

    const knob = new THREE.Mesh(new THREE.SphereGeometry(0.03, 8, 6), gold);
    knob.position.set(0.1, 0.63, -0.48);
    tower.add(knob);

    const roof = new THREE.Mesh(new THREE.ConeGeometry(0.58, 0.56, 12), woodDark);
    roof.position.set(0, towerTop + 0.12, -0.08);
    tower.add(roof);

    const finial = new THREE.Mesh(new THREE.SphereGeometry(0.062, 10, 8), gold);
    finial.position.set(0, towerTop + 0.44, -0.08);
    tower.add(finial);

    // 伸到叶片背后的转轴；浮空风车的塔顶比轮毂低，用一段斜轴接上去
    if (this.floating) {
      const rise = spec.hubHeight - towerTop;
      const shaftLength = Math.hypot(rise, WINDMILL_ROTOR_OFFSET);
      const shaft = new THREE.Mesh(
        new THREE.CylinderGeometry(0.09, 0.09, shaftLength, 8),
        woodDark,
      );
      shaft.rotation.x = Math.atan2(WINDMILL_ROTOR_OFFSET, rise);
      shaft.position.set(0, towerTop + rise / 2, -WINDMILL_ROTOR_OFFSET / 2);
      this.group.add(shaft);
    } else {
      const shaft = new THREE.Mesh(new THREE.CylinderGeometry(0.075, 0.075, 0.55, 8), woodDark);
      shaft.rotation.x = Math.PI / 2;
      shaft.position.set(0, spec.hubHeight, -0.28);
      this.group.add(shaft);
    }
  }

  private buildRotor(spec: WindmillSpec): void {
    this.rotor.position.set(0, spec.hubHeight, 0);

    const sailMaterial = new THREE.MeshStandardMaterial({
      color: 0xfff2d6,
      roughness: 0.88,
      side: THREE.DoubleSide,
    });
    const frameMaterial = new THREE.MeshStandardMaterial({ color: 0x8a5c37, roughness: 0.85 });
    const tipMaterial = new THREE.MeshStandardMaterial({
      color: 0x35d7c2,
      roughness: 0.6,
      emissive: 0x0f6f66,
      emissiveIntensity: 0.28,
    });
    const goldMaterial = new THREE.MeshStandardMaterial({
      color: 0xffc95f,
      roughness: 0.3,
      metalness: 0.4,
    });

    const hub = new THREE.Mesh(new THREE.CylinderGeometry(0.4, 0.46, 0.62, 14), frameMaterial);
    hub.rotation.x = Math.PI / 2;
    hub.position.z = 0.25;
    this.rotor.add(hub);

    const cap = new THREE.Mesh(new THREE.SphereGeometry(0.21, 12, 10), goldMaterial);
    cap.position.z = 0.56;
    this.rotor.add(cap);

    const sailLength = spec.radius - BLADE_ROOT;
    for (let index = 0; index < this.bladeCount; index += 1) {
      const blade = new THREE.Group();
      blade.rotation.z = (index / this.bladeCount) * Math.PI * 2;
      // 每片叶片单独一份材质，镜头被某片挡住时只淡这一片。
      const sail = this.buildSail(
        blade,
        sailLength,
        sailMaterial.clone(),
        frameMaterial.clone(),
        tipMaterial.clone(),
      );
      this.rotor.add(blade);
      this.blades.push(blade);
      this.sails.push(sail);
    }
  }

  private buildSail(
    blade: THREE.Group,
    length: number,
    sailMaterial: THREE.MeshStandardMaterial,
    frameMaterial: THREE.MeshStandardMaterial,
    tipMaterial: THREE.MeshStandardMaterial,
  ): THREE.Mesh {
    const shape = new THREE.Shape();
    shape.moveTo(-BLADE_ROOT_HALF_WIDTH, 0);
    shape.lineTo(BLADE_ROOT_HALF_WIDTH, 0);
    shape.lineTo(BLADE_HALF_WIDTH, length);
    shape.lineTo(-BLADE_HALF_WIDTH, length);
    shape.closePath();

    const sailGeometry = new THREE.ExtrudeGeometry(shape, {
      depth: 0.06,
      bevelEnabled: true,
      bevelThickness: 0.015,
      bevelSize: 0.02,
      bevelSegments: 1,
      curveSegments: 1,
    });
    sailGeometry.translate(0, BLADE_ROOT, -0.03);
    const sail = new THREE.Mesh(sailGeometry, sailMaterial);
    blade.add(sail);

    const leadingInset = BLADE_HALF_WIDTH - BLADE_ROOT_HALF_WIDTH;
    const sparLength = Math.hypot(length, leadingInset);
    const spar = new THREE.Mesh(
      new THREE.CylinderGeometry(0.055, 0.045, sparLength, 8),
      frameMaterial,
    );
    spar.rotation.z = Math.atan2(leadingInset, length);
    spar.position.set(
      -(BLADE_ROOT_HALF_WIDTH + BLADE_HALF_WIDTH) / 2,
      BLADE_ROOT + length / 2,
      0.01,
    );
    blade.add(spar);

    for (const t of [0.32, 0.64, 1]) {
      const halfWidth = BLADE_ROOT_HALF_WIDTH + leadingInset * t;
      const bar = new THREE.Mesh(
        new THREE.BoxGeometry(halfWidth * 2 * 0.96, 0.07, 0.09),
        frameMaterial,
      );
      bar.position.set(0, BLADE_ROOT + length * t, 0.005);
      blade.add(bar);
    }

    const tipBand = new THREE.Mesh(
      new THREE.BoxGeometry(BLADE_HALF_WIDTH * 1.94, 0.26, 0.09),
      tipMaterial,
    );
    tipBand.position.set(0, BLADE_ROOT + length - 0.34, 0.005);
    blade.add(tipBand);

    return sail;
  }
}
