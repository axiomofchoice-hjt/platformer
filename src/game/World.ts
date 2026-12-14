import * as THREE from 'three';
import { RoundedBoxGeometry } from 'three/examples/jsm/geometries/RoundedBoxGeometry.js';
import { Windmill, type WindmillSpec } from './Windmill';
import { Updraft, type UpdraftSpec } from './Updraft';
import { CrumblePlatform, type CrumbleEvent, type CrumbleSpec } from './Crumble';
import { Rotor, type RotorSpec } from './Rotor';
import { Sweeper, type SweeperSpec } from './Sweeper';
import { CameraOcclusion, collectMeshes } from './CameraOcclusion';
import { mulberry32 } from './random';
import { LEVELS, type CheckpointSpec, type LevelSpec, type PlatformSpec } from './levels';

export interface Solid {
  minX: number;
  maxX: number;
  minZ: number;
  maxZ: number;
  top: number;
  bottom: number;
  /** 参与镜头遮挡射线的碰撞体。 */
  mesh: THREE.Mesh;
  /** 碎平台塌落后关掉碰撞；省略表示一直有效。 */
  enabled?: boolean;
  /** 圆形碰撞（转盘平台）：中心随转盘每帧更新，有值时不再按 AABB 判定。 */
  circle?: { x: number; z: number; radius: number };
}

export interface Island {
  x: number;
  z: number;
  radius: number;
  top: number;
}

export interface Checkpoint {
  position: THREE.Vector3;
  respawn: THREE.Vector3;
  group: THREE.Group;
  flag: THREE.Mesh;
  restPositions: Float32Array;
  glow: THREE.Sprite;
  material: THREE.MeshStandardMaterial;
  activated: boolean;
  phase: number;
}

interface Cloud {
  group: THREE.Group;
  speed: number;
  minX: number;
  maxX: number;
}

const FLAG_WIDTH = 1.15;
const FLAG_HEIGHT = 0.62;

function createGlowTexture(): THREE.CanvasTexture {
  const canvas = document.createElement('canvas');
  canvas.width = 128;
  canvas.height = 128;
  const ctx = canvas.getContext('2d');
  if (ctx) {
    const gradient = ctx.createRadialGradient(64, 64, 0, 64, 64, 64);
    gradient.addColorStop(0, 'rgba(255,255,255,1)');
    gradient.addColorStop(0.18, 'rgba(255,244,194,0.95)');
    gradient.addColorStop(0.48, 'rgba(255,205,93,0.32)');
    gradient.addColorStop(1, 'rgba(255,190,70,0)');
    ctx.fillStyle = gradient;
    ctx.fillRect(0, 0, 128, 128);
  }
  const texture = new THREE.CanvasTexture(canvas);
  texture.colorSpace = THREE.SRGBColorSpace;
  return texture;
}

function createSignTexture(): THREE.CanvasTexture {
  const canvas = document.createElement('canvas');
  canvas.width = 512;
  canvas.height = 160;
  const ctx = canvas.getContext('2d');
  if (ctx) {
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    ctx.fillStyle = '#173c4b';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.font = '800 56px "Trebuchet MS", sans-serif';
    ctx.fillText('CLOUD GATE', 238, 82);
    ctx.strokeStyle = '#173c4b';
    ctx.lineWidth = 10;
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    ctx.beginPath();
    ctx.moveTo(438, 82);
    ctx.lineTo(472, 82);
    ctx.moveTo(454, 62);
    ctx.lineTo(474, 82);
    ctx.lineTo(454, 102);
    ctx.stroke();
  }
  const texture = new THREE.CanvasTexture(canvas);
  texture.colorSpace = THREE.SRGBColorSpace;
  texture.anisotropy = 4;
  return texture;
}

export class World {
  readonly group = new THREE.Group();
  readonly solids: Solid[] = [];
  island: Island = { x: 0, z: 0, radius: 0, top: -10000 };
  readonly spawnPoint = new THREE.Vector3();
  readonly goalPosition = new THREE.Vector3();
  readonly checkpoints: Checkpoint[] = [];
  readonly windmills: Windmill[] = [];
  readonly updrafts: Updraft[] = [];
  readonly crumblePlatforms: CrumblePlatform[] = [];
  readonly rotors: Rotor[] = [];
  readonly sweepers: Sweeper[] = [];
  /** 挡住镜头时把物件淡成半透明，而不是拉近镜头。 */
  readonly cameraOcclusion = new CameraOcclusion();

  private readonly backdrop = new THREE.Group();
  private readonly crumbleEvents: CrumbleEvent[] = [];

  readonly sunDirection = new THREE.Vector3(-24, 34, -26).normalize();

  private readonly random = mulberry32(20260214);
  private readonly clouds: Cloud[] = [];
  private readonly glowTexture = createGlowTexture();
  private readonly levelTextures: THREE.Texture[] = [];
  private goalRing!: THREE.Mesh;
  private goalGlow!: THREE.Sprite;
  private goalBeam!: THREE.Mesh;

  constructor(scene: THREE.Scene) {
    scene.add(this.group);
    scene.add(this.backdrop);
    this.createSky(scene);
    this.createLights(scene);
    this.createClouds();
    this.createDistantIslands();
    this.loadLevel(LEVELS[0]);
  }

  get totalCheckpoints(): number {
    return this.checkpoints.length;
  }

