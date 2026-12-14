import * as THREE from 'three';
import { RoundedBoxGeometry } from 'three/examples/jsm/geometries/RoundedBoxGeometry.js';
import type { Island, Solid } from './World';

export const PLAYER_RADIUS = 0.38;
export const PLAYER_HEIGHT = 1.78;

// 落地判定的容差；调参脚本（scripts/max-gap.ts）也引用这两个值。
export const PLATFORM_EDGE_GRACE = 0.18;
export const PLATFORM_LANDING_TOLERANCE = 0.07;

// 奔跑手感：约 4.8 个身高/秒，平台间距按这个速度来设计。
const MAX_SPEED = 8.6;
const GROUND_ACCELERATION = 70;
const AIR_ACCELERATION = 28;

// 跳跃高度以角色身高为单位：一段跳 1.5 个身高，二段跳再增加 1.2 个身高。
const GRAVITY_HOLDING = 30;
const GRAVITY_FALLING = 38;
const GRAVITY_RELEASED = 40;
const JUMP_HEIGHT = PLAYER_HEIGHT * 1.5;
const DOUBLE_JUMP_HEIGHT = PLAYER_HEIGHT * 1.2;
const JUMP_SPEED = Math.sqrt(2 * GRAVITY_HOLDING * JUMP_HEIGHT);
const DOUBLE_JUMP_SPEED = Math.sqrt(2 * GRAVITY_HOLDING * DOUBLE_JUMP_HEIGHT);

// 松开跳跃键时把剩余上升速度砍掉一截，轻点=小跳，按住=跳满。
const JUMP_CUT = 0.45;

const COYOTE_TIME = 0.15;
const JUMP_BUFFER_TIME = 0.15;
const FALL_LIMIT = -24;
const HARD_LANDING_SPEED = 9;
// 被叶片扇中后短暂失去操控，让击退真的推得动。
const KNOCKBACK_STUN_TIME = 0.32;

export interface PlayerStepResult {
  jumped: boolean;
  doubleJumped: boolean;
  landed: boolean;
  landingSpeed: number;
  fell: boolean;
  footstep: boolean;
}

export class Player {
  readonly root = new THREE.Group();
  readonly position: THREE.Vector3;
  readonly velocity = new THREE.Vector3();

  private readonly visual = new THREE.Group();
  private readonly legLeft = new THREE.Group();
  private readonly legRight = new THREE.Group();
  private readonly armLeft = new THREE.Group();
  private readonly armRight = new THREE.Group();
  private readonly forearmLeft = new THREE.Group();
  private readonly forearmRight = new THREE.Group();
  private readonly kneeLeft = new THREE.Group();
  private readonly kneeRight = new THREE.Group();
  private readonly headGroup = new THREE.Group();
  private readonly scarfTails: THREE.Group[] = [];

  private grounded = true;
  private coyoteTimer = 0;
  private jumpBufferTimer = 0;
  private airJumps = 1;
  private jumpCutAvailable = false;
  private runPhase = 0;
  private lastStepIndex = 0;
  private idleTime = 0;
  private facing = Math.PI;
  private squashX = 1;
  private squashY = 1;
  private squashZ = 1;
  private stunTimer = 0;

  constructor() {
    this.position = this.root.position;
    this.root.rotation.y = this.facing;
    this.root.add(this.visual);
    this.buildModel();
  }

  get isGrounded(): boolean {
    return this.grounded;
  }

