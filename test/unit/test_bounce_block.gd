extends GutTest


func _make_block() -> BounceBlock:
	var block := BounceBlock.new()
	add_child_autofree(block)
	return block


func test_head_on_bounce_keeps_95_percent_speed() -> void:
	var block := _make_block()
	var out := block.reflect_velocity(Vector3(0, -10, 0), Vector3.UP)
	assert_almost_eq(out.y, 9.5, 0.001)
	assert_almost_eq(out.x, 0.0, 0.001)
	assert_almost_eq(out.z, 0.0, 0.001)


func test_dropped_from_any_angle_keeps_95_percent_normal_speed() -> void:
	var block := _make_block()
	var incoming := Vector3(0, -4.0, 0)
	var out := block.reflect_velocity(incoming, Vector3.UP)
	assert_almost_eq(out.length() / incoming.length(), 0.95, 0.001)


func test_tangential_velocity_is_preserved() -> void:
	var block := _make_block()
	var out := block.reflect_velocity(Vector3(3, -10, 0), Vector3.UP)
	assert_almost_eq(out.x, 3.0, 0.001)
	assert_almost_eq(out.y, 9.5, 0.001)


func test_walking_across_pad_is_not_slowed() -> void:
	# 站在顶面横移时法向分量为 0，不应被 0.95 缩水，否则方块会像减速带
	var block := _make_block()
	var out := block.reflect_velocity(Vector3(4.317, 0, 0), Vector3.UP)
	assert_almost_eq(out.x, 4.317, 0.001)
	assert_almost_eq(out.y, 0.0, 0.001)


func test_side_hit_is_reflected_outward() -> void:
	var block := _make_block()
	var out := block.reflect_velocity(Vector3(5, 0, 0), Vector3.LEFT)
	assert_lt(out.x, 0.0)
	assert_almost_eq(out.x, -4.75, 0.001)


func test_bounce_factor_is_configurable() -> void:
	var block := _make_block()
	block.bounce_factor = 0.5
	var out := block.reflect_velocity(Vector3(0, -10, 0), Vector3.UP)
	assert_almost_eq(out.y, 5.0, 0.001)


func test_normal_does_not_need_to_be_normalized() -> void:
	var block := _make_block()
	var out := block.reflect_velocity(Vector3(0, -10, 0), Vector3(0, 7, 0))
	assert_almost_eq(out.y, 9.5, 0.001)


func test_physics_material_bounces_rigid_bodies() -> void:
	# RigidBody3D 走引擎恢复系数，与 reflect_velocity 共用 bounce_factor
	var block := _make_block()
	assert_not_null(block.physics_material_override)
	assert_almost_eq(block.physics_material_override.bounce, 0.95, 0.001)


func test_block_joins_bounce_group() -> void:
	var block := _make_block()
	assert_true(block.is_in_group(BounceBlock.GROUP))


func test_small_impact_does_not_bounce() -> void:
	# 站在方块上时每帧只有 g*dt≈0.53m/s 的法向速度，不应触发反弹
	var block := _make_block()
	assert_false(block.should_bounce(Vector3(0, -0.53, 0), Vector3.UP))


func test_real_impact_bounces() -> void:
	var block := _make_block()
	assert_true(block.should_bounce(Vector3(0, -9.0, 0), Vector3.UP))


func test_should_bounce_only_looks_at_normal_component() -> void:
	# 贴着顶面高速横移不该被当成需要反弹
	var block := _make_block()
	assert_false(block.should_bounce(Vector3(20, -0.5, 0), Vector3.UP))


func test_min_bounce_speed_is_configurable() -> void:
	var block := _make_block()
	block.min_bounce_speed = 12.0
	assert_false(block.should_bounce(Vector3(0, -9.0, 0), Vector3.UP))
	assert_true(block.should_bounce(Vector3(0, -13.0, 0), Vector3.UP))
