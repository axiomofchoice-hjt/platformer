# 设计文档：《白盒试炼》（White Chamber，工作名）v0.1

> 日期：2026-08-14
> 类型：3D 第一人称机关解谜游戏（Portal 风）
> 引擎：Godot 4.7.1（GDScript）
> 平台：Windows（PC）
> 状态：设计已确认，待实施

## 1. 背景与愿景

原《三种视角》（Three Views）三模式设计已废弃。本项目转型为**3D 第一人称机关解谜游戏**：玩家在封闭房间中利用机关机制（后续迭代：拾取箱子、压力板、按钮门、激光等）解开谜题通关，风格参考 Portal 的白房间 + 高亮色点缀。

**一句话**：一个白盒试炼场，用机关解开通路。

## 2. 核心支柱

1. **第一人称视角**：标准 FPS 操作（WASD + 鼠标视角 + 跳跃），视角即交互手段（E 键拾取等后续加入）。
2. **机关机制解谜**：核心玩法为按钮/压力板/箱子/门等机制谜题，而非数值成长或叙事。
3. **白盒风格**：白色房间 + 橙色/蓝色高亮色块，低成本高辨识度。
4. **无头工作流**：延续 WSL headless 开发 + GUT 测试 + Windows 实机手感验证的分工。

## 3. 首轮范围（v0.1）

仅交付：**第一人称移动 + 静态地形关卡**，无机关、无终点。

- 移动：WASD 行走（相对相机朝向）、空格跳跃、鼠标视角（捕获光标）。
- 关卡：一个 Portal 风白盒房间，含高低平台、坡道、隔断立柱，纯静态地形。

### 已排除（后续迭代）

- 机关机制：拾取、压力板、按钮门、激光、动态地形
- 终点/通关/重生逻辑
- 收集物、评分、音效、UI（除必要提示）
- 多关卡结构、主菜单

## 4. 文件结构

```
scenes/player.tscn              # CharacterBody3D + 胶囊碰撞 + 子节点 Camera3D（眼高 1.7m）
scenes/levels/chamber_01.tscn   # 挂载地形生成脚本的关卡壳
scripts/player_controller.gd    # 第一人称控制器
scripts/chamber_01.gd           # 关卡：程序化生成地形数据
test/unit/test_player_controller.gd
test/scene/test_chamber_01.gd
```

## 5. 玩家控制器设计

- 节点结构：`CharacterBody3D`（胶囊碰撞体）+ `Camera3D` 子节点（眼高 1.7m）。
- 输入：`_ready()` 时 `Input.mouse_mode = MOUSE_MODE_CAPTURED`；`_unhandled_input` 处理鼠标移动 → 左右转体（yaw）+ 上下转相机（pitch，限幅 ±89°）。
- 物理（`_physics_process`）：重力 + 跳跃 + WASD 相对相机 yaw 的移动 + `move_and_slide()`。
- 参数（@export）：`move_speed=5.0`、`jump_velocity=4.5`、`mouse_sensitivity=0.002`。
- 移动/跳跃数学抽成独立函数，供 GUT headless 单测（headless 下拿不到真实输入，直接调函数验证逻辑）。

## 6. 关卡设计（chamber_01）

- **程序化生成**：`chamber_01.gd` 维护地形数据数组（位置/尺寸/颜色），`_ready()` 时循环创建 `StaticBody3D + BoxMesh + BoxShape3D`。理由：无头工作流可完全测试与调参，Windows 侧仅打开场景查看效果；后续机关（按钮/门）同样参数化，易扩展。
- **房间**：约 20×8×20 大房间，白墙白地。
- **元素**：
  - 高低平台：2~3 组不同高度（0.5m / 1.0m 台阶、≤1.0m 可跳跃登上的高台——跳高约 1.03m）
  - 坡道：1~2 条
  - 隔断立柱：几面矮墙/立柱形成动线
- **配色**：主白 `#F2F2F2`；平台橙色 `#FF9800`、立柱蓝色 `#2196F3` 点缀。

## 7. 测试与验证

- GUT 单元测试：
  - 移动方向相对相机 yaw 的正确性
  - 跳高 ≈ v²/2g（用跳跃初速推算）
  - 重力下落与落地碰撞
- GUT 场景级测试：
  - 地形生成数量与碰撞体存在
- 命令验证：`make test` 全绿、`make run-frames` 180 帧无错、`make export-win` 成功。
- Windows 实机：鼠标手感/视角限幅验证（沿用现有分工约定）。

## 8. 文档与交付

- 重写 `GDD.md`：第一人称解谜新设计 + v0.1 范围 + 后续机关路线图（拾取箱子 → 压力板 → 按钮门 → 激光…）。
- 更新 `README.md`：新操作说明。
- 删除旧横版代码：`scenes/levels/level_side.tscn`、旧 `scenes/player.tscn`、`scripts/player_controller.gd`、`scripts/camera_controller.gd`、`test/unit/test_player_controller.gd`、`test/scene/test_level_side.gd`。

## 9. 里程碑

| # | 里程碑 | 验收 |
|---|---|---|
| M1 | 删除旧代码 + 项目配置清理 | 旧横版文件移除，`make import` 无错，旧测试从 GUT 目录移出 |
| M2 | 第一人称控制器 + 单元测试 | 移动/跳跃/重力测试全绿 |
| M3 | chamber_01 程序化地形 + 场景测试 | 地形生成测试通过，180 帧无错 |
| M4 | Windows 导出 + 实机手感验证 | exe 可玩，鼠标视角/跳跃手感确认 |
| M5 | 手感迭代 + GDD/README 更新 | 用户试玩反馈闭环 |

## 10. 开放问题（后续定）

- [ ] 机关机制的引入顺序与单关容量（v0.2 定）
- [ ] 是否做关卡编辑器式的可视化摆放（当前程序化数组够用）
- [ ] 叙事/主题方向（当前无故事）
- [ ] 音乐音效接入（demo 不做）