  update(
    delta: number,
    moveDirection: THREE.Vector3,
    jumpPressed: boolean,
    jumpHeld: boolean,
    solids: Solid[],
    island: Island,
    pushVelocity?: THREE.Vector3,
  ): PlayerStepResult {
    const result: PlayerStepResult = {
      jumped: false,
      doubleJumped: false,
      landed: false,
      landingSpeed: 0,
      fell: false,
      footstep: false,
    };

    const wasGrounded = this.grounded;
    this.stunTimer = Math.max(0, this.stunTimer - delta);
    this.coyoteTimer = wasGrounded ? COYOTE_TIME : Math.max(0, this.coyoteTimer - delta);

    if (jumpPressed) {
      this.jumpBufferTimer = JUMP_BUFFER_TIME;
    } else {
      this.jumpBufferTimer = Math.max(0, this.jumpBufferTimer - delta);
    }

    this.updateHorizontalVelocity(delta, moveDirection, pushVelocity);
    if (this.stunTimer <= 0) {
      this.updateFacing(delta, moveDirection);
    }

    if (this.jumpBufferTimer > 0) {
      if (this.grounded || this.coyoteTimer > 0) {
        this.performJump(JUMP_SPEED, delta, jumpHeld);
        this.airJumps = 1;
        result.jumped = true;
      } else if (this.airJumps > 0) {
        this.airJumps -= 1;
        this.performJump(DOUBLE_JUMP_SPEED, delta, jumpHeld);
        result.doubleJumped = true;
        this.squashX = 0.82;
        this.squashY = 1.19;
        this.squashZ = 0.82;
      }
    }

    if (!jumpHeld && this.jumpCutAvailable && this.velocity.y > 0) {
      this.velocity.y *= JUMP_CUT;
      this.jumpCutAvailable = false;
    }

    this.moveHorizontally(delta, solids);

    let gravity = -GRAVITY_FALLING;
    if (this.velocity.y > 0) {
      gravity = jumpHeld ? -GRAVITY_HOLDING : -GRAVITY_RELEASED;
    }
    this.velocity.y = Math.max(this.velocity.y + gravity * delta, -26);

    const previousY = this.position.y;
    const nextY = previousY + this.velocity.y * delta;

    if (this.velocity.y <= 0) {
      const landingY = this.findLandingSurface(previousY, nextY, solids, island);
      if (landingY !== null) {
        if (!wasGrounded) {
          result.landed = true;
          result.landingSpeed = Math.max(0, -this.velocity.y);
          if (result.landingSpeed > HARD_LANDING_SPEED) {
            this.squashX = 1.16;
            this.squashY = 0.84;
            this.squashZ = 1.16;
          }
        }
        this.position.y = landingY;
        this.velocity.y = 0;
        this.grounded = true;
        this.coyoteTimer = COYOTE_TIME;
        this.airJumps = 1;
      } else {
        this.position.y = nextY;
        this.grounded = false;
      }
    } else {
      this.position.y = nextY;
      this.grounded = false;
      this.resolveHeadBump(previousY, nextY, solids);
    }

    if (wasGrounded && !this.grounded) {
      this.coyoteTimer = COYOTE_TIME;
    }

    if (this.position.y < FALL_LIMIT) {
      result.fell = true;
    }

    this.updateVisuals(delta, result, moveDirection);
    return result;
  }

  /** 被扇叶等外物击中：打断操控，给一个水平击退和上抛；空中不补跳。 */
  knockback(
    direction: THREE.Vector3,
    speed: number,
    lift: number,
    stunTime = KNOCKBACK_STUN_TIME,
  ): void {
    this.velocity.x = direction.x * speed;
    this.velocity.z = direction.z * speed;
    this.velocity.y = lift;
    this.grounded = false;
    this.coyoteTimer = 0;
    this.jumpBufferTimer = 0;
    this.airJumps = 0;
    this.jumpCutAvailable = false;
    this.stunTimer = stunTime;
    this.squashX = 1.12;
    this.squashY = 0.88;
    this.squashZ = 1.12;
  }

  /** 上升气流：每帧把垂直速度托到至少这个值，但不会压掉跳得更高的速度。 */
  applyUpdraft(liftSpeed: number): void {
    if (this.velocity.y < liftSpeed) {
      this.velocity.y = liftSpeed;
    }
    this.grounded = false;
    this.coyoteTimer = 0;
    this.jumpCutAvailable = false;
  }

  teleport(position: THREE.Vector3, facing = Math.PI): void {
    this.position.copy(position);
    this.velocity.set(0, 0, 0);
    this.grounded = true;
    this.coyoteTimer = COYOTE_TIME;
    this.jumpBufferTimer = 0;
    this.airJumps = 1;
    this.jumpCutAvailable = false;
    this.stunTimer = 0;
    this.facing = facing;
    this.root.rotation.y = facing;
    this.visual.position.set(0, 0, 0);
    this.visual.rotation.set(0, 0, 0);
    this.visual.scale.set(0.95, 0.95, 0.95);
    this.legLeft.rotation.x = 0;
    this.legRight.rotation.x = 0;
    this.kneeLeft.rotation.x = 0.04;
    this.kneeRight.rotation.x = 0.04;
    this.armLeft.rotation.set(0, 0, -0.06);
    this.armRight.rotation.set(0, 0, 0.06);
    this.forearmLeft.rotation.x = -0.1;
    this.forearmRight.rotation.x = -0.1;
    this.headGroup.rotation.set(0, 0, 0);
    this.runPhase = 0;
    this.lastStepIndex = 0;
    this.squashX = 1;
    this.squashY = 1;
    this.squashZ = 1;
    this.updateVisuals(
      0,
      {
        jumped: false,
        doubleJumped: false,
        landed: false,
        landingSpeed: 0,
        fell: false,
        footstep: false,
      },
      new THREE.Vector3(),
    );
  }

