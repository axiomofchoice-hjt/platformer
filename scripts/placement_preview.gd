class_name PlacementPreview
extends Node3D

## 「这里可以放球」的预览框：**多个大圆**组成的线框球，画在球的落点上。
## 只在手持球、且落点合法时显示——判定与 player_controller.try_place() 共用同一个
## _placement_target()，所以「看到框」和「按下去一定放得下去」永远是同一件事。
##
## 环只建一次（单位半径），靠节点缩放适配球的半径：球半径 0.3m → 环半径 0.3m、环管约 6mm。

## 大圆的法线方向（一个方向一个圆）：3 个坐标轴 + 6 个「立方体面对角线」方向，一共 9 个大圆。
## 相邻法线的夹角在 45°~60° 之间，比只有 3 个正交圆均匀、密得多（v0.2.25 用户要求「再多一些大圆」）。
## 想更密就继续往这个列表里加方向（比如 4 条体对角线 (±1,±1,±1)/√3 → 13 个圆）。
const CIRCLE_NORMALS: Array[Vector3] = [
	Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1),
	Vector3(1, 1, 0), Vector3(1, -1, 0),
	Vector3(1, 0, 1), Vector3(1, 0, -1),
	Vector3(0, 1, 1), Vector3(0, 1, -1),
]
## 环管粗细（占半径的比例）：0.02 × 0.3m ≈ 6mm
const RING_THICKNESS := 0.02
const RING_SEGMENTS := 64
const TUBE_SEGMENTS := 6
## 白色、不吃光照（UNSHADED = 直接输出这个颜色），半透明让后面的画面还能透出来
const COLOR := Color(1.0, 1.0, 1.0, 0.9)


func _init() -> void:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = COLOR
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	for normal in CIRCLE_NORMALS:
		_add_ring(material, _basis_with_normal(normal))
	visible = false


## 让 TorusMesh（默认躺在 XZ 平面上，法线 = 局部 Y）躺到 normal 所指定的平面上
static func _basis_with_normal(normal: Vector3) -> Basis:
	var y_axis := normal.normalized()
	var reference := Vector3.RIGHT if absf(y_axis.dot(Vector3.UP)) > 0.9 else Vector3.UP
	var x_axis := reference.cross(y_axis).normalized()
	return Basis(x_axis, y_axis, x_axis.cross(y_axis))


func _add_ring(material: Material, basis: Basis) -> void:
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 1.0 - RING_THICKNESS
	torus.outer_radius = 1.0
	torus.rings = RING_SEGMENTS
	torus.ring_segments = TUBE_SEGMENTS
	ring.mesh = torus
	ring.material_override = material
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.transform = Transform3D(basis, Vector3.ZERO)
	add_child(ring)


## 在 position 处显示半径 radius 的球框架（世界坐标：调用方给的就是落点）
func show_at(position: Vector3, radius: float) -> void:
	global_position = position
	scale = Vector3.ONE * radius
	visible = true


## 各个大圆所在平面的法线（每个方向一个）
func plane_normals() -> Array[Vector3]:
	var normals: Array[Vector3] = []
	for ring in get_children():
		# 环躺在自己的 XZ 平面上，法线就是它的局部 Y 轴
		normals.append((ring as Node3D).transform.basis.y.normalized())
	return normals
