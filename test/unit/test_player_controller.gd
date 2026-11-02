extends "res://test/scene_case.gd"

## 玩家控制器的单元用例：移动方向、跳跃、重力、视角、相机高度。


func test_forward_moves_negative_z() -> void:
	var player := _spawn_player()
	Input.action_press("move_forward")
	await wait_physics_frames(10)
	Input.action_release("move_forward")
	assert_lt(player.global_position.z, 0.0)
	assert_almost_eq(player.global_position.x, 0.0, 0.01)


func test_right_moves_positive_x() -> void:
	var player := _spawn_player()
	Input.action_press("move_right")
	await wait_physics_frames(10)
	Input.action_release("move_right")
	assert_gt(player.global_position.x, 0.0)
	assert_almost_eq(player.global_position.z, 0.0, 0.01)


func test_yaw_rotates_movement_direction() -> void:
	var player := _spawn_player()
	player.rotate_y(-PI / 2.0)
	Input.action_press("move_forward")
	var dir: Vector2 = player.movement_direction()
	assert_gt(dir.x, 0.9)
	assert_almost_eq(dir.y, 0.0, 0.001)
	await wait_physics_frames(10)
	Input.action_release("move_forward")
	assert_gt(player.global_position.x, 0.0)


func test_jump_applies_velocity() -> void:
	_make_floor(Vector3(10, 1, 10))
	var player := _spawn_player(Vector3(0, 0.05, 0))
	await wait_physics_frames(10)
	assert_true(player.is_on_floor(), "先站到地板上，跳跃才测得到东西")
	Input.action_press("jump")
	# 等 **2** 帧而不是 1 帧：v0.2.78 起跳跃只认"按下"这一沿（`is_action_just_pressed`），
	# 而 `Input.action_press()` 压进去的事件是缓存的、要到下一个物理帧开头才 flush
	# （见 build/.tmp-check/probe_just.gd）；等 1 帧时玩家那一帧的 `_physics_process` 还没跑到。
	await wait_physics_frames(2)
	Input.action_release("jump")
	assert_gt(player.velocity.y, 0.0)


## 按住空格**不会**连续跳（v0.2.78，用户要求「按住空格连续跳的机制删了，改成按下的时候跳」）：
## 一次按下只跳一次，落地后按住不放也不会自己再弹起来；松开再按才会跳第二下。
## v0.2.77 及以前地面是 `is_action_pressed` + `is_on_floor()`，只要按着就每落地跳一次（连跳）。
func test_jump_needs_a_fresh_press() -> void:
	_make_floor(Vector3(20, 1, 20))
	var player := _spawn_player(Vector3(0, 0.05, 0))
	await wait_physics_frames(20)
	assert_true(player.is_on_floor(), "先站到地板上")

	# 按住不放 150 帧（一跳滞空 0.63s ≈ 38 帧，剩下 1.8s 全都站在原地按着空格）
	Input.action_press("jump")
	var jumps := 0
	var prev: float = player.velocity.y
	var landed_while_held := false
	for i in 150:
		await wait_physics_frames(1)
		# 只数"从零/负值弹到明显正值"的上升沿（落地的 0 不算）
		if prev <= 0.0 and player.velocity.y > 1.0:
			jumps += 1
		prev = player.velocity.y
		if i > 60:
			landed_while_held = landed_while_held or player.is_on_floor()
	Input.action_release("jump")

	assert_eq(jumps, 1, "按住空格只该跳一次（实测 %d 次起跳）" % jumps)
	assert_true(landed_while_held, "跳完应落回地面，且按住空格也没再弹起来")
	assert_true(player.is_on_floor(), "按住空格落地后应停在地上")

	# 松开再按：第二次跳跃
	await wait_physics_frames(2)
	Input.action_press("jump")
	await wait_physics_frames(2)
	Input.action_release("jump")
	assert_gt(player.velocity.y, 0.0,
		"松开再按应能再跳一次（实测 vy %.3f）" % player.velocity.y)


func test_fall_speed_is_capped() -> void:
	# 安全网（v0.2.34）：从很高的地方掉下来（这里 400m）下坠速度必须停在上限，不再无限涨。
	# 这条真会失败的那种写法是"忘了 clamp"——实测无上限时从 400m 掉 300 帧能到 −120 m/s。
	var player := _spawn_player(Vector3(0, 400, 0))
	var cap: float = player.get("max_fall_speed")
	await wait_physics_frames(300)
	assert_almost_eq(player.velocity.y, -cap, 0.01,
		"下坠速度应被 max_fall_speed=%.1f 按住（实测 %.3f）" % [cap, player.velocity.y])
	# 按住之后不能再涨：再等 120 帧还应该是同一个值
	await wait_physics_frames(120)
	assert_almost_eq(player.velocity.y, -cap, 0.01,
		"被按住之后不应继续累积（实测 %.3f）" % player.velocity.y)


