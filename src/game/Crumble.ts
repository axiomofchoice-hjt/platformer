import * as THREE from 'three';
import { RoundedBoxGeometry } from 'three/examples/jsm/geometries/RoundedBoxGeometry.js';
import type { Solid } from './World';
import { mulberry32 } from './random';

export interface CrumbleSpec {
  x: number;
  z: number;
  top: number;
  width: number;
  depth: number;
  thickness: number;
  /** 站上去到塌落的预警时间（秒）。 */
  warningTime?: number;
  /** 塌落后重新长回来的等待时间（秒）。 */
  respawnTime?: number;
}

export type CrumbleEventType = 'warning' | 'fell' | 'restored';

export interface CrumbleEvent {
  type: CrumbleEventType;
  platform: CrumblePlatform;
}

const DEFAULT_WARNING_TIME = 0.95;
const DEFAULT_RESPAWN_TIME = 3.1;
const RETURN_TIME = 0.55;
const GRAVITY = 26;
const DESPAWN_DEPTH = 32;

type CrumbleState = 'idle' | 'warning' | 'falling' | 'gone' | 'returning';

let crackTexture: THREE.CanvasTexture | null = null;

/** 灰白色的碎裂纹路，和关卡里完整的土黄色石板区分开。 */
function getCrackTexture(): THREE.CanvasTexture {
  if (crackTexture) return crackTexture;
  // 固定种子：每次打开游戏裂纹都一样，不会和同屏的平台造型对不上。
  const random = mulberry32(0x51ce);

  const canvas = document.createElement('canvas');
  canvas.width = 256;
  canvas.height = 256;
  const ctx = canvas.getContext('2d');
  if (ctx) {
    ctx.fillStyle = '#cfc5b0';
    ctx.fillRect(0, 0, 256, 256);

    // 石面颗粒
    for (let i = 0; i < 420; i += 1) {
      const shade = 90 + Math.floor(random() * 90);
      ctx.fillStyle = `rgba(${shade},${shade - 8},${shade - 22},${0.05 + random() * 0.08})`;
      const size = 1 + random() * 3;
      ctx.fillRect(random() * 256, random() * 256, size, size);
    }

    // 从边缘往中间的裂缝
    ctx.strokeStyle = 'rgba(64, 55, 44, 0.82)';
    ctx.lineCap = 'round';
    for (let c = 0; c < 7; c += 1) {
      let x: number;
      let y: number;
      if (random() < 0.5) {
        x = random() * 256;
        y = random() < 0.5 ? 0 : 256;
      } else {
        x = random() < 0.5 ? 0 : 256;
        y = random() * 256;
      }
      const targetX = 60 + random() * 136;
      const targetY = 60 + random() * 136;
      ctx.lineWidth = 1.4 + random() * 2.2;
      ctx.beginPath();
      ctx.moveTo(x, y);
      for (let s = 1; s <= 6; s += 1) {
        x += (targetX - x) * 0.34 + (random() - 0.5) * 26;
        y += (targetY - y) * 0.34 + (random() - 0.5) * 26;
        ctx.lineTo(x, y);
      }
      ctx.stroke();
    }
  }

  const texture = new THREE.CanvasTexture(canvas);
  texture.colorSpace = THREE.SRGBColorSpace;
  texture.anisotropy = 4;
  crackTexture = texture;
  return texture;
}

/**
 * 踩上去会塌的平台。状态机：idle → warning（抖动、发红）→ falling（碰撞失效）
 * → gone（等待重生）→ returning（长回来）→ idle。
 */
export class CrumblePlatform {
  readonly group = new THREE.Group();
  readonly solid: Solid;
  readonly center: THREE.Vector3;

  private readonly spec: Required<CrumbleSpec>;
  private readonly stone: THREE.Mesh;
  private readonly material: THREE.MeshStandardMaterial;
  private readonly basePosition: THREE.Vector3;

  private state: CrumbleState = 'idle';
  private timer = 0;
  private shakeTime = 0;
  private fallSpeed = 0;
  private spin = 0;

  constructor(spec: CrumbleSpec) {
    this.spec = {
      ...spec,
      warningTime: spec.warningTime ?? DEFAULT_WARNING_TIME,
      respawnTime: spec.respawnTime ?? DEFAULT_RESPAWN_TIME,
    };
    this.center = new THREE.Vector3(spec.x, spec.top, spec.z);
    this.basePosition = new THREE.Vector3(spec.x, spec.top, spec.z);
    this.group.position.copy(this.basePosition);

    this.material = new THREE.MeshStandardMaterial({
      map: getCrackTexture(),
      color: 0xcfc6b2,
      roughness: 0.96,
      metalness: 0,
      emissive: 0x000000,
      emissiveIntensity: 0,
    });

    this.stone = new THREE.Mesh(
      new RoundedBoxGeometry(spec.width, spec.thickness, spec.depth, 3, 0.14),
      this.material,
    );
    this.stone.position.y = -spec.thickness / 2;
    this.stone.castShadow = true;
    this.stone.receiveShadow = true;
    this.group.add(this.stone);

    this.solid = {
      minX: spec.x - spec.width / 2,
      maxX: spec.x + spec.width / 2,
      minZ: spec.z - spec.depth / 2,
      maxZ: spec.z + spec.depth / 2,
      top: spec.top,
      bottom: spec.top - spec.thickness,
      mesh: this.stone,
      enabled: true,
    };
  }

