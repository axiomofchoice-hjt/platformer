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
