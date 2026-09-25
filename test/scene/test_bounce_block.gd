extends GutTest

const PlayerScene := preload("res://scenes/player.tscn")
const ChamberScene := preload("res://scenes/levels/chamber_01.tscn")

const PAD_TOP := 0.0
const DROP_HEIGHT := 4.0
const GRAVITY := 32.0  # player_controller.gd 的重力


func _make_pad(bounce: bool) -> StaticBody3D:
	var pad: StaticBody3D
	if bounce:
		pad = BounceBlock.new()
	else:
		pad = StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4, 0.4, 4)
	shape.shape = box
	pad.add_child(shape)
	pad.position = Vector3(0, PAD_TOP - 0.2, 0)
	return pad


func _make_player() -> CharacterBody3D:
	var player: CharacterBody3D = PlayerScene.instantiate()
	add_child_autofree(player)
	player.global_position = Vector3(0, DROP_HEIGHT, 0)
	return player


func _make_player_at(height: float) -> CharacterBody3D:
	var player: CharacterBody3D = PlayerScene.instantiate()
	add_child_autofree(player)
	player.global_position = Vector3(0, height, 0)
	return player


func _velocity_y(body: Node3D) -> float:
	if body is CharacterBody3D:
		return (body as CharacterBody3D).velocity.y
	return (body as RigidBody3D).linear_velocity.y


func _peak_upward_speed(body: Node3D, frames: int) -> float:
	var peak := 0.0
	for i in frames:
		await wait_physics_frames(1)
		peak = maxf(peak, _velocity_y(body))
	return peak


## 收集连续几次弹跳的起跳速率（速度由负转正的那一帧）
func _collect_launches(body: Node3D, wanted: int, max_frames: int) -> Array[float]:
	var launches: Array[float] = []
	var prev := 0.0
	for i in max_frames:
		await wait_physics_frames(1)
		var vy := _velocity_y(body)
		if vy > 0.0 and prev <= 0.0:
			launches.append(vy)
			if launches.size() >= wanted:
				break
		prev = vy
	return launches


func test_player_bounces_up_after_landing_on_pad() -> void:
	add_child_autofree(_make_pad(true))
	var player := _make_player()
	var peak := await _peak_upward_speed(player, 120)
	assert_gt(peak, 3.0, "玩家落到弹跳方块后应被明显弹起")


func test_player_lands_normally_on_plain_block() -> void:
	# 对照组：普通方块不应弹起玩家
	add_child_autofree(_make_pad(false))
	var player := _make_player()
	var peak := await _peak_upward_speed(player, 120)
	assert_lt(peak, 1.0, "普通方块不应把玩家弹起")
	assert_true(player.is_on_floor())


func test_rigid_body_bounces_on_pad() -> void:
	add_child_autofree(_make_pad(true))
	var body := RigidBody3D.new()
	var shape := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = 0.2
	shape.shape = sphere
	body.add_child(shape)
	add_child_autofree(body)
	body.global_position = Vector3(0, DROP_HEIGHT, 0)
	var peak := await _peak_upward_speed(body, 120)
	assert_gt(peak, 1.0, "刚体落到弹跳方块后应被弹起")


func test_rigid_body_lands_normally_on_plain_block() -> void:
	add_child_autofree(_make_pad(false))
	var body := RigidBody3D.new()
	var shape := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = 0.2
	shape.shape = sphere
	body.add_child(shape)
	add_child_autofree(body)
	body.global_position = Vector3(0, DROP_HEIGHT, 0)
	var peak := await _peak_upward_speed(body, 120)
	assert_lt(peak, 0.5, "普通方块不应把刚体弹起")


func test_bounce_is_weaker_than_incoming_speed() -> void:
	# 95% 反弹：弹起速率必须小于入射速率，不凭空加能量
	add_child_autofree(_make_pad(true))
	var player := _make_player()
	var impact_speed := 0.0
	var peak := 0.0
	for i in 120:
		await wait_physics_frames(1)
		if player.velocity.y < impact_speed:
			impact_speed = player.velocity.y
		var vy: float = player.velocity.y
		peak = maxf(peak, vy)
		if peak > 0.0 and vy <= 0.0:
			break
	assert_gt(peak, 1.0, "应该弹起来了")
	assert_lt(peak, absf(impact_speed), "弹起速率必须小于入射速率")


func test_impact_from_4m_bounces_back_at_about_95_percent() -> void:
	# 入射速率 v=sqrt(2gh)，反弹速率应落在 0.9~1.0 倍之间（留出求解器误差）
	add_child_autofree(_make_pad(true))
	var player := _make_player()
	var expected_impact := sqrt(2.0 * GRAVITY * DROP_HEIGHT)
	var peak := await _peak_upward_speed(player, 120)
	assert_between(peak / expected_impact, 0.9, 1.0)


func test_chamber_contains_bounce_pads() -> void:
	var chamber := ChamberScene.instantiate()
	add_child_autofree(chamber)
	await wait_physics_frames(2)
	var pads := 0
	for child in chamber.get_children():
		if child is BounceBlock:
			pads += 1
	assert_gte(pads, 2, "关卡里应摆好弹跳方块")


func test_player_bounces_on_level_pad() -> void:
	# 端到端：直接落到关卡里那块方块上（中心 0,0.15,-6，顶面 y=0.3）
	var chamber := ChamberScene.instantiate()
	add_child_autofree(chamber)
	var player: CharacterBody3D = chamber.get_node("Player")
	await wait_physics_frames(2)
	player.global_position = Vector3(0, DROP_HEIGHT, -6)
	player.velocity = Vector3.ZERO
	var peak := await _peak_upward_speed(player, 120)
	assert_gt(peak, 3.0, "关卡里的弹跳方块应把玩家弹起")


func test_successive_bounces_decay() -> void:
	# 回归：修复前反弹帧之后会漏掉一次重力（每次白赚 g*dt），把 95% 的损失补回来，
	# 实测每次只掉约 1.8%，速率收敛到约 10m/s 的恒定值，表现为"速度没有衰减"
	add_child_autofree(_make_pad(true))
	var player := _make_player_at(1.0)
	var launches := await _collect_launches(player, 5, 400)
	assert_gte(launches.size(), 5, "应能连续弹跳 5 次")
	for i in range(1, launches.size()):
		assert_lt(launches[i], launches[i - 1], "第 %d 次起跳速率 %.3f 应小于上一次 %.3f" % [
			i + 1, launches[i], launches[i - 1]])
	# 关键回归断言：必须真的损失速率。
	# 修复前每次只掉约 1.8%（反弹帧漏掉的重力把 95% 的损失补了回来），4 次后仍有约 93%；
	# 正确实现 4 次后应明显低于 90%。单纯断言"递减"是抓不住这个 bug 的。
	assert_lt(launches[-1], launches[0] * 0.9, "4 次弹跳后速率应降到 90%% 以下（实测 %s）" % str(launches))


func test_bounce_dies_out_and_player_rests() -> void:
	# 回归：修复前弹跳永不停止；现在应衰减到静止并停在方块上
	add_child_autofree(_make_pad(true))
	var player := _make_player_at(0.15)
	await wait_physics_frames(240)
	assert_lt(absf(player.velocity.y), 1.0, "弹跳应衰减到静止，而不是无限弹下去")
	assert_true(player.is_on_floor(), "最终应停在方块上")
	# 静止后不应再被站立时的 g*dt 微速重新弹起
	var peak := 0.0
	for i in 30:
		await wait_physics_frames(1)
		peak = maxf(peak, player.velocity.y)
	assert_lt(peak, 1.0, "静止后不应再出现弹起（无抖动）")
