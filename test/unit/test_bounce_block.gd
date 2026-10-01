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


func test_ball_and_pad_restitution_combine_to_bounce_factor() -> void:
	# Godot 的恢复系数是碰撞双方**相加**再夹到 1（实测：刚体 0.4 ⊕ 方块 0.3 → 0.70，
	# 取最大值的规则会得到 0.40）。所以"球撞方块"的有效恢复系数 = 两者之和，
	# 两边都写非零值就会叠到 1.0 变成完全弹性——v0.2.29 修的"球在方块上永远弹不停"。
	var block := _make_block()
	var ball := preload("res://scenes/ball.tscn").instantiate() as RigidBody3D
	add_child_autofree(ball)
	var ball_bounce := 0.0
	if ball.physics_material_override != null:
		ball_bounce = ball.physics_material_override.bounce
	var combined := ball_bounce + block.physics_material_override.bounce
	assert_lt(combined, 1.0, "球与方块的恢复系数之和必须 < 1.0，否则被夹成完全弹性（实测 %.2f）" % combined)
	assert_almost_eq(combined, block.bounce_factor, 0.001,
		"球撞方块的有效恢复系数应正好等于 bounce_factor（球自身 %.2f ⊕ 方块 %.2f）" % [
			ball_bounce, block.physics_material_override.bounce])


func test_ball_restitution_is_zero_so_surfaces_own_the_bounce() -> void:
	# 弹性统一由表面提供（白盒 0.5 / 弹跳方块 0.95）。球自己带非 0 值会破坏上面那条不变量，
	# 所以这里直接钉住球自身的恢复系数是 0（它只留摩擦 0.8）。
	var ball := preload("res://scenes/ball.tscn").instantiate() as RigidBody3D
	add_child_autofree(ball)
	assert_not_null(ball.physics_material_override, "球应保留物理材质（摩擦 0.8）")
	assert_almost_eq(ball.physics_material_override.bounce, 0.0, 0.001,
		"球自身的恢复系数应为 0，弹性交给表面")
	assert_gt(ball.physics_material_override.friction, 0.0, "球仍需要摩擦")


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