  /** 拆除当前关卡的所有物件，重建为指定关卡；天空、云和远岛不重建。 */
  loadLevel(spec: LevelSpec): void {
    this.disposeLevel();
    this.island = spec.island
      ? { x: spec.island.x, z: spec.island.z, radius: spec.island.radius, top: spec.island.top }
      : { x: 0, z: -10000, radius: 0, top: -10000 };
    this.spawnPoint.set(spec.spawn.x, spec.spawn.y, spec.spawn.z);
    this.goalPosition.set(spec.goal.x, spec.goal.top, spec.goal.z);

    if (spec.island) {
      this.createIsland();
      this.createIslandDecor(spec.updrafts[0] ?? null);
    }
    this.createCourse(spec);
    this.createRotors(spec.rotors);
    this.createSweepers(spec.sweepers);
    this.createUpdrafts(spec.updrafts);
    this.createWindmills(spec.windmills);
    this.createCrumble(spec.crumble);
    this.createCheckpoints(spec.checkpoints);
    this.createGoal(spec.goal);
  }

  update(
    delta: number,
    elapsed: number,
    playerPosition: THREE.Vector3,
    playerGrounded: boolean,
    tickCrumble = true,
  ): CrumbleEvent[] {
    for (const rotor of this.rotors) {
      rotor.update(delta, playerPosition, playerGrounded);
    }

    for (const sweeper of this.sweepers) {
      sweeper.update(delta);
    }

    for (const windmill of this.windmills) {
      windmill.update(delta);
    }

    for (const updraft of this.updrafts) {
      updraft.update(delta);
    }

    for (const checkpoint of this.checkpoints) {
      this.animateFlag(checkpoint, elapsed);
      const glowOpacity = checkpoint.activated
        ? 0.66 + Math.sin(elapsed * 3.1 + checkpoint.phase) * 0.16
        : 0;
      checkpoint.glow.material.opacity = glowOpacity;
    }

    const pulse = 1 + Math.sin(elapsed * 2.1) * 0.035;
    this.goalRing.scale.setScalar(pulse);
    this.goalRing.rotation.z += delta * 0.32;
    this.goalGlow.material.opacity = 0.52 + Math.sin(elapsed * 2.2) * 0.14;
    this.goalBeam.rotation.y -= delta * 0.18;

    for (const cloud of this.clouds) {
      cloud.group.position.x += cloud.speed * delta;
      if (cloud.group.position.x > cloud.maxX) {
        cloud.group.position.x = cloud.minX;
      }
    }

    this.crumbleEvents.length = 0;
    if (tickCrumble) {
      for (const platform of this.crumblePlatforms) {
        const event = platform.update(delta, playerPosition, playerGrounded);
        if (event) this.crumbleEvents.push(event);
      }
    }
    return this.crumbleEvents;
  }

  /** 玩家是否正站在任意一组转轮上，用来只触发一次转盘提示。 */
  isOnRotor(position: THREE.Vector3, grounded: boolean): boolean {
    return this.rotors.some((rotor) => rotor.isStandingOn(position, grounded));
  }

  resetCrumble(): void {
    for (const platform of this.crumblePlatforms) {
      platform.reset();
    }
  }

  private disposeLevel(): void {
    this.cameraOcclusion.clearLevel();
    this.group.traverse((object) => {
      const mesh = object as THREE.Mesh;
      if (!mesh.isMesh) return;
      mesh.geometry.dispose();
      const materials = Array.isArray(mesh.material) ? mesh.material : [mesh.material];
      for (const material of materials) material.dispose();
    });
    // 共享贴图（glowTexture）跨关卡保留，只销毁本关自己创建的。
    for (const texture of this.levelTextures) texture.dispose();
    this.levelTextures.length = 0;
    this.group.clear();
    this.solids.length = 0;
    this.checkpoints.length = 0;
    this.windmills.length = 0;
    this.updrafts.length = 0;
    this.crumblePlatforms.length = 0;
    this.rotors.length = 0;
    this.sweepers.length = 0;
    this.crumbleEvents.length = 0;
  }

  /** 站在检查点附近时点亮它，返回新点亮的检查点序号（从 0 开始），没有则返回 -1。 */
  tryActivateCheckpoint(position: THREE.Vector3, grounded: boolean): number {
    if (!grounded) return -1;
    for (let index = 0; index < this.checkpoints.length; index += 1) {
      const checkpoint = this.checkpoints[index];
      if (checkpoint.activated) continue;
      const dx = checkpoint.position.x - position.x;
      const dz = checkpoint.position.z - position.z;
      const dy = position.y - checkpoint.position.y;
      if (dx * dx + dz * dz < 2.3 * 2.3 && dy > -0.5 && dy < 1.6) {
        checkpoint.activated = true;
        checkpoint.material.color.setHex(0xffc34f);
        checkpoint.material.emissive.setHex(0xff8a24);
        checkpoint.material.emissiveIntensity = 0.55;
        return index;
      }
    }
    return -1;
  }

  resetWindmills(): void {
    for (const windmill of this.windmills) {
      windmill.reset();
    }
  }

  resetUpdrafts(): void {
    for (const updraft of this.updrafts) {
      updraft.reset();
    }
  }

