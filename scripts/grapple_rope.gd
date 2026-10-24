class_name GrappleRope
extends Node3D

## 钩索的绳子（v0.2.70）：把玩家连到**关卡里摆好的固定悬挂点**（v0.2.74 起是 `GrappleAnchor`，
## 之前是头顶上方 6m 的虚空点）上——锚点怎么选、绳子怎么约束玩家都在 player_controller.gd，
## 这里只管"画一根绳"。
##
## 形状复用 RopeSim（scripts/rope_sim.gd，v0.2.37）：两端钉在锚点和玩家身上，中间的点受重力——
## 绷直时是一条直线，玩家比绳长更靠近锚点时（跳起来/被拉近）多出来的绳长会在重力下垂下来。
## 每段圆柱的变换复用 `TetherBall.rope_transform()`："单位圆柱 → 世界变换"全项目只有那一份
## 定义（已被 test/unit/test_tether_ball.gd 钉住），这里不抄第二份。
##
## 绳子**没有碰撞**：一个 Node3D + SEGMENTS 个 MeshInstance3D，不挡玩家/道具，也不会被墙挡住。
## 所以站在平台下面/柱子后面时绳子会从几何里穿过去——锚点只看距离和视角夹角、不打射线，
## 这是那套选择规则的必然结果（见 player_controller.find_grapple_anchor()）。

## 视觉分段数（与拴球那根绳一致：16 段；绳长 6.9m 时每段 43cm、10.3m 时 64cm）。纯视觉旋钮。
const SEGMENTS := 16

## 松弛模拟的约束迭代轮数。拴球那边实测过（scripts/tether_ball.gd 的 ROPE_ITERATIONS 注释）：
## 32 轮把"松弛时模拟总长被拉长"压到 +0.5% 以内，60Hz 每步 92.5µs。这里直接沿用同一档。
const ITERATIONS := 32

## 绳子形状自己的阻尼（1/s，只作用在中间点上）：让松弛的绳子别一直抖。
const SHAPE_DAMP := 2.0

## "绷直"的判定余量（m）：两端距离离绳长不足这么多就算绷直，形状直接钉成直线。
## 为什么不是 0：绳子绷直时几何上本来就只能是直线，交给 PBD 去解反而会留下收敛残差
## （实测 6.9m、32 轮：总长 +0.37%，靠下的几段鼓出 10cm，第一人称里是一个锥子）。
const STRAIGHT_EPSILON := 0.001

## 绳子半径（m）。比拴球那根（1.5cm）再细一点：那根绳子最近也在 2m 外，这根从**胸前绳扣**
## 拉上去、抬头看时离眼睛只有半米左右。真渲染实测（lavapipe 2560×1491，`grapple_fp_75.png`）：
## 0.012m 半径时绳子在画面下缘约 **2% 屏宽**、往上收成 **1%** 左右——再粗就成一条把屏幕
## 劈开的带子了（0.015m + 挂点只往前 0.4m 的版本实测是 4% 屏宽、看着像根柱子）。
const RADIUS := 0.012

## 锚点处的"钩子"标记半径（m）：钩子画在锚点上（v0.2.74 起锚点是那个紫色环的环心）。
const HOOK_RADIUS := 0.07

## 绳子的颜色。与 scenes/tether_ball.tscn 里那根绳同一个深灰，两种绳子看起来是一套。
const ROPE_COLOR := Color(0.25, 0.25, 0.28)

## 锚点的世界位置（创建时定死，之后不动）
var anchor := Vector3.ZERO
## 绳长（m）：= 锚点到玩家挂点的距离，`begin()` 时现取。玩家被约束在**这个半径的球面以内**。
var rope_length := 0.0

## 绳子另一端挂在谁身上、挂在他的哪个局部位置上（玩家的胸前绳扣，见 player_controller）
var _end_node: Node3D
var _end_offset := Vector3.ZERO

var _sim: RopeSim
var _segments: Array[MeshInstance3D] = []
var _hook: MeshInstance3D
## 上一物理帧的绳子形状 / 本渲染帧插值后的形状（物理 60Hz、渲染可能 144Hz）
var _previous_points := PackedVector3Array()
var _draw_points := PackedVector3Array()


func _ready() -> void:
	# 绳子每渲染帧重摆，别让引擎的物理插值再插一次（与相机、手持物、拴球那根绳同一处理）。
	# 子节点用 INHERIT，会跟着一起关掉。
	physics_interpolation_mode = Node3D.PHYSICS_INTERPOLATION_MODE_OFF


