import * as THREE from 'three';

export interface UpdraftSpec {
  x: number;
  z: number;
  baseY: number;
  /** 风柱半径 */
  radius: number;
  /** 风柱从底座往上托多高 */
  height: number;
  /** 风柱里把人往上托的目标速度 */
  liftSpeed: number;
  /** 风扇转速（弧度/秒） */
  spinSpeed?: number;
}

/** 风柱里飘着的环 */
const RING_COUNT = 10;

/**
 * 从下往上吹的风扇：底座是一圈格栅和网罩，叶片在格栅下面转。
 * 玩家站进风柱就会被往上托，超过风柱高度就不再上升。
 */
export class Updraft {
  readonly group = new THREE.Group();
  readonly center = new THREE.Vector3();
  readonly radius: number;
  readonly height: number;
  readonly liftSpeed: number;

  private readonly rotor = new THREE.Group();
  private readonly rings: Array<{
    mesh: THREE.Mesh;
    material: THREE.MeshBasicMaterial;
    phase: number;
  }> = [];
  private readonly spinSpeed: number;
  private elapsed = 0;

  constructor(spec: UpdraftSpec) {
    this.radius = spec.radius;
    this.height = spec.height;
    this.liftSpeed = spec.liftSpeed;
    this.spinSpeed = spec.spinSpeed ?? 7;
    this.group.position.set(spec.x, spec.baseY, spec.z);
    this.center.set(spec.x, spec.baseY, spec.z);

    this.buildFan();
    this.buildColumn();
  }

  update(delta: number): void {
    this.elapsed += delta;
    this.rotor.rotation.y += this.spinSpeed * delta;

    for (const ring of this.rings) {
      const t = (ring.phase + this.elapsed * 0.42) % 1;
      ring.mesh.position.y = t * this.height;
      ring.mesh.scale.setScalar(0.62 + 0.5 * t);
      ring.material.opacity =
        0.34 * (1 - t) * (0.75 + 0.25 * Math.sin(this.elapsed * 2.4 + ring.phase * 9));
    }
  }

  reset(): void {
    this.elapsed = 0;
    this.rotor.rotation.y = 0;
    this.update(0);
  }

  /** 玩家（脚底坐标）是否在风柱里 */
  contains(position: THREE.Vector3): boolean {
    const dx = position.x - this.center.x;
    const dz = position.z - this.center.z;
    if (dx * dx + dz * dz > this.radius * this.radius) return false;
    const localY = position.y - this.center.y;
    return localY >= -0.2 && localY <= this.height;
  }

  private buildFan(): void {
    const metal = new THREE.MeshStandardMaterial({
      color: 0x39545a,
      roughness: 0.62,
      metalness: 0.45,
    });
    const gold = new THREE.MeshStandardMaterial({
      color: 0xffc95f,
      roughness: 0.3,
      metalness: 0.45,
    });
    const bladeMaterial = new THREE.MeshStandardMaterial({
      color: 0xfff2d6,
      roughness: 0.8,
      side: THREE.DoubleSide,
    });
    const glow = new THREE.MeshStandardMaterial({
      color: 0x8ffbe6,
      emissive: 0x35d7c2,
      emissiveIntensity: 0.85,
      roughness: 0.4,
    });

    const vent = new THREE.Mesh(
      new THREE.CylinderGeometry(this.radius, this.radius, 0.12, 32),
      metal,
    );
    vent.position.y = -0.03;
    this.group.add(vent);

    const rim = new THREE.Mesh(new THREE.TorusGeometry(this.radius, 0.1, 8, 40), gold);
    rim.rotation.x = Math.PI / 2;
    rim.position.y = 0.06;
    this.group.add(rim);

    const glowRing = new THREE.Mesh(new THREE.TorusGeometry(this.radius * 0.8, 0.035, 6, 32), glow);
    glowRing.rotation.x = Math.PI / 2;
    glowRing.position.y = 0.1;
    this.group.add(glowRing);

    const bladeShape = new THREE.Shape();
    bladeShape.moveTo(0.3, -0.14);
    bladeShape.lineTo(1.72, -0.32);
    bladeShape.lineTo(1.92, 0.05);
    bladeShape.lineTo(0.42, 0.2);
    bladeShape.closePath();
    const bladeGeometry = new THREE.ShapeGeometry(bladeShape);
    bladeGeometry.rotateX(-Math.PI / 2 + 0.12);

    for (let index = 0; index < 4; index += 1) {
      const blade = new THREE.Mesh(bladeGeometry, bladeMaterial);
      blade.rotation.y = (index / 4) * Math.PI * 2;
      blade.position.y = 0.09;
      this.rotor.add(blade);
    }

    const hub = new THREE.Mesh(new THREE.CylinderGeometry(0.26, 0.3, 0.18, 14), gold);
    hub.position.y = 0.16;
    this.rotor.add(hub);

    const cap = new THREE.Mesh(new THREE.SphereGeometry(0.17, 12, 10), glow);
    cap.position.y = 0.27;
    this.rotor.add(cap);

    this.group.add(this.rotor);

    const column = new THREE.Mesh(
      new THREE.CylinderGeometry(this.radius, this.radius * 1.06, this.height, 24, 1, true),
      new THREE.MeshBasicMaterial({
        color: 0xbff6ff,
        transparent: true,
        opacity: 0.045,
        blending: THREE.AdditiveBlending,
        depthWrite: false,
        side: THREE.DoubleSide,
      }),
    );
    column.position.y = this.height / 2;
    this.group.add(column);

    for (let index = 0; index < RING_COUNT; index += 1) {
      const material = new THREE.MeshBasicMaterial({
        color: 0xd9fdff,
        transparent: true,
        opacity: 0.25,
        blending: THREE.AdditiveBlending,
        depthWrite: false,
      });
      const mesh = new THREE.Mesh(
        new THREE.TorusGeometry(this.radius * 0.8, 0.028, 4, 32),
        material,
      );
      mesh.rotation.x = Math.PI / 2;
      this.group.add(mesh);
      this.rings.push({ mesh, material, phase: index / RING_COUNT });
    }

    this.group.traverse((object) => {
      if (!(object instanceof THREE.Mesh)) return;
      if ((object.material as THREE.Material).transparent) return;
      object.castShadow = true;
      object.receiveShadow = true;
    });
  }

  private buildColumn(): void {
    // 风柱本身不用再建，视觉部分在 buildFan 里一起完成。
  }
}
