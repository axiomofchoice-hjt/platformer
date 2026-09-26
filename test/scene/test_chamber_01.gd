extends GutTest

const ChamberScene := preload("res://scenes/levels/chamber_01.tscn")


func test_chamber_generates_terrain_bodies() -> void:
	var chamber := ChamberScene.instantiate()
	add_child_autofree(chamber)
	await wait_physics_frames(2)
	var bodies := 0
	for child in chamber.get_children():
		if child is StaticBody3D:
			bodies += 1
	assert_gte(bodies, 15)


func test_floor_exists_and_player_stands_on_it() -> void:
	var chamber := ChamberScene.instantiate()
	add_child_autofree(chamber)
	var player: CharacterBody3D = chamber.get_node("Player")
	await wait_physics_frames(40)
	assert_true(player.is_on_floor())


func test_chamber_has_interior_lights() -> void:
	var chamber := ChamberScene.instantiate()
	add_child_autofree(chamber)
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
	var chamber := ChamberScene.instantiate()
	add_child_autofree(chamber)
	var player: CharacterBody3D = chamber.get_node("Player")
	await wait_physics_frames(5)
	player.global_position = Vector3(4, 1.2, 0)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(30)
	assert_lt(absf(player.global_position.y - 1.0), 0.1)
	assert_true(player.is_on_floor())


func test_glass_is_clear_and_casts_no_shadow() -> void:
	# 玻璃要够透明，且不能投实心阴影——投阴影会把它挡住的画面压暗，看起来像不透明
	var chamber := ChamberScene.instantiate()
	add_child_autofree(chamber)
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