  resetCheckpoints(): void {
    for (const checkpoint of this.checkpoints) {
      checkpoint.activated = false;
      checkpoint.material.color.setHex(0x9fb8c4);
      checkpoint.material.emissive.setHex(0x000000);
      checkpoint.material.emissiveIntensity = 0;
      checkpoint.glow.material.opacity = 0;
    }
  }

  isOverIsland(position: THREE.Vector3, padding = 0): boolean {
    const dx = position.x - this.island.x;
    const dz = position.z - this.island.z;
    return Math.hypot(dx, dz) <= this.island.radius + padding;
  }

  private createSky(scene: THREE.Scene): void {
    const skyGeometry = new THREE.SphereGeometry(330, 36, 20);
    const skyMaterial = new THREE.ShaderMaterial({
      side: THREE.BackSide,
      depthWrite: false,
      fog: false,
      toneMapped: false,
      uniforms: {
        topColor: { value: new THREE.Color(0x2478dd) },
        horizonColor: { value: new THREE.Color(0xbde9ff) },
        bottomColor: { value: new THREE.Color(0xf2fcff) },
        sunDirection: { value: this.sunDirection.clone() },
      },
      vertexShader: /* glsl */ `
        varying vec3 vDirection;
        void main() {
          vDirection = normalize(position);
          gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
        }
      `,
      fragmentShader: /* glsl */ `
        uniform vec3 topColor;
        uniform vec3 horizonColor;
        uniform vec3 bottomColor;
        uniform vec3 sunDirection;
        varying vec3 vDirection;

        void main() {
          vec3 dir = normalize(vDirection);
          float h = dir.y;

          vec3 color = mix(bottomColor, horizonColor, smoothstep(-0.35, 0.03, h));
          color = mix(color, topColor, smoothstep(0.0, 0.48, h));

          float sunDot = max(dot(dir, normalize(sunDirection)), 0.0);
          color += vec3(1.0, 0.82, 0.5) * pow(sunDot, 420.0) * 1.1;
          color += vec3(1.0, 0.89, 0.68) * pow(sunDot, 28.0) * 0.12;
          color += vec3(1.0, 0.94, 0.84) * pow(sunDot, 5.0) * 0.035;

          gl_FragColor = vec4(color, 1.0);
          #include <tonemapping_fragment>
          #include <colorspace_fragment>
        }
      `,
    });
    const sky = new THREE.Mesh(skyGeometry, skyMaterial);
    sky.frustumCulled = false;
    sky.renderOrder = -1000;
    scene.add(sky);

    scene.fog = new THREE.Fog(0xc8ebff, 52, 188);
  }

  private createLights(scene: THREE.Scene): void {
    const hemisphere = new THREE.HemisphereLight(0xdaf5ff, 0x8d7a59, 1.3);
    scene.add(hemisphere);

    const sun = new THREE.DirectionalLight(0xfff0cf, 2.75);
    sun.position.set(-24, 34, -26);
    sun.target.position.set(0, 0, -34);
    sun.castShadow = true;
    const shadowSize = window.matchMedia('(pointer: coarse)').matches ? 1024 : 2048;
    sun.shadow.mapSize.set(shadowSize, shadowSize);
    sun.shadow.camera.left = -48;
    sun.shadow.camera.right = 48;
    sun.shadow.camera.top = 48;
    sun.shadow.camera.bottom = -48;
    sun.shadow.camera.near = 1;
    sun.shadow.camera.far = 140;
    sun.shadow.bias = -0.00035;
    sun.shadow.normalBias = 0.045;
    sun.shadow.radius = 3;
    scene.add(sun);
    scene.add(sun.target);

    const rim = new THREE.DirectionalLight(0xb7e8ff, 0.52);
    rim.position.set(26, 13, 18);
    scene.add(rim);

    const ambient = new THREE.AmbientLight(0xbfe7ff, 0.28);
    scene.add(ambient);
  }

