import type { UpdraftSpec } from './Updraft';
import type { WindmillSpec } from './Windmill';
import type { CrumbleSpec } from './Crumble';
import type { RotorSpec } from './Rotor';
import type { SweeperSpec } from './Sweeper';

export interface PlatformSpec {
  x: number;
  z: number;
  top: number;
  width: number;
  depth: number;
  thickness: number;
  final?: boolean;
}

export interface CheckpointSpec {
  x: number;
  y: number;
  z: number;
}

export interface IslandSpec {
  x: number;
  z: number;
  radius: number;
  top: number;
}

export interface LevelSpec {
  /** 关卡名，显示在暂停、结算和开场提示里。 */
  name: string;
  /** 进入关卡时的一次性提示。 */
  hint?: string;
  spawn: { x: number; y: number; z: number };
  island: IslandSpec | null;
  platforms: PlatformSpec[];
  checkpoints: CheckpointSpec[];
  /** 终点平台，通常也在 platforms 里，带 final 标记。 */
  goal: PlatformSpec;
  windmills: WindmillSpec[];
  updrafts: UpdraftSpec[];
  crumble: CrumbleSpec[];
  rotors: RotorSpec[];
  sweepers: SweeperSpec[];
}

// 平台整体放大，跳跃间距按「奔跑 + 3 身高一段跳」重新排布。
const ROUTE_1: PlatformSpec[] = [
  { x: 0, z: -15.8, top: 1.3, width: 5.6, depth: 5.6, thickness: 1.3 },
  { x: -10.2, z: -25.8, top: 2.6, width: 5.0, depth: 5.0, thickness: 1.3 },
  { x: 1.4, z: -35.0, top: 3.9, width: 5.2, depth: 5.2, thickness: 1.3 },
  { x: -9.4, z: -45.0, top: 5.0, width: 4.8, depth: 4.8, thickness: 1.3 },
  { x: 2.2, z: -54.0, top: 5.9, width: 5.8, depth: 5.8, thickness: 1.4 },
  { x: 13.6, z: -55.6, top: 5.2, width: 4.6, depth: 4.6, thickness: 1.3 },
  { x: 3.8, z: -67.0, top: 6.3, width: 7.0, depth: 7.0, thickness: 1.6, final: true },
];

// 起点岛左边 13.5 m 的试跳平台：岛边缘 (-8.8) 到平台边缘 (-22.3)，和岛同高。
const TEST_PLATFORM: PlatformSpec = {
  x: -24.8,
  z: 0,
  top: 0,
  width: 5.0,
  depth: 5.0,
  thickness: 1.4,
};

// 起始岛上朝上吹的风扇：站进风柱会被托着往上飘，风柱到 13.2 米为止。
const UPDRAFT: UpdraftSpec = {
  x: 3.6,
  z: -3.6,
  baseY: 0,
  radius: 2.0,
  height: 13.2,
  liftSpeed: 5.0,
  spinSpeed: 7,
};

// 风扇上方的高台，从下往上三级；风柱顶端比最高的高台再高一点。
const SKY_PLATFORMS: PlatformSpec[] = [
  { x: 7.4, z: -3.0, top: 4.4, width: 3.2, depth: 3.2, thickness: 1.0 },
  { x: 0.2, z: -6.6, top: 8.4, width: 3.4, depth: 3.4, thickness: 1.0 },
  { x: 2.0, z: 0.8, top: 12.4, width: 3.6, depth: 3.6, thickness: 1.0 },
];

// 风车浮在第 4、5 块平台之间的空中，叶片平面横在跳向下一块平台的必经之路上。
// 玩家站在第 4 块平台边上等空档，再起跳穿过叶片。
const WINDMILLS: WindmillSpec[] = [
  {
    x: -5.87,
    z: -52.69,
    baseY: -4.0,
    // 叶片平面法线对准两块平台之间的跳跃方向，玩家会正面穿过这个平面。
    yaw: 2.101,
    hubHeight: 11.0,
    radius: 7.4,
    bladeCount: 3,
    angularSpeed: 0.7,
    phase: 0.35,
    floating: true,
  },
];

const LEVEL_1: LevelSpec = {
  name: '风车岛',
  spawn: { x: 0, y: 0.02, z: 3.2 },
  island: { x: 0, z: 0, radius: 8.8, top: 0 },
  platforms: [...ROUTE_1, TEST_PLATFORM, ...SKY_PLATFORMS],
  checkpoints: [
    { x: 1.4, y: 3.9, z: -35.0 },
    { x: 2.2, y: 5.9, z: -54.0 },
  ],
  goal: ROUTE_1[ROUTE_1.length - 1],
  windmills: WINDMILLS,
  updrafts: [UPDRAFT],
  crumble: [],
  rotors: [],
  sweepers: [],
};

// 第二关「脆岛」：一条抬高的石桥，中间的石块踩上去会裂开、塌下去。
// 第一块单独出现、留给玩家反应时间；中段连续两块，逼着玩家落点后立刻起跳；
// 后段升高并左右错开，最后跳到云门大平台。
const ROUTE_2: PlatformSpec[] = [
  { x: 0, z: 0, top: 0, width: 7.0, depth: 7.0, thickness: 1.4 },
  { x: 0, z: -19.5, top: 0.75, width: 6.0, depth: 6.0, thickness: 1.3 },
  { x: 0, z: -47.0, top: 1.95, width: 6.0, depth: 6.0, thickness: 1.3 },
  { x: 0, z: -78.0, top: 3.15, width: 7.0, depth: 7.0, thickness: 1.6, final: true },
];