  private performJump(speed: number, delta: number, jumpHeld: boolean): void {
    // 抵消半隐式积分的首帧高度损失，让跳跃峰值贴近设计身高。
    const ascentGravity = jumpHeld ? GRAVITY_HOLDING : GRAVITY_RELEASED;
    this.velocity.y = speed + ascentGravity * delta * 0.5;
    this.grounded = false;
    this.coyoteTimer = 0;
    this.jumpBufferTimer = 0;
    this.jumpCutAvailable = true;
    this.squashX = 0.88;
    this.squashY = 1.14;
    this.squashZ = 0.88;
  }

  private updateHorizontalVelocity(
    delta: number,
    moveDirection: THREE.Vector3,
    pushVelocity?: THREE.Vector3,
  ): void {
    // 被扫棍推着走时，速度完全跟着棍子走，玩家只能跳起来让脚越过棍子脱身。
    if (pushVelocity) {
      this.velocity.x = pushVelocity.x;
      this.velocity.z = pushVelocity.z;
      return;
    }

    // 击退的硬直期间不减速，让玩家真正被叶片推回去。
    if (this.stunTimer > 0) return;

    const inputAmount = Math.min(1, moveDirection.length());
    let targetX = 0;
    let targetZ = 0;

    if (inputAmount > 0.001) {
      targetX = (moveDirection.x / moveDirection.length()) * MAX_SPEED * inputAmount;
      targetZ = (moveDirection.z / moveDirection.length()) * MAX_SPEED * inputAmount;
    }

    const acceleration = this.grounded
      ? inputAmount > 0.001
        ? GROUND_ACCELERATION
        : 40
      : AIR_ACCELERATION;
    const maxDelta = acceleration * delta;

    this.velocity.x = moveTowards(this.velocity.x, targetX, maxDelta);
    this.velocity.z = moveTowards(this.velocity.z, targetZ, maxDelta);
  }

  private updateFacing(delta: number, moveDirection: THREE.Vector3): void {
    if (moveDirection.lengthSq() < 0.006) return;
    const targetYaw = Math.atan2(moveDirection.x, moveDirection.z);
    const difference = Math.atan2(
      Math.sin(targetYaw - this.facing),
      Math.cos(targetYaw - this.facing),
    );
    this.facing += difference * (1 - Math.exp(-16 * delta));
    this.root.rotation.y = this.facing;
  }

  private moveHorizontally(delta: number, solids: Solid[]): void {
    if (this.velocity.x !== 0) {
      const previousX = this.position.x;
      this.position.x += this.velocity.x * delta;
      for (const solid of solids) {
        if (solid.enabled === false) continue;
        if (
          this.overlapsSolidVertically(solid) &&
          this.circleOverlapsSolid(this.position.x, this.position.z, solid)
        ) {
          this.position.x = previousX;
          this.velocity.x = 0;
          break;
        }
      }
    }

    if (this.velocity.z !== 0) {
      const previousZ = this.position.z;
      this.position.z += this.velocity.z * delta;
      for (const solid of solids) {
        if (solid.enabled === false) continue;
        if (
          this.overlapsSolidVertically(solid) &&
          this.circleOverlapsSolid(this.position.x, this.position.z, solid)
        ) {
          this.position.z = previousZ;
          this.velocity.z = 0;
          break;
        }
      }
    }
  }

  private overlapsSolidVertically(solid: Solid): boolean {
    return (
      this.position.y < solid.top - 0.045 && this.position.y + PLAYER_HEIGHT > solid.bottom + 0.02
    );
  }

  private circleOverlapsSolid(x: number, z: number, solid: Solid): boolean {
    if (solid.circle) {
      const dx = x - solid.circle.x;
      const dz = z - solid.circle.z;
      const reach = PLAYER_RADIUS + solid.circle.radius;
      return dx * dx + dz * dz < reach * reach;
    }
    const closestX = THREE.MathUtils.clamp(x, solid.minX, solid.maxX);
    const closestZ = THREE.MathUtils.clamp(z, solid.minZ, solid.maxZ);
    const dx = x - closestX;
    const dz = z - closestZ;
    return dx * dx + dz * dz < PLAYER_RADIUS * PLAYER_RADIUS;
  }

  /** 水平方向上玩家是否还在一块平台上方，给落地判定用。 */
  private isOverSolid(solid: Solid): boolean {
    if (solid.circle) {
      const dx = this.position.x - solid.circle.x;
      const dz = this.position.z - solid.circle.z;
      const reach = solid.circle.radius + PLATFORM_EDGE_GRACE;
      return dx * dx + dz * dz <= reach * reach;
    }
    return (
      this.position.x > solid.minX - PLATFORM_EDGE_GRACE &&
      this.position.x < solid.maxX + PLATFORM_EDGE_GRACE &&
      this.position.z > solid.minZ - PLATFORM_EDGE_GRACE &&
      this.position.z < solid.maxZ + PLATFORM_EDGE_GRACE
    );
  }