  private createIsland(): void {
    const radius = this.island.radius;
    const grassSideMaterial = new THREE.MeshStandardMaterial({
      color: 0x72b64b,
      roughness: 0.96,
    });
    const soilMaterial = new THREE.MeshStandardMaterial({
      color: 0xa97b51,
      roughness: 1,
      flatShading: true,
    });
    const rockMaterial = new THREE.MeshStandardMaterial({
      color: 0x9c8368,
      roughness: 1,
      flatShading: true,
    });
    const rockDarkMaterial = new THREE.MeshStandardMaterial({
      color: 0x7e6b5a,
      roughness: 1,
      flatShading: true,
    });

    const top = new THREE.Mesh(
      new THREE.CylinderGeometry(radius, radius - 0.12, 0.52, 64),
      new THREE.MeshStandardMaterial({
        color: 0x8bcc58,
        roughness: 0.94,
      }),
    );
    top.position.y = -0.26;
    top.receiveShadow = true;
    top.castShadow = true;
    this.group.add(top);
    this.cameraOcclusion.add(top, [top]);

    const side = new THREE.Mesh(
      new THREE.CylinderGeometry(radius - 0.12, radius - 0.65, 0.9, 64),
      grassSideMaterial,
    );
    side.position.y = -0.95;
    side.castShadow = true;
    side.receiveShadow = true;
    this.group.add(side);

    const soil = new THREE.Mesh(
      new THREE.CylinderGeometry(radius - 0.62, radius - 1.3, 0.85, 32),
      soilMaterial,
    );
    soil.position.y = -1.78;
    soil.castShadow = true;
    soil.receiveShadow = true;
    this.group.add(soil);

    const baseGeometry = new THREE.CylinderGeometry(radius - 1.15, 0.75, 5.7, 14, 5, false);
    const position = baseGeometry.attributes.position as THREE.BufferAttribute;
    for (let i = 0; i < position.count; i += 1) {
      const y = position.getY(i);
      if (y > 2.7) continue;
      const jitter = 0.9 + this.random() * 0.18;
      position.setX(i, position.getX(i) * jitter);
      position.setZ(i, position.getZ(i) * jitter);
      position.setY(i, y + (this.random() - 0.5) * 0.28);
    }
    baseGeometry.computeVertexNormals();

    const base = new THREE.Mesh(baseGeometry, rockMaterial);
    base.position.y = -5.0;
    base.rotation.y = 0.28;
    base.castShadow = true;
    base.receiveShadow = true;
    this.group.add(base);

    const underRock = new THREE.Mesh(new THREE.DodecahedronGeometry(2.1, 0), rockDarkMaterial);
    underRock.position.set(0.5, -7.6, 0.4);
    underRock.scale.set(1.2, 1.8, 0.9);
    underRock.rotation.set(0.4, 0.2, -0.15);
    underRock.castShadow = true;
    this.group.add(underRock);

    for (let i = 0; i < 7; i += 1) {
      const angle = (i / 7) * Math.PI * 2 + this.random() * 0.35;
      const radius = 2.5 + this.random() * 3.2;
      const rock = new THREE.Mesh(
        new THREE.DodecahedronGeometry(0.16 + this.random() * 0.22, 0),
        i % 2 === 0 ? rockMaterial : rockDarkMaterial,
      );
      rock.position.set(
        Math.cos(angle) * radius,
        0.08 + this.random() * 0.08,
        Math.sin(angle) * radius,
      );
      rock.rotation.set(this.random() * 2, this.random() * 2, this.random() * 2);
      rock.scale.y = 0.6;
      rock.castShadow = true;
      rock.receiveShadow = true;
      this.group.add(rock);
    }

    const rim = new THREE.Mesh(
      new THREE.TorusGeometry(radius - 0.12, 0.16, 7, 64),
      new THREE.MeshStandardMaterial({ color: 0x5e9b3e, roughness: 1 }),
    );
    rim.rotation.x = Math.PI / 2;
    rim.position.y = -0.07;
    rim.castShadow = true;
    this.group.add(rim);

    const pathMaterial = new THREE.MeshStandardMaterial({
      color: 0xd8d2b7,
      roughness: 0.95,
    });
    const pathPositions = [
      [0.1, 1.25],
      [-0.15, 0.1],
      [0.2, -1.15],
      [-0.1, -2.5],
      [0.15, -3.9],
      [-0.05, -5.2],
    ];
    for (let i = 0; i < pathPositions.length; i += 1) {
      const [x, z] = pathPositions[i];
      const stone = new THREE.Mesh(
        new THREE.CylinderGeometry(0.6 - i * 0.035, 0.65 - i * 0.035, 0.06, 9),
        pathMaterial,
      );
      stone.position.set(x, 0.02, z);
      stone.scale.z = 0.82 + this.random() * 0.14;
      stone.rotation.y = this.random() * Math.PI;
      stone.receiveShadow = true;
      this.group.add(stone);
    }
  }

  private createCourse(spec: LevelSpec): void {
    spec.platforms.forEach((platformSpec, index) => {
      this.group.add(this.createPlatform(platformSpec, index));
    });
  }

  private createRotors(specs: RotorSpec[]): void {
    for (const spec of specs) {
      const rotor = new Rotor(spec);
      this.rotors.push(rotor);
      this.group.add(rotor.group);
      for (const solid of rotor.solids) {
        this.solids.push(solid);
      }
      for (const occluder of rotor.occluders) {
        this.cameraOcclusion.add(occluder.trigger, occluder.meshes);
      }
    }
  }

  private createSweepers(specs: SweeperSpec[]): void {
    for (const spec of specs) {
      const sweeper = new Sweeper(spec);
      this.sweepers.push(sweeper);
      this.group.add(sweeper.group);
      for (const solid of sweeper.solids) {
        this.solids.push(solid);
      }
      for (const occluder of sweeper.occluders) {
        this.cameraOcclusion.add(occluder.trigger, occluder.meshes);
      }
    }
  }

  private createUpdrafts(specs: UpdraftSpec[]): void {
    for (const spec of specs) {
      const updraft = new Updraft(spec);
      this.updrafts.push(updraft);
      this.group.add(updraft.group);
    }
  }

  private createCrumble(specs: CrumbleSpec[]): void {
    for (const spec of specs) {
      const platform = new CrumblePlatform(spec);
      this.crumblePlatforms.push(platform);
      this.solids.push(platform.solid);
      this.cameraOcclusion.add(platform.solid.mesh, collectMeshes(platform.group));
      this.group.add(platform.group);
    }
  }

