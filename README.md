# WSL 无头 Godot 开发工作流

已验证：**Godot 4.7.1 在 WSL2 (Fedora) 中无头开发 3D 游戏，并成功导出到 Windows 运行。**

## 当前项目：3D 第一人称机关解谜 platformer（v0.2.14）

- 操作：**WASD 行走，鼠标转视角，空格跳跃，按住左键抓球**；屏幕中心有十字准星；静态地形 + 绿色弹跳方块 + 可抓取的球
- 主场景：`scenes/levels/chamber_01.tscn`
- 游戏设计文档：`GDD.md`；v0.1 设计详见 `docs/superpowers/specs/2026-08-14-white-chamber-design.md`

## 环境

| 组件 | 位置 |
|---|---|
| Godot 编辑器 (Linux x86_64 4.7.1) | `~/opt/godot-4.7.1/`，符号链接为 `godot` |
| 导出模板 | `~/.local/share/godot/export_templates/4.7.1.stable/` |
| 项目 | `~/workspace/games/platformer/`（WSL 内，git 管理） |

## 常用命令

```bash
make import          # 资源导入（新增/修改资源后必跑）
make test            # 运行 GUT 测试（headless）
make run-frames      # 无头运行 180 帧，验证逻辑与物理
make export-win      # 导出 Windows release 版到 build/
make export-debug-win
```

## 分工约定

- **WSL (headless)**：GDScript 逻辑、单元测试、资源导入、导出构建、CI
- **Windows 编辑器**：场景摆放、材质/光照调参、视觉预览（经 `\\wsl$` 打开项目，或直接打开 `\\wsl$\...\games\platformer\project.godot`）
- **3D 注意事项**：headless 下物理/碰撞/AI/逻辑全部可用；拿不到渲染结果（截图、Viewport 纹理），视觉验证必须在 Windows 侧

## 已验证事项

- [x] GUT headless 单元测试：移动/跳跃/重力/视角限幅/跳高不变量 + 弹跳数学 22/22 通过
- [x] GUT 场景测试：chamber_01 地形生成/玩家落地/室内光照/高台可站立/玻璃透明度 5/5，弹跳方块（玩家/刚体/衰减/关卡集成）10/10，球（抓取/手持/滞后跟随/相位/手持不投影/推动/分层/尺寸）27/27，准星（居中/对称/留空/缩放/对比度）8/8，共 49/49 通过（合计 71/71）
- [x] 无头跑 180 帧无报错
- [ ] 物理插值后的实机平滑度（无头环境拿不到渲染插值，需实机；游戏内按 F3 会把实测值写进 platformer_diag.txt）
- [x] Windows 导出实机：鼠标视角、跳跃、窗口最大化、下落手感验证通过

## 关键命令备忘

```bash
godot --headless --import --path .
godot --headless -s addons/gut/gut_cmdln.gd --path . -gdir=res://test -ginclude_subdirs -gexit
godot --headless --path . --quit-after 180
godot --headless --path . --export-release "Windows Desktop" build/platformer.exe
```

## 已知边界

- 换 Godot 版本时：重装模板到 `export_templates/<version>.stable/`，编辑器 `-e` 打开一次项目重新导入
- Windows 侧首次运行 SmartScreen 可能拦截（未签名），选择"仍要运行"
- 代码签名（可选）：Linux 上用 `osslsigncode` + 证书，环境变量 `GODOT_WINDOWS_CODESIGN_*`
