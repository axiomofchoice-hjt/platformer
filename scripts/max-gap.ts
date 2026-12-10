/**
 * 平坑最大宽度计算器
 *
 * 直接驱动 src/game/Player.ts 里的真实物理，改完跳跃参数重跑就行：
 *
 *   npm run max-gap              # 按 60 fps 算
 *   npm run max-gap -- --fps=30  # 手机掉帧时大概是这个值
 *
 * 假设：起跳平台和落地平台同高、坑是平的、玩家满摇杆 + 按住跳跃键、
 * 只算「一段跳 + 二段跳」这一套动作，不借其他平台。
 */

import * as THREE from 'three';
import { Player, PLAYER_HEIGHT } from '../src/game/Player.ts';
import type { Island, Solid } from '../src/game/World.ts';

const TOP = 0;
const THICKNESS = 1.3;

// 与 Player.findLandingSurface 的判定保持一致：中心超出边缘 0.18 m 内还站得住，
// 比台面低 0.07 m 以内也还能落上去。改那边记得同步这里。
const EDGE_MARGIN = 0.18;
const LAND_TOLERANCE = 0.07;

const START_X = -12;

interface Flight {
  /** 由轨迹推出来的最大平坑宽度；-1 表示这一跳压根没回到台面高度 */
  gap: number;
  /** 走到最远落点之前的最低点（相对台面），也就是坑至少要有多深 */
  dip: number;
  landed: boolean;
  /** 起跳那一帧触发的是不是一段跳（而不是二段跳） */
  firstJump: boolean;
}

function box(minX: number, maxX: number): Solid {
  return {
    minX,
    maxX,
    minZ: -40,
    maxZ: 40,
    top: TOP,
    bottom: TOP - THICKNESS,
    mesh: null as unknown as THREE.Mesh,
  };
}

const island: Island = { x: 0, z: -999, radius: 0.0001, top: TOP };
const move = new THREE.Vector3(1, 0, 0);

class Simulator {
  readonly player = new Player();
  readonly dt: number;

  constructor(dt: number) {
    this.dt = dt;
  }

  /**
   * 从起跳平台边缘跑出去，离地后第 d1 帧起跳、再过 d2 帧二段跳。
   * landingGap 为 null 时只观察轨迹；否则放一块从 landingGap 开始的落地平台。
   */
  fly(d1: number, d2: number, landingGap: number | null): Flight {
    const { dt, player } = this;
    player.teleport(new THREE.Vector3(START_X, TOP, 0), Math.PI / 2);

    const solids: Solid[] = [box(-100, 0)];
    if (landingGap !== null) solids.push(box(landingGap, landingGap + 400));

    let airFrame = -1;
    let jumpFrame = -1;
    let held = false;
    let firstJump = false;
    let lowest = TOP;
    let gap = -1;
    let dip = 0;
    let landed = false;

    const limit = Math.round(6 / dt);
    for (let i = 0; i < limit; i++) {
      if (airFrame < 0 && !player.isGrounded) airFrame = i;

      let pressed = false;
      if (airFrame >= 0) {
        if (jumpFrame < 0 && i - airFrame === d1) {
          pressed = true;
          jumpFrame = i;
          held = true;
        } else if (jumpFrame >= 0 && i - jumpFrame === d2) {
          pressed = true;
        }
      }

      const previousY = player.position.y;
      const result = player.update(dt, move, pressed, held, solids, island);
      const { x, y } = player.position;
      lowest = Math.min(lowest, y);
      if (jumpFrame === i) firstJump = result.jumped;

      if (landingGap !== null) {
        if (result.landed && x > landingGap - EDGE_MARGIN) {
          landed = true;
          break;
        }
      } else if (
        jumpFrame >= 0 &&
        i - jumpFrame > 2 &&
        x > 1 &&
        previousY >= TOP - LAND_TOLERANCE &&
        y <= TOP + 0.02
      ) {
        // 落地平台上，只要中心还在边缘外 0.18 m 以内就能踩上去。
        const candidate = x + EDGE_MARGIN;
        if (candidate > gap) {
          gap = candidate;
          dip = Math.max(0, -lowest);
        }
      }

      if (result.fell) break;
    }

    return { gap, dip, landed, firstJump };
  }