  private createWindmills(specs: WindmillSpec[]): void {
    for (const spec of specs) {
      const windmill = new Windmill(spec);
      this.windmills.push(windmill);
      this.group.add(windmill.group);

      // 塔身和每片叶片单独登记：挡住镜头时只淡挡住的那一片。
      this.cameraOcclusion.add(windmill.bodyMesh, [windmill.bodyMesh]);
      windmill.blades.forEach((blade, index) => {
        this.cameraOcclusion.add(windmill.sails[index], collectMeshes(blade));
      });

      // 浮空风车只让叶片参与碰撞，塔身和浮岩都不挡路。
      if (spec.floating) continue;

      // 塔身本身也挡住玩家，逼着玩家从叶子之间的空档穿过去。
      const tower = windmill.towerCenter;
      this.solids.push({
        minX: tower.x - windmill.footprint,
        maxX: tower.x + windmill.footprint,
        minZ: tower.z - windmill.footprint,
        maxZ: tower.z + windmill.footprint,
        top: spec.baseY + spec.hubHeight,
        bottom: spec.baseY,
        mesh: windmill.bodyMesh,
      });
    }
  }

  private createPlatform(spec: PlatformSpec, index: number): THREE.Group {
    const group = new THREE.Group();
    group.position.set(spec.x, spec.top, spec.z);

    const baseMaterial = new THREE.MeshStandardMaterial({
      color: spec.final ? 0xc69b68 : 0xd4aa78,
      roughness: 0.88,
      metalness: 0,
    });
    const grassMaterial = new THREE.MeshStandardMaterial({
      color: spec.final ? 0x9ada62 : 0x86c956,
      roughness: 0.93,
    });

    const base = new THREE.Mesh(
      new RoundedBoxGeometry(spec.width, spec.thickness, spec.depth, 3, 0.16),
      baseMaterial,
    );
    base.position.y = -spec.thickness / 2;
    base.castShadow = true;
    base.receiveShadow = true;
    base.updateMatrixWorld();
    group.add(base);

    const turf = new THREE.Mesh(
      new RoundedBoxGeometry(spec.width * 1.015, 0.16, spec.depth * 1.015, 2, 0.07),
      grassMaterial,
    );
    turf.position.y = -0.075;
    turf.castShadow = true;
    turf.receiveShadow = true;
    group.add(turf);

    const rootMaterial = new THREE.MeshStandardMaterial({
      color: 0x806048,
      roughness: 1,
    });
    const rootCount = 2 + (index % 3);
    for (let i = 0; i < rootCount; i += 1) {
      const root = new THREE.Mesh(new THREE.ConeGeometry(0.075, 0.38, 5), rootMaterial);
      const side = i % 2 === 0 ? 1 : -1;
      root.position.set(
        side * (spec.width * 0.35 - i * 0.08),
        -spec.thickness - 0.1,
        (i - rootCount / 2) * (spec.depth * 0.2),
      );
      root.rotation.z = Math.PI;
      root.rotation.x = 0.12 * (i - 1);
      root.castShadow = true;
      group.add(root);
    }

    this.solids.push({
      minX: spec.x - spec.width / 2,
      maxX: spec.x + spec.width / 2,
      minZ: spec.z - spec.depth / 2,
      maxZ: spec.z + spec.depth / 2,
      top: spec.top,
      bottom: spec.top - spec.thickness,
      mesh: base,
    });
    this.cameraOcclusion.add(base, collectMeshes(group));

    return group;
  }

  private createCheckpoints(specs: CheckpointSpec[]): void {
    const poleMaterial = new THREE.MeshStandardMaterial({
      color: 0x2f5a6d,
      roughness: 0.42,
      metalness: 0.52,
    });
    const baseMaterial = new THREE.MeshStandardMaterial({
      color: 0x3f748a,
      roughness: 0.7,
      metalness: 0.24,
    });

    specs.forEach((spec, order) => {
      const group = new THREE.Group();
      group.position.set(spec.x, spec.y, spec.z);

      const base = new THREE.Mesh(new THREE.CylinderGeometry(0.5, 0.62, 0.12, 24), baseMaterial);
      base.position.y = 0.06;
      base.receiveShadow = true;
      group.add(base);

      const pole = new THREE.Mesh(new THREE.CylinderGeometry(0.05, 0.07, 2.35, 12), poleMaterial);
      pole.position.y = 1.2;
      pole.castShadow = true;
      group.add(pole);

      const knob = new THREE.Mesh(new THREE.SphereGeometry(0.09, 12, 10), poleMaterial);
      knob.position.y = 2.4;
      knob.castShadow = true;
      group.add(knob);

      const flagGeometry = new THREE.PlaneGeometry(FLAG_WIDTH, FLAG_HEIGHT, 14, 6);
      flagGeometry.translate(FLAG_WIDTH / 2, 0, 0);
      const material = new THREE.MeshStandardMaterial({
        color: 0x9fb8c4,
        emissive: 0x000000,
        emissiveIntensity: 0,
        roughness: 0.62,
        metalness: 0.08,
        side: THREE.DoubleSide,
      });
      const flag = new THREE.Mesh(flagGeometry, material);
      flag.position.set(0.07, 2.06, 0);
      flag.castShadow = true;
      group.add(flag);

      const glowMaterial = new THREE.SpriteMaterial({
        map: this.glowTexture,
        color: 0xffc861,
        transparent: true,
        opacity: 0,
        blending: THREE.AdditiveBlending,
        depthWrite: false,
        toneMapped: false,
      });
      const glow = new THREE.Sprite(glowMaterial);
      glow.position.set(0.4, 2.15, 0);
      glow.scale.setScalar(2.8);
      group.add(glow);

      this.group.add(group);

      const restPositions = Float32Array.from(flagGeometry.attributes.position.array);
      this.checkpoints.push({
        position: new THREE.Vector3(spec.x, spec.y, spec.z),
        respawn: new THREE.Vector3(spec.x, spec.y + 0.02, spec.z + 1.5),
        group,
        flag,
        restPositions,
        glow,
        material,
        activated: false,
        phase: order * 1.7,
      });
    });
  }

