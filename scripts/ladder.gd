class_name Ladder
extends Node3D

## 可攀爬的垂直梯子（v0.2.79；v0.2.80 接触式；v0.2.81 触发区收成梯子显示范围；
## v0.2.82 攀爬中可在接触区里水平移动）。
##
## **坐标约定**：节点原点在梯子**底部中心**，梯面所在的平面是局部 `z = 0`；局部 `+Z`
## 是玩家攀爬的那一侧（"朝外"），`+X` 是梯子的宽度方向，`+Y` 向上。旋转只绕 Y。
##
## 梯子本身**没有 PhysicsBody3D**：两根立柱 + 若干踏棍只是视觉，真正的"这里能爬"是
## 一个不可见的 `Area3D`（碰撞层 `LAYER = 8`、mask 0），玩家每帧用自己的胶囊做一次
## `intersect_shape` 查询它。所以梯子不挡玩家、不挡道具、不接压力板/感应门，也不会
## 和层 1/2/4 的任何东西发生碰撞。
##
## **攀爬不吸附、不锁位置**（v0.2.80）：玩家在触发区里朝梯子方向走就进入攀爬，停在
## **他自己所在的位置**；v0.2.82 起攀爬中方向键可以在接触区里水平移动（横向沿梯宽、
## 朝外/朝里沿梯深），玩家侧把它夹在"胶囊仍能碰到触发区"的范围里，不会走出去。
##
## **触发区 = 梯子的显示范围**（v0.2.81，用户「很远就碰到梯子了，我要的是梯子的显示
## 那样的范围」）：宽 = 梯宽 **0.7m**、高 = 梯高 + 0.05（底）+ 0.4（顶部接人段）=
## **4.45m**、深 = **0.1m**（梯面外 0~0.1m，覆盖立柱/踏棍那 5cm 的厚度再留一点余量）。
## 玩家胶囊与它重叠才算接触；胶囊半径 0.3m，所以玩家中心最近只能到梯面外约 0.3m——
## 换句话说必须**贴着梯子**。v0.2.80 那种从 0.25m 伸到 0.85m 的 0.6m 深外侧区已经删掉：
## 离梯面 0.45m 的玩家不再算碰到梯子。
##
## 到顶后仍然是 0.25s 平滑翻越到 `(0, height + 0.02, -mantle_depth)`，也就是平台顶面
## 内侧（本关是 0.8m 宽柱顶的正中）——柱顶只有 0.8m，必须落在中间才站得住。
##
## 本关的用法见 `chamber_01._build_ladder()`：挂在西南蓝柱的**东面**（x=-3.1），
## 梯子顶 = 柱顶 y=4.0，玩家从东侧（场地中央）走过来爬上去。

## 梯子触发区所在的碰撞层。项目现在用了 1（地形）、2（道具）、4（玩家），8 是空的。
const LAYER := 8
## 关卡里所有梯子都进这个组（用例数关卡里摆了几架）
const GROUP := "ladders"

## 到顶翻越的终点在梯面内侧多远（m）：本关 0.8m 宽的柱顶取 0.4 = 从梯面到柱顶正中
@export var mantle_depth := 0.4
## 梯子高度（m）。本关直接取柱子高度 4.0，保证"梯子顶 = 柱顶"
@export var height := 4.0
## 梯子宽度（m）。本关 0.7：柱面 0.8m，两边各留 5cm
@export var width := 0.7
## 相邻踏棍的间距（m）
@export var rung_spacing := 0.3

const RAIL_SIZE := 0.06
const RUNG_SIZE := 0.05
## 第一根踏棍离地多高（m）
const FIRST_RUNG_Y := 0.2

## 触发区（局部坐标）：**水平范围就是梯子的显示包围盒**——宽 = 梯宽、深 = 0.1m
## （梯面外 0~0.1m，覆盖立柱/踏棍那 5cm 的厚度再留一点余量）；竖直方向下沿多 0.05m。
## **顶部多伸出 0.4m**：这 0.4m 不是水平范围，是为了让玩家从柱顶迈出时（脚在 4.0 附近、
## 胶囊高 1.8m）身体段仍与触发区重叠——否则玩家中心刚越过柱顶边缘、胶囊下球已经缩到
## 够不到只有 0.1m 深的水平区，会直接漏下去（v0.2.81 调试实测 f=8 时 x=0.7486、
## find_ladder 已经是 null）。水平范围仍然是梯子显示的那一块：离梯面 0.45m 的玩家不算碰到。
const CATCH_DEPTH := 0.1
const CATCH_BOTTOM_PADDING := 0.05
const CATCH_TOP_PADDING := 0.4

