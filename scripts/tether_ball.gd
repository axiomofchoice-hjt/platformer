class_name TetherBall
extends Node3D

## 拴在方块上的球（v0.2.35 起）：把这个节点挂在**方块**下面，它就把场景里的球用一根绳子
## 拴在**本节点的位置**上。球是"不能拿"的那种（ball.gd 的 grabbable = false，见那个变量）。
##
## 绳子的物理（v0.2.37 从 PinJoint3D 换成手写约束）：引擎关节是**刚性连杆**——把两点钉成
## 固定距离，挡拉**也挡推**，所以球只能待在半径 L 的球面上、绳子永远绷得笔直，既松不下来
## 也靠不近锚点。真绳子只能**拉**：球比绳长更靠近锚点时，绳子必须在重力下垂下来。
## 实现是一段**单向距离约束**（挂在 ball.gd 的 `integrate_hook` 里，跑在球的物理步内）：
##   |球−锚点| > L → 把球拉回球面 + 删掉向外的径向速度；≤ L → 什么都不做（绳子松着）。
## 实测（探针 build/.tmp-check/probe_rope_trace.gd）：静止吊 60 帧绳长恒 **2.4000**、速度恒
## **0.0000**、每帧的投影量恒为 0.0027m（就是那一帧重力多走的一段）；从正下方给 6 m/s 向上的
## 冲量，球心离锚点一路从 2.4 → **0.686 m** 再荡回来（这是关节做不到的：它会把球钉在 2.4）。
##
## 为什么约束非写在球自己的 `_integrate_forces` 里：`PhysicsServer3D` 的外部积分回调会被
## RigidBody3D 节点自己覆盖（实测挂上去 0 次调用，连同 custom_integrator），而刚体的 transform
## 只有在物理步内改才被当成约束（在外面改 = 每物理帧瞬移一次刚体）。
##
## 绳子的视觉（会弯）：ROPE_SEGMENTS 段单位圆柱，位置由 RopeSim（scripts/rope_sim.gd）算出来——
## 每段长度硬性投影回 L/段数、两端钉在锚点和球上、中间的点受重力。绷直时它就是一条直线；
## 球靠近锚点时多出来的绳长在重力下垂成一圈（松弛）。单位圆柱的粗细仍由 rope_radius 给的
## **非均匀缩放**决定（rope_transform()，不能用 Basis.scaled()：那会缩放世界坐标的轴、
## 绳子一斜就被压扁），每渲染帧按**插值后**的位置重摆。

## 绳子的视觉分段数。16 段 → 每段 15cm，松弛垂成大圈时也够平滑（段间还叠了 rope_radius，
## 见 rope_transform() 的 overlap 参数）。纯视觉旋钮：物理上的绳长只有 rope_length 一个来源。
const ROPE_SEGMENTS := 16

## 松弛模拟的迭代轮数：约束是逐段传播的（Gauss-Seidel），轮数越少松弛的圈越"不肯长开"。
## 实测（球离锚点 1.8m、绳长 2.4m，探针 build/.tmp-check/probe_rope_iterations.gd）：
##   8 轮 → 总长 +2.57%、16 轮 +1.24%、**32 轮 +0.53%**、64 轮 +0.26%（绷直时恒为 0）
## 代价（探针 probe_rope_cost.gd，16 段）：32 轮每物理步 92.5 µs = 60Hz 下 0.55% 的帧预算、
## 240Hz 下 2.2%。取 32 是因为它把"松弛时绳子被拉长"压到 1.3cm 以内，肉眼看不出来。
const ROPE_ITERATIONS := 32

## 绳子**形状**自己的阻尼（1/s，只作用在中间点上，不碰球）：让松弛下来的绳子别永远抖。
const ROPE_SHAPE_DAMP := 2.0

