class_name PlacementPreview
extends Node3D

## 「这里可以放下」的预览框，跟着手里的道具换两种画法（判定与显示条件只有一份，见下）：
##   - **球**（各向同性）：线框球 = 1 条**赤道** + MERIDIAN_COUNT 条**经线**（v0.2.26/27 定的画法）；
##   - **方块**（有朝向）：线框方块 = 12 条棱，位置和朝向就是放下后的位姿——球那边看不出朝向，
##     方块必须让玩家看出会以哪个面、转到什么角度落下去。
## 只在手持道具、且落点合法时显示：判定与 player_controller.try_place() 共用同一个
## `_placement_pose()`，所以「看到框」和「按下去一定放得下去」永远是同一件事。
##
## 两组几何都是**单位尺寸建一次**，靠各自的缩放适配，所以画法一次定死、运行期只是摆位姿：
## 球半径 0.3m → 环半径 0.3m、环管约 6mm；方块边长 1m → 棱厚 2cm（与环管同刻度）。

## 经线条数：12 → 每 15° 一条。经线的平面过 Y 轴，所以其法线垂直于 Y、只落在 XZ 平面上；
## 法线绕 Y 每 180°/N 转一条就够——法线 n 与 -n 是同一个平面，转半圈正好走完所有经线。
## v0.2.25 试过 9 个圆（额外加了 4 个斜的「面对角线」圆）太挤，v0.2.26 按用户要求只留经线和赤道，
## v0.2.27 再把经线加密到 12 条（每 15° 一条，加赤道共 13 个圆）。
## 想加减经线只改这里（12 → 每 15° 一条；4 → 每 45° 一条；2 → 每 90° 一条）。
const MERIDIAN_COUNT := 12
const EQUATOR_NORMAL := Vector3(0.0, 1.0, 0.0)
## 环管粗细（占半径的比例）：0.02 × 0.3m ≈ 6mm
const RING_THICKNESS := 0.02
const RING_SEGMENTS := 64
const TUBE_SEGMENTS := 6
## 方块棱的粗细（占边长的比例，与 RING_THICKNESS 同刻度）：0.02 × 1m = 2cm
const EDGE_THICKNESS := 0.02
## 线框方块有几条棱（用例靠它核对建出来的节点数）
const EDGE_COUNT := 12
## 白色、不吃光照（UNSHADED = 直接输出这个颜色），半透明让后面的画面还能透出来
const COLOR := Color(1.0, 1.0, 1.0, 0.9)

## 线框球那一组（球用）与线框方块那一组（方块用）：两者互斥显示，位姿都由 show_* 摆
var _sphere: Node3D
var _box: Node3D


func _init() -> void:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = COLOR
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_sphere = Node3D.new()
	_sphere.name = "Sphere"
	add_child(_sphere)
	for normal in circle_normals():
		_add_ring(material, _basis_with_normal(normal))
	_box = Node3D.new()
	_box.name = "Box"
	add_child(_box)
	_add_edges(material)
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
	_sphere.add_child(ring)


## 单位线框方块的 12 条棱：每根局部轴 4 条（另外两轴取 ±0.5），每条是一个细长方盒。
## 缩放整组时会连带把棱的粗细一起缩放，所以方块是立方体时四周一样粗（边长相等的特殊情况）；
## 换成非立方体的长方体，棱的粗细会随轴不同（要更讲究就得改成"每条棱单独摆、而不是整组缩放"）。
func _add_edges(material: Material) -> void:
	for axis in 3:
		var size := Vector3(EDGE_THICKNESS, EDGE_THICKNESS, EDGE_THICKNESS)
		size[axis] = 1.0
		for first in [-0.5, 0.5]:
			for second in [-0.5, 0.5]:
				var offset := Vector3.ZERO
				offset[(axis + 1) % 3] = first
				offset[(axis + 2) % 3] = second
				var edge := MeshInstance3D.new()
				var mesh := BoxMesh.new()
				mesh.size = size
				edge.mesh = mesh
				edge.material_override = material
				edge.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				edge.position = offset
				_box.add_child(edge)


## 在线框球模式下显示：位置 = 球心（世界坐标，调用方给的就是落点），缩放 = 半径
func show_sphere(position: Vector3, radius: float) -> void:
	_box.visible = false
	_sphere.visible = true
	_sphere.global_transform = Transform3D(Basis().scaled(Vector3.ONE * radius), position)
	visible = true


## 在线框方块模式下显示：位置 + 朝向 = 放下后的位姿，缩放 = 方块尺寸
## （先摆位姿再设缩放：位姿里不带缩放，顺序反了会被覆盖成 1）
func show_box(pose: Transform3D, size: Vector3) -> void:
	_sphere.visible = false
	_box.visible = true
	_box.global_transform = pose
	_box.scale = size
	visible = true


## 线框球那一组（用例靠它量缩放与位置）
func sphere_node() -> Node3D:
	return _sphere


## 线框方块那一组（用例靠它量尺寸与朝向）
func box_node() -> Node3D:
	return _box


## 各个大圆所在平面的法线（每个方向一个）
func plane_normals() -> Array[Vector3]:
	var normals: Array[Vector3] = []
	for ring in _sphere.get_children():
		# 环躺在自己的 XZ 平面上，法线就是它的局部 Y 轴
		normals.append((ring as Node3D).transform.basis.y.normalized())
	return normals
