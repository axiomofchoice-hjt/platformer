import * as THREE from 'three';

const MAX_PARTICLES = 140;

interface Particle {
  active: boolean;
  life: number;
  maxLife: number;
  size: number;
  gravity: number;
  position: THREE.Vector3;
  velocity: THREE.Vector3;
  color: THREE.Color;
}

interface ShockRing {
  mesh: THREE.Mesh;
  life: number;
  maxLife: number;
  startScale: number;
  endScale: number;
}

const DUST_COLORS = [0xfff1d1, 0xf2dfb8, 0xdcc59d, 0xf9e8c4];
const GOLD_COLORS = [0xffd96c, 0xffb83f, 0xfff0ad, 0xffcb52];
const TEAL_COLORS = [0x82ffee, 0x32d8c3, 0xd8fff9];

export class Effects {
  private readonly particles: Particle[] = [];
  private readonly mesh: THREE.InstancedMesh;
  private readonly dummy = new THREE.Object3D();
  private readonly ringGeometry = new THREE.RingGeometry(0.72, 0.83, 40);
  private readonly rings: ShockRing[] = [];
  private particleCursor = 0;
  private readonly scene: THREE.Scene;

  constructor(scene: THREE.Scene) {
    this.scene = scene;

    const geometry = new THREE.IcosahedronGeometry(0.095, 0);
    const material = new THREE.MeshBasicMaterial({
      color: 0xffffff,
      transparent: true,
      opacity: 0.94,
      depthWrite: false,
      toneMapped: false,
    });
    this.mesh = new THREE.InstancedMesh(geometry, material, MAX_PARTICLES);
    this.mesh.instanceMatrix.setUsage(THREE.DynamicDrawUsage);
    this.mesh.frustumCulled = false;
    this.mesh.renderOrder = 5;

    const zeroMatrix = new THREE.Matrix4().makeScale(0, 0, 0);
    const initialColor = new THREE.Color(0xffffff);
    for (let i = 0; i < MAX_PARTICLES; i += 1) {
      this.mesh.setMatrixAt(i, zeroMatrix);
      this.mesh.setColorAt(i, initialColor);
      this.particles.push({
        active: false,
        life: 0,
        maxLife: 1,
        size: 1,
        gravity: 0,
        position: new THREE.Vector3(),
        velocity: new THREE.Vector3(),
        color: new THREE.Color(0xffffff),
      });
    }
    this.mesh.instanceMatrix.needsUpdate = true;
    if (this.mesh.instanceColor) {
      this.mesh.instanceColor.needsUpdate = true;
    }
    scene.add(this.mesh);
  }

  update(delta: number): void {
    for (let i = 0; i < this.particles.length; i += 1) {
      const particle = this.particles[i];
      if (!particle.active) continue;

      particle.life -= delta;
      if (particle.life <= 0) {
        particle.active = false;
        this.dummy.position.set(0, -1000, 0);
        this.dummy.scale.set(0, 0, 0);
        this.dummy.rotation.set(0, 0, 0);
        this.dummy.updateMatrix();
        this.mesh.setMatrixAt(i, this.dummy.matrix);
        continue;
      }

      particle.velocity.y += particle.gravity * delta;
      particle.position.addScaledVector(particle.velocity, delta);
      const progress = particle.life / particle.maxLife;
      const fade = Math.min(1, progress * 3.2);
      const scale = particle.size * fade;
      this.dummy.position.copy(particle.position);
      this.dummy.rotation.set(
        particle.position.x * 0.8,
        particle.position.z * 0.8,
        particle.position.y * 0.4,
      );
      this.dummy.scale.setScalar(scale);
      this.dummy.updateMatrix();
      this.mesh.setMatrixAt(i, this.dummy.matrix);
    }
    this.mesh.instanceMatrix.needsUpdate = true;

    for (let i = this.rings.length - 1; i >= 0; i -= 1) {
      const ring = this.rings[i];
      ring.life -= delta;
      const progress = 1 - ring.life / ring.maxLife;
      if (ring.life <= 0) {
        this.scene.remove(ring.mesh);
        (ring.mesh.material as THREE.Material).dispose();
        this.rings.splice(i, 1);
        continue;
      }
      const scale = THREE.MathUtils.lerp(ring.startScale, ring.endScale, progress);
      ring.mesh.scale.setScalar(scale);
      (ring.mesh.material as THREE.MeshBasicMaterial).opacity =
        (1 - progress) * (1 - progress) * 0.7;
    }
  }