  private animateFlag(checkpoint: Checkpoint, elapsed: number): void {
    const attribute = checkpoint.flag.geometry.attributes.position as THREE.BufferAttribute;
    const array = attribute.array as Float32Array;
    const rest = checkpoint.restPositions;
    const speed = checkpoint.activated ? 1 : 0.62;
    const amplitude = checkpoint.activated ? 0.17 : 0.08;

    for (let i = 0; i < array.length; i += 3) {
      const restX = rest[i];
      const restY = rest[i + 1];
      const u = THREE.MathUtils.clamp(restX / FLAG_WIDTH, 0, 1);
      array[i + 1] = restY + Math.sin(u * 3.4 - elapsed * 3 * speed + checkpoint.phase) * 0.03 * u;
      array[i + 2] =
        Math.sin(u * 5.2 - elapsed * 4.2 * speed + checkpoint.phase + restY * 1.6) *
        amplitude *
        u *
        u;
    }
    attribute.needsUpdate = true;
  }

  private createGoal(spec: PlatformSpec): void {
    const goal = new THREE.Group();
    goal.position.set(spec.x, spec.top, spec.z);

    const ringMaterial = new THREE.MeshStandardMaterial({
      color: 0xffe39b,
      emissive: 0xffb42e,
      emissiveIntensity: 2.1,
      roughness: 0.25,
      metalness: 0.32,
    });
    this.goalRing = new THREE.Mesh(new THREE.TorusGeometry(1.18, 0.1, 12, 64), ringMaterial);
    this.goalRing.position.y = 1.9;
    this.goalRing.castShadow = true;
    goal.add(this.goalRing);

    const innerMaterial = new THREE.MeshBasicMaterial({
      color: 0xfff4bf,
      transparent: true,
      opacity: 0.095,
      side: THREE.DoubleSide,
      depthWrite: false,
      blending: THREE.AdditiveBlending,
      toneMapped: false,
    });
    const inner = new THREE.Mesh(new THREE.CircleGeometry(1.1, 48), innerMaterial);
    inner.position.y = 1.9;
    goal.add(inner);

    const glowMaterial = new THREE.SpriteMaterial({
      map: this.glowTexture,
      color: 0xffc95f,
      transparent: true,
      opacity: 0.62,
      blending: THREE.AdditiveBlending,
      depthWrite: false,
      toneMapped: false,
    });
    this.goalGlow = new THREE.Sprite(glowMaterial);
    this.goalGlow.scale.setScalar(5.3);
    this.goalGlow.position.y = 1.9;
    goal.add(this.goalGlow);

    this.goalBeam = new THREE.Mesh(
      new THREE.CylinderGeometry(1.18, 1.5, 4.2, 32, 1, true),
      new THREE.MeshBasicMaterial({
        color: 0xffe7a1,
        transparent: true,
        opacity: 0.04,
        side: THREE.DoubleSide,
        depthWrite: false,
        blending: THREE.AdditiveBlending,
        toneMapped: false,
      }),
    );
    this.goalBeam.position.y = 2.0;
    goal.add(this.goalBeam);

    const baseDisc = new THREE.Mesh(
      new THREE.RingGeometry(0.95, 1.38, 56),
      new THREE.MeshBasicMaterial({
        color: 0xffd46d,
        transparent: true,
        opacity: 0.5,
        side: THREE.DoubleSide,
        depthWrite: false,
        blending: THREE.AdditiveBlending,
        toneMapped: false,
      }),
    );
    baseDisc.rotation.x = -Math.PI / 2;
    baseDisc.position.y = 0.035;
    goal.add(baseDisc);

    const goalLight = new THREE.PointLight(0xffc65c, 5.2, 8.5, 2);
    goalLight.position.y = 1.9;
    goal.add(goalLight);

    this.group.add(goal);
  }

