# WSL 无头 Godot 开发工作流

已验证：**Godot 4.7.1 在 WSL2 (Fedora) 中无头开发 3D 游戏，并成功导出到 Windows 运行。**

## 当前项目：3D 第一人称机关解谜 platformer（v0.2.22）

- 操作：**WASD 行走，鼠标转视角，空格跳跃，单击左键拿起球 / 再单击一次放下（不用长按）**；屏幕中心有十字准星；静态地形 + 绿色弹跳方块 + 可抓取的球
- 可抓取提示：准星指着球、且在 2.5m 抓取距离内时球变成同色系的**浅色**；准星移开 / 超出距离 / 被墙挡住 / **球已经在手里** 都不提示
- 开发用键：**F12** 截图（存成 exe 同目录的 `platformer_shot_N.png`）。v0.2.21 之前的 F1~F4 排查键（灯光投影 / 球隐藏 / 5 秒诊断记录 / 自发光档位）已随代码整理删除，需要时从 git 历史取回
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
- [x] GUT 场景测试：chamber_01 地形生成/玩家落地/室内光照/高台可站立/玻璃透明度 5/5，弹跳方块（玩家/刚体/衰减/关卡集成）10/10，球（抓取/单击切换/右下角手持位/精确轮廓/可抓取提亮/放下位置卫生/相机坐标系跟随/手动插值/相位/手持不投影/推动/分层/尺寸）42/42，球外观（自发光抬暗面/不睡眠/提亮取色与不串色）4/4，准星（居中/对称/留空/缩放/对比度）8/8，共 69/69 通过（合计 91/91）
- [x] 无头跑 180 帧无报错
- [x] 代码质量（v0.2.21，行为零变化）：生产脚本 793 → 611 行、全部 GDScript 2347 → 2097 行（含新增的 109 行测试基类）；删掉排查残留（F1~F4 临时键与诊断记录、球脚本的运行期自发光接口、没人调用的 `held_body`/`held_local_offset`），测试把重复搭建代码收进 `test/scene_case.gd` 基类并加了"拿起球/再单击一次放下"夹具，用例 89 → 84 条（合并的两条被其它用例完全覆盖）
- [x] 相机手动插值：`--fixed-fps 144` 探针实测相机每帧位移由"0,0,0,0.0938m"台阶变成平滑推进，且渲染用的相机姿态（`get_camera_transform()`）与节点姿态差值恒为 0.000000m
- [x] 手持球不再被拖出画面：144fps 探针边走边拿球实测离手持点 0.0009m、屏幕每帧位移 0.000px（旧实现是 0.1496m 偏差、视直径 57%→54% 屏高并被底边切掉，见 GDD v0.2.16）
- [x] 手持球在画面里的位置有精确解：v0.2.19 用"过原点的切平面与球面相切"算轮廓（旧算法用"球心夹角 + 角半径"，乐观了 1~2 个百分点屏高），实测球心 (72.7%, 80.7%)、横向 58.7%~94.2% 屏宽、纵向 56.3%~115.1% 屏高；球下沿越出底边 15.1% 屏高是几何必然（半径 0.3m 的球在眼前 0.8m 处角半径 17.2°，垂直半视野 37.5°）——旋钮刻度：`hold_offset.y` 每减 0.02 ≈ 球心往下 1.6% 屏高 + 多切 1.6% 屏高；解析解另有"球面暴力采样"用例对照
- [x] 可抓取提示只在该亮的时候亮（v0.2.22）：准星对准且在 2.5m 内→球变浅色（原色.lightened(0.35)，自发光颜色同步）；准星移开 / 超出距离 / 墙后 / **球在手里** 四种情况都不亮，提亮也不会串到场上另一颗球（材质是每颗球独立副本）
- [x] 放下球不会再"悬空"：低头 85° 放下这一例重复 21 次，修复前 2 次把球困在玩家胶囊体里停在半空，修复后 0 次；全关卡 250 个位置×朝向×俯角的放下扫描 0 悬空（脚本在 `build/.tmp-check/drop_sweep2.tscn`，未入库）
- [ ] 实机复核（无头看不到画面）：跑新包看球在走动/转视角时是否已经贴住画面、手持位置是否合意；有问题按 **F12** 截图发我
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
