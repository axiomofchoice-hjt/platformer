class_name SensorDoor
extends Node3D

## 单侧感应滑门（v0.2.67）：一扇**不透明**的门板嵌在墙里，左右平移打开；开到头时整块门板
## 滑进旁边那段墙体的厚度里（"嵌进墙里"）。
##
## 本节点只负责门本身。门洞两侧的墙段与门楣由关卡用 `_spawn_block()` 搭（chamber_01 的
## `_build_sensor_door()`），门洞宽高必须与这里的 DOOR_WIDTH / DOOR_HEIGHT 对齐。约定：
##   - 原点在**门槛中心、地面高度**（y=0）；
##   - 局部 +X = 门板滑开的方向（门板平移 OPEN_TRAVEL 后完全离开门洞）；
##   - 局部 +Z = **感应正面**：只有这一侧会感应到人/道具；门洞平面就是局部 z=0。
##
## 感应逻辑（本版只做感应，不接机关）：
##   - `Approach`：门洞正面 0~2.5m 的盒子。**只有正面**——从背面（局部 z<0）走过来不会开门；
##   - `Safety`：门板闭合时会占用的薄片，前后各留 0.3m。它**不负责开门**，只在门已经开着时
##     阻止门夹住站在门洞里的人/道具；单侧感应不能以"夹人"为代价；
##   - 两个 Area 都只认玩家层 4 + 道具层 2（与压力板一致），不认地形层 1。
##
## 门板是 `StaticBody3D`（层 1 = 地形）：关着时挡人、挡道具、挡抓取射线；打开后它整块滑进
## 旁边墙段的实体内部，碰撞还在，但已经和墙重合、玩家碰不到。**不透明**由 StandardMaterial3D
## 默认的 TRANSPARENCY_DISABLED 保证（albedo alpha = 1）；这版没有玻璃、没有窗。
##
## 速率 3.0 m/s：1.24m 行程 ≈ 0.41s。感应距离 2.5m 是按玩家 5.612 m/s 的冲刺速度选的——
## 从感应边界走到门前约 0.45s，门在那之前已经开完，不会出现"人到了门还没开完"。

## 开/关状态翻转时发一次（只在翻转时发，不逐帧广播）。当前没有接收方。
signal open_changed(opened: bool)

## 门洞尺寸（m）：门板与门洞同宽同高。高 2.0m > 玩家胶囊 1.8m，留 0.2m 头顶余量。
const DOOR_WIDTH := 1.2
const DOOR_HEIGHT := 2.0

## 门板厚度（m）。必须小于墙厚（关卡里墙厚 0.4m），否则打开时"嵌进墙里"会露出来。
const DOOR_THICKNESS := 0.12

## 门板从门洞滑进旁边墙段的距离（m）。比门洞宽 4cm，让门板两端都落在墙段内部、不与门洞
## 两侧的墙端面共面（共面会 z-fighting）。
const OPEN_TRAVEL := DOOR_WIDTH + 0.04

## 门板移动速率（m/s）。1.24m / 3.0 = 0.413s。
const OPEN_SPEED := 3.0

## 正面感应距离（m）。从门洞平面往正面延伸，背面一点不延伸。
const SENSE_REACH := 2.5

## 感应范围高度（m）：比门洞高 0.2m，玩家跳起来也能被看到。
const SENSE_HEIGHT := 2.2

## 安全区在门板两侧各留的余量（m）：门板厚 0.12 + 两侧各 0.3 ⇒ 安全区厚 0.72m。
## 玩家胶囊半径 0.3m：只要身体还压着门板可能扫过的位置，门就不许关。
const SAFETY_MARGIN := 0.3

## 只认"东西"：道具层 2 + 玩家层 4。地形层 1 故意不扫（墙/地板不是"有人来了"）。
const SENSED_LAYERS := 2 | 4

## 门板颜色：橙色（与平台同色），在蓝色隔断墙上很显眼；不透明。
const DOOR_COLOR := Color(1.0, 0.596, 0.0)

## 门板表面的恢复系数，与 chamber_01.TERRAIN_BOUNCE 一致（球撞门和撞白盒一样弹）。
## 用例会把这个数钉在 ChamberScript.TERRAIN_BOUNCE 上，改一处忘了另一处就会红。
const SURFACE_BOUNCE := 0.5

var _open := false
var _offset := 0.0
var _panel: StaticBody3D
var _material: StandardMaterial3D
var _approach: Area3D
var _safety: Area3D


func _ready() -> void:
	_build_panel()
	_build_approach_sensor()
	_build_safety_sensor()
	_apply_offset()


## 门此刻是否处于"要开/已开"的状态。注意它是**目标状态**：刚开始滑的那一帧就是 true，
## 看门板走到哪了用 `current_offset()`。
func is_open() -> bool:
	return _open