  private createClouds(): void {
    const sphereGeometry = new THREE.SphereGeometry(1, 12, 9);

    const specs = [
      { x: -28, y: 15, z: -42, scale: 3.2, speed: 0.2 },
      { x: 24, y: 19, z: -66, scale: 4.6, speed: 0.14 },
      { x: -44, y: 11, z: -72, scale: 2.8, speed: 0.24 },
      { x: 38, y: 8, z: -34, scale: 2.3, speed: 0.18 },
      { x: -18, y: -7, z: -54, scale: 3.8, speed: 0.11 },
      { x: 26, y: -9, z: -82, scale: 5.1, speed: 0.09 },
      { x: -50, y: 20, z: -30, scale: 3.4, speed: 0.16 },
      { x: 12, y: 26, z: -96, scale: 6.2, speed: 0.07 },
    ];

    specs.forEach((spec, cloudIndex) => {
      const group = new THREE.Group();
      group.position.set(spec.x, spec.y, spec.z);
      group.scale.setScalar(spec.scale);

      // 每朵云单独一份材质：挡住镜头时只淡这一朵，不会带着别的云一起变透明。
      const cloudMaterial = new THREE.MeshStandardMaterial({
        color: 0xffffff,
        emissive: 0xdff3ff,
        emissiveIntensity: 0.34,
        roughness: 1,
        metalness: 0,
        transparent: true,
        opacity: 0.9,
        fog: true,
      });

      const puffs: THREE.Mesh[] = [];
      const parts = 5 + (cloudIndex % 3);
      for (let i = 0; i < parts; i += 1) {
        const puff = new THREE.Mesh(sphereGeometry, cloudMaterial);
        const angle = (i / parts) * Math.PI * 2;
        puff.position.set(
          Math.cos(angle) * (0.9 + this.random() * 0.8),
          (this.random() - 0.35) * 0.35,
          Math.sin(angle) * (0.55 + this.random() * 0.6),
        );
        puff.scale.set(1.25 + this.random() * 0.55, 0.75 + this.random() * 0.25, 0.85);
        group.add(puff);
        puffs.push(puff);
      }
      group.rotation.y = this.random() * Math.PI;
      this.backdrop.add(group);
      this.cameraOcclusion.add(puffs, puffs, { persistent: true });
      this.clouds.push({
        group,
        speed: spec.speed,
        minX: spec.x - 62,
        maxX: spec.x + 62,
      });
    });
  }

  private createDistantIslands(): void {
    const grassMaterial = new THREE.MeshStandardMaterial({ color: 0x7fbd56, roughness: 1 });
    const rockMaterial = new THREE.MeshStandardMaterial({
      color: 0x93806c,
      roughness: 1,
      flatShading: true,
    });

    const specs = [
      { x: -38, y: 7, z: -56, scale: 1.25 },
      { x: 35, y: 2, z: -78, scale: 2.1 },
      { x: -56, y: -5, z: -92, scale: 3.1 },
      { x: 54, y: 13, z: -104, scale: 2.4 },
    ];

    specs.forEach((spec, index) => {
      const group = new THREE.Group();
      group.position.set(spec.x, spec.y, spec.z);
      group.scale.setScalar(spec.scale);
      group.rotation.y = this.random() * Math.PI * 2;

      const grass = new THREE.Mesh(new THREE.CylinderGeometry(4.2, 3.9, 0.7, 18), grassMaterial);
      grass.position.y = -0.35;
      group.add(grass);

      const rockGeometry = new THREE.CylinderGeometry(3.8, 0.35, 5.2 + index, 9, 3, false);
      const position = rockGeometry.attributes.position as THREE.BufferAttribute;
      for (let i = 0; i < position.count; i += 1) {
        const y = position.getY(i);
        if (y > 2.4) continue;
        const jitter = 0.88 + this.random() * 0.24;
        position.setX(i, position.getX(i) * jitter);
        position.setZ(i, position.getZ(i) * jitter);
      }
      rockGeometry.computeVertexNormals();
      const rock = new THREE.Mesh(rockGeometry, rockMaterial);
      rock.position.y = -3.2;
      group.add(rock);

      const tinyTree = new THREE.Mesh(
        new THREE.ConeGeometry(1.1, 3.2, 7),
        new THREE.MeshStandardMaterial({ color: 0x4f9d4a, roughness: 1 }),
      );
      tinyTree.position.set(0.8, 1.3, 0.2);
      group.add(tinyTree);

      this.backdrop.add(group);
    });
  }