## 建立绳子：锚点 + 挂在谁身上 + 挂点在这个节点局部空间的偏移。必须在 add_child 之后调
## （`_ready()` 里已经把插值关掉了；这里只建网格、从玩家的**当前**位置现取绳长）。
func begin(anchor_position: Vector3, end_node: Node3D, end_offset: Vector3) -> void:
	anchor = anchor_position
	_end_node = end_node
	_end_offset = end_offset
	rope_length = anchor.distance_to(physics_end())
	assert(rope_length > 0.01, "绳长必须 > 0：钩索的锚点不能在玩家身上")
	_sim = RopeSim.new(anchor, physics_end(), rope_length, SEGMENTS)
	_previous_points = _sim.points.duplicate()
	_draw_points = _sim.points.duplicate()
	_build_segments()
	_build_hook()


## 绳子现在的挂点（物理位置：玩家节点这一物理帧结束时的位置）
func physics_end() -> Vector3:
	return _end_node.global_transform * _end_offset


## 绳子现在的挂点（渲染位置：引擎插值后的玩家位置）。绳子画到这里才和屏幕上的玩家严丝合缝。
func render_end() -> Vector3:
	return _end_node.get_global_transform_interpolated() * _end_offset


## 每物理帧推进绳子的形状。两端都是权威位置：锚点固定，另一端每帧从玩家身上现取。
## 绷直时直接钉成直线（理由见 STRAIGHT_EPSILON），只有真的松弛了才算形状。
func _physics_process(delta: float) -> void:
	if _sim == null or not _end_attached():
		return
	var end := physics_end()
	_previous_points = _sim.points.duplicate()
	if end.distance_to(anchor) >= rope_length - STRAIGHT_EPSILON:
		_sim.set_straight(anchor, end)
	else:
		_sim.step(anchor, end, delta, _gravity(), SHAPE_DAMP, ITERATIONS)


## 每渲染帧按插值后的位置摆绳子的每一段（理由同 tether_ball.gd 的 _process：物理 60Hz、
## 渲染 144Hz，不插值绳子会一颤一颤；末端用插值后的玩家位置才和屏幕上的人对齐）。
func _process(_delta: float) -> void:
	if _sim == null or not _end_attached():
		return
	var fraction := clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0)
	for i in SEGMENTS + 1:
		_draw_points[i] = _previous_points[i].lerp(_sim.points[i], fraction)
	# 两端覆盖成权威位置：模拟出来的端点只是"上一物理帧"，画的时候要用这一帧的真位置
	_draw_points[0] = anchor
	_draw_points[SEGMENTS] = render_end()
	for i in SEGMENTS:
		_segments[i].global_transform = TetherBall.rope_transform(
				_draw_points[i], _draw_points[i + 1], RADIUS, RADIUS)


## 模拟出来的绳子总长（绷直时 ≈ rope_length；松弛时因迭代没收敛完会略长）。
## 给用例和调试用：它是"绳子到底有没有被拉长"的直接证据。
func simulated_length() -> float:
	return _sim.total_length() if _sim != null else 0.0


## 绳子的每一段（用例点数/取位置用）
func segments() -> Array[MeshInstance3D]:
	return _segments


## 锚点处的钩子标记
func hook() -> MeshInstance3D:
	return _hook


## 挂点的主人还在不在（玩家被 free 掉时这里要整根停下，别去读已释放的对象）
func _end_attached() -> bool:
	return _end_node != null and is_instance_valid(_end_node)


## 绳子中间点用的重力 = 项目默认重力（v0.2.65 起就是玩家/世界的 24 m/s²）
func _gravity() -> Vector3:
	return Vector3.DOWN * float(ProjectSettings.get_setting("physics/3d/default_gravity"))


## 绳子用**单位圆柱**（高 1、半径 1）当网格：粗细和长度全靠 rope_transform() 的缩放给，
## 一根网格复制 SEGMENTS 份，每段自己摆。
func _build_segments() -> void:
	var mesh := CylinderMesh.new()
	mesh.top_radius = 1.0
	mesh.bottom_radius = 1.0
	mesh.height = 1.0
	mesh.radial_segments = 8
	var material := StandardMaterial3D.new()
	material.albedo_color = ROPE_COLOR
	for i in SEGMENTS:
		var segment := MeshInstance3D.new()
		segment.name = "Rope%d" % (i + 1)
		segment.mesh = mesh
		segment.set_surface_override_material(0, material)
		add_child(segment)
		_segments.append(segment)


## 锚点处的钩子标记：一个深灰小球，让"绳子挂在天上"这件事看起来是有意的
func _build_hook() -> void:
	var mesh := SphereMesh.new()
	mesh.radius = HOOK_RADIUS
	mesh.height = HOOK_RADIUS * 2.0
	var material := StandardMaterial3D.new()
	material.albedo_color = ROPE_COLOR
	_hook = MeshInstance3D.new()
	_hook.name = "Hook"
	_hook.mesh = mesh
	_hook.set_surface_override_material(0, material)
	# 先进树再写 global_position：父节点（关卡）若带变换，先写会被当成局部坐标
	add_child(_hook)
	_hook.global_position = anchor
