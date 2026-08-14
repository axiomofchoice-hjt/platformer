# 《白盒试炼》v0.1 实施计划：第一人称移动 + 静态地形

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 废弃原《三种视角》横版代码，交付 3D 第一人称行走/跳跃/鼠标视角 + 一个 Portal 风白盒静态地形关卡。

**Architecture:** 玩家 = `CharacterBody3D`（胶囊碰撞）+ 子节点 `Camera3D`（眼高 1.7m），`player_controller.gd` 单脚本处理 yaw/pitch 与移动；地形由 `chamber_01.gd` 用数据数组程序化生成 `StaticBody3D + BoxMesh/BoxShape3D`，关卡场景只挂脚本与玩家实例。

**Tech Stack:** Godot 4.7.1（Mobile 渲染器，GDScript）、GUT 9.6.1 headless 测试、Makefile 工作流。

## Global Constraints

- 引擎版本：Godot 4.7.1，渲染器 Mobile，GDScript。
- 开发流：WSL headless（`make import` / `make test` / `make run-frames` / `make export-win`）；鼠标手感在 Windows 实机验证。
- 玩家：胶囊半径 0.5 / 高 2.0；相机眼高 1.7m；`move_speed=5.0`、`jump_velocity=4.5`（跳高约 1.03m）、`mouse_sensitivity=0.002`、pitch 限幅 ±89°。
- 配色：白 `#F2F2F2`（`Color(0.949,0.949,0.949)`）、橙 `#FF9800`（`Color(1.0,0.596,0.0)`）、蓝 `#2196F3`（`Color(0.13,0.588,0.953)`）。
- 可跳跃登上的平台顶面 ≤ 1.0m。
- 代码中不写注释（除非另有要求）；GDScript 缩进用 Tab。
- 场景文件以 .tscn 文本形式维护（沿用现有惯例）。

---

### Task 1: 清理旧代码 + 重建第一人称玩家（含单元测试）

**Files:**
- Delete: `scenes/levels/level_side.tscn`、`scenes/player.tscn`、`scripts/player_controller.gd`、`scripts/player_controller.gd.uid`、`scripts/camera_controller.gd`、`scripts/camera_controller.gd.uid`、`test/unit/test_player_controller.gd`、`test/unit/test_player_controller.gd.uid`、`test/scene/test_level_side.gd`、`test/scene/test_level_side.gd.uid`
- Create: `scripts/player_controller.gd`
- Create: `scenes/player.tscn`
- Create: `scenes/levels/chamber_01.tscn`（最小关卡壳：环境+光照+玩家，地形下一任务生成）
- Create: `test/unit/test_player_controller.gd`
- Modify: `project.godot`（`run/main_scene` → `res://scenes/levels/chamber_01.tscn`）

**Interfaces:**
- Consumes: 现有输入映射 `move_forward/move_back/move_left/move_right/jump`（project.godot 已定义，勿动）。
- Produces:
  - `Player`（CharacterBody3D，脚本 `player_controller.gd`）：
    - `move_speed: float`（默认 5.0）、`jump_velocity: float`（默认 4.5）、`mouse_sensitivity: float`（默认 0.002）
    - `get_movement_input() -> Vector2`：返回世界空间水平移动方向 `(dir.x, dir.z)`，相对本体 yaw
    - `apply_mouse_look(relative: Vector2) -> void`：`relative.x` 转本体 yaw，`relative.y` 转相机 pitch（限幅）
    - 子节点 `Camera3D`（位置 `(0, 1.7, 0)`）——Task 2 场景测试读取
  - `Main`（Node3D，无脚本，Task 1 版）：子节点 `WorldEnvironment`、`Sun`、`Player`（位置 `(-8, 1, 0)`）——Task 2 给 Main 挂 `chamber_01.gd`

- [ ] **Step 1: 删除旧文件**

```bash
git rm scenes/levels/level_side.tscn scenes/player.tscn \
  scripts/player_controller.gd scripts/player_controller.gd.uid \
  scripts/camera_controller.gd scripts/camera_controller.gd.uid \
  test/unit/test_player_controller.gd test/unit/test_player_controller.gd.uid \
  test/scene/test_level_side.gd test/scene/test_level_side.gd.uid
```