  private createIslandDecor(updraft: UpdraftSpec | null): void {
    const bladeGeometry = new THREE.ConeGeometry(0.055, 0.42, 4);
    const bladeMaterial = new THREE.MeshStandardMaterial({ color: 0x69ae42, roughness: 0.95 });
    const blades = new THREE.InstancedMesh(bladeGeometry, bladeMaterial, 34);
    blades.castShadow = true;
    const dummy = new THREE.Object3D();

    for (let i = 0; i < 34; i += 1) {
      const angle = this.random() * Math.PI * 2;
      const radius = 2.8 + this.random() * 3.8;
      const x = Math.cos(angle) * radius;
      const z = Math.sin(angle) * radius;
      if (updraft && (x - updraft.x) ** 2 + (z - updraft.z) ** 2 < 2.5 ** 2) {
        i -= 1;
        continue;
      }
      dummy.position.set(x, 0.18 + this.random() * 0.06, z);
      dummy.rotation.set(
        (this.random() - 0.5) * 0.25,
        this.random() * Math.PI,
        (this.random() - 0.5) * 0.25,
      );
      const scale = 0.7 + this.random() * 0.8;
      dummy.scale.set(scale, scale, scale);
      dummy.updateMatrix();
      blades.setMatrixAt(i, dummy.matrix);
    }
    blades.instanceMatrix.needsUpdate = true;
    this.group.add(blades);

    const pebbleGeometry = new THREE.DodecahedronGeometry(0.14, 0);
    const pebbleMaterial = new THREE.MeshStandardMaterial({
      color: 0xc5c0a8,
      roughness: 1,
      flatShading: true,
    });
    const pebbles = new THREE.InstancedMesh(pebbleGeometry, pebbleMaterial, 20);
    pebbles.castShadow = true;
    for (let i = 0; i < 20; i += 1) {
      const angle = this.random() * Math.PI * 2;
      const radius = 3.1 + this.random() * 3.4;
      const x = Math.cos(angle) * radius;
      const z = Math.sin(angle) * radius;
      if (updraft && (x - updraft.x) ** 2 + (z - updraft.z) ** 2 < 2.5 ** 2) {
        i -= 1;
        continue;
      }
      dummy.position.set(x, 0.08 + this.random() * 0.05, z);
      dummy.rotation.set(this.random() * 3, this.random() * 3, this.random() * 3);
      const scale = 0.55 + this.random() * 0.9;
      dummy.scale.set(scale, scale * 0.6, scale);
      dummy.updateMatrix();
      pebbles.setMatrixAt(i, dummy.matrix);
    }
    pebbles.instanceMatrix.needsUpdate = true;
    this.group.add(pebbles);

    const bushMaterial = new THREE.MeshStandardMaterial({ color: 0x5fa545, roughness: 0.96 });
    const bushSpots = [
      [-4.7, 0.2, 2.6, 1.1],
      [4.9, 0.15, 1.3, 0.9],
      [-2.3, 0.15, -4.9, 0.7],
    ];
    for (const [x, y, z, scale] of bushSpots) {
      const bush = new THREE.Group();
      bush.position.set(x, y, z);
      bush.scale.setScalar(scale);
      for (let i = 0; i < 4; i += 1) {
        const leaf = new THREE.Mesh(new THREE.IcosahedronGeometry(0.46, 1), bushMaterial);
        leaf.position.set(
          (this.random() - 0.5) * 0.8,
          0.26 + this.random() * 0.24,
          (this.random() - 0.5) * 0.65,
        );
        leaf.scale.set(1, 0.8 + this.random() * 0.25, 1);
        leaf.castShadow = true;
        leaf.receiveShadow = true;
        bush.add(leaf);
      }
      this.group.add(bush);
    }

    const sign = new THREE.Group();
    sign.position.set(3.2, 0, -1.25);
    sign.rotation.y = -0.28;
    const woodMaterial = new THREE.MeshStandardMaterial({ color: 0xb88755, roughness: 0.9 });
    const post = new THREE.Mesh(new THREE.CylinderGeometry(0.065, 0.075, 1.25, 7), woodMaterial);
    post.position.y = 0.62;
    post.castShadow = true;
    sign.add(post);

    const board = new THREE.Mesh(
      new RoundedBoxGeometry(1.14, 0.46, 0.1, 2, 0.035),
      new THREE.MeshStandardMaterial({ color: 0xf0d198, roughness: 0.8 }),
    );
    board.position.y = 1.18;
    board.rotation.z = -0.035;
    board.castShadow = true;
    board.receiveShadow = true;
    sign.add(board);

    const signTexture = createSignTexture();
    this.levelTextures.push(signTexture);
    const signFace = new THREE.Mesh(
      new THREE.PlaneGeometry(1.02, 0.32),
      new THREE.MeshBasicMaterial({
        map: signTexture,
        transparent: true,
        toneMapped: false,
      }),
    );
    signFace.position.set(0, 1.18, 0.056);
    signFace.rotation.z = -0.035;
    sign.add(signFace);
    this.group.add(sign);

    const flowerStemMaterial = new THREE.MeshStandardMaterial({ color: 0x5c9e46, roughness: 1 });
    const flowerColors = [0xffd56e, 0xfff4df, 0xff9f9f];
    const flowerSpots = [
      [-5.8, 3.8],
      [5.6, 3.1],
      [-4.9, -3.9],
      [4.2, -4.9],
      [-1.4, 4.9],
      [2.0, 5.1],
      [5.9, -2.2],
      [-5.3, 0.2],
    ];
    flowerSpots.forEach(([x, z], index) => {
      if (updraft && (x - updraft.x) ** 2 + (z - updraft.z) ** 2 < 2.5 ** 2) return;
      const flower = new THREE.Group();
      flower.position.set(x, 0, z);
      const stem = new THREE.Mesh(
        new THREE.CylinderGeometry(0.018, 0.022, 0.3, 4),
        flowerStemMaterial,
      );
      stem.position.y = 0.16;
      flower.add(stem);
      const head = new THREE.Mesh(
        new THREE.IcosahedronGeometry(0.095, 1),
        new THREE.MeshStandardMaterial({
          color: flowerColors[index % flowerColors.length],
          roughness: 0.8,
          emissive: new THREE.Color(flowerColors[index % flowerColors.length]).multiplyScalar(0.06),
        }),
      );
      head.position.y = 0.34;
      head.scale.z = 0.55;
      flower.add(head);
      flower.rotation.y = this.random() * Math.PI;
      this.group.add(flower);
    });

    const cloudMist = new THREE.Mesh(
      new THREE.PlaneGeometry(40, 18),
      new THREE.MeshBasicMaterial({
        map: this.glowTexture,
        color: 0xffffff,
        transparent: true,
        opacity: 0.07,
        depthWrite: false,
        blending: THREE.AdditiveBlending,
        toneMapped: false,
      }),
    );
    cloudMist.rotation.x = -Math.PI / 2;
    cloudMist.position.y = -10.5;
    this.group.add(cloudMist);
    this.cameraOcclusion.add(cloudMist, [cloudMist]);
  }
}