const RAIL_COLOR := Color(1.0, 0.596, 0.0)
const RUNG_COLOR := Color(0.85, 0.85, 0.85)

var _catch: Area3D


func _ready() -> void:
	add_to_group(GROUP)
	_build_visual()
	_build_catch()


## 两根立柱 + 踏棍。踏棍从 0.2m 开始、每 rung_spacing 一根，最后一根不高于 height - 0.2m。
func _build_visual() -> void:
	var rail_material := StandardMaterial3D.new()
	rail_material.albedo_color = RAIL_COLOR
	rail_material.roughness = 0.8
	var rung_material := StandardMaterial3D.new()
	rung_material.albedo_color = RUNG_COLOR
	rung_material.roughness = 0.7

	# 立柱：贴着梯面稍微往外 2cm，避免视觉上嵌进柱子
	for i in 2:
		var rail := MeshInstance3D.new()
		rail.name = "Rail_%d" % i
		var box := BoxMesh.new()
		box.size = Vector3(RAIL_SIZE, height, RAIL_SIZE)
		box.material = rail_material
		rail.mesh = box
		rail.position = Vector3(
			(width * 0.5 - RAIL_SIZE * 0.5) * (1.0 if i == 0 else -1.0),
			height * 0.5, 0.02)
		add_child(rail)

	for i in rung_count():
		var rung := MeshInstance3D.new()
		rung.name = "Rung_%d" % i
		var box := BoxMesh.new()
		box.size = Vector3(width, RUNG_SIZE, RUNG_SIZE)
		box.material = rung_material
		rung.mesh = box
		rung.position = Vector3(0.0, FIRST_RUNG_Y + i * rung_spacing, 0.02)
		add_child(rung)


## 不可见的触发区。`monitoring = false`（它自己不需要检测任何东西），
## `monitorable = true` 让玩家的形状查询找得到它——真正的判定在玩家侧。
func _build_catch() -> void:
	_catch = Area3D.new()
	_catch.name = "Catch"
	_catch.collision_layer = LAYER
	_catch.collision_mask = 0
	_catch.monitoring = false
	_catch.monitorable = true

	var shape := CollisionShape3D.new()
	shape.name = "Shape"
	var box := BoxShape3D.new()
	box.size = Vector3(
		width,
		height + CATCH_BOTTOM_PADDING + CATCH_TOP_PADDING,
		CATCH_DEPTH)
	shape.shape = box
	shape.position = Vector3(
		0.0,
		height * 0.5 + (CATCH_TOP_PADDING - CATCH_BOTTOM_PADDING) * 0.5,
		CATCH_DEPTH * 0.5)
	_catch.add_child(shape)
	add_child(_catch)


## 踏棍数量：0.2、0.5、…，最后一根不超过 height - 0.2m。4.0m / 0.3m → 13 根。
func rung_count() -> int:
	if height < FIRST_RUNG_Y:
		return 0
	return int(floor((height - FIRST_RUNG_Y) / rung_spacing)) + 1


## 触发区节点（用例检查层/形状/是否在树里）
func catch_area() -> Area3D:
	return _catch


## 梯面朝外（玩家攀爬那一侧）的方向，已归一化
func outward() -> Vector3:
	return global_transform.basis.z.normalized()


## 梯子底部（世界 y）
func bottom_y() -> float:
	return (global_transform * Vector3.ZERO).y


## 梯子顶部（世界 y）
func top_y() -> float:
	return (global_transform * Vector3(0.0, height, 0.0)).y


## 到顶翻越的终点（世界坐标）：平台顶面内侧 mantle_depth 处、脚高 height + 0.02m。
## 注意这是**平滑翻越的终点**（0.25s），不是吸附点；玩家不会在攀爬开始时被拉到这里。
func mantle_point() -> Vector3:
	return global_transform * Vector3(0.0, height + 0.02, -mantle_depth)
