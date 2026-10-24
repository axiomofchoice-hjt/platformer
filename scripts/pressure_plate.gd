class_name PressurePlate
extends Node3D

## 压力板（v0.2.66）：红色的正方形矮柱体，**只做触发判断，没有任何物理交互**。
##
## 它不挡玩家、不挡道具：整个节点里只有一块 `MeshInstance3D`（视觉）和一个 `Area3D`（传感器），
## 没有 `StaticBody3D` / `RigidBody3D`，也没有会参与碰撞求解的碰撞体。玩家、球、方块都能直接穿过它。
##
## 判定只有一句：**这个扁平范围里此刻有没有物理体**。
##   - 范围与板面同宽（PLATE_SIZE × PLATE_SIZE）、高 SENSE_HEIGHT（0.4m），贴着地面；
##   - 只扫玩家层（4）与道具层（2），**不扫地形层（1）**——否则脚下的地板会把板永远按下去；
##   - 范围高度固定，不随板面压下而变。板面降低只是视觉反馈，传感器始终是同一个扁平空间；
##     如果范围跟着缩小，物体一进来就可能把自己"放出来"，状态会来回抖。
##
## 有东西进去 = 按下：变绿 + 高度变小（高度与颜色共用同一个进度比例，约 0.1s 完成）。
## 东西离开 = 弹回红色原高度。只发出一个 `pressed_changed` 信号给以后接机关用——**当前工程里
## 没有任何接收方**，不要在这里接门、锁、灯之类的联动（用户这版要的就是"单纯触发"）。
##
## 高度变化的支点在**板底**：板底永远贴着节点原点（y=0），压下时是顶面向下降，不是整块往下沉。
## 检测范围不跟着动（见上）。

## 按下/松开时发一次（只在状态翻转时发，不会每帧重复）。
signal pressed_changed(active: bool)

## 方板边长（m）。"正方形"是硬约束：视觉网格与传感器都用这同一个值。
const PLATE_SIZE := 1.2

## 未触发 / 触发后的板面高度（m）。行程 0.08m：顶面从 0.12 压到 0.04。
const RAISED_HEIGHT := 0.12
const LOWERED_HEIGHT := 0.04

## 扁平检测范围的高度（m）。1.2m 见方、0.4m 厚——玩家胶囊 / 直径 0.6m 的球 /
## 边长 1m 的方块站在地面上都必然与它相交；悬在 0.4m 以上（比如停在 1m 高）的东西碰不到。
const SENSE_HEIGHT := 0.4

## 颜色：红色用球的红、绿色用弹跳方块的绿，保持关卡里已有的高亮色体系。
const UNPRESSED_COLOR := Color(0.85, 0.2, 0.25)
const PRESSED_COLOR := Color(0.298, 0.686, 0.314)

## 板面高度变化速率（m/s）。0.08m 行程 / 0.8 = 0.1s；压下与弹起同速。
const HEIGHT_SPEED := 0.8

## 只检测"东西"：道具层 2 + 玩家层 4。地形层 1 故意不扫（见文件头）。
const SENSED_LAYERS := 2 | 4

var _pressed := false
var _height := RAISED_HEIGHT
var _mesh: MeshInstance3D
var _box: BoxMesh
var _material: StandardMaterial3D
var _sensor: Area3D


func _ready() -> void:
	_build_visual()
	_build_sensor()
	_apply_visuals()


## 当前是否被按下。压力板本身不接任何机关，这个查询和 `pressed_changed` 信号是给未来的
## 接收方（门、灯等）用的接口；当前工程里没有调用方。
func is_pressed() -> bool:
	return _pressed


## 当前板面高度（m）。用例量"变小了多少"、调试看过渡中间态都用它。
func current_height() -> float:
	return _height


func _build_visual() -> void:
	_material = StandardMaterial3D.new()
	_material.albedo_color = UNPRESSED_COLOR
	# 与球/方块一样抬一点自发光，免得朝玩家那一面偏暗；只影响外观。
	_material.emission_enabled = true
	_material.emission = UNPRESSED_COLOR
	_material.emission_energy_multiplier = 0.15

	_box = BoxMesh.new()
	_box.size = Vector3(PLATE_SIZE, _height, PLATE_SIZE)
	_box.material = _material
	_mesh = MeshInstance3D.new()
	_mesh.name = "Mesh"
	_mesh.mesh = _box
	# 板底在 y=0：中心放在高度的一半，压下时只动顶面
	_mesh.position = Vector3(0.0, _height * 0.5, 0.0)
	add_child(_mesh)


## 传感器只负责"有没有东西"：层 0（谁都不会被它挡到/查到）、mask 6（玩家 + 道具）。
## `monitorable = false` 让它也不会被别的 Area 扫到——它只监听，不对外提供信息。
func _build_sensor() -> void:
	var shape := BoxShape3D.new()
	shape.size = Vector3(PLATE_SIZE, SENSE_HEIGHT, PLATE_SIZE)
	var collision := CollisionShape3D.new()
	collision.name = "CollisionShape3D"
	collision.shape = shape

	_sensor = Area3D.new()
	_sensor.name = "Sensor"
	_sensor.collision_layer = 0
	_sensor.collision_mask = SENSED_LAYERS
	_sensor.monitorable = false
	_sensor.monitoring = true
	_sensor.position = Vector3(0.0, SENSE_HEIGHT * 0.5, 0.0)
	_sensor.add_child(collision)
	add_child(_sensor)


## 每物理帧问一次范围里有没有东西（不用 enter/exit 计数：多体进出时不用维护引用计数）。
func _physics_process(delta: float) -> void:
	var occupied := not _sensor.get_overlapping_bodies().is_empty()
	if occupied != _pressed:
		_pressed = occupied
		pressed_changed.emit(_pressed)
	var target := LOWERED_HEIGHT if _pressed else RAISED_HEIGHT
	_height = move_toward(_height, target, HEIGHT_SPEED * delta)
	_apply_visuals()


## 把当前高度与颜色写到视觉上。颜色进度 = 高度进度（`inverse_lerp` 在递减区间上也成立），
## 所以"变绿"和"变矮"同时开始、同时结束——与方块的"飞进手里 + 转正"是同一套约定。
func _apply_visuals() -> void:
	_box.size.y = _height
	_mesh.position.y = _height * 0.5
	var pressed_fraction := clampf(inverse_lerp(RAISED_HEIGHT, LOWERED_HEIGHT, _height), 0.0, 1.0)
	var color := UNPRESSED_COLOR.lerp(PRESSED_COLOR, pressed_fraction)
	_material.albedo_color = color
	_material.emission = color