## 绳子绷紧时对**球**的阻尼（1/s）。这是旧 PinJoint3D 的 `params/bias = 0.3` 的替代品：
## 让"摆几下会自己停下来"。选值刻度（60° 摆幅、球自身无空气阻尼，探针
## build/.tmp-check/probe_rope_damp2.gd，力学能 ½v²+g·h 的留存）：
##   不额外加（只靠约束的数值损耗）→ 60Hz 6s 后 62.6%、144Hz 82.0%（帧率越高速率越慢）
##   0.05（当前）                  → 60Hz **47.6%**、144Hz **62.1%**
##   0.10                          → 60Hz 36.1%、144Hz 47.0%
## 顺带纠正一条旧账：旧关节**不加空气阻尼时**实测 6s 还留着 94%（60Hz）/99%（144Hz），
## 也就是说当年的"每秒掉 9% 会自己停"是带着项目默认空气阻尼测的；现在这份阻尼是显式的、
## 写在代码里，60/144Hz 两个频率都实测过。物理频率 = 显示器刷新率（见 chamber_01），
## 而硬约束的数值损耗本身与帧率有关，所以上面两列数字不相等——这是这份实现已知的边界。
const ROPE_BALL_DAMP := 0.05

## 绳子视觉的半径（m）。1.5cm（绳径 3cm）只有球半径（0.3m）的 5%，看着就是一根细绳；
## 圆柱 8 边形在这个粗细上棱角已经小到看不出来。原值 0.03（用户看了实机后要求"细一点"）。
@export var rope_radius := 0.015

## 绳长（m）。**不是**旋钮：`_ready` 时按场景里摆好的"锚点→球心"距离现取，所以球摆多远
## 绳子就多长，只有一处定义。运行期改它不会有事，因为球会被约束到新半径上。
var rope_length := 0.0

@onready var _ball: Ball = $Ball
## 场景里那根单位圆柱：它既是**模板**（其余段由它复制），也是第一段
@onready var _rope_template: MeshInstance3D = $Rope

var _sim: RopeSim
var _segments: Array[MeshInstance3D] = []
## 上一物理帧的绳子形状 + 本渲染帧插值后的形状（物理 60Hz、渲染可能 144Hz）
var _previous_points := PackedVector3Array()
var _draw_points := PackedVector3Array()


func _ready() -> void:
	rope_length = global_position.distance_to(_ball.global_position)
	assert(rope_length > 0.01, "绳长必须 > 0：拴球节点不能和球摆在同一位置")
	_sim = RopeSim.new(global_position, _ball.global_position, rope_length, ROPE_SEGMENTS)
	_previous_points = _sim.points.duplicate()
	_draw_points = _sim.points.duplicate()
	# 绳约束挂进球的物理步（见 ball.gd 的 integrate_hook）
	_ball.integrate_hook = _integrate_ball
	_build_rope_segments()


func _exit_tree() -> void:
	# 球比拴球节点活得久的场景（换关卡）不该留着一个指向已释放对象的回调
	if _ball != null:
		_ball.integrate_hook = Callable()


## 把场景里那根单位圆柱当模板复制出 ROPE_SEGMENTS 段。模板自己也当第一段用，不多建节点。
func _build_rope_segments() -> void:
	# 绳子每渲染帧重摆，别让引擎的物理插值再插一次（相机也是这么干的）
	_rope_template.physics_interpolation_mode = Node3D.PHYSICS_INTERPOLATION_MODE_OFF
	_segments.append(_rope_template)
	for i in ROPE_SEGMENTS - 1:
		var segment := _rope_template.duplicate() as MeshInstance3D
		# duplicate() 不带名字（会变成 @MeshInstance3D@N），显式命名方便调试/用例点数
		segment.name = "Rope%d" % (i + 2)
		add_child(segment)
		_segments.append(segment)


## 绳子的形状每**物理帧**推进一步（画在 _process 里）。
## 两端都是权威位置：锚点 = 本节点（父方块被挪过绳子就跟着走），球 = 刚体自己。
## 推完之后两端的点**精确**等于这两个位置（RopeSim.step() 每轮迭代都会把两端钉回去），
## 所以这里不用再补一次。
func _physics_process(delta: float) -> void:
	_previous_points = _sim.points.duplicate()
	_sim.step(global_position, _ball.global_position, delta, _rope_gravity(),
			ROPE_SHAPE_DAMP, ROPE_ITERATIONS)