  jumpDust(position: THREE.Vector3, doubleJump = false): void {
    const origin = position.clone().add(new THREE.Vector3(0, 0.07, 0));
    const colors = doubleJump ? TEAL_COLORS : DUST_COLORS;
    const count = doubleJump ? 16 : 9;

    for (let i = 0; i < count; i += 1) {
      const angle = (i / count) * Math.PI * 2 + Math.random() * 0.35;
      const speed = doubleJump ? 1.9 + Math.random() * 1.7 : 1.0 + Math.random() * 1.4;
      this.spawn({
        position: origin,
        velocity: new THREE.Vector3(
          Math.cos(angle) * speed,
          doubleJump ? 0.6 + Math.random() * 1.6 : 0.6 + Math.random() * 0.9,
          Math.sin(angle) * speed,
        ),
        life: 0.35 + Math.random() * 0.35,
        size: doubleJump ? 0.7 + Math.random() * 0.6 : 0.55 + Math.random() * 0.55,
        gravity: doubleJump ? -2.2 : -1.6,
        color: colors[i % colors.length],
      });
    }

    if (doubleJump) {
      this.spawnRing(origin, 0xfff0a8, 0.42, 2.0, 0.42);
      this.spawnRing(origin, 0x74ffe7, 0.3, 1.45, 0.34);
    }
  }

  runDust(position: THREE.Vector3): void {
    const origin = position.clone().add(new THREE.Vector3(0, 0.07, 0));
    for (let i = 0; i < 5; i += 1) {
      const angle = (i / 5) * Math.PI * 2 + Math.random() * 0.5;
      const speed = 0.7 + Math.random() * 1.0;
      this.spawn({
        position: origin,
        velocity: new THREE.Vector3(
          Math.cos(angle) * speed,
          0.3 + Math.random() * 0.4,
          Math.sin(angle) * speed,
        ),
        life: 0.26 + Math.random() * 0.22,
        size: 0.42 + Math.random() * 0.3,
        gravity: -1.1,
        color: DUST_COLORS[i % DUST_COLORS.length],
      });
    }
  }

  landingDust(position: THREE.Vector3, landingSpeed: number): void {
    const strength = THREE.MathUtils.clamp(landingSpeed / 13, 0.35, 1);
    const count = Math.round(7 + strength * 9);
    const origin = position.clone().add(new THREE.Vector3(0, 0.06, 0));

    for (let i = 0; i < count; i += 1) {
      const angle = (i / count) * Math.PI * 2 + Math.random() * 0.4;
      const speed = (1.0 + Math.random() * 1.8) * strength;
      this.spawn({
        position: origin,
        velocity: new THREE.Vector3(
          Math.cos(angle) * speed,
          0.4 + Math.random() * 0.9,
          Math.sin(angle) * speed,
        ),
        life: 0.3 + Math.random() * 0.32,
        size: 0.5 + Math.random() * 0.55,
        gravity: -1.2,
        color: DUST_COLORS[i % DUST_COLORS.length],
      });
    }

    if (landingSpeed > 8.5) {
      this.spawnRing(origin, 0xffe7b3, 0.5, 1.8, 0.34);
    }
  }

  /** 碎平台塌落：石板边缘扬起一圈灰白尘土。 */
  crumbleDust(position: THREE.Vector3): void {
    const colors = [0xd9cdb6, 0xbeb29b, 0xa79b84, 0xf2e8d5];
    const origin = position.clone().add(new THREE.Vector3(0, 0.05, 0));
    for (let i = 0; i < 22; i += 1) {
      const angle = (i / 22) * Math.PI * 2 + Math.random() * 0.4;
      const speed = 1.2 + Math.random() * 2.2;
      this.spawn({
        position: origin.clone(),
        velocity: new THREE.Vector3(
          Math.cos(angle) * speed,
          0.3 + Math.random() * 1.6,
          Math.sin(angle) * speed,
        ),
        life: 0.45 + Math.random() * 0.5,
        size: 0.55 + Math.random() * 0.7,
        gravity: -2.6,
        color: colors[i % colors.length],
      });
    }
    this.spawnRing(origin, 0xe4d8c1, 0.5, 3.4, 0.5);
  }

  /** 风车叶片打中玩家：木屑/碎光往外飞一圈。 */
  bladeImpact(position: THREE.Vector3): void {
    const colors = [0xfff3d0, 0xffcf5b, 0x9dffe9, 0xffffff];
    for (let i = 0; i < 20; i += 1) {
      const angle = Math.random() * Math.PI * 2;
      const speed = 1.5 + Math.random() * 3.4;
      this.spawn({
        position,
        velocity: new THREE.Vector3(
          Math.cos(angle) * speed,
          0.6 + Math.random() * 2.6,
          Math.sin(angle) * speed,
        ),
        life: 0.24 + Math.random() * 0.3,
        size: 0.35 + Math.random() * 0.5,
        gravity: -3.8,
        color: colors[i % colors.length],
      });
    }
    this.spawnRing(position.clone().add(new THREE.Vector3(0, -0.05, 0)), 0xffe3a0, 0.35, 1.9, 0.32);
  }