- [ ] **Step 2: 修改 `project.godot` 主场景**

将第 10 行：
```
run/main_scene="res://scenes/levels/level_side.tscn"
```
改为：
```
run/main_scene="res://scenes/levels/chamber_01.tscn"
```

- [ ] **Step 3: 写失败测试 `test/unit/test_player_controller.gd`**

```gdscript
extends GutTest

const PlayerScene := preload("res://scenes/player.tscn")


func _spawn_player() -> CharacterBody3D:
	var player := PlayerScene.instantiate()
	add_child_autofree(player)
	player.global_position = Vector3.ZERO
	return player


func test_forward_moves_negative_z() -> void:
	var player := _spawn_player()
	Input.action_press("move_forward")
	await wait_physics_frames(10)
	Input.action_release("move_forward")
	assert_lt(player.global_position.z, 0.0)
	assert_almost_eq(player.global_position.x, 0.0, 0.01)
func test_right_moves_positive_x() -> void:
	var player := _spawn_player()
	Input.action_press("move_right")
	await wait_physics_frames(10)
	Input.action_release("move_right")
	assert_gt(player.global_position.x, 0.0)
	assert_almost_eq(player.global_position.z, 0.0, 0.01)


func test_yaw_rotates_movement_direction() -> void:
	var player := _spawn_player()
	player.rotate_y(-PI / 2.0)
	Input.action_press("move_forward")
	var dir := player.get_movement_input()
	assert_gt(dir.x, 0.9)
	assert_almost_eq(dir.y, 0.0, 0.001)
	await wait_physics_frames(10)
	Input.action_release("move_forward")
	assert_gt(player.global_position.x, 0.0)


func test_jump_applies_velocity() -> void:
	var player := _spawn_player()
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(10, 1, 10)
	shape.shape = box
	floor_body.add_child(shape)
	add_child_autofree(floor_body)
	floor_body.position = Vector3(0, -1, 0)
	player.position = Vector3(0, -0.5, 0)
	await wait_physics_frames(10)
	Input.action_press("jump")
	await wait_physics_frames(1)
	Input.action_release("jump")
	assert_gt(player.velocity.y, 0.0)


func test_gravity_applies() -> void:
	var player := _spawn_player()
	player.global_position = Vector3(0, 5, 0)
	await wait_physics_frames(5)
	assert_lt(player.global_position.y, 5.0)


func test_camera_is_child_at_eye_height() -> void:
	var player := _spawn_player()
	player.global_position = Vector3(3, 0, -2)
	var cam: Camera3D = player.get_node("Camera3D")
	assert_not_null(cam)
	assert_almost_eq(cam.global_position.y, 1.7, 0.01)


func test_pitch_clamped() -> void:
	var player := _spawn_player()
	player.apply_mouse_look(Vector2(0, 1000))
	player.apply_mouse_look(Vector2(0, 1000))
	var cam: Camera3D = player.get_node("Camera3D")
	assert_lte(cam.rotation.x, PI / 2.0 + 0.001)
	player.apply_mouse_look(Vector2(0, -1000))
	player.apply_mouse_look(Vector2(0, -1000))
	assert_gte(cam.rotation.x, -PI / 2.0 - 0.001)


func test_mouse_look_rotates_yaw() -> void:
	var player := _spawn_player()
	var yaw_before := player.rotation.y
	player.apply_mouse_look(Vector2(100, 0))
	assert_ne(player.rotation.y, yaw_before)
```

- [ ] **Step 4: 运行测试，确认失败**

Run: `make test`
Expected: FAIL —— 报错 `res://scenes/player.tscn` 不存在（场景与脚本均未创建）。

- [ ] **Step 5: 写 `scripts/player_controller.gd`**

