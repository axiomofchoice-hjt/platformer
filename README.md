# platformer

手机优先的 3D 第三人称平台跳跃游戏，使用 **TypeScript + Vite + Three.js** 构建。场景是一座漂浮在蓝天中的小岛，沿着方块一路跳向云门，顺手收集散落的星屑。

![platformer 游戏截图](docs/gameplay.png)

## 玩法

- 竖屏打开时会出现「请横过手机」提示，并自动暂停游戏；横屏后继续。
- 左下角虚拟摇杆移动，右下角按钮跳跃（支持二段跳），其余区域按住拖动旋转视角。
- 移动按奔跑速度设计（约 4.8 个身高/秒）；一段跳最高约 1.5 个身高，二段跳再增加 1.2 个身高。
- 奔跑动作包含身体前倾、屈肘摆臂、屈膝收腿、脚下扬尘和随速度变化的围巾拖尾，并会随速度平滑过渡。
- 第三人称镜头拉得更远，平台整体放大、间距拉开，跳跃弧线更长。
- 离开平台 0.15 秒内起跳仍按一段跳处理；另有跳跃缓冲和可变跳跃高度，跌落会回到起点，已收集的星屑会保留。
- 抵达终点云门即可通关，结算本次用时与星屑数量。

## 运行

```bash
npm install
npm run dev
```

打开终端里显示的局域网地址即可在手机上访问。也可以用 `npm run build && npm run preview` 预览生产构建。

### 桌面端

WASD / 方向键移动，空格跳跃，按住鼠标拖动旋转视角。

### 部署

推送到 `master` 会自动构建并发布到 `gh-pages` 分支（见 `.github/workflows/deploy.yml`），站点地址是 <https://axiomofchoice-hjt.github.io/platformer/>。

首次发布前，在仓库 **Settings → Pages** 把 Source 选成 `Deploy from a branch`、分支 `gh-pages` / 根目录即可。构建 `base` 固定为 `/platformer/`，和这个项目站点路径一致。

`npm run dev` 默认走根路径 `/`，本地照常访问。想按根路径预览生产构建，加一个环境变量：

```bash
BASE_PATH=/ npm run build && npm run preview
```

## 手机适配

- 横屏检测 + 旋转提示，并尝试在用户点击后进入全屏、锁定横屏（浏览器支持时）。
- 横屏但未全屏时，开始页会显示「全屏」按钮；点击只进入全屏，不会开始游戏。
- 支持多点触摸：左手摇杆、右手跳跃、第三根手指转视角互不干扰。
- 适配刘海屏安全区，锁定页面滚动和手势缩放。
- 页面切到后台会自动暂停。

## 项目结构

```text
src/
  main.ts            入口
  style.css          界面与触屏控件样式
  game/
    Game.ts          游戏循环、状态机、HUD 与输入协调
    World.ts         天空、浮岛、方块路线、星屑与终点
    Player.ts        角色模型、移动/跳跃物理与动画
    Input.ts         触屏摇杆、跳跃键、相机拖动、键盘
    CameraRig.ts     第三人称跟随相机与遮挡处理
    Effects.ts       跳跃/落地/收集粒子
```

## 调参

移动和跳跃参数都在 `src/game/Player.ts` 顶部的常量里（速度、重力、跳跃高度、土狼时间、二段跳）。改完不用进游戏试，直接跑：

```bash
npm run max-gap              # 按 60 fps 算
npm run max-gap -- --fps=30  # 手机掉帧时
```

脚本（`scripts/max-gap.ts`）会调用真实的 `Player` 物理，算出玩家能跨过的最宽平坑、对应的起跳与二段跳时机，以及坑至少要有多深。需要 Node 22.6+。

## 性能开关

访问地址后追加 `?low` 可关闭实时阴影，适合配置较低的手机：

```text
http://<你的地址>/?low
```

## 截图

| 开始界面 | 竖屏提示 |
| --- | --- |
| ![开始界面](docs/start.png) | ![竖屏提示](docs/portrait.png) |

| 通关结算 |
| --- |
| ![通关结算](docs/victory.png) |

### 奔跑动作

8 帧奔跑循环（侧面）：

![奔跑循环](docs/run-cycle.png)
