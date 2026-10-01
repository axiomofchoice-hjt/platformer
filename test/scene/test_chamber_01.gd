extends "res://test/scene_case.gd"

## 关卡（chamber_01）的生成结果契约：地形、光照、玻璃、可站立平台。


func test_chamber_generates_terrain_bodies() -> void:
	var chamber := _spawn_chamber()
	await wait_physics_frames(2)
	var bodies := 0
	for child in chamber.get_children():
		if child is StaticBody3D:
			bodies += 1
	assert_gte(bodies, 15)


func test_floor_exists_and_player_stands_on_it() -> void:
	_spawn_chamber_with_player()
	await wait_physics_frames(40)
	assert_true(_player.is_on_floor())


func test_chamber_has_interior_lights() -> void:
	var chamber := _spawn_chamber()
	await wait_physics_frames(2)
	var omnis := 0
	var shadows := 0
	for child in chamber.get_children():
		if child is OmniLight3D:
			omnis += 1
			if child.shadow_enabled:
				shadows += 1
	assert_gte(omnis, 2)
	assert_eq(shadows, omnis)


func test_jumpable_platform_top_is_reachable() -> void:
	_spawn_chamber_with_player()
	await wait_physics_frames(5)
	_player.global_position = Vector3(4, 1.2, 0)
	_player.velocity = Vector3.ZERO
	await wait_physics_frames(30)
	assert_lt(absf(_player.global_position.y - 1.0), 0.1)
	assert_true(_player.is_on_floor())


func test_glass_is_clear_and_casts_no_shadow() -> void:
	# 玻璃要够透明，且不能投实心阴影——投阴影会把它挡住的画面压暗，看起来像不透明
	var chamber := _spawn_chamber()
	await wait_physics_frames(2)
	var glass := 0
	for child in chamber.get_children():
		if not (child is StaticBody3D):
			continue
		var mesh := child.get_child(0) as MeshInstance3D
		if mesh == null or mesh.mesh == null:
			continue
		var mat := mesh.mesh.material as StandardMaterial3D
		if mat == null or mat.albedo_color.a >= 1.0:
			continue
		glass += 1
		assert_lt(mat.albedo_color.a, 0.25, "%s 应足够透明" % child.name)
		assert_eq(mat.transparency, BaseMaterial3D.TRANSPARENCY_ALPHA)
		assert_eq(mesh.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
			"%s 不应投实心阴影" % child.name)
	assert_gte(glass, 3, "关卡里应有 3 块玻璃")


func test_terrain_surfaces_carry_the_bounce_material() -> void:
	# 弹性由**表面**提供（球自身恢复系数是 0，见 chamber_01.gd 的 TERRAIN_BOUNCE）：
	# 每块非弹跳地形都要带这份材质，且与球自身相加后 < 1.0——Godot 是双方相加再夹到 1，
	# 两边都非零就会变成完全弹性（v0.2.29 修的"球在弹跳方块上永远弹不停"就是这个）。
	var chamber := _spawn_chamber()
	await wait_physics_frames(2)
	var ball := BallScene.instantiate() as RigidBody3D
	add_child_autofree(ball)
	var ball_bounce := 0.0
	if ball.physics_material_override != null:
		ball_bounce = ball.physics_material_override.bounce

	var checked := 0
	var pads := 0
	for child in chamber.get_children():
		if not (child is StaticBody3D):
			continue
		if child is BounceBlock:
			pads += 1
			continue  # 弹跳方块自带材质，由 test_bounce_block 管
		checked += 1
		var material := (child as StaticBody3D).physics_material_override
		assert_not_null(material, "%s 应带地形物理材质" % child.name)
		if material == null:
			continue  # 断言不会中断用例，缺材质时别再解引用
		assert_almost_eq(material.bounce, ChamberScript.TERRAIN_BOUNCE, 0.001,
			"%s 的恢复系数应是 TERRAIN_BOUNCE" % child.name)
		assert_lt(ball_bounce + material.bounce, 1.0,
			"%s 与球相加后应 < 1.0，否则球弹不停" % child.name)
	assert_gte(checked, 15, "关卡里应有足够多的白盒表面")
	assert_gte(pads, 2, "关卡里应有 2 块弹跳方块")