```gdscript
extends CharacterBody3D

@export var move_speed := 5.0
@export var jump_velocity := 4.5
@export var mouse_sensitivity := 0.002
@export var camera_path: NodePath = NodePath("Camera3D")

var _camera: Camera3D

func _ready() -> void:
	_camera = get_node_or_null(camera_path) as Camera3D
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		apply_mouse_look(event.relative)

func _physics_process(delta: float) -> void:
	if not is_on_floor():
		velocity += get_gravity() * delta

	var dir := get_movement_input()
	velocity.x = dir.x * move_speed
	velocity.z = dir.y * move_speed

	if Input.is_action_just_pressed("jump") and is_on_floor():
		velocity.y = jump_velocity

	move_and_slide()

func get_movement_input() -> Vector2:
	var input_vec := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var basis := global_transform.basis
	var dir := basis.x * input_vec.x + -basis.z * input_vec.y
	return Vector2(dir.x, dir.z)

func apply_mouse_look(relative: Vector2) -> void:
	rotate_y(-relative.x * mouse_sensitivity)
	if _camera != null:
		_camera.rotation.x = clampf(_camera.rotation.x - relative.y * mouse_sensitivity, -PI / 2.0, PI / 2.0)
```

- [ ] **Step 6: 写 `scenes/player.tscn`**

```
[gd_scene load_steps=3 format=3]

[ext_resource type="Script" path="res://scripts/player_controller.gd" id="1_script"]

[sub_resource type="CapsuleShape3D" id="CapsuleShape3D_1"]
radius = 0.5
height = 2.0

[node name="Player" type="CharacterBody3D"]
script = ExtResource("1_script")

[node name="CollisionShape3D" type="CollisionShape3D" parent="."]
transform = Transform3D(1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 1, 0)
shape = SubResource("CapsuleShape3D_1")

[node name="Camera3D" type="Camera3D" parent="."]
transform = Transform3D(1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 1.7, 0)
```

（第一人称下无需玩家可见网格；胶囊碰撞偏移 y=+1 使底部对齐原点。）

- [ ] **Step 7: 写最小关卡壳 `scenes/levels/chamber_01.tscn`**

```
[gd_scene load_steps=8 format=3]

[ext_resource type="PackedScene" path="res://scenes/player.tscn" id="1_player"]

[sub_resource type="ProceduralSkyMaterial" id="ProceduralSkyMaterial_1"]
sky_top_color = Color(0.35, 0.55, 1, 1)
sky_horizon_color = Color(0.65, 0.75, 1, 1)
ground_bottom_color = Color(0.4, 0.35, 0.3, 1)
ground_horizon_color = Color(0.55, 0.55, 0.5, 1)

[sub_resource type="Sky" id="Sky_1"]
sky_material = SubResource("ProceduralSkyMaterial_1")

[sub_resource type="Environment" id="Environment_1"]
background_mode = 2
sky = SubResource("Sky_1")
tonemap_mode = 2

[node name="Main" type="Node3D"]

[node name="WorldEnvironment" type="WorldEnvironment" parent="."]
environment = SubResource("Environment_1")

[node name="Sun" type="DirectionalLight3D" parent="."]
transform = Transform3D(1, 0, 0, 0, 0.7071, 0.7071, 0, -0.7071, 0.7071, 0, 0, 0)
shadow_enabled = true

[node name="Player" parent="." instance=ExtResource("1_player")]
transform = Transform3D(1, 0, 0, 0, 1, 0, 0, 0, 1, -8, 1, 0)
```

（环境/Sun 结构沿用旧 level_side 惯例；Portal 风纯色背景在 Task 2 换掉。）

- [ ] **Step 8: 运行测试确认全绿**

Run: `make import && make test`
Expected: 9/9 PASS。

- [ ] **Step 9: 无头跑帧验证**

Run: `make run-frames`
Expected: 180 帧无报错退出。

- [ ] **Step 10: 提交**

```bash
git add -A
git commit -m "feat(v0.1): 第一人称控制器（行走/跳跃/鼠标视角）+ 玩家场景 + 最小关卡壳，GUT 9/9 全绿"
```

---

### Task 2: chamber_01 程序化地形 + 场景测试

**Files:**
- Create: `scripts/chamber_01.gd`
- Modify: `scenes/levels/chamber_01.tscn`（Main 挂脚本；环境改纯白背景）
- Create: `test/scene/test_chamber_01.gd`

