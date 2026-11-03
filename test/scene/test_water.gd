extends "res://test/scene_case.gd"

## 静态水面（v0.2.87，用户要求「制作水，只要静态的水就行」）。
##
## 这些用例钉住三件事：① 它是一块**水平的**半透明蓝色平面；② 它**没有碰撞**（玩家/道具
## 直接穿过水面，落在池底）；③ 它**没有每帧逻辑**（静态，不做流动/波浪动画）。
## 池沿、池底这些池子几何属于关卡，见 test_chamber_01 里的水池用例。


func _make_water(size := Vector2(4.0, 3.0), pos := Vector3.ZERO) -> Water:
	var water := Water.new()
	# 先设尺寸再进树：Water._ready() 会按 size 建网格
	water.size = size
	water.position = pos
	add_child_autofree(water)
	return water


func test_the_surface_is_a_horizontal_transparent_plane() -> void:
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
	assert_almost_eq(plane.get_aabb().size.y, 0.0, 0.001, "水面是一张没有厚度的平面")
	assert_almost_eq(surface.global_position.y, 2.0, 0.001,
		"Water 节点原点就是水面高度（关卡按这个摆水位）")

	var mat := water.material()
	assert_not_null(mat, "水面应有材质")
	if mat == null:
		return
	assert_eq(mat.transparency, BaseMaterial3D.TRANSPARENCY_ALPHA, "水面必须是半透明的")
	assert_almost_eq(mat.albedo_color.a, Water.COLOR.a, 0.001, "水的 alpha 应保持设计值")
	assert_lt(mat.albedo_color.a, 1.0, "全不透明就不是水了")
	assert_lt(mat.roughness, 0.2, "水应足够光滑，能看出太阳高光")
	assert_true(mat.normal_enabled, "静态细波纹应通过法线贴图表现")
	assert_true(mat.normal_texture is NoiseTexture2D, "波纹法线贴图应由噪声一次性生成")
	if mat.normal_texture is NoiseTexture2D:
		var normal_map := mat.normal_texture as NoiseTexture2D
		assert_true(normal_map.as_normal_map, "噪声纹理必须按法线贴图解释")
		assert_true(normal_map.seamless, "波纹应无缝平铺，平铺 4×4 时不能看到接缝")

	# 投实心阴影会把水底压暗，看起来像一块蓝塑料——水面自己不能投影
	assert_eq(surface.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		"半透明水面不应投实心阴影")


func test_the_water_has_no_collision_and_no_per_frame_logic() -> void:
	_make_floor(Vector3(20.0, 1.0, 20.0))  # 顶面 y=0
	var water := _make_water(Vector2(4.0, 3.0), Vector3(0.0, 1.0, 0.0))
	await wait_physics_frames(1)

	# 节点里只有一块视觉网格：没有 PhysicsBody3D / Area3D / CollisionShape3D
	assert_eq(water.get_child_count(), 1, "Water 下应只有 Surface 一个子节点")
	for child in water.get_children():
		assert_false(child is CollisionObject3D, "%s 不能参与物理（静态水没有碰撞）" % child.name)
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

	# 静态：没有 _process / _physics_process，也没有会自己动的子节点
	assert_false(water.has_method("_process"), "静态水不该每帧更新")
	assert_false(water.has_method("_physics_process"), "静态水不该参与物理帧")
	assert_eq(water.find_children("*", "AnimationPlayer", true, false).size(), 0,
		"静态水里不该有 AnimationPlayer（会动起来）")
	assert_eq(water.find_children("*", "Timer", true, false).size(), 0,
		"静态水里不该有 Timer（会动起来）")
