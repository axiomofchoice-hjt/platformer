extends "res://test/scene_case.gd"

const PAD_TOP := 0.0
const DROP_HEIGHT := 4.0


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
	return _spawn_player(Vector3(0, DROP_HEIGHT, 0))


func _make_player_at(height: float) -> CharacterBody3D:
	return _spawn_player(Vector3(0, height, 0))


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


## 收集刚体的回弹顶点（球心 y）：每次"法向速度由负转正"算一次触底，顶点取这次触底与
## 下次触底之间的最大 y。必须用顶点而不是触底瞬间的 y——触底帧的 y 就是穿透深度，
## 看它根本看不出衰减。最多收 wanted 个。
func _collect_rebound_apexes(body: RigidBody3D, wanted: int, max_frames: int) -> Array[float]:
	var apexes: Array[float] = []
	var prev_vy := 0.0
	var tracking := false
	var best := -INF
	for i in max_frames:
		await wait_physics_frames(1)
		var vy := body.linear_velocity.y
		var y := body.global_position.y
		if vy > 0.0 and prev_vy <= 0.0:
			if tracking:
				apexes.append(best)
				if apexes.size() >= wanted:
					break
			tracking = true
			best = y
		elif tracking:
			best = maxf(best, y)
		prev_vy = vy
	return apexes


## 等刚体真正静止：连续 120 帧都贴在 rest_y 附近。还在弹的物体在 120 帧里一定会明显离开，
## 所以这个判据不会把"正在弹"误判成"静止"（只看某一帧的 vy≈0 会误判——顶点那一帧恰好如此）。
## 返回是否等到了静止。
func _wait_until_at_rest(body: RigidBody3D, rest_y: float, max_frames: int) -> bool:
	var settled := 0
	for i in max_frames:
		await wait_physics_frames(1)
		if absf(body.global_position.y - rest_y) < 0.05:
			settled += 1
			if settled >= 120:
				return true
		else:
			settled = 0
	return false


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


# --- 球的回弹（v0.2.29 回归）-----------------------------------------------------

func test_ball_rebound_decays_and_ball_rests_on_pad() -> void:
	# 回归：修复前球自带恢复系数 0.5、方块 0.95，Godot 把两者**相加**再夹到 1 → 完全弹性，
	# 球在绿色方块上永远弹个不停（实测 15s 后仍有 3.5m/s，从 1.00m 落下 12 次回弹后还有 60% 高）。
	# 现在弹性由方块单方面提供（球自身是 0），球必须逐次衰减并最终停在方块顶面。
	add_child_autofree(_make_pad(true))
	var rest_y := PAD_TOP + 0.3  # 球半径 0.3
	var ball := _spawn_ball(Vector3(0, rest_y + 1.0, 0))
	var apexes := await _collect_rebound_apexes(ball, 5, 600)
	assert_gte(apexes.size(), 4, "球落到弹跳方块上应被弹起多次（实测 %s）" % str(apexes))
	# 1.00m 落下：0.95 恢复系数给出的理想回弹高度是 0.95²=0.9025，实测还受求解器损失影响。
	# 球这边另有一层**撞击阻尼**（v0.2.32 起 impact_keep=0.9：每次接触的第一帧把垂直速度
	# 再乘 0.9），实测首次回弹比 75.0%——impact_keep 调成 1.0 是 91.7%、0.85 是 67.4%。
	# 所以这里只钉"明显低于落点、又不是完全弹性"，精确的撞击衰减由
	# test_ball_appearance.gd 的 test_ball_impact_eats_vertical_speed_once_per_touch 管。
	assert_between((apexes[0] - rest_y) / 1.0, 0.5, 0.95,
		"第一次回弹高度应明显低于落点（实测 %s）" % str(apexes))
	for i in range(1, apexes.size()):
		assert_lt(apexes[i], apexes[i - 1],
			"第 %d 次顶点 %.3f 应低于上一次 %.3f" % [i + 1, apexes[i], apexes[i - 1]])
	assert_lt(apexes[-1], apexes[0] * 0.75, "几次之后回弹高度应明显衰减（实测 %s）" % str(apexes))
	# 最终必须静止在方块顶面，而不是无限弹下去
	assert_true(await _wait_until_at_rest(ball, rest_y, 1500),
		"球应衰减到静止（实测 y=%.3f vy=%.3f）" % [ball.global_position.y, ball.linear_velocity.y])
	assert_lt(absf(ball.linear_velocity.y), 0.5,
		"静止后不应还在弹（实测 vy=%.3f）" % ball.linear_velocity.y)
	assert_false(ball.sleeping, "球仍然禁止睡眠（can_sleep=false）——静止靠的是速度衰减，不是睡眠")


func test_bounce_is_weaker_than_incoming_speed() -> void:
	# 95% 反弹：弹起速率必须低于理想入射速率 sqrt(2gh)，不得凭空加能量。
	# 不能用"上一帧的速度"当入射速率——控制器反射的是接触帧的速度，
	# 它比上一帧多一个 g*dt，而 0.95*(I+g*dt) 在 I 较大时会超过上一帧的值。
	add_child_autofree(_make_pad(true))
	var player := _make_player()
	var ideal_impact := sqrt(2.0 * float(player.get("gravity")) * DROP_HEIGHT)
	var peak := await _peak_upward_speed(player, 120)
	assert_gt(peak, 1.0, "应该弹起来了")
	assert_lt(peak, ideal_impact, "弹起速率必须小于入射速率")


func test_impact_from_4m_bounces_back_at_about_95_percent() -> void:
	# 入射速率 v=sqrt(2gh)，反弹速率应落在 0.9~1.0 倍之间（留出求解器误差）
	add_child_autofree(_make_pad(true))
	var player := _make_player()
	# 从节点读重力，避免重力调参后这里写死的常量悄悄过期
	var expected_impact := sqrt(2.0 * float(player.get("gravity")) * DROP_HEIGHT)
	var peak := await _peak_upward_speed(player, 120)
	assert_between(peak / expected_impact, 0.9, 1.0)


func test_chamber_contains_bounce_pads() -> void:
	var chamber := _spawn_chamber()
	await wait_physics_frames(2)
	var pads := 0
	for child in chamber.get_children():
		if child is BounceBlock:
			pads += 1
	assert_gte(pads, 2, "关卡里应摆好弹跳方块")


func test_player_bounces_on_level_pad() -> void:
	# 端到端：直接落到关卡里那块方块上（中心 0,0.15,-6，顶面 y=0.3）
	var chamber := _spawn_chamber()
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