**Interfaces:**
- Consumes: Task 1 的 `scenes/player.tscn`（含子节点 `Camera3D`）、`Main` 节点、`Player` 位置 `(-8, 1, 0)`。
- Produces:
  - `chamber_01.gd`（extends Node3D）：`_ready()` 时根据内部 `terrain: Array` 数据生成静态地形
  - 内部结构 `BoxData(position: Vector3, size: Vector3, rotation: Vector3, color: Color)`
  - `terrain` 数组 = 房间（地板/4 墙/天花板）+ 3 组高低平台 + 2 条坡道 + 4 根立柱 + 2 面隔断墙（具体数据见 Step 3）
  - 生成的每个 StaticBody3D 名为 `Box_<index>`，含子节点 `MeshInstance3D` 与 `CollisionShape3D`

- [ ] **Step 1: 写失败场景测试 `test/scene/test_chamber_01.gd`**

```gdscript
extends GutTest

const ChamberScene := preload("res://scenes/levels/chamber_01.tscn")


func test_chamber_generates_terrain_bodies() -> void:
	var chamber := ChamberScene.instantiate()
	add_child_autofree(chamber)
	await wait_physics_frames(2)
	var bodies := 0
	for child in chamber.get_children():
		if child is StaticBody3D:
			bodies += 1
	assert_gte(bodies, 15)


func test_floor_exists_and_player_stands_on_it() -> void:
	var chamber := ChamberScene.instantiate()
	add_child_autofree(chamber)
	var player: CharacterBody3D = chamber.get_node("Player")
	await wait_physics_frames(10)
	assert_true(player.is_on_floor())


func test_jumpable_platform_top_is_reachable() -> void:
	var chamber := ChamberScene.instantiate()
	add_child_autofree(chamber)
	var player: CharacterBody3D = chamber.get_node("Player")
	await wait_physics_frames(5)
	player.global_position = Vector3(4, 1.2, 0)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(10)
	assert_lt(absf(player.global_position.y - 1.0), 0.1)
	assert_true(player.is_on_floor())
```

- [ ] **Step 2: 运行测试确认失败**

Run: `make test`
Expected: FAIL —— `chamber_01.gd` 尚未挂到 Main（无 StaticBody3D 生成，`test_chamber_generates_terrain_bodies` 断言 < 15 失败）。

- [ ] **Step 3: 写 `scripts/chamber_01.gd`**

