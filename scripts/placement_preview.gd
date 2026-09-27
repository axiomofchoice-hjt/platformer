class_name PlacementPreview
extends Node3D

## 「这里可以放球」的预览框：**多个大圆**组成的线框球，画在球的落点上。
## 只在手持球、且落点合法时显示——判定与 player_controller.try_place() 共用同一个
## _placement_target()，所以「看到框」和「按下去一定放得下去」永远是同一件事。
##
## 环只建一次（单位半径），靠节点缩放适配球的半径：球半径 0.3m → 环半径 0.3m、环管约 6mm。

## 大圆分成两类，跟地球仪一样：1 条**赤道** + MERIDIAN_COUNT 条**经线**（过南北极）。
## 赤道的平面法线 = ±Y；经线的平面过 Y 轴，所以其法线垂直于 Y、只落在 XZ 平面上。
## 经线的法线绕 Y 每 180°/N 转一条就够——法线 n 与 -n 是同一个平面，转半圈正好走完所有经线。
## v0.2.25 试过 9 个圆（额外加了 4 个斜的「面对角线」圆）太挤，v0.2.26 按用户要求只留经线和赤道，
## v0.2.27 再把经线加密到 12 条（每 15° 一条，加赤道共 13 个圆）。
## 想加减经线只改 MERIDIAN_COUNT（12 → 每 15° 一条；4 → 每 45° 一条；2 → 每 90° 一条）。
const MERIDIAN_COUNT := 12
const EQUATOR_NORMAL := Vector3(0.0, 1.0, 0.0)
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
	for normal in circle_normals():
		_add_ring(material, _basis_with_normal(normal))
	visible = false


## 所有大圆的平面法线：第 0 个是赤道，其余 MERIDIAN_COUNT 个是等夹角的经线
static func circle_normals() -> Array[Vector3]:
	var normals: Array[Vector3] = [EQUATOR_NORMAL]
	for i in MERIDIAN_COUNT:
		var angle := PI * float(i) / float(MERIDIAN_COUNT)
		normals.append(Vector3(cos(angle), 0.0, sin(angle)).normalized())
	return normals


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
