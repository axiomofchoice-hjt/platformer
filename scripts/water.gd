class_name Water
extends Node3D

## 会动的水面（v0.2.87 静态水；v0.2.89 用户要求「让水面动起来」）。
##
## **仍然不是流体模拟**：Water 自己不做浮力、游泳、流动，也没有碰撞；游泳/浮力在
## `player_controller` 里按这里给出的水面高度和池子范围判断。节点下只有一个
## `MeshInstance3D`（`Surface`），没有 `PhysicsBody3D` / `CollisionShape3D` / `Area3D`，
## 也没有 `_process` / `_physics_process`。水面的起伏、法线、反光全部由
## `scripts/shaders/water_surface.gdshader` 在 GPU 上用 `TIME` 算，CPU 每帧仍然什么都不做。
##
## **坐标约定**：节点原点就是水面中心，平面朝上；关卡把节点放到想要的水位高度。
## 水面所在的水平面就是 `global_position.y`，没有厚度。`is_underwater()` 以这个平面
## 和 `size` 的 XZ 范围判断一个世界坐标点是否在水里（相机、道具、用例都可以用）；
## `contains_xz()` 只看池子范围、`nearest_edge()` 给出最近池壁与朝外方向（游泳入水/爬出用）。
##
## **外观**：半透明浅蓝 + 低粗糙度（太阳高光）+ 4 组方向波（最大 0.025m，低于池沿）
## + 细碎涟漪法线；从水下往上看是背面，法线会翻转并稍微提亮。
##
## **水下渲染不在这里**：相机入水后的青蓝色调、雾、屏幕扭曲由 `UnderwaterEffect`
## 负责（见 `scripts/underwater_effect.gd`）。Water 只回答"这个点是不是在水面以下/池子里"。

## 水色（sRGB）。alpha 0.55：能看见水底，又明显是一层水；太低会像一块淡蓝色玻璃。
const COLOR := Color(0.10, 0.42, 0.58, 0.55)
## 波谷颜色（shader 里与 COLOR 混合）。
const DEEP_COLOR := Color(0.018, 0.105, 0.170, 1.0)
## 水面粗糙度：越小越像镜子。0.04 让太阳在斜看时有一个很窄的高光。
const ROUGHNESS := 0.04
## 高光强度与波幅/波速。波幅 0.025m：水面 0.22 + 0.025 = 0.245 < 池沿顶面 0.25。
const SPECULAR := 0.8
const WAVE_AMPLITUDE := 0.025
const WAVE_SPEED := 0.85
const RIPPLE_STRENGTH := 0.65

## 水面细分：7.5×5.5m 的面片切成 48×36 格（约 0.16m 一格），顶点波才看得出形状。
const SUBDIVISIONS := Vector2i(48, 36)

## 所有 Water 都进这个组（UnderwaterEffect 在没有显式 water 引用时可以按组找）。
const GROUP := "water"

const SHADER := preload("res://scripts/shaders/water_surface.gdshader")

## 水面尺寸（x = 宽、z = 深，米）。由关卡按池子内沿设置。
@export var size := Vector2(7.5, 5.5)

var _surface: MeshInstance3D
var _material: ShaderMaterial


func _ready() -> void:
	add_to_group(GROUP)
	_build_surface()


## 水面网格节点（用例查尺寸 / 材质 / 阴影设置用）。
func surface() -> MeshInstance3D:
	return _surface


## 水面材质（用例查 shader / 参数用）。
func material() -> ShaderMaterial:
	return _material


## 水面 shader（用例检查 TIME / 波形参数用）。
func shader() -> Shader:
	return _material.shader if _material != null else null


## 水面所在的水平面高度（世界 y）。
func surface_y() -> float:
	return (global_transform * Vector3.ZERO).y


## 世界坐标点是否在水面以下、并且在池子内沿的 XZ 范围内。
## `margin` 可以把判定范围往外/往里收（默认 0，正好是水面边缘）。
## 相机在水面以下但已经游出池子时不算水下——否则站在池边把镜头压低也会整屏变蓝。
func is_underwater(world_point: Vector3, margin := 0.0) -> bool:
	var local := global_transform.affine_inverse() * world_point
	if local.y >= 0.0:
		return false
	return _inside_xz(local, margin)