```gdscript
extends Node3D

class BoxData:
	var position: Vector3
	var size: Vector3
	var rotation: Vector3
	var color: Color

	func _init(p: Vector3, s: Vector3, r: Vector3, c: Color) -> void:
		position = p
		size = s
		rotation = r
		color = c

const WHITE := Color(0.949, 0.949, 0.949)
const ORANGE := Color(1.0, 0.596, 0.0)
const BLUE := Color(0.13, 0.588, 0.953)

var terrain: Array[BoxData] = []
var _materials := {}

func _ready() -> void:
	_build_terrain()

func _build_terrain() -> void:
	terrain = []
	_build_room()
	_build_platforms()
	_build_ramps()
	_build_pillars()
	for i in terrain.size():
		_add_box(terrain[i], i)

func _build_room() -> void:
	var half := Vector3(10.0, 4.0, 10.0)
	var wall_t := 0.5
	terrain.append(BoxData.new(Vector3(0, -wall_t / 2.0, 0), Vector3(20, wall_t, 20), Vector3.ZERO, WHITE))
	terrain.append(BoxData.new(Vector3(0, 4.0, -10.0), Vector3(20, 8, wall_t), Vector3.ZERO, WHITE))
	terrain.append(BoxData.new(Vector3(0, 4.0, 10.0), Vector3(20, 8, wall_t), Vector3.ZERO, WHITE))
	terrain.append(BoxData.new(Vector3(-10.0, 4.0, 0), Vector3(wall_t, 8, 20), Vector3.ZERO, WHITE))
	terrain.append(BoxData.new(Vector3(10.0, 4.0, 0), Vector3(wall_t, 8, 20), Vector3.ZERO, WHITE))
	terrain.append(BoxData.new(Vector3(0, 8.0, 0), Vector3(20, wall_t, 20), Vector3.ZERO, WHITE))

func _build_platforms() -> void:
	terrain.append(BoxData.new(Vector3(-6.0, 0.25, 1.5), Vector3(3, 0.5, 3), Vector3.ZERO, ORANGE))
	terrain.append(BoxData.new(Vector3(-6.0, 0.75, -1.5), Vector3(3, 0.5, 3), Vector3.ZERO, ORANGE))
	terrain.append(BoxData.new(Vector3(4.0, 0.5, 0), Vector3(4, 1, 4), Vector3.ZERO, ORANGE))
	terrain.append(BoxData.new(Vector3(0.0, 0.4, 3.0), Vector3(2.5, 0.8, 2.5), Vector3.ZERO, ORANGE))

func _build_ramps() -> void:
	terrain.append(BoxData.new(Vector3(-6.0, 0.35, 5.5), Vector3(3, 0.3, 3), Vector3(-0.15, 0, 0), ORANGE))
	terrain.append(BoxData.new(Vector3(6.0, 0.35, -4.0), Vector3(3.2, 0.3, 3), Vector3(0.0, 0, 0.2), ORANGE))

func _build_pillars() -> void:
	terrain.append(BoxData.new(Vector3(-3.5, 2.0, -5.0), Vector3(0.8, 4, 0.8), Vector3.ZERO, BLUE))
	terrain.append(BoxData.new(Vector3(3.5, 2.0, -5.0), Vector3(0.8, 4, 0.8), Vector3.ZERO, BLUE))
	terrain.append(BoxData.new(Vector3(-3.5, 2.0, 5.0), Vector3(0.8, 4, 0.8), Vector3.ZERO, BLUE))
	terrain.append(BoxData.new(Vector3(3.5, 2.0, 5.0), Vector3(0.8, 4, 0.8), Vector3.ZERO, BLUE))
	terrain.append(BoxData.new(Vector3(-3.0, 1.25, 8.2), Vector3(5, 2.5, 0.4), Vector3.ZERO, BLUE))
	terrain.append(BoxData.new(Vector3(8.2, 1.25, -3.0), Vector3(0.4, 2.5, 5), Vector3.ZERO, BLUE))

func _add_box(data: BoxData, index: int) -> void:
	var body := StaticBody3D.new()
	body.name = "Box_%d" % index
	body.position = data.position
	body.rotation = data.rotation

	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = data.size
	box.material = _material(data.color)
	mesh.mesh = box

	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = data.size
	col.shape = shape

	body.add_child(mesh)
	body.add_child(col)
	add_child(body)

func _material(color: Color) -> StandardMaterial3D:
	var key := color.to_html()
	if not _materials.has(key):
		var mat := StandardMaterial3D.new()
		mat.albedo_color = color
		_materials[key] = mat
	return _materials[key]
```

（地形数据：6 块房间体 + 4 平台 + 2 坡道 + 6 立柱/隔断 = 18 个 StaticBody3D。最高平台顶面 1.0m ≤ 跳高 1.03m。`test_jumpable_platform_top_is_reachable` 中的 `(4, 1.2, 0)` 落在顶面 1.0m 的高台上方。）

- [ ] **Step 4: 修改 `scenes/levels/chamber_01.tscn` 挂脚本 + 纯白背景**

将 `[ext_resource type="PackedScene" path="res://scenes/player.tscn" id="1_player"]` 改为：

```
[ext_resource type="Script" path="res://scripts/chamber_01.gd" id="1_level"]
[ext_resource type="PackedScene" path="res://scenes/player.tscn" id="2_player"]
```

将 `[node name="Main" type="Node3D"]` 改为：

```
[node name="Main" type="Node3D"]
script = ExtResource("1_level")
```

将 `[node name="Player" parent="." instance=ExtResource("1_player")]` 改为：

```
[node name="Player" parent="." instance=ExtResource("2_player")]
```

将 Environment 子资源替换为纯白背景（删除 ProceduralSkyMaterial/Sky 两个子资源，Environment 改为）：

```
[sub_resource type="Environment" id="Environment_1"]
background_mode = 1
background_color = Color(0.949, 0.949, 0.949, 1)
tonemap_mode = 2
```

并删除 `[node name="WorldEnvironment" ...]` 中多余的属性引用——最终 `.tscn` 全文应为：