const LEVEL_2: LevelSpec = {
  name: '脆岛',
  hint: '脆岛 · 踩上去的石块会塌，别停',
  spawn: { x: 0, y: 0.02, z: 2.6 },
  island: null,
  platforms: ROUTE_2,
  checkpoints: [
    { x: 0, y: 0.75, z: -19.5 },
    { x: 0, y: 1.95, z: -47.0 },
  ],
  goal: ROUTE_2[ROUTE_2.length - 1],
  windmills: [],
  updrafts: [],
  crumble: [
    { x: 0, z: -10.0, top: 0.35, width: 5.0, depth: 5.0, thickness: 1.1, warningTime: 1.6 },
    { x: 0, z: -29.0, top: 1.15, width: 4.6, depth: 4.6, thickness: 1.0, warningTime: 1.1 },
    { x: 0, z: -37.5, top: 1.55, width: 4.6, depth: 4.6, thickness: 1.0, warningTime: 1.1 },
    { x: -3.0, z: -56.5, top: 2.35, width: 4.2, depth: 4.2, thickness: 1.0, warningTime: 1.0 },
    { x: 2.6, z: -65.5, top: 2.75, width: 4.2, depth: 4.2, thickness: 1.0, warningTime: 1.0 },
  ],
  rotors: [],
  sweepers: [],
};

// 第三关「转轮岛」：两组三平台转轮首尾相接，两组都逆时针转。
// 后一组的相位和前一组成半圈差，两组转速相同，等两块圆盘同时转到面对面时跳过去。
// 圆盘轨道半径 8.5 m，两组中心相距 25.5 m，面对面时圆盘边缘之间留 3.1 m。
const ROTORS: RotorSpec[] = [
  {
    x: 0,
    z: -27.5,
    top: 1.0,
    orbitRadius: 8.5,
    platformRadius: 2.7,
    thickness: 0.9,
    platformCount: 3,
    angularSpeed: 0.5,
    startAngle: -Math.PI / 2,
  },
  {
    x: 0,
    z: -53.0,
    top: 1.0,
    orbitRadius: 8.5,
    platformRadius: 2.7,
    thickness: 0.9,
    platformCount: 3,
    angularSpeed: 0.5,
    startAngle: Math.PI / 2,
  },
];

const ROUTE_3: PlatformSpec[] = [
  { x: 0, z: 0, top: 0, width: 7.2, depth: 7.2, thickness: 1.4 },
  // 上转轮前的登盘台：离起点 4.7 m，离第一组转轮最近处 2.6 m。
  { x: 0, z: -11.0, top: 0.55, width: 5.4, depth: 5.4, thickness: 1.2 },
  { x: 0, z: -71.0, top: 1.0, width: 6.5, depth: 6.5, thickness: 1.6, final: true },
];

const LEVEL_3: LevelSpec = {
  name: '转轮岛',
  hint: '转轮岛 · 站上转盘跟着走，看准空档跳到下一组',
  spawn: { x: 0, y: 0.02, z: 2.6 },
  island: null,
  platforms: ROUTE_3,
  checkpoints: [{ x: 0, y: 0.55, z: -11.0 }],
  goal: ROUTE_3[ROUTE_3.length - 1],
  windmills: [],
  updrafts: [],
  crumble: [],
  rotors: ROTORS,
  sweepers: [],
};

// 第四关「扫盘岛」：南边登盘、北边离盘。圆盘中心在 -40.0，半径 23（整个圆盘比最初大一倍），
// 南沿 -17.0 与登盘台隔 3.8 m，北沿 -63.0 与终点台隔 2.0 m。
// 扫棍顺时针（angularSpeed 为负）扫过整块盘面；左侧（-X）封挡墙从立柱一直连到盘边，
// 所以从南到北只能从右边逆时针绕过去。扫棍横跨整条直径、在玩家腰部高度扫过，
// 玩家得跳起来让脚越过它。
const SWEEPERS: SweeperSpec[] = [
  {
    x: 0,
    z: -40.0,
    top: 0.8,
    radius: 23,
    thickness: 1.2,
    angularSpeed: -0.85,
    startAngle: Math.PI,
    barHeight: 0.7,
  },
];

const ROUTE_4: PlatformSpec[] = [
  { x: 0, z: 0, top: 0, width: 7.2, depth: 7.2, thickness: 1.4 },
  { x: 0, z: -10.5, top: 0.35, width: 5.4, depth: 5.4, thickness: 1.2 },
  { x: 0, z: -68.6, top: 0.8, width: 7.2, depth: 7.2, thickness: 1.6, final: true },
];

const LEVEL_4: LevelSpec = {
  name: '扫盘岛',
  hint: '扫盘岛 · 棍子顺时针扫过整盘，左边封死，只能逆时针绕，看准时机跳过棍子',
  spawn: { x: 0, y: 0.02, z: 2.6 },
  island: null,
  platforms: ROUTE_4,
  checkpoints: [{ x: 0, y: 0.35, z: -10.5 }],
  goal: ROUTE_4[ROUTE_4.length - 1],
  windmills: [],
  updrafts: [],
  crumble: [],
  rotors: [],
  sweepers: SWEEPERS,
};

export const LEVELS: LevelSpec[] = [LEVEL_1, LEVEL_2, LEVEL_3, LEVEL_4];