  get isBroken(): boolean {
    return this.state === 'falling' || this.state === 'gone';
  }

  update(
    delta: number,
    playerPosition: THREE.Vector3,
    playerGrounded: boolean,
  ): CrumbleEvent | null {
    switch (this.state) {
      case 'idle':
        if (playerGrounded && this.isStanding(playerPosition)) {
          this.state = 'warning';
          this.timer = this.spec.warningTime;
          this.shakeTime = 0;
          return { type: 'warning', platform: this };
        }
        return null;

      case 'warning': {
        this.timer = Math.max(0, this.timer - delta);
        this.shakeTime += delta;
        const progress = 1 - this.timer / this.spec.warningTime;
        const amplitude = 0.03 + progress * 0.075;
        this.group.position.x = this.basePosition.x + Math.sin(this.shakeTime * 72) * amplitude;
        this.group.position.z =
          this.basePosition.z + Math.cos(this.shakeTime * 58) * amplitude * 0.8;
        this.group.rotation.z = Math.sin(this.shakeTime * 46) * amplitude * 0.22;
        this.material.emissive.setHex(0xff4a1c);
        this.material.emissiveIntensity = 0.12 + progress * 0.5;
        if (this.timer <= 0) {
          this.startFalling();
          return { type: 'fell', platform: this };
        }
        return null;
      }

      case 'falling':
        this.fallSpeed -= GRAVITY * delta;
        this.stone.position.y += this.fallSpeed * delta;
        this.stone.rotation.x += this.spin * delta;
        this.stone.rotation.z += this.spin * 0.62 * delta;
        if (this.stone.position.y < -DESPAWN_DEPTH) {
          this.stone.visible = false;
          this.state = 'gone';
          this.timer = this.spec.respawnTime;
        }
        return null;

      case 'gone':
        this.timer = Math.max(0, this.timer - delta);
        if (this.timer <= 0) {
          this.beginReturning();
        }
        return null;

      case 'returning': {
        this.timer = Math.max(0, this.timer - delta);
        const progress = 1 - this.timer / RETURN_TIME;
        const ease = 1 + 2.2 * Math.pow(progress - 1, 3) + 1.2 * Math.pow(progress - 1, 2);
        this.stone.scale.setScalar(Math.max(0.05, 0.2 + ease * 0.8));
        this.stone.position.y = -this.spec.thickness / 2;
        this.stone.rotation.set(0, 0, 0);
        this.material.emissive.setHex(0xffd36a);
        this.material.emissiveIntensity = (1 - progress) * 0.4;
        // 长到接近原尺寸就先恢复碰撞，免得看着已经完整却踩空。
        if (!this.solid.enabled && progress > 0.55 && !this.isOccupied(playerPosition)) {
          this.solid.enabled = true;
        }
        if (this.timer <= 0) {
          if (this.isOccupied(playerPosition)) {
            // 玩家还在下面/里面，等一会儿再长回来，避免把人卡进石头里。
            this.stone.visible = false;
            this.state = 'gone';
            this.timer = 0.35;
            return null;
          }
          this.resetVisuals();
          this.solid.enabled = true;
          this.state = 'idle';
          return { type: 'restored', platform: this };
        }
        return null;
      }
    }
  }

  /** 重开本关、重建关卡时恢复原状。 */
  reset(): void {
    this.state = 'idle';
    this.timer = 0;
    this.fallSpeed = 0;
    this.solid.enabled = true;
    this.stone.visible = true;
    this.resetVisuals();
  }

  private startFalling(): void {
    this.solid.enabled = false;
    this.state = 'falling';
    this.fallSpeed = -2.2;
    this.spin = Math.random() < 0.5 ? -2.4 : 2.4;
    this.group.position.copy(this.basePosition);
    this.group.rotation.z = 0;
    this.material.emissive.setHex(0xff4a1c);
    this.material.emissiveIntensity = 0.18;
  }

  private beginReturning(): void {
    this.state = 'returning';
    this.timer = RETURN_TIME;
    this.stone.visible = true;
    this.stone.position.y = -this.spec.thickness / 2;
    this.stone.rotation.set(0, 0, 0);
    this.stone.scale.setScalar(0.2);
    this.group.position.copy(this.basePosition);
    this.group.rotation.z = 0;
  }

  private resetVisuals(): void {
    this.stone.visible = true;
    this.stone.position.y = -this.spec.thickness / 2;
    this.stone.rotation.set(0, 0, 0);
    this.stone.scale.setScalar(1);
    this.group.position.copy(this.basePosition);
    this.group.rotation.z = 0;
    this.material.emissive.setHex(0x000000);
    this.material.emissiveIntensity = 0;
  }

  private isStanding(position: THREE.Vector3): boolean {
    return (
      Math.abs(position.x - this.spec.x) <= this.spec.width / 2 + 0.3 &&
      Math.abs(position.z - this.spec.z) <= this.spec.depth / 2 + 0.3 &&
      position.y >= this.spec.top - 0.25 &&
      position.y <= this.spec.top + 0.35
    );
  }

  private isOccupied(position: THREE.Vector3): boolean {
    return (
      Math.abs(position.x - this.spec.x) <= this.spec.width / 2 + 0.5 &&
      Math.abs(position.z - this.spec.z) <= this.spec.depth / 2 + 0.5 &&
      position.y >= this.spec.top - 0.6 &&
      position.y <= this.spec.top + 2.4
    );
  }
}