## 门板已经滑出的距离（m），0 = 完全关闭、OPEN_TRAVEL = 完全打开。
func current_offset() -> float:
	return _offset


func _build_panel() -> void:
	_material = StandardMaterial3D.new()
	_material.albedo_color = DOOR_COLOR
	# 与压力板/道具一致，抬一点自发光，免得朝玩家那一面偏暗；只影响外观。
	_material.emission_enabled = true
	_material.emission = DOOR_COLOR
	_material.emission_energy_multiplier = 0.1
	_material.roughness = 0.6
	# 不透明是硬约束：默认就是 TRANSPARENCY_DISABLED，这里不再开任何透明通道。

	var box := BoxMesh.new()
	box.size = Vector3(DOOR_WIDTH, DOOR_HEIGHT, DOOR_THICKNESS)
	box.material = _material
	var mesh := MeshInstance3D.new()
	mesh.name = "Mesh"
	mesh.mesh = box
	# 门板几何相对门板原点抬高半个门高：门板原点放在门槛（y=0），滑开只动 x。
	mesh.position = Vector3(0.0, DOOR_HEIGHT * 0.5, 0.0)

	var shape := BoxShape3D.new()
	shape.size = Vector3(DOOR_WIDTH, DOOR_HEIGHT, DOOR_THICKNESS)
	var collision := CollisionShape3D.new()
	collision.name = "CollisionShape3D"
	collision.shape = shape
	collision.position = Vector3(0.0, DOOR_HEIGHT * 0.5, 0.0)

	var surface := PhysicsMaterial.new()
	surface.bounce = SURFACE_BOUNCE
	surface.friction = 1.0

	_panel = StaticBody3D.new()
	_panel.name = "Panel"
	_panel.collision_layer = 1
	_panel.collision_mask = 0
	_panel.physics_material_override = surface
	_panel.add_child(mesh)
	_panel.add_child(collision)
	add_child(_panel)


## 正面感应：盒子背面正好在门洞平面 z=0，往 +Z 延伸 SENSE_REACH。
## "背面不开门"是靠这个几何保证的，不是靠位置判断——从后面贴到门板上也不会触发。
func _build_approach_sensor() -> void:
	var shape := BoxShape3D.new()
	shape.size = Vector3(DOOR_WIDTH, SENSE_HEIGHT, SENSE_REACH)
	var collision := CollisionShape3D.new()
	collision.name = "CollisionShape3D"
	collision.shape = shape

	_approach = Area3D.new()
	_approach.name = "Approach"
	_approach.collision_layer = 0
	_approach.collision_mask = SENSED_LAYERS
	_approach.monitorable = false
	_approach.monitoring = true
	_approach.position = Vector3(0.0, SENSE_HEIGHT * 0.5, SENSE_REACH * 0.5)
	_approach.add_child(collision)
	add_child(_approach)


## 安全区：以门洞平面为中心、前后各 0.36m 的薄片。它不参与"要不要开"的判断，只在门开着时
## 让门不要合上；这样单侧感应就不会把站在门洞里（尤其刚从背面穿过来）的人夹住。
func _build_safety_sensor() -> void:
	var depth := DOOR_THICKNESS + SAFETY_MARGIN * 2.0
	var shape := BoxShape3D.new()
	shape.size = Vector3(DOOR_WIDTH, SENSE_HEIGHT, depth)
	var collision := CollisionShape3D.new()
	collision.name = "CollisionShape3D"
	collision.shape = shape

	_safety = Area3D.new()
	_safety.name = "Safety"
	_safety.collision_layer = 0
	_safety.collision_mask = SENSED_LAYERS
	_safety.monitorable = false
	_safety.monitoring = true
	_safety.position = Vector3(0.0, SENSE_HEIGHT * 0.5, 0.0)
	_safety.add_child(collision)
	add_child(_safety)


## 每物理帧看两个范围：正面有没有人（开门），门洞里有没有人（门开着时别关）。
## 用 `get_overlapping_bodies()` 而不是 enter/exit 计数：多体进出时不用维护引用计数。
func _physics_process(delta: float) -> void:
	var approached := not _approach.get_overlapping_bodies().is_empty()
	# 安全区只在门已经开着（或正在关）时才有意义：门关着时里面本来就不该有人。
	var held_open := _open and not _safety.get_overlapping_bodies().is_empty()
	var want_open := approached or held_open
	if want_open != _open:
		_open = want_open
		open_changed.emit(_open)
	var target := OPEN_TRAVEL if _open else 0.0
	_offset = move_toward(_offset, target, OPEN_SPEED * delta)
	_apply_offset()


func _apply_offset() -> void:
	_panel.position.x = _offset