func test_fall_speed_cap_leaves_headroom_over_the_room() -> void:
	# 上限必须高于"关卡里真能跌出来的最大速度"，否则就变成削正常手感的隐藏旋钮了。
	# 用原房间净高 8m 当**保守上界**：自由落体到底 sqrt(2·g·8)（v0.2.68 露天平地的最高
	# 可见点只有 4.1m，真实可达速度更小）。这条把"上限不是手感旋钮"钉成数值契约。
	var player := _spawn_player()
	var cap: float = player.get("max_fall_speed")
	var gravity: float = player.get("gravity")
	var reachable := sqrt(2.0 * gravity * 8.0)
	assert_gt(cap, reachable * 1.2,
		"上限 %.1f 应至少比关卡内可达的 %.1f m/s 高 20%%（否则会削到正常跌落）" % [cap, reachable])


func test_gravity_applies() -> void:
	var player := _spawn_player(Vector3(0, 5, 0))
	await wait_physics_frames(5)
	assert_lt(player.global_position.y, 5.0)


func test_camera_is_child_at_eye_height() -> void:
	var player := _spawn_player(Vector3(3, 0, -2))
	var cam: Camera3D = player.get_node("Camera3D")
	assert_not_null(cam)
	assert_almost_eq(cam.global_position.y, 1.62, 0.01)


func test_pitch_clamped() -> void:
	var player := _spawn_player()
	player.apply_mouse_look(Vector2(0, 1000))
	player.apply_mouse_look(Vector2(0, 1000))
	assert_lte(player.view_pitch(), PI / 2.0 + 0.001)
	player.apply_mouse_look(Vector2(0, -1000))
	player.apply_mouse_look(Vector2(0, -1000))
	assert_gte(player.view_pitch(), -PI / 2.0 - 0.001)
	# 相机是在渲染帧里被摆到该俯角的（位置取插值后的玩家位置，朝向用即时输入）
	assert_true(await _wait_for_camera_pitch(player, 8), "等待相机跟上俯角超时")
	var cam: Camera3D = player.get_node("Camera3D")
	assert_almost_eq(cam.rotation.x, player.view_pitch(), 0.01, "相机俯角应等于 view_pitch")


func _wait_for_camera_pitch(player: CharacterBody3D, max_frames: int) -> bool:
	for i in max_frames:
		await wait_process_frames(1)
		var cam: Camera3D = player.get_node("Camera3D")
		if absf(cam.rotation.x - player.view_pitch()) < 0.01:
			return true
	return false


func test_mouse_look_rotates_yaw() -> void:
	var player := _spawn_player()
	var yaw_before := player.rotation.y
	player.apply_mouse_look(Vector2(100, 0))
	assert_ne(player.rotation.y, yaw_before)


func test_jump_height_matches_design_target() -> void:
	# gravity 与 jump_velocity 必须配套：跳高 v²/2g 要保持在 ~1.25m。
	# 单纯调重力会让跳高跟着漂，进而影响 1.0m 平台的可跳性与弹跳方块手感。
	var player := _spawn_player()
	var gravity: float = player.get("gravity")
	var jump_velocity: float = player.get("jump_velocity")
	assert_almost_eq(jump_velocity * jump_velocity / (2.0 * gravity), 1.25, 0.03)


func test_jump_apex_is_physics_rate_independent() -> void:
	# 半隐式欧拉下"逐帧采样到的最高点"是 v²/2g + v·Δt/2，所以起跳初速要先减掉 gravity·Δt/2。
	# 这里直接验证这条离散公式在 30~240Hz 上给出同一个跳高。不切物理频率、不跑物理帧，
	# 所以也不会受"运行中改 Engine.physics_ticks_per_second"的干扰。
	var player := _spawn_player()
	var gravity: float = player.get("gravity")
	var rates: Array[float] = [30.0, 60.0, 120.0, 144.0, 240.0]
	for hz in rates:
		var dt := 1.0 / hz
		var v: float = player.jump_speed(dt)
		var apex := v * v / (2.0 * gravity) + v * dt * 0.5
		assert_almost_eq(apex, 1.25, 0.03,
			"%d Hz 下采样到的跳高应与其他频率一致（实测 %.4f）" % [int(hz), apex])


func test_measured_jump_apex_matches_the_design_target() -> void:
	# 端到端：真的跳一次、逐帧取最高点。v0.2.29 之前这里是 1.3341m（60Hz），
	# 而 jump_velocity 对应的设计值是 v²/2g ≈ 1.2675m——闭式解那条用例抓不到这个偏差；
	# 关卡又会把物理频率设成显示器刷新率，于是偏差还随显示器变（30Hz 屏 1.4006m、
	# 240Hz 屏 1.2845m）。补偿之后 30~240Hz 实测 1.2673~1.2684m。
	_make_floor(Vector3(10, 1, 10))
	var player := _spawn_player(Vector3(0, 0.05, 0))
	await wait_physics_frames(10)
	assert_true(player.is_on_floor(), "先站到地板上，跳跃才测得到东西")
	var start := player.global_position.y
	Input.action_press("jump")
	await wait_physics_frames(1)
	Input.action_release("jump")
	var apex := start
	for i in 300:
		await wait_physics_frames(1)
		apex = maxf(apex, player.global_position.y)
		if i > 30 and player.is_on_floor():
			break
	assert_almost_eq(apex - start, 1.25, 0.04,
		"实跳最高点应接近设计值（实测 %.4f，补偿前是 1.3341）" % (apex - start))
