extends "res://test/scene_case.gd"

## 水面（v0.2.87 静态；v0.2.89 用户要求「让水面动起来」）。
##
## 这些用例钉住四件事：① 它是一块**水平的**半透明蓝色平面，且顶点被细分成小格；
## ② 起伏/法线由 shader 的 `TIME` 在 GPU 上算，**CPU 仍然没有每帧逻辑**；③ 它**没有碰撞**
## （玩家/道具直接穿过水面，落在池底）；④ `is_underwater()` 能正确判断一个世界坐标点是否
## 在水面以下、池子范围内。池沿/池壁/池底属于关卡，见 test_chamber_01 的水池用例；
## 相机入水后的青蓝色调/雾/屏幕扭曲见 test_underwater.gd。


func _make_water(size := Vector2(4.0, 3.0), pos := Vector3.ZERO) -> Water:
	var water := Water.new()
	# 先设尺寸再进树：Water._ready() 会按 size 建网格
	water.size = size
	water.position = pos
	add_child_autofree(water)
	return water


func test_the_surface_is_a_horizontal_transparent_animated_plane() -> void:
	var water := _make_water(Vector2(4.0, 3.0), Vector3(1.0, 2.0, 3.0))
	await wait_physics_frames(1)

	var surface := water.surface()
	assert_not_null(surface, "水面应有 Surface 网格节点")
	if surface == null:
		return
	assert_eq(surface.name, "Surface")
	var plane := surface.mesh as PlaneMesh
	assert_not_null(plane, "水面应是 PlaneMesh")
	if plane == null:
		return
	assert_almost_eq(plane.size.x, 4.0, 0.001, "水面宽度应等于 Water.size.x")
	assert_almost_eq(plane.size.y, 3.0, 0.001, "水面深度应等于 Water.size.y")
	assert_eq(plane.orientation, PlaneMesh.FACE_Y, "水面必须水平朝上，不能立起来")
	assert_almost_eq(plane.get_aabb().size.y, 0.0, 0.001, "水面基础网格是一张没有厚度的平面")
	assert_almost_eq(surface.global_position.y, 2.0, 0.001,
		"Water 节点原点就是水面高度（关卡按这个摆水位）")
	# 顶点波要有足够顶点才看得出形状；一个 1×1 的 PlaneMesh 位移了也只是整块平移。
	assert_gte(plane.subdivide_width, 24, "水面宽度方向应细分，顶点波才有形状")
	assert_gte(plane.subdivide_depth, 18, "水面深度方向应细分，顶点波才有形状")

	var mat := water.material()
	assert_not_null(mat, "水面应有材质")
	if mat == null:
		return
	assert_true(mat is ShaderMaterial, "动起来的水面应由 shader 在 GPU 上算（不是 CPU 改顶点）")
	var shader := water.shader()
	assert_not_null(shader, "材质上应挂着水面 shader")
	if shader == null:
		return
	# TIME 是唯一的动画来源：没有 AnimationPlayer / Timer，也没有 _process。
	assert_true(shader.code.contains("TIME"), "水面 shader 必须用 TIME 让波纹动起来")
	assert_true(shader.code.contains("wave_height"), "水面 shader 应真的有波形函数")
	assert_true(shader.code.contains("cull_disabled"),
		"水面必须双面可见：相机在水下时要能看见水面（v0.2.90）")
	assert_true(shader.code.contains("blend_mix"), "水面应是混合的半透明材质")

	var amplitude := float(mat.get_shader_parameter("wave_amplitude"))
	var speed := float(mat.get_shader_parameter("wave_speed"))
	assert_gt(amplitude, 0.0, "波幅必须大于 0，否则水面不会起伏")
	assert_lt(amplitude, 0.05, "波幅要小：水面 0.22 + 波幅不能高过 0.25 的池沿")
	assert_gt(speed, 0.0, "波速必须大于 0，否则 TIME 不会带来运动")
	var color: Color = mat.get_shader_parameter("shallow_color")
	assert_almost_eq(color.a, Water.COLOR.a, 0.001, "水的 alpha 应保持设计值")
	assert_lt(color.a, 1.0, "全不透明就不是水了")

	# 投实心阴影会把水底压暗，看起来像一块蓝塑料——水面自己不能投影
	assert_eq(surface.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		"半透明水面不应投实心阴影")


func test_water_knows_which_points_are_under_it() -> void:
	var water := _make_water(Vector2(4.0, 3.0), Vector3(1.0, 2.0, 3.0))
	await wait_physics_frames(1)

	assert_almost_eq(water.surface_y(), 2.0, 0.001, "水面高度 = 节点世界 y")
	assert_true(water.is_underwater(Vector3(1.0, 1.9, 3.0)), "水面以下、池子中心应算水下")
	assert_true(water.is_underwater(Vector3(1.0, -20.0, 3.0)), "水面以下多深都算水下")
	assert_true(water.is_underwater(Vector3(2.99, 1.0, 4.49)), "内沿边缘以内应算水下")
	assert_false(water.is_underwater(Vector3(1.0, 2.0, 3.0)), "刚好在水面上不算水下")
	assert_false(water.is_underwater(Vector3(1.0, 2.1, 3.0)), "水面以上不算水下")
	assert_false(water.is_underwater(Vector3(3.01, 1.0, 3.0)), "水面以下但在池子外不算水下")
	assert_false(water.is_underwater(Vector3(1.0, 1.0, 4.51)), "水面以下但在池子外不算水下")
	# margin 给相机/边界留余量用：正数把判定范围往外放。
	assert_true(water.is_underwater(Vector3(3.05, 1.0, 3.0), 0.1),
		"给 0.1m 的 margin 时，边缘外 5cm 仍应算水下")