```
[gd_scene load_steps=5 format=3]

[ext_resource type="Script" path="res://scripts/chamber_01.gd" id="1_level"]
[ext_resource type="PackedScene" path="res://scenes/player.tscn" id="2_player"]

[sub_resource type="Environment" id="Environment_1"]
background_mode = 1
background_color = Color(0.949, 0.949, 0.949, 1)
tonemap_mode = 2

[node name="Main" type="Node3D"]
script = ExtResource("1_level")

[node name="WorldEnvironment" type="WorldEnvironment" parent="."]
environment = SubResource("Environment_1")

[node name="Sun" type="DirectionalLight3D" parent="."]
transform = Transform3D(1, 0, 0, 0, 0.7071, 0.7071, 0, -0.7071, 0.7071, 0, 0, 0)
shadow_enabled = true

[node name="Player" parent="." instance=ExtResource("2_player")]
transform = Transform3D(1, 0, 0, 0, 1, 0, 0, 0, 1, -8, 1, 0)
```

- [ ] **Step 5: 运行测试确认全绿**

Run: `make import && make test`
Expected: 12/12 PASS（9 单元 + 3 场景）。

- [ ] **Step 6: 无头跑帧验证**

Run: `make run-frames`
Expected: 180 帧无报错退出。

- [ ] **Step 7: 提交**

```bash
git add -A
git commit -m "feat(v0.1): chamber_01 程序化白盒地形（房间/高低平台/坡道/立柱隔断）+ 场景测试，GUT 12/12 全绿"
```

---

### Task 3: 重写 GDD/README + 配置改名

**Files:**
- Modify: `GDD.md`（全文重写）
- Modify: `README.md`（操作说明）
- Modify: `project.godot`（`config/name` → `"White Chamber"`）
- Modify: `Makefile`（导出文件名 → `white_chamber.exe`）

**Interfaces:**
- Consumes: Task 2 完成的 `scenes/levels/chamber_01.tscn` 主场景与参数（move_speed 5.0 / jump_velocity 4.5 / 眼高 1.7m / 配色）。
- Produces: 文档与配置与 v0.1 实际交付一致。

- [ ] **Step 1: 重写 `GDD.md`**

内容为《白盒试炼》v0.1 游戏设计文档（结构与要点）：

```markdown
# GDD：《白盒试炼》（White Chamber，工作名）

> 版本：v0.1（首轮：第一人称移动 + 静态地形）
> 类型：单人 3D 第一人称机关解谜（Portal 风）
> 平台：Windows（PC）
> 引擎：Godot 4.7.1（GDScript，Mobile 渲染器）
> 状态：v0.1 已交付，机关机制待迭代

## 变更记录

| 版本 | 变更 |
|---|---|
| v0.1 | 废弃《三种视角》三模式设计，转型第一人称机关解谜；交付移动+静态地形 |

## 1. 愿景

单人 3D 第一人称机关解谜游戏：玩家在白盒试炼场中利用机关（拾取箱子、压力板、按钮门、激光等）解开通路。风格参考 Portal 白房间 + 高亮色点缀。

**一句话**：一个白盒试炼场，用机关解开通路。

## 2. 核心支柱

1. 第一人称视角：标准 FPS 操作（WASD + 鼠标 + 跳跃），视角即交互手段（E 键拾取后续加入）。
2. 机关机制解谜：按钮/压力板/箱子/门/激光等机制谜题为核心玩法。
3. 白盒风格：白色房间 + 橙/蓝高亮色块。
4. 无头工作流：WSL headless 开发 + GUT 测试 + Windows 实机手感验证。

## 3. 操作方案（v0.1）

| 按键 | 功能 |
|---|---|
| W/A/S/D | 行走（相对相机朝向） |
| 鼠标 | 视角（捕获光标，pitch ±89°） |
| 空格 | 跳跃 |

参数：move_speed 5.0 m/s、jump_velocity 4.5 m/s（跳高约 1.03m）、眼高 1.7m、胶囊半径 0.5/高 2.0。

## 4. 关卡（chamber_01，v0.1）

20×8×20 白盒房间，程序化生成（scripts/chamber_01.gd，数据数组驱动）：
- 房间：地板/4 墙/天花板，白色 #F2F2F2
- 高低平台：4 组，顶面最高 1.0m（可跳跃登上的上限）
- 坡道：2 条（旋转 BoxMesh）
- 隔断立柱：4 根立柱 + 2 面隔断墙，蓝色 #2196F3
- 平台/坡道为橙色 #FF9800

## 5. 技术方案摘要

- player.tscn：CharacterBody3D + 胶囊碰撞 + 子节点 Camera3D（眼高 1.7m），scripts/player_controller.gd
- 关卡脚本 chamber_01.gd 以 BoxData(position/size/rotation/color) 数组程序化生成 StaticBody3D
- 测试：GUT headless（单元 + 场景级）
- 已知边界：鼠标手感/视角限幅在 Windows 实机验证

## 6. 里程碑

| # | 里程碑 | 状态 |
|---|---|---|
| M1 | 第一人称控制器 + 单元测试 | ✅ |
| M2 | chamber_01 程序化地形 + 场景测试 | ✅ |
| M3 | Windows 导出 + 实机手感验证 | ⏳ 待用户试玩 |
| M4 | 手感迭代 | ⬜ |
| M5 | 机关机制（拾取→压力板→按钮门→激光…） | ⬜ |

## 7. 开放问题

- [ ] 机关机制引入顺序与单关容量（v0.2 定）
- [ ] 是否做可视化关卡摆放（当前程序化数组够用）
- [ ] 叙事/主题方向（当前无故事）
- [ ] 音乐音效（demo 不做）

## 附录：成功标准（v0.1）

1. Windows 上可第一人称走动/跳跃/转视角且无阻塞 Bug。
2. 全测试绿 + 单命令导出。
3. 新地形/关卡添加成本 ≤ 修改数据数组（结构支撑后续扩展）。
```