  private findLandingSurface(
    previousY: number,
    nextY: number,
    solids: Solid[],
    island: Island,
  ): number | null {
    let bestTop: number | null = null;

    for (const solid of solids) {
      if (solid.enabled === false) continue;
      if (!this.isOverSolid(solid)) continue;

      if (previousY >= solid.top - PLATFORM_LANDING_TOLERANCE && nextY <= solid.top + 0.02) {
        if (bestTop === null || solid.top > bestTop) {
          bestTop = solid.top;
        }
      }
    }

    const dx = this.position.x - island.x;
    const dz = this.position.z - island.z;
    if (
      Math.hypot(dx, dz) <= island.radius + 0.08 &&
      previousY >= island.top - PLATFORM_LANDING_TOLERANCE &&
      nextY <= island.top + 0.02
    ) {
      if (bestTop === null || island.top > bestTop) {
        bestTop = island.top;
      }
    }

    return bestTop;
  }

  private resolveHeadBump(previousY: number, nextY: number, solids: Solid[]): void {
    const previousHead = previousY + PLAYER_HEIGHT;
    const nextHead = nextY + PLAYER_HEIGHT;
    let bumpBottom: number | null = null;

    for (const solid of solids) {
      if (solid.enabled === false) continue;
      if (!this.circleOverlapsSolid(this.position.x, this.position.z, solid)) continue;
      if (previousHead <= solid.bottom + 0.03 && nextHead >= solid.bottom - 0.01) {
        if (bumpBottom === null || solid.bottom < bumpBottom) {
          bumpBottom = solid.bottom;
        }
      }
    }

    if (bumpBottom !== null) {
      this.position.y = bumpBottom - PLAYER_HEIGHT - 0.002;
      this.velocity.y = Math.min(0, this.velocity.y);
    }
  }