  /** 离地后最晚第几帧起跳还算一段跳（土狼窗口的实测值） */
  coyoteWindow(): number {
    let last = -1;
    for (let d1 = 0; d1 <= Math.round(1.2 / this.dt); d1++) {
      if (this.fly(d1, 0, null).firstJump) last = d1;
      else if (last >= 0) break;
    }
    return last < 0 ? 0 : last * this.dt;
  }
}

function argNumber(name: string, fallback: number): number {
  const args = process.argv.slice(2);
  for (let i = 0; i < args.length; i++) {
    if (args[i] === `--${name}` && i + 1 < args.length) return Number(args[i + 1]);
    if (args[i].startsWith(`--${name}=`)) return Number(args[i].slice(name.length + 3));
  }
  return fallback;
}

const fps = Math.max(10, Math.round(argNumber('fps', 60)));
const sim = new Simulator(1 / fps);

// 先粗扫（1/30 秒一步），再在最优点附近逐帧细化。
const maxD1 = Math.round(0.9 * fps);
const maxD2 = Math.round(1.5 * fps);
const coarse = Math.max(1, Math.round(fps / 30));

let best = { gap: -1, d1: 0, d2: 0, dip: 0 };
for (let d1 = 0; d1 <= maxD1; d1 += coarse) {
  for (let d2 = 0; d2 <= maxD2; d2 += coarse) {
    const flight = sim.fly(d1, d2, null);
    if (flight.gap > best.gap) best = { ...flight, d1, d2 };
  }
}
for (let d1 = Math.max(0, best.d1 - coarse); d1 <= best.d1 + coarse; d1++) {
  for (let d2 = Math.max(0, best.d2 - coarse); d2 <= best.d2 + coarse; d2++) {
    const flight = sim.fly(d1, d2, null);
    if (flight.gap > best.gap) best = { ...flight, d1, d2 };
  }
}

// 用真的落地平台复核一遍：二分出这块平台最远能摆到哪。
let verified = best.gap;
if (best.gap > 0) {
  let lo = Math.max(0, best.gap - 0.8);
  let hi = best.gap + 0.8;
  if (sim.fly(best.d1, best.d2, lo).landed) {
    for (let i = 0; i < 18; i++) {
      const mid = (lo + hi) / 2;
      if (sim.fly(best.d1, best.d2, mid).landed) lo = mid;
      else hi = mid;
    }
    verified = lo;
  }
}

const gap = Math.max(best.gap, verified);
const bestD1 = best.d1 / fps;
const bestD2 = best.d2 / fps;
const earlyJump = sim.fly(0, best.d2, null).gap;

console.log('');
console.log('平坑最大宽度（物理参数取自 src/game/Player.ts）');
console.log('');
console.log(`  采样        1/${fps} s   身高 ${PLAYER_HEIGHT.toFixed(2)} m   同高平坑`);
console.log(`  土狼窗口    实测 ${sim.coyoteWindow().toFixed(2)} s`);
console.log('');
console.log(`  最宽可过坑  ${gap.toFixed(2)} m（${(gap / PLAYER_HEIGHT).toFixed(1)} 个身高）`);
console.log(`    一段跳    离地后 ${bestD1.toFixed(2)} s`);
console.log(`    二段跳    一段跳后 ${bestD2.toFixed(2)} s`);
console.log(`    最低点    台面下 ${best.dip.toFixed(2)} m（坑底至少要比这深）`);
console.log('');
console.log(`  边缘直接起跳（不用土狼）  ${earlyJump.toFixed(2)} m`);
console.log('');
const curve: string[] = [];
for (const at of [0.2, 0.4, 0.6, 0.8]) {
  curve.push(`${at.toFixed(1)}s ${sim.fly(best.d1, Math.round(at * fps), null).gap.toFixed(1)}m`);
}
console.log(`  二段跳时机越晚越远（一段跳取 ${bestD1.toFixed(2)} s）：`);
console.log(`    ${curve.join('   ')}   最优 ${gap.toFixed(1)}m`);
console.log('');