  checkpointBurst(position: THREE.Vector3): void {
    const colors = [...GOLD_COLORS, ...TEAL_COLORS];
    const origin = position.clone().add(new THREE.Vector3(0, 2.1, 0));
    for (let i = 0; i < 26; i += 1) {
      const angle = Math.random() * Math.PI * 2;
      const speed = 1.2 + Math.random() * 2.4;
      this.spawn({
        position: origin,
        velocity: new THREE.Vector3(
          Math.cos(angle) * speed,
          1.4 + Math.random() * 2.6,
          Math.sin(angle) * speed,
        ),
        life: 0.5 + Math.random() * 0.6,
        size: 0.6 + Math.random() * 0.6,
        gravity: -3.4,
        color: colors[i % colors.length],
      });
    }
    this.spawnRing(position.clone().add(new THREE.Vector3(0, 0.06, 0)), 0xffd96b, 0.6, 3.2, 0.55);
    this.spawnRing(position.clone().add(new THREE.Vector3(0, 0.06, 0)), 0x8dffe9, 0.4, 2.3, 0.45);
  }

  victoryBurst(position: THREE.Vector3): void {
    const colors = [...GOLD_COLORS, ...TEAL_COLORS, 0xffffff];
    for (let i = 0; i < 44; i += 1) {
      const angle = Math.random() * Math.PI * 2;
      const speed = 1.6 + Math.random() * 4.2;
      this.spawn({
        position: position.clone().add(new THREE.Vector3(0, 1.4, 0)),
        velocity: new THREE.Vector3(
          Math.cos(angle) * speed,
          1.5 + Math.random() * 4,
          Math.sin(angle) * speed,
        ),
        life: 0.65 + Math.random() * 0.9,
        size: 0.65 + Math.random() * 0.8,
        gravity: -4.4,
        color: colors[i % colors.length],
      });
    }
    this.spawnRing(position.clone().add(new THREE.Vector3(0, 0.05, 0)), 0xffe39a, 0.8, 4.8, 0.7);
    this.spawnRing(position.clone().add(new THREE.Vector3(0, 0.05, 0)), 0x8dffe9, 0.6, 3.4, 0.55);
  }

  clear(): void {
    for (let i = 0; i < this.particles.length; i += 1) {
      this.particles[i].active = false;
      this.particles[i].life = 0;
      this.dummy.position.set(0, -1000, 0);
      this.dummy.scale.set(0, 0, 0);
      this.dummy.updateMatrix();
      this.mesh.setMatrixAt(i, this.dummy.matrix);
    }
    this.mesh.instanceMatrix.needsUpdate = true;
    for (const ring of this.rings) {
      this.scene.remove(ring.mesh);
      (ring.mesh.material as THREE.Material).dispose();
    }
    this.rings.length = 0;
  }

  private spawn(options: {
    position: THREE.Vector3;
    velocity: THREE.Vector3;
    life: number;
    size: number;
    gravity: number;
    color: number;
  }): void {
    const particle = this.particles[this.particleCursor];
    const index = this.particleCursor;
    this.particleCursor = (this.particleCursor + 1) % this.particles.length;

    particle.active = true;
    particle.life = options.life;
    particle.maxLife = options.life;
    particle.size = options.size;
    particle.gravity = options.gravity;
    particle.position.copy(options.position);
    particle.velocity.copy(options.velocity);
    particle.color.setHex(options.color);
    this.mesh.setColorAt(index, particle.color);
    if (this.mesh.instanceColor) {
      this.mesh.instanceColor.needsUpdate = true;
    }
  }

  private spawnRing(
    position: THREE.Vector3,
    color: number,
    startScale: number,
    endScale: number,
    life: number,
  ): void {
    const material = new THREE.MeshBasicMaterial({
      color,
      transparent: true,
      opacity: 0.64,
      side: THREE.DoubleSide,
      depthWrite: false,
      blending: THREE.AdditiveBlending,
      toneMapped: false,
    });
    const mesh = new THREE.Mesh(this.ringGeometry, material);
    mesh.position.copy(position);
    mesh.rotation.x = -Math.PI / 2;
    mesh.scale.setScalar(startScale);
    mesh.renderOrder = 4;
    this.scene.add(mesh);
    this.rings.push({
      mesh,
      life,
      maxLife: life,
      startScale,
      endScale,
    });
  }
}