  private updateVisuals(
    delta: number,
    result: PlayerStepResult,
    moveDirection: THREE.Vector3,
  ): void {
    this.idleTime += delta;
    const horizontalSpeed = Math.hypot(this.velocity.x, this.velocity.z);
    const runAmount = THREE.MathUtils.clamp(horizontalSpeed / MAX_SPEED, 0, 1);
    const isMoving = runAmount > 0.045;

    if (this.grounded && isMoving) {
      this.runPhase += delta * (5.4 + horizontalSpeed * 1.45);
    } else if (this.grounded) {
      this.runPhase += delta * 1.2;
    }

    if (result.landed && result.landingSpeed > HARD_LANDING_SPEED) {
      this.runPhase = 0;
    }

    const stepIndex = Math.floor(this.runPhase / Math.PI);
    if (this.grounded && isMoving && runAmount > 0.35 && stepIndex !== this.lastStepIndex) {
      result.footstep = true;
    }
    this.lastStepIndex = stepIndex;

    const blend = 1 - Math.exp(-15 * delta);
    const stride = Math.sin(this.runPhase);
    let legLeftX: number;
    let legRightX: number;
    let kneeLeftX: number;
    let kneeRightX: number;
    let armLeftX: number;
    let armRightX: number;
    let forearmLeftX: number;
    let forearmRightX: number;
    let armLeftZ = 0;
    let armRightZ = 0;
    let bob = 0;
    let sway = 0;
    let tilt = 0;
    let lean = 0.025;
    let headPitch = 0;
    let headRoll = 0;

    if (this.grounded) {
      const liftLeft = Math.max(0, Math.sin(this.runPhase + 0.3));
      const liftRight = Math.max(0, Math.sin(this.runPhase + Math.PI + 0.3));

      // 奔跑循环：大腿前后摆，膝盖在后摆时收起，手臂反相摆动。
      legLeftX = stride * 0.9 * runAmount;
      legRightX = -stride * 0.9 * runAmount;
      kneeLeftX = 0.04 + (0.08 + liftLeft * 1.0) * runAmount;
      kneeRightX = 0.04 + (0.08 + liftRight * 1.0) * runAmount;
      armLeftX = -stride * 1.0 * runAmount;
      armRightX = stride * 1.0 * runAmount;
      forearmLeftX = -0.1 - 0.95 * runAmount;
      forearmRightX = -0.1 - 0.95 * runAmount;
      armLeftZ = -0.06 - 0.05 * runAmount;
      armRightZ = 0.06 + 0.05 * runAmount;
      bob = isMoving ? Math.abs(stride) * 0.085 * runAmount : Math.sin(this.idleTime * 2.1) * 0.009;
      sway = stride * 0.035 * runAmount;
      tilt = -stride * 0.025 * runAmount;
      lean = 0.025 + 0.18 * runAmount;
      headPitch = -lean * 0.7;
      headRoll = isMoving ? Math.sin(this.runPhase + Math.PI / 2) * 0.045 * runAmount : 0;
    } else {
      const rising = this.velocity.y > 0;
      legLeftX = rising ? -0.52 : -0.18;
      legRightX = rising ? 0.26 : 0.34;
      kneeLeftX = rising ? 0.55 : 0.38;
      kneeRightX = rising ? 0.95 : 0.62;
      armLeftX = rising ? -0.28 : -0.12;
      armRightX = rising ? -0.28 : -0.12;
      forearmLeftX = -0.4;
      forearmRightX = -0.4;
      armLeftZ = rising ? -0.58 : -0.42;
      armRightZ = rising ? 0.58 : 0.42;
      bob = 0.015;
      lean = 0.03 + runAmount * 0.04;
      headPitch = -lean * 0.5;
    }

    this.legLeft.rotation.x = THREE.MathUtils.lerp(this.legLeft.rotation.x, legLeftX, blend);
    this.legRight.rotation.x = THREE.MathUtils.lerp(this.legRight.rotation.x, legRightX, blend);
    this.kneeLeft.rotation.x = THREE.MathUtils.lerp(this.kneeLeft.rotation.x, kneeLeftX, blend);
    this.kneeRight.rotation.x = THREE.MathUtils.lerp(this.kneeRight.rotation.x, kneeRightX, blend);
    this.armLeft.rotation.x = THREE.MathUtils.lerp(this.armLeft.rotation.x, armLeftX, blend);
    this.armRight.rotation.x = THREE.MathUtils.lerp(this.armRight.rotation.x, armRightX, blend);
    this.forearmLeft.rotation.x = THREE.MathUtils.lerp(
      this.forearmLeft.rotation.x,
      forearmLeftX,
      blend,
    );
    this.forearmRight.rotation.x = THREE.MathUtils.lerp(
      this.forearmRight.rotation.x,
      forearmRightX,
      blend,
    );
    this.armLeft.rotation.z = THREE.MathUtils.lerp(this.armLeft.rotation.z, armLeftZ, blend);
    this.armRight.rotation.z = THREE.MathUtils.lerp(this.armRight.rotation.z, armRightZ, blend);

    const turnLean = THREE.MathUtils.clamp(
      (this.root.rotation.y - Math.atan2(moveDirection.x, moveDirection.z)) * 0.05,
      -0.05,
      0.05,
    );
    this.headGroup.rotation.y = Math.sin(this.idleTime * 1.25) * 0.022 + turnLean;
    this.headGroup.rotation.x = THREE.MathUtils.lerp(this.headGroup.rotation.x, headPitch, blend);
    this.headGroup.rotation.z = THREE.MathUtils.lerp(this.headGroup.rotation.z, headRoll, blend);

    this.visual.rotation.x = THREE.MathUtils.lerp(this.visual.rotation.x, lean, blend);
    this.visual.rotation.z = THREE.MathUtils.lerp(this.visual.rotation.z, tilt, blend);
    this.visual.position.x = THREE.MathUtils.lerp(this.visual.position.x, sway, blend);
    this.visual.position.y = THREE.MathUtils.lerp(this.visual.position.y, bob, blend);

    this.squashX = THREE.MathUtils.lerp(this.squashX, 1, 1 - Math.exp(-9 * delta));
    this.squashY = THREE.MathUtils.lerp(this.squashY, 1, 1 - Math.exp(-10 * delta));
    this.squashZ = THREE.MathUtils.lerp(this.squashZ, 1, 1 - Math.exp(-9 * delta));
    this.visual.scale.set(this.squashX * 0.95, this.squashY * 0.95, this.squashZ * 0.95);

    const flutter = Math.sin(this.idleTime * (7.2 + runAmount * 4.5)) * 0.04;
    for (let i = 0; i < this.scarfTails.length; i += 1) {
      const tail = this.scarfTails[i];
      const lift = this.grounded ? 0.18 + runAmount * 0.68 : 0.72;
      const wave =
        flutter * (i + 1) + Math.sin(this.idleTime * (5.6 + runAmount * 3) + i * 0.7) * 0.045;
      tail.rotation.x = THREE.MathUtils.lerp(tail.rotation.x, lift + wave, blend);
      tail.rotation.z = THREE.MathUtils.lerp(
        tail.rotation.z,
        Math.sin(this.idleTime * 3.8 + i * 0.9) * 0.08,
        blend,
      );
    }
  }