## 绳子中间点用的重力 = 项目默认重力 × 球的 `gravity_scale`（v0.2.65 起项目重力已经是玩家的
## 24 m/s²、球的缩放是 1，所以就是 24；将来若某颗球单独缩放，这个乘子仍然成立）
func _rope_gravity() -> Vector3:
	var gravity := float(ProjectSettings.get_setting("physics/3d/default_gravity"))
	return Vector3.DOWN * gravity * _ball.gravity_scale


## 每**渲染帧**按插值后的位置摆绳子的每一段。三条理由：
## ① 物理 60Hz、渲染 144Hz——不插值绳子会以物理帧为步进一颤一颤；
## ② 末端用球的 `get_global_transform_interpolated()`（插值后的渲染位置），
##    绳子才和屏幕上那颗球严丝合缝（节点位置是上一个物理帧的）；
## ③ 锚点每帧从 global_position 现取，不缓存——父方块要是被挪动过，绳子跟着走。
func _process(_delta: float) -> void:
	var fraction := clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0)
	for i in range(ROPE_SEGMENTS + 1):
		_draw_points[i] = _previous_points[i].lerp(_sim.points[i], fraction)
	_draw_points[0] = global_position
	_draw_points[ROPE_SEGMENTS] = _ball.get_global_transform_interpolated().origin
	for i in ROPE_SEGMENTS:
		_segments[i].global_transform = rope_transform(_draw_points[i], _draw_points[i + 1],
				rope_radius, rope_radius)


## 模拟出来的绳子总长。绷直时精确等于 rope_length；松弛时因为约束迭代没收敛完会略长一点
## （32 轮实测 +0.8%）。给用例和调试用：它是"绳子到底有没有被拉长"的直接证据。
func simulated_rope_length() -> float:
	return _sim.total_length()


## 纯函数：一根从 from 拉到 to、半径 radius 的圆柱的变换（本地 Y 轴 = 绳子方向）。
## `overlap` > 0 时两端各朝外多伸这么多，长度变成 span + 2×overlap——绳子是**分段**画的，
## 弯起来时相邻两段之间会露一个楔形缺口，让每段两端叠一点就把它盖住了（方向与中点不变）。
##
## 场景里的圆柱网格是**单位**的（高 1、半径 1，见 tether_ball.tscn），所以这里直接把基的
## 三条轴分别缩成 (radius, 长度, radius)。必须用 `Basis(x_axis, y_axis, z_axis)` 按**列**给轴
## ——这样缩放发生在绳子的局部坐标系里；用 `Basis.scaled()` 会去缩放世界坐标的轴，
## 绳子一旦倾斜就会被压扁。
##
## 参考轴不能和绳子平行（平行时叉积为零向量、整套基退化）：竖直的绳子改用世界 X 当参考。
## 拆出来当 static 函数是为了能在无头环境里直接钉住几何（见 test/unit/test_tether_ball.gd）。
static func rope_transform(from: Vector3, to: Vector3, radius: float,
		overlap := 0.0) -> Transform3D:
	var delta := to - from
	var span := delta.length()
	# 两端重合（球正好落在锚点上）时没有"方向"可言，退化成一根最短的圆柱，别产生 NaN
	if span < 0.0001:
		return Transform3D(Basis().scaled(Vector3(radius, 0.0001, radius)), from)
	var up := delta / span
	var reference := Vector3.UP if absf(up.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
	var right := reference.cross(up).normalized()
	var back := right.cross(up)
	return Transform3D(Basis(right * radius, up * (span + overlap * 2.0), back * radius),
			(from + to) * 0.5)


## 单向绳约束：球离锚点超过绳长就拉回球面、删掉向外的径向速度，再吃掉一点摆动能量
## （ROPE_BALL_DAMP）。没超过绳长时**什么都不做**——绳子只能拉、不能推，这就是"能松弛"。
func _integrate_ball(state: PhysicsDirectBodyState3D) -> void:
	var anchor := global_position
	var offset := state.transform.origin - anchor
	var distance := offset.length()
	if distance <= rope_length:
		return
	var direction := offset / distance
	state.transform.origin = anchor + direction * rope_length
	var radial := state.linear_velocity.dot(direction)
	if radial > 0.0:
		state.linear_velocity -= direction * radial
	state.linear_velocity *= exp(-ROPE_BALL_DAMP * state.step)