## 世界坐标点是否落在池子内沿的 XZ 范围内（**不看高度**）。
## 游泳/浮力用它判断"人在不在池子里"：水面以上、贴着池边也算在池子里，
## 真正决定是不是在水下的仍然是 `is_underwater()` / `surface_y()`。
func contains_xz(world_point: Vector3, margin := 0.0) -> bool:
	return _inside_xz(global_transform.affine_inverse() * world_point, margin)


func _inside_xz(local: Vector3, margin: float) -> bool:
	return absf(local.x) <= size.x * 0.5 + margin \
		and absf(local.z) <= size.y * 0.5 + margin


## 池子内沿上离 `world_point` 最近的一条边。返回字典：
##   `distance` = 点到边的水平距离（m，池内为正、池外为负）
##   `outward`  = 从池内指向池外的世界单位向量（池壁法线）
##   `point`    = 边上离这个点最近的位置（世界坐标，y = 水面高度）
## 游泳时的"爬出泳池"用它决定往哪一侧翻、落在哪一段池沿上。
## 池子没有有效尺寸（宽或深 ≤ 0）时返回空字典。
func nearest_edge(world_point: Vector3) -> Dictionary:
	if size.x <= 0.0 or size.y <= 0.0:
		return {}
	var local := global_transform.affine_inverse() * world_point
	var half := size * 0.5
	# 四条边各自的距离与朝外方向（局部空间；+Z 是池子的"南"）。
	var distances := [
		half.x + local.x,   # 西边（局部 -X）
		half.x - local.x,   # 东边（局部 +X）
		half.y + local.z,   # 北边（局部 -Z）
		half.y - local.z,   # 南边（局部 +Z）
	]
	var directions := [
		Vector3(-1.0, 0.0, 0.0),
		Vector3(1.0, 0.0, 0.0),
		Vector3(0.0, 0.0, -1.0),
		Vector3(0.0, 0.0, 1.0),
	]
	var best := 0
	for i in range(1, 4):
		if distances[i] < distances[best]:
			best = i
	var outward: Vector3 = directions[best]
	var edge_local := local
	# 把点投到选中的那条边上（另一轴夹在内沿范围内）。
	if best < 2:
		edge_local.x = outward.x * half.x
		edge_local.z = clampf(local.z, -half.y, half.y)
	else:
		edge_local.z = outward.z * half.y
		edge_local.x = clampf(local.x, -half.x, half.x)
	edge_local.y = 0.0
	return {
		"distance": float(distances[best]),
		"outward": (global_transform.basis * outward).normalized(),
		"point": global_transform * edge_local,
	}


func _build_surface() -> void:
	_material = _make_material()

	var plane := PlaneMesh.new()
	plane.orientation = PlaneMesh.FACE_Y
	plane.size = size
	plane.subdivide_width = SUBDIVISIONS.x
	plane.subdivide_depth = SUBDIVISIONS.y
	plane.material = _material

	_surface = MeshInstance3D.new()
	_surface.name = "Surface"
	_surface.mesh = plane
	# 半透明的水不该投一块实心阴影：投了会把水底压暗，看起来像一块蓝塑料。
	_surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_surface)


func _make_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	mat.set_shader_parameter("shallow_color", COLOR)
	mat.set_shader_parameter("deep_color", DEEP_COLOR)
	mat.set_shader_parameter("alpha", COLOR.a)
	mat.set_shader_parameter("wave_amplitude", WAVE_AMPLITUDE)
	mat.set_shader_parameter("wave_speed", WAVE_SPEED)
	mat.set_shader_parameter("ripple_strength", RIPPLE_STRENGTH)
	mat.set_shader_parameter("roughness", ROUGHNESS)
	mat.set_shader_parameter("specular", SPECULAR)
	return mat
