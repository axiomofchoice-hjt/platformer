extends "res://test/scene_case.gd"

## 投掷雪球（v0.2.69）：右键生成一颗小雪球，沿视线以 30 m/s 出手，之后只受 4.5 m/s²
## 的重力（真抛物线、但弹道很直）；碰到任何地形/道具就消失；落进压力板的扁平范围时
## 会在消失前把板子完整按下一次。
##
## 这里钉住的数字：20 帧（1/3 s）飞 10m、只掉 0.2625m；20m 的理论下坠是 1.00m；
## 命中后身体保留 0.2s 给压力板结算 overlap（板子压下 0.08m 的行程是 0.1s）。

const SnowballScene := preload("res://scenes/snowball.tscn")


func _spawn_snowball(pos := Vector3.ZERO) -> Snowball:
	var snowball := SnowballScene.instantiate() as Snowball
	# 先设位置再进树（与 scene_case 的方块/压力板用例同一约定）
	snowball.position = pos
	add_child_autofree(snowball)
	return snowball


func _make_plate(pos := Vector3.ZERO) -> PressurePlate:
	var plate := PressurePlate.new()
	plate.position = pos
	add_child_autofree(plate)
	return plate


func _spawn_player_at(pos: Vector3) -> CharacterBody3D:
	var player := PlayerScene.instantiate() as CharacterBody3D
	player.position = pos
	add_child_autofree(player)
	_player = player
	return player


func _newest_snowball() -> Snowball:
	var found := get_tree().get_nodes_in_group(Snowball.GROUP)
	if found.is_empty():
		return null
	return found[found.size() - 1] as Snowball


