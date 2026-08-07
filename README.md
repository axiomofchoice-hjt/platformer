# WSL 无头 Godot 开发工作流

已验证：**Godot 4.7.1 在 WSL2 (Fedora) 中无头开发 3D 游戏，并成功导出到 Windows 运行。**

## 环境

| 组件 | 位置 |
|---|---|
| Godot 编辑器 (Linux x86_64 4.7.1) | `~/opt/godot-4.7.1/`，符号链接为 `godot` |
| 导出模板 | `~/.local/share/godot/export_templates/4.7.1.stable/` |
| 项目 | `~/workspace/newproject/`（WSL 内，git 管理） |

## 常用命令

```bash
make import          # 资源导入（新增/修改资源后必跑）
make test            # 运行 GUT 单元测试（headless）
make run-frames      # 无头运行 180 帧，验证逻辑与物理
make export-win      # 导出 Windows release 版到 build/
make export-debug-win
```

## 分工约定

- **WSL (headless)**：GDScript 逻辑、单元测试、资源导入、导出构建、CI
- **Windows 编辑器**：场景摆放、材质/光照调参、视觉预览（经 `\\wsl$` 打开项目，或直接打开 `\\wsl$\...\newproject\project.godot`）
- **3D 注意事项**：headless 下物理/碰撞/AI/逻辑全部可用；拿不到渲染结果（截图、Viewport 纹理），视觉验证必须在 Windows 侧

## 已验证事项

- [x] `godot --headless` 运行场景：重力、碰撞、落地（玩家从 y=2 落下停在 y≈0）
- [x] GUT 9.6.1 无头跑单元测试：3/3 通过
- [x] `--export-release "Windows Desktop"` 导出单文件 exe（PCK 内嵌，106MB）
- [x] 产物在 Windows 10/11 双击运行，窗口正常（标题 "WSL Godot Demo"）

## 关键命令备忘

```bash
godot --headless --import --path .
godot --headless -s addons/gut/gut_cmdln.gd --path . -gdir=res://test -ginclude_subdirs -gexit
godot --headless --path . --quit-after 180
godot --headless --path . --export-release "Windows Desktop" build/game.exe
```

## 已知边界

- 换 Godot 版本时：重装模板到 `export_templates/<version>.stable/`，编辑器 `-e` 打开一次项目重新导入
- Windows 侧首次运行 SmartScreen 可能拦截（未签名），选择"仍要运行"
- 代码签名（可选）：Linux 上用 `osslsigncode` + 证书，环境变量 `GODOT_WINDOWS_CODESIGN_*`