  private buildModel(): void {
    const orange = new THREE.MeshStandardMaterial({
      color: 0xff8a4b,
      roughness: 0.63,
      metalness: 0.02,
    });
    const cream = new THREE.MeshStandardMaterial({
      color: 0xfff0cf,
      roughness: 0.7,
      metalness: 0.01,
    });
    const deepBlue = new THREE.MeshStandardMaterial({
      color: 0x243b52,
      roughness: 0.68,
    });
    const teal = new THREE.MeshStandardMaterial({
      color: 0x2bc8b6,
      roughness: 0.58,
    });
    const visorMaterial = new THREE.MeshStandardMaterial({
      color: 0x113441,
      roughness: 0.18,
      metalness: 0.55,
      emissive: 0x062c35,
      emissiveIntensity: 0.55,
    });
    const eyeMaterial = new THREE.MeshStandardMaterial({
      color: 0xc8fff3,
      emissive: 0x62ffe0,
      emissiveIntensity: 2.4,
      roughness: 0.2,
    });
    const gold = new THREE.MeshStandardMaterial({
      color: 0xffcf5b,
      roughness: 0.4,
      metalness: 0.25,
      emissive: 0xcf7f18,
      emissiveIntensity: 0.2,
    });
    const soleMaterial = new THREE.MeshStandardMaterial({
      color: 0x1c3142,
      roughness: 0.85,
    });

    const torso = new THREE.Mesh(new RoundedBoxGeometry(0.56, 0.58, 0.38, 3, 0.13), orange);
    torso.position.y = 0.98;
    this.visual.add(torso);

    const belt = new THREE.Mesh(new RoundedBoxGeometry(0.58, 0.1, 0.4, 2, 0.035), deepBlue);
    belt.position.y = 0.69;
    this.visual.add(belt);

    const chestPanel = new THREE.Mesh(new RoundedBoxGeometry(0.3, 0.18, 0.055, 2, 0.035), cream);
    chestPanel.position.set(0, 1.0, 0.205);
    this.visual.add(chestPanel);

    const chestButton = new THREE.Mesh(new THREE.CylinderGeometry(0.035, 0.035, 0.025, 12), teal);
    chestButton.rotation.x = Math.PI / 2;
    chestButton.position.set(0.08, 1.0, 0.238);
    this.visual.add(chestButton);

    const chestButtonTwo = new THREE.Mesh(
      new THREE.CylinderGeometry(0.025, 0.025, 0.025, 10),
      gold,
    );
    chestButtonTwo.rotation.x = Math.PI / 2;
    chestButtonTwo.position.set(-0.055, 1.005, 0.238);
    this.visual.add(chestButtonTwo);

    const backpack = new THREE.Mesh(new RoundedBoxGeometry(0.4, 0.44, 0.19, 3, 0.08), teal);
    backpack.position.set(0, 1.01, -0.273);
    this.visual.add(backpack);

    const backpackPanel = new THREE.Mesh(new RoundedBoxGeometry(0.28, 0.2, 0.07, 2, 0.03), cream);
    backpackPanel.position.set(0, 1.0, -0.385);
    this.visual.add(backpackPanel);

    this.buildHead(cream, visorMaterial, eyeMaterial, orange, gold, teal);
    this.buildArms(orange, cream, teal);
    this.buildLegs(deepBlue, cream, soleMaterial);
    this.buildScarf(teal);

    this.visual.traverse((object) => {
      if (object instanceof THREE.Mesh) {
        object.castShadow = true;
        object.receiveShadow = true;
      }
    });
    this.visual.scale.setScalar(0.95);
  }