## 用**真实鼠标事件**按一次右键（不是 Input.action_press：投掷走 _unhandled_input，
## 只认输入事件），并等到雪球出现。先松开一次，避免上一条用例留下的按下状态。
func _send_right_mouse(pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_RIGHT
	event.pressed = pressed
	Input.parse_input_event(event)


func _throw_with_right_click(max_frames := 10) -> Snowball:
	_send_right_mouse(false)
	var before := get_tree().get_nodes_in_group(Snowball.GROUP).size()
	_send_right_mouse(true)
	var snowball: Snowball = null
	for i in max_frames:
		await _wait_exact_frames(1)
		var found := get_tree().get_nodes_in_group(Snowball.GROUP)
		if found.size() > before:
			snowball = found[found.size() - 1] as Snowball
			break
	_send_right_mouse(false)
	return snowball


## 精确等 n 个物理步。GUT 的 `wait_physics_frames(n)` 实测会多等一帧
## （awaiter 用 `_elapsed_frames > n` 判结束），弹道用例要精确到帧，所以直接等 physics_frame。
func _wait_exact_frames(frames: int) -> void:
	for i in frames:
		await get_tree().physics_frame


## 等压力板完整压下（高度到 LOWERED_HEIGHT），返回是否等到。每帧都检查，不抽样。
func _wait_until_plate_lowered(plate: PressurePlate, max_frames := 60) -> bool:
	for i in max_frames:
		await _wait_exact_frames(1)
		if plate.is_pressed() and is_equal_approx(plate.current_height(),
				PressurePlate.LOWERED_HEIGHT):
			return true
	return false


## 等压力板完全弹回原高度
func _wait_until_plate_raised(plate: PressurePlate, max_frames := 60) -> bool:
	for i in max_frames:
		await _wait_exact_frames(1)
		if not plate.is_pressed() and is_equal_approx(plate.current_height(),
				PressurePlate.RAISED_HEIGHT):
			return true
	return false


# --- 场景契约 -----------------------------------------------------------------

func test_the_snowball_is_a_small_white_ball_on_the_prop_layer() -> void:
	var snowball := _spawn_snowball(Vector3(0, 3, 0))
	await wait_physics_frames(1)

	assert_true(snowball is CharacterBody3D,
		"雪球应是 CharacterBody3D：弹道自己积分，move_and_collide 扫掠防穿透")
	assert_eq(snowball.collision_layer, Snowball.LAYER, "雪球必须在道具层 2，压力板才看得见")
	assert_eq(snowball.collision_mask, Snowball.MASK, "只撞地形 1 + 道具 2，不含玩家层 4")
	assert_true(snowball.is_in_group(Snowball.GROUP))

	var shape := snowball.get_node("CollisionShape3D").shape as SphereShape3D
	assert_almost_eq(shape.radius, Snowball.RADIUS, 0.0001)
	assert_almost_eq(shape.radius, 0.09, 0.0001, "设计尺寸：半径 9cm")
	var mesh := snowball.get_node("MeshInstance3D") as MeshInstance3D
	assert_almost_eq((mesh.mesh as SphereMesh).radius, Snowball.RADIUS, 0.0001,
		"视觉半径必须与碰撞半径一致")
	var material := mesh.get_surface_override_material(0) as StandardMaterial3D
	assert_gt(material.albedo_color.r, 0.9, "雪球应是白色")
	assert_gt(material.albedo_color.g, 0.9)
	assert_gt(material.albedo_color.b, 0.9)


func test_throwing_is_bound_to_the_right_mouse_button() -> void:
	assert_true(InputMap.has_action("throw_snowball"), "应有独立的投掷动作")
	var buttons: Array[int] = []
	for event in InputMap.action_get_events("throw_snowball"):
		if event is InputEventMouseButton:
			buttons.append((event as InputEventMouseButton).button_index)
	assert_eq(buttons, [MOUSE_BUTTON_RIGHT] as Array[int], "投掷应绑定右键，且只绑右键")

	# 左键仍然是抓/放，不能被投掷顶掉
	var grab_buttons: Array[int] = []
	for event in InputMap.action_get_events("grab"):
		if event is InputEventMouseButton:
			grab_buttons.append((event as InputEventMouseButton).button_index)
	assert_eq(grab_buttons, [MOUSE_BUTTON_LEFT] as Array[int], "左键仍应是抓取")


# --- 弹道与命中 ---------------------------------------------------------------

## 约 1/3 秒（用 physics_frame 精确等 20 次；GUT 用例的起始相位会让实际积分步数
## 在 19~21 之间浮动，所以下坠量用**实测飞过的距离**反推，而不是钉死帧数）。
## 半隐式欧拉下 drop = 0.5·g·(t² + t·dt)，t = forward / SPEED。
func test_the_trajectory_is_a_parabola_but_very_flat() -> void:
	var snowball := _spawn_snowball(Vector3(0, 20, 0))
	snowball.launch(Vector3(0, 0, -1))
	var start := snowball.global_position
	await _wait_exact_frames(20)

	var forward := start.z - snowball.global_position.z
	var drop := start.y - snowball.global_position.y
	var dt := 1.0 / float(Engine.physics_ticks_per_second)
	var t := forward / Snowball.SPEED
	var expected_drop := 0.5 * Snowball.GRAVITY * (t * t + t * dt)
	assert_between(forward, 9.4, 10.6,
		"约 1/3 秒应飞 10m 左右（实测 %.3f）" % forward)
	assert_almost_eq(drop, expected_drop, 0.01,
		"下坠应符合半隐式欧拉的抛物线（实测 %.4f，期望 %.4f）" % [drop, expected_drop])
	assert_gt(drop, 0.1, "下坠必须存在：这是抛物线，不是一条水平直线")
	assert_lt(drop / forward, 0.05,
		"下坠应远小于飞行距离的 5%%（20m 理论下坠只有 1.00m），才叫'弹道比较直'")
	# 20m 的理论下坠，钉住 SPEED/GRAVITY 这两个旋钮
	var drop_20m := 0.5 * Snowball.GRAVITY * pow(20.0 / Snowball.SPEED, 2.0)
	assert_almost_eq(drop_20m, 1.0, 0.01, "20m 应掉 1.00m")


func test_it_disappears_after_hitting_the_floor() -> void:
	_make_floor()
	var snowball := _spawn_snowball(Vector3(0, 2, 0))
	snowball.launch(Vector3(0, -1, 0))
	assert_true(snowball.is_spent() == false)
	await wait_physics_frames(40)
	assert_false(is_instance_valid(snowball), "雪球碰到地板后应已消失")
	assert_eq(get_tree().get_nodes_in_group(Snowball.GROUP).size(), 0, "场上不应残留雪球")


## 用户要求「雪球 5 秒还没碰到东西就消失」。把它放在 100m 高、朝 -z 平抛：
## 5 秒只下坠 56.25m（还没到 y<-10），所以能确定是 LIFETIME 回收、不是掉落回收。
func test_an_unobstructed_snowball_disappears_after_five_seconds() -> void:
	assert_almost_eq(Snowball.LIFETIME, 5.0, 0.0001, "设计值：5 秒")
	var snowball := _spawn_snowball(Vector3(0, 100, 0))
	snowball.launch(Vector3(0, 0, -1))
	await _wait_exact_frames(290)
	assert_true(is_instance_valid(snowball), "4.8s 时还不应消失")
	await _wait_exact_frames(20)
	assert_false(is_instance_valid(snowball), "5s 后应消失")


func test_it_disappears_on_a_wall_and_reports_the_contact_point() -> void:
	_make_floor()
	# 墙中心 z=-2、厚 1m → 朝玩家那一面在 z=-1.5
	_make_block(Vector3(0, 1, -2), Vector3(4, 2, 1))
	var snowball := _spawn_snowball(Vector3(0, 1, 0))
	var hits: Array[Vector3] = []
	snowball.hit.connect(func(point: Vector3, _normal: Vector3) -> void: hits.append(point))
	snowball.launch(Vector3(0, 0, -1))
	await wait_physics_frames(30)

	assert_eq(hits.size(), 1, "碰到墙应发一次 hit")
	if hits.size() == 1:
		assert_almost_eq(hits[0].z, -1.5, 0.12,
			"接触点应在墙面上（z≈-1.5，实测 %.3f）" % hits[0].z)
	assert_false(is_instance_valid(snowball), "碰到墙后应消失")


## 命中后身体要留 0.2s 给压力板结算 overlap；这段时间雪球已经不可见、也不再参与碰撞，
## 但仍在道具层 2 上，所以落地那一帧之后板子能连续读到它、走完整个压下动画。
func test_it_presses_the_plate_fully_and_then_the_plate_recovers() -> void:
	_make_floor()
	var plate := _make_plate()
	var events: Array[bool] = []
	plate.pressed_changed.connect(func(active: bool) -> void: events.append(active))
	var snowball := _spawn_snowball(Vector3(0, 2, 0))
	snowball.launch(Vector3(0, -1, 0))

	assert_true(await _wait_until_plate_lowered(plate), "雪球落在板上应把板子完整按下")
	assert_eq(events, [true] as Array[bool], "按下只应发一次 true")
	assert_true(await _wait_until_plate_raised(plate), "雪球消失后板子应弹回")
	assert_eq(events, [true, false] as Array[bool], "松开只应发一次 false")
	assert_almost_eq(plate.current_height(), PressurePlate.RAISED_HEIGHT, 0.001)
	assert_false(is_instance_valid(snowball), "触发完压力板后雪球仍应消失")


# --- 右键端到端 ---------------------------------------------------------------

## 用户要求「按下就扔出去，不是释放」。这条用真实鼠标事件钉住按下/松开两个边沿：
## 按下后的第一个物理帧就应出现雪球，松开不能再产生；按下+松开挤在同一帧之前的
## 极短点击也必须在按下时扔出去（说明触发源是 press 事件，不是 release）。
func test_the_snowball_is_thrown_on_press_and_not_on_release() -> void:
	_make_floor()
	_spawn_player_at(Vector3(0, 0.05, 0))
	await wait_physics_frames(20)

	_send_right_mouse(false)
	await _wait_exact_frames(2)
	assert_eq(get_tree().get_nodes_in_group(Snowball.GROUP).size(), 0,
		"松开右键不应生成雪球")

	_send_right_mouse(true)
	await _wait_exact_frames(2)
	assert_eq(get_tree().get_nodes_in_group(Snowball.GROUP).size(), 1,
		"按下右键后的第一个物理帧就应扔出一颗")

	_send_right_mouse(false)
	await _wait_exact_frames(3)
	assert_eq(get_tree().get_nodes_in_group(Snowball.GROUP).size(), 1,
		"松开右键不应再扔第二颗")

	# 按下与松开之间不到一个物理帧：仍应在按下这一沿扔出去
	_send_right_mouse(true)
	_send_right_mouse(false)
	await _wait_exact_frames(2)
	assert_eq(get_tree().get_nodes_in_group(Snowball.GROUP).size(), 2,
		"极短点击也应在按下时扔出（不能等松开）")

	# 本用例故意让两颗雪球都留在场上；收尾清掉，别让 GUT 报 unfreed children
	for node in get_tree().get_nodes_in_group(Snowball.GROUP):
		node.queue_free()
	await _wait_exact_frames(2)


## 玩家站在压力板正前方 3m，瞄着板面按右键：雪球应沿视线飞出、落在板上、把板子按下，
## 然后自己消失。这条同时覆盖"右键绑定"和"飞行体确实能被压力板看见"。
func test_right_click_throws_from_the_camera_and_presses_the_plate() -> void:
	_make_floor()
	var plate := _make_plate()
	var player := _spawn_player_at(Vector3(0, 0.05, 3))
	await wait_physics_frames(10)
	_aim_at(player, Vector3(0, 0.2, 0))
	await wait_physics_frames(1)

	var camera := player.get_node("Camera3D") as Camera3D
	var forward := -camera.global_transform.basis.z
	var snowball := await _throw_with_right_click()
	assert_not_null(snowball, "按右键应生成一颗雪球")
	if snowball == null:
		return
	assert_false(player.is_holding(), "右键不应顺手抓起东西")

	# 雪球在出膛那一帧之后可能已经走了一步（0.5m），所以按"在相机前方、沿视线"判，
	# 不要求坐标逐位等于出生点。
	var offset := snowball.global_position - camera.global_position
	assert_between(offset.length(), 0.55, 1.15,
		"出手点应在相机前方约 0.6m（实测 %.3f）" % offset.length())
	assert_almost_eq(offset.normalized().dot(forward), 1.0, 0.02, "出手点应在视线上")
	var velocity := snowball.velocity()
	assert_almost_eq(velocity.normalized().dot(forward), 1.0, 0.02, "速度方向应沿视线")
	assert_almost_eq(velocity.length(), Snowball.SPEED, 0.5, "出手速度应是 30 m/s")

	assert_true(await _wait_until_plate_lowered(plate), "右键扔出的雪球应能触发压力板")
	assert_true(await _wait_until_plate_raised(plate), "压力板应弹回")
	# 命中后的余留帧是 0.2s，比板子弹回（0.1s）长；等它真正 free，免得漏到下一条用例
	for i in 30:
		await _wait_exact_frames(1)
		if not is_instance_valid(snowball):
			break
	assert_false(is_instance_valid(snowball), "雪球碰到板面后应消失")


## 低头 90° 直着往下扔：出生点在玩家胶囊体内部，雪球不能撞到投掷者、也不能把玩家顶飞/判死。
func test_throwing_straight_down_does_not_hit_the_thrower() -> void:
	_make_floor()
	var player := _spawn_player_at(Vector3(0, 0.05, 0))
	await wait_physics_frames(20)
	var eye := (player.get_node("Camera3D") as Camera3D).global_position

	player.set_view_pitch(-PI / 2.0)
	await _wait_exact_frames(1)
	var snowball := await _throw_with_right_click()
	assert_not_null(snowball, "低头扔也应生成雪球")
	if snowball == null:
		return
	assert_lt(snowball.global_position.y, eye.y - 0.4, "出手点应在眼睛下方（低头 90° 的 0.6m 附近）")
	await _wait_exact_frames(40)

	assert_false(is_instance_valid(snowball), "雪球应穿过玩家（不撞自己）落到地板后消失")
	assert_false(player.is_dead(), "雪球不能被当成'夹住玩家'的道具")
	assert_true(player.is_on_floor(), "玩家应原地站在地板上（不能被雪球顶飞）")