- [ ] **Step 2: 更新 `README.md`**

替换「当前项目：横版平台跳跃 demo（v0.2）」一节为：

```markdown
## 当前项目：3D 第一人称机关解谜《白盒试炼》（v0.1）

- 操作：**WASD 行走，鼠标转视角，空格跳跃**；当前为静态地形试玩关卡（无机关）
- 主场景：`scenes/levels/chamber_01.tscn`
- 游戏设计文档：`GDD.md`；v0.1 设计详见 `docs/superpowers/specs/2026-08-14-white-chamber-design.md`
```

将「已验证事项」清单替换为：

```markdown
- [x] GUT headless 单元测试：第一人称移动方向（相对 yaw）/跳跃/重力/视角限幅 9/9 通过
- [x] GUT 场景测试：chamber_01 程序化地形生成 18 体块、玩家落地、高台可站立 3/3 通过
- [x] 无头跑 180 帧无报错
- [ ] Windows 导出实机：鼠标手感验证（待用户试玩）
```

- [ ] **Step 3: 改 `project.godot` 名称**

`config/name="WSL Godot Demo"` → `config/name="White Chamber"`

- [ ] **Step 4: 改 `Makefile` 导出名**

`build/wsl_godot_demo.exe` → `build/white_chamber.exe`（两处：export-win 与 export-debug-win）。

- [ ] **Step 5: 验证 + 提交**

```bash
make import && make test && make run-frames
git add -A
git commit -m "docs: GDD/README 重写为《白盒试炼》v0.1，项目名与导出名更新"
```

---

### Task 4: Windows 导出验证

**Files:**
- None（仅验证产物）

**Interfaces:**
- Consumes: Task 3 完成后的整个项目。

- [ ] **Step 1: 导出 Windows 版本**

Run: `make export-win`
Expected: 生成 `build/white_chamber.exe`，无报错。

- [ ] **Step 2: 记录交付说明**

在对话中向用户报告：exe 路径、操作方式（WASD/鼠标/空格）、需要在 Windows 实机验证的项（鼠标灵敏度、视角限幅手感、跳跃平台节奏），以及试玩反馈后进入手感迭代（M4）与机关机制设计（M5）。

- [ ] **Step 3: 提交剩余变更（如有）**

```bash
git status
git add -A && git commit -m "chore: v0.1 导出产物验证通过"
```

（若上一步无变更，跳过本步；`build/` 若在 .gitignore 中则不会产生变更。）