  private buildHead(
    cream: THREE.MeshStandardMaterial,
    visor: THREE.MeshStandardMaterial,
    eyes: THREE.MeshStandardMaterial,
    orange: THREE.MeshStandardMaterial,
    gold: THREE.MeshStandardMaterial,
    teal: THREE.MeshStandardMaterial,
  ): void {
    this.headGroup.position.y = 1.47;
    this.visual.add(this.headGroup);

    const head = new THREE.Mesh(new THREE.SphereGeometry(0.29, 24, 18), cream);
    head.scale.set(1, 0.96, 0.96);
    this.headGroup.add(head);

    const visorMesh = new THREE.Mesh(new RoundedBoxGeometry(0.42, 0.2, 0.1, 3, 0.06), visor);
    visorMesh.position.set(0, 0.015, 0.235);
    this.headGroup.add(visorMesh);

    const eyeGeometry = new RoundedBoxGeometry(0.055, 0.082, 0.022, 2, 0.02);
    const eyeLeft = new THREE.Mesh(eyeGeometry, eyes);
    eyeLeft.position.set(-0.083, 0.02, 0.293);
    this.headGroup.add(eyeLeft);

    const eyeRight = new THREE.Mesh(eyeGeometry, eyes);
    eyeRight.position.set(0.083, 0.02, 0.293);
    this.headGroup.add(eyeRight);

    const headBand = new THREE.Mesh(new THREE.TorusGeometry(0.286, 0.026, 8, 32), orange);
    headBand.rotation.x = Math.PI / 2;
    headBand.position.y = 0.055;
    headBand.scale.z = 0.96;
    this.headGroup.add(headBand);

    const earGeometry = new THREE.CylinderGeometry(0.088, 0.088, 0.055, 18);
    const earLeft = new THREE.Mesh(earGeometry, orange);
    earLeft.rotation.z = Math.PI / 2;
    earLeft.position.set(-0.292, 0, 0);
    this.headGroup.add(earLeft);

    const earRight = new THREE.Mesh(earGeometry, orange);
    earRight.rotation.z = Math.PI / 2;
    earRight.position.set(0.292, 0, 0);
    this.headGroup.add(earRight);

    const antennaStem = new THREE.Mesh(new THREE.CylinderGeometry(0.012, 0.016, 0.21, 7), gold);
    antennaStem.position.set(0.13, 0.39, 0);
    antennaStem.rotation.z = -0.16;
    this.headGroup.add(antennaStem);

    const antennaTip = new THREE.Mesh(new THREE.IcosahedronGeometry(0.052, 1), gold);
    antennaTip.position.set(0.145, 0.495, 0);
    this.headGroup.add(antennaTip);

    const cheekGeometry = new THREE.SphereGeometry(0.035, 10, 8);
    const cheekMaterial = new THREE.MeshStandardMaterial({ color: 0xffb36b, roughness: 0.8 });
    const cheekLeft = new THREE.Mesh(cheekGeometry, cheekMaterial);
    cheekLeft.position.set(-0.232, -0.085, 0.17);
    cheekLeft.scale.z = 0.45;
    this.headGroup.add(cheekLeft);

    const cheekRight = new THREE.Mesh(cheekGeometry, cheekMaterial);
    cheekRight.position.set(0.232, -0.085, 0.17);
    cheekRight.scale.z = 0.45;
    this.headGroup.add(cheekRight);

    const neck = new THREE.Mesh(new THREE.CylinderGeometry(0.095, 0.105, 0.12, 12), teal);
    neck.position.y = 0.27;
    this.visual.add(neck);
  }

  private buildArms(
    orange: THREE.MeshStandardMaterial,
    cream: THREE.MeshStandardMaterial,
    teal: THREE.MeshStandardMaterial,
  ): void {
    const upperArmGeometry = new RoundedBoxGeometry(0.145, 0.26, 0.17, 3, 0.062);
    const forearmGeometry = new RoundedBoxGeometry(0.125, 0.18, 0.15, 3, 0.055);
    const handGeometry = new THREE.SphereGeometry(0.084, 14, 10);
    const shoulderGeometry = new THREE.SphereGeometry(0.12, 14, 10);
    const elbowGeometry = new THREE.SphereGeometry(0.068, 12, 9);
    const cuffGeometry = new THREE.CylinderGeometry(0.066, 0.066, 0.065, 12);

    this.armLeft.position.set(-0.345, 1.14, 0);
    this.armRight.position.set(0.345, 1.14, 0);
    this.visual.add(this.armLeft);
    this.visual.add(this.armRight);

    this.forearmLeft.position.y = -0.25;
    this.forearmRight.position.y = -0.25;
    this.armLeft.add(this.forearmLeft);
    this.armRight.add(this.forearmRight);

    const upperLeft = new THREE.Mesh(upperArmGeometry, orange);
    upperLeft.position.y = -0.13;
    this.armLeft.add(upperLeft);
    const upperRight = new THREE.Mesh(upperArmGeometry, orange);
    upperRight.position.y = -0.13;
    this.armRight.add(upperRight);

    const shoulderLeft = new THREE.Mesh(shoulderGeometry, cream);
    shoulderLeft.position.y = -0.005;
    this.armLeft.add(shoulderLeft);
    const shoulderRight = new THREE.Mesh(shoulderGeometry, cream);
    shoulderRight.position.y = -0.005;
    this.armRight.add(shoulderRight);

    const elbowLeft = new THREE.Mesh(elbowGeometry, orange);
    this.armLeft.add(elbowLeft);
    const elbowRight = new THREE.Mesh(elbowGeometry, orange);
    this.armRight.add(elbowRight);

    const forearmLeftMesh = new THREE.Mesh(forearmGeometry, orange);
    forearmLeftMesh.position.y = -0.09;
    this.forearmLeft.add(forearmLeftMesh);
    const forearmRightMesh = new THREE.Mesh(forearmGeometry, orange);
    forearmRightMesh.position.y = -0.09;
    this.forearmRight.add(forearmRightMesh);

    const cuffLeft = new THREE.Mesh(cuffGeometry, teal);
    cuffLeft.position.y = -0.17;
    this.forearmLeft.add(cuffLeft);
    const cuffRight = new THREE.Mesh(cuffGeometry, teal);
    cuffRight.position.y = -0.17;
    this.forearmRight.add(cuffRight);

    const handLeft = new THREE.Mesh(handGeometry, cream);
    handLeft.position.y = -0.215;
    this.forearmLeft.add(handLeft);
    const handRight = new THREE.Mesh(handGeometry, cream);
    handRight.position.y = -0.215;
    this.forearmRight.add(handRight);
  }

