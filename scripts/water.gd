class_name Water
extends Node3D

## 静态水面（v0.2.87，用户要求「制作水，只要静态的水就行」）。
##
## **这是纯视觉的一块水平面，不是流体模拟**：没有流动、波浪动画、浮力、游泳，
## 也没有任何碰撞体。节点下只有一个 `MeshInstance3D`（`Surface`），没有 `PhysicsBody3D` /
## `CollisionShape3D` / `Area3D`，也没有 `_process` / `_physics_process`——摆在那里之后
## 每帧什么都不做。水底、池沿这些"池子"的几何由关卡自己搭（见 `chamber_01._build_water()`）。
##
## **坐标约定**：节点原点就是水面中心，平面朝上；关卡把节点放到想要的水位高度。
## 水面所在的水平面就是 `global_position.y`，没有厚度。
##
## **外观**：半透明浅蓝 + 低粗糙度（太阳会打出高光）+ 一张**静态**的法线贴图当细波纹。
## 波纹来自 `FastNoiseLite` 生成一次的法线纹理，**不含 `TIME`**，所以水面不会动——
## 要流动/起伏是另一件事，需要时再加，不要偷偷把这里改成每帧更新。

## 水色（sRGB）。alpha 0.55：能看见水底，又明显是一层水；太低会像一块淡蓝色玻璃。
const COLOR := Color(0.10, 0.42, 0.58, 0.55)
## 水面粗糙度：越小越像镜子。0.04 让太阳在斜看时有一个很窄的高光。
const ROUGHNESS := 0.04
## 法线贴图的强度与平铺次数。静态细波纹，不随时间变化。
const NORMAL_SCALE := 0.35
const UV_TILE := 4.0

## 水面尺寸（x = 宽、z = 深，米）。由关卡按池子内沿设置。
@export var size := Vector2(7.5, 5.5)

var _surface: MeshInstance3D
var _material: StandardMaterial3D


func _ready() -> void:
	_build_surface()


## 水面网格节点（用例查尺寸 / 材质 / 阴影设置用）。
func surface() -> MeshInstance3D:
	return _surface


## 水面材质（用例查透明度 / 法线贴图用）。
func material() -> StandardMaterial3D:
	return _material


func _build_surface() -> void:
	_material = _make_material()

	var plane := PlaneMesh.new()
	plane.orientation = PlaneMesh.FACE_Y
	plane.size = size
	plane.material = _material

	_surface = MeshInstance3D.new()
	_surface.name = "Surface"
	_surface.mesh = plane
	# 半透明的水不该投一块实心阴影：投了会把水底压暗，看起来像一块蓝塑料。
	_surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_surface)


func _make_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = COLOR
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.roughness = ROUGHNESS
	mat.metallic = 0.0
	# 高光稍微给足一点：太阳的低角度高光是"这是水面"最直接的视觉线索。
	mat.metallic_specular = 0.8
	# 从水下看也要能看见水面（玩家眼睛始终在水上，但道具/摄像机可能从下方经过）
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	# 静态细波纹：法线贴图只生成一次，不接 TIME、不滚动。
	mat.normal_enabled = true
	mat.normal_texture = _static_ripple_normal_map()
	mat.normal_scale = NORMAL_SCALE
	mat.uv1_scale = Vector3(UV_TILE, UV_TILE, 1.0)
	return mat


## 一次性生成的**静态**波纹法线贴图。256×256、无缝平铺；没有动画。
func _static_ripple_normal_map() -> NoiseTexture2D:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.035
	noise.fractal_octaves = 3

	var texture := NoiseTexture2D.new()
	texture.width = 256
	texture.height = 256
	texture.seamless = true
	texture.as_normal_map = true
	texture.noise = noise
	return texture