func test_the_water_has_no_collision_and_no_per_frame_logic() -> void:
	_make_floor(Vector3(20.0, 1.0, 20.0))  # 顶面 y=0
	var water := _make_water(Vector2(4.0, 3.0), Vector3(0.0, 1.0, 0.0))
	await wait_physics_frames(1)

	# 节点里只有一块视觉网格：没有 PhysicsBody3D / Area3D / CollisionShape3D
	assert_eq(water.get_child_count(), 1, "Water 下应只有 Surface 一个子节点")
	for child in water.get_children():
		assert_false(child is CollisionObject3D, "%s 不能参与物理（水没有碰撞）" % child.name)
		assert_false(child is CollisionShape3D, "%s 不能是碰撞形状" % child.name)

	# 从水面上方垂直打一条射线：水面不能挡住它，应直接打到 y=0 的地板
	var from := Vector3(0.0, 3.0, 0.0)
	var to := Vector3(0.0, -1.0, 0.0)
	var query := PhysicsRayQueryParameters3D.create(from, to, 1)
	var hit := water.get_world_3d().direct_space_state.intersect_ray(query)
	assert_false(hit.is_empty(), "射线应打到地板（说明测试夹具正常）")
	if not hit.is_empty():
		assert_almost_eq(hit.position.y, 0.0, 0.01,
			"水面不应挡射线：命中高度应是地板 y=0，而不是水面 y=1.0（实测 %.3f）" % hit.position.y)

	# 动的是 shader，不是 CPU：没有 _process / _physics_process，也没有会自己动的子节点
	assert_false(water.has_method("_process"), "水面不该在 CPU 每帧更新（动画在 shader 里）")
	assert_false(water.has_method("_physics_process"), "水面不该参与物理帧")
	assert_eq(water.find_children("*", "AnimationPlayer", true, false).size(), 0,
		"水面里不该有 AnimationPlayer")
	assert_eq(water.find_children("*", "Timer", true, false).size(), 0,
		"水面里不该有 Timer")


## 游泳用的范围/池边查询（v0.2.93）：`contains_xz()` 只看 XZ、`nearest_edge()`
## 返回最近池壁的距离、朝外方向和落点。爬出泳池的动作在 test_swimming.gd 里端到端钉。
func test_water_reports_its_edges_for_swimming_and_climbing_out() -> void:
	var water := _make_water(Vector2(4.0, 3.0), Vector3(1.0, 2.0, 3.0))
	await wait_physics_frames(1)

	assert_true(water.contains_xz(Vector3(1.0, 2.0, 3.0)), "池子中心应在 XZ 范围内")
	assert_true(water.contains_xz(Vector3(1.0, -20.0, 3.0)), "水面以下很深处仍应在池子的 XZ 范围内")
	assert_true(water.contains_xz(Vector3(1.0, 20.0, 3.0)), "水面以上也属于池子的 XZ 范围（contains_xz 不看高度）")
	assert_false(water.contains_xz(Vector3(3.01, 1.0, 3.0)), "内沿外 1cm 不算在池子里")
	assert_true(water.contains_xz(Vector3(3.05, 1.0, 3.0), 0.1), "margin 应把范围往外放")

	# 东壁：内沿 x=3.0；点在 x=2.8 时距离 0.2，朝外 +X，最近点是 (3, 2, 3)
	var east := water.nearest_edge(Vector3(2.8, 1.0, 3.0))
	assert_almost_eq(float(east["distance"]), 0.2, 0.001, "到东壁的距离")
	assert_almost_eq((east["outward"] as Vector3).x, 1.0, 0.001, "东壁朝外应是 +X")
	assert_almost_eq((east["point"] as Vector3).x, 3.0, 0.001, "最近点应在东内沿")
	assert_almost_eq((east["point"] as Vector3).y, 2.0, 0.001, "最近点 y 应在水面高度")
	assert_almost_eq((east["point"] as Vector3).z, 3.0, 0.001, "最近点 z 应保持")

	# 北壁：内沿 z=1.5；朝外 -Z
	var north := water.nearest_edge(Vector3(1.0, 1.0, 1.8))
	assert_almost_eq(float(north["distance"]), 0.3, 0.001, "到北壁的距离")
	assert_almost_eq((north["outward"] as Vector3).z, -1.0, 0.001, "北壁朝外应是 -Z")

	# 池子外：距离为负，方向仍指向最近的池外
	var outside := water.nearest_edge(Vector3(4.0, 1.0, 3.0))
	assert_almost_eq(float(outside["distance"]), -1.0, 0.001, "池外点的距离是负的")
	assert_almost_eq((outside["outward"] as Vector3).x, 1.0, 0.001, "池外仍取最近的那条边")

	# 零尺寸是退化情况：不能返回一个除零/NaN 的边
	var empty := Water.new()
	empty.size = Vector2.ZERO
	assert_true(empty.nearest_edge(Vector3.ZERO).is_empty(), "没有面积的水面不应给出池边")
	empty.free()