  private buildLegs(
    deepBlue: THREE.MeshStandardMaterial,
    cream: THREE.MeshStandardMaterial,
    soleMaterial: THREE.MeshStandardMaterial,
  ): void {
    const thighGeometry = new RoundedBoxGeometry(0.17, 0.38, 0.2, 3, 0.072);
    const shinGeometry = new RoundedBoxGeometry(0.155, 0.22, 0.18, 3, 0.06);
    const bootGeometry = new RoundedBoxGeometry(0.23, 0.16, 0.33, 3, 0.07);
    const soleGeometry = new RoundedBoxGeometry(0.235, 0.05, 0.335, 2, 0.022);
    const kneeGeometry = new THREE.SphereGeometry(0.082, 12, 9);

    this.legLeft.position.set(-0.16, 0.75, 0);
    this.legRight.position.set(0.16, 0.75, 0);
    this.visual.add(this.legLeft);
    this.visual.add(this.legRight);

    this.kneeLeft.position.y = -0.37;
    this.kneeRight.position.y = -0.37;
    this.legLeft.add(this.kneeLeft);
    this.legRight.add(this.kneeRight);

    const thighLeft = new THREE.Mesh(thighGeometry, deepBlue);
    thighLeft.position.y = -0.19;
    this.legLeft.add(thighLeft);
    const thighRight = new THREE.Mesh(thighGeometry, deepBlue);
    thighRight.position.y = -0.19;
    this.legRight.add(thighRight);

    const kneeLeftJoint = new THREE.Mesh(kneeGeometry, deepBlue);
    this.legLeft.add(kneeLeftJoint);
    const kneeRightJoint = new THREE.Mesh(kneeGeometry, deepBlue);
    this.legRight.add(kneeRightJoint);

    const shinLeft = new THREE.Mesh(shinGeometry, deepBlue);
    shinLeft.position.y = -0.11;
    this.kneeLeft.add(shinLeft);
    const shinRight = new THREE.Mesh(shinGeometry, deepBlue);
    shinRight.position.y = -0.11;
    this.kneeRight.add(shinRight);

    const bootLeft = new THREE.Mesh(bootGeometry, cream);
    bootLeft.position.set(0, -0.26, 0.05);
    this.kneeLeft.add(bootLeft);
    const bootRight = new THREE.Mesh(bootGeometry, cream);
    bootRight.position.set(0, -0.26, 0.05);
    this.kneeRight.add(bootRight);

    const soleLeft = new THREE.Mesh(soleGeometry, soleMaterial);
    soleLeft.position.set(0, -0.345, 0.05);
    this.kneeLeft.add(soleLeft);
    const soleRight = new THREE.Mesh(soleGeometry, soleMaterial);
    soleRight.position.set(0, -0.345, 0.05);
    this.kneeRight.add(soleRight);

    const ankleGeometry = new THREE.CylinderGeometry(0.075, 0.075, 0.065, 10);
    const ankleLeft = new THREE.Mesh(ankleGeometry, cream);
    ankleLeft.position.y = -0.19;
    this.kneeLeft.add(ankleLeft);
    const ankleRight = new THREE.Mesh(ankleGeometry, cream);
    ankleRight.position.y = -0.19;
    this.kneeRight.add(ankleRight);
  }

  private buildScarf(teal: THREE.MeshStandardMaterial): void {
    const scarfKnot = new THREE.Mesh(new RoundedBoxGeometry(0.34, 0.105, 0.33, 2, 0.04), teal);
    scarfKnot.position.y = 1.275;
    this.visual.add(scarfKnot);

    const tailSettings = [
      { width: 0.17, length: 0.34, x: -0.055, z: -0.02 },
      { width: 0.13, length: 0.27, x: 0.075, z: 0.015 },
    ];

    for (const setting of tailSettings) {
      const pivot = new THREE.Group();
      pivot.position.set(setting.x, 1.235, -0.19);
      pivot.rotation.x = 0.28;
      const tail = new THREE.Mesh(
        new RoundedBoxGeometry(setting.width, setting.length, 0.045, 2, 0.018),
        teal,
      );
      tail.position.set(0, -setting.length / 2, setting.z);
      pivot.add(tail);
      this.visual.add(pivot);
      this.scarfTails.push(pivot);
    }
  }
}

function moveTowards(current: number, target: number, maxDelta: number): number {
  if (Math.abs(target - current) <= maxDelta) return target;
  return current + Math.sign(target - current) * maxDelta;
}
