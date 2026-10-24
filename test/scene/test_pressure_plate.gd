extends "res://test/scene_case.gd"

## 压力板（v0.2.66）：红色方形矮柱体，只判断脚下那个扁平范围里有没有东西。
## 这些用例同时钉住两件事：**触发逻辑**（红→绿、变矮、离开还原）与**没有物理交互**
## （玩家能穿过去、方块落在地板上而不是被板子托住）。

const CrateScene := preload("res://scenes/crate.tscn")


func _make_plate(pos := Vector3.ZERO) -> PressurePlate:
	var plate := PressurePlate.new()
	# 先设位置再进树：和 scene_case 里的方块约定一致，别让它在原点先参与一帧
	plate.position = pos
	add_child_autofree(plate)
	return plate


## 这里刻意不用 scene_case._spawn_player()：它在 add_child 之后才设 global_position，
## 而压力板就在原点——Area3D 的 overlap 列表会先记住"玩家在原点"一帧、再清空，
## 于是信号出现一次假的 true→false（实测）。先设位置再进树就没有这个测试夹具假象。
func _spawn_player_at(pos: Vector3) -> CharacterBody3D:
	var player := PlayerScene.instantiate() as CharacterBody3D
	player.position = pos
	add_child_autofree(player)
	_player = player
	return player


func _mesh_node(plate: PressurePlate) -> MeshInstance3D:
	return plate.get_node("Mesh") as MeshInstance3D


func _box(plate: PressurePlate) -> BoxMesh:
	return _mesh_node(plate).mesh as BoxMesh


func _sensor(plate: PressurePlate) -> Area3D:
	return plate.get_node("Sensor") as Area3D


func _sensor_box(plate: PressurePlate) -> BoxShape3D:
	var collision := _sensor(plate).get_node("CollisionShape3D") as CollisionShape3D
	return collision.shape as BoxShape3D


func _plate_color(plate: PressurePlate) -> Color:
	var material := _box(plate).material as StandardMaterial3D
	return material.albedo_color


func _assert_color(plate: PressurePlate, expected: Color, label: String) -> void:
	var actual := _plate_color(plate)
	assert_almost_eq(actual.r, expected.r, 0.01, "%s：红分量 %.3f != %.3f" % [label, actual.r, expected.r])
	assert_almost_eq(actual.g, expected.g, 0.01, "%s：绿分量 %.3f != %.3f" % [label, actual.g, expected.g])
	assert_almost_eq(actual.b, expected.b, 0.01, "%s：蓝分量 %.3f != %.3f" % [label, actual.b, expected.b])


## 视觉 / 传感器的几何是构造上的不变量：正方形、矮、扁平，且节点里没有任何 PhysicsBody3D。
func test_it_is_a_square_low_prism_with_a_flat_sensor_and_no_physics_body() -> void:
	var plate := _make_plate()
	await wait_physics_frames(1)

	var box := _box(plate)
	assert_almost_eq(box.size.x, PressurePlate.PLATE_SIZE, 0.001, "板面应为正方形（x）")
	assert_almost_eq(box.size.z, PressurePlate.PLATE_SIZE, 0.001, "板面应为正方形（z）")
	assert_almost_eq(box.size.y, PressurePlate.RAISED_HEIGHT, 0.001, "初始高度应为 RAISED_HEIGHT")
	assert_lt(box.size.y, box.size.x * 0.25, "应是矮柱体而不是方块：高 0.12m / 边长 1.2m")
	# 板底贴地：中心在高度一半，压下时顶面降、底不沉
	assert_almost_eq(_mesh_node(plate).position.y - box.size.y * 0.5, 0.0, 0.001, "板底应贴在节点原点")

	# 没有物理交互：根节点是 Node3D，所有子节点也不能是 PhysicsBody3D
	# （Area3D 不是 PhysicsBody3D，它只监听、不参与碰撞求解）
	for child in plate.get_children():
		assert_false(child is PhysicsBody3D, "%s 不能是物理体（压力板没有碰撞）" % child.name)

	var sensor := _sensor(plate)
	assert_true(sensor.monitoring, "传感器要监听")
	assert_false(sensor.monitorable, "传感器只监听，不对外提供信息")
	assert_eq(sensor.collision_layer, 0, "传感器的层必须是 0：不能被射线/别的 Area 查到")
	assert_eq(sensor.collision_mask, PressurePlate.SENSED_LAYERS)
	assert_eq(sensor.collision_mask & 1, 0, "不能扫地形层 1，否则脚下的地板会把板永远按下")
	assert_eq(sensor.collision_mask & 2, 2, "应检测道具层 2")
	assert_eq(sensor.collision_mask & 4, 4, "应检测玩家层 4")

	var shape := _sensor_box(plate)
	assert_almost_eq(shape.size.x, PressurePlate.PLATE_SIZE, 0.001, "传感器与板面同宽（x）")
	assert_almost_eq(shape.size.z, PressurePlate.PLATE_SIZE, 0.001, "传感器与板面同宽（z）")
	assert_almost_eq(shape.size.y, PressurePlate.SENSE_HEIGHT, 0.001, "传感器高度应为 SENSE_HEIGHT")
	assert_lt(shape.size.y, shape.size.x * 0.5, "检测范围应是扁平的")


## 地板在层 1、不在 mask 里：空板放在地板上不能被它自己脚下那块地形触发。
func test_it_stays_red_and_raised_with_nothing_on_it() -> void:
	_make_floor()
	var plate := _make_plate()
	await wait_physics_frames(10)
	assert_false(plate.is_pressed(), "板子上没有东西时不应被按下")
	assert_almost_eq(plate.current_height(), PressurePlate.RAISED_HEIGHT, 0.001)
	_assert_color(plate, PressurePlate.UNPRESSED_COLOR, "没有东西时应是红色")


func test_a_player_standing_on_it_turns_it_green_and_lowers_it() -> void:
	_make_floor()
	var plate := _make_plate()
	var player := _spawn_player_at(Vector3(0, 1.0, 0))
	await wait_physics_frames(30)

	assert_true(player.is_on_floor(), "玩家应落在地板上（板子不参与碰撞）")
	assert_true(plate.is_pressed(), "玩家站进扁平范围后应触发")
	assert_almost_eq(plate.current_height(), PressurePlate.LOWERED_HEIGHT, 0.001,
		"触发后高度应压到 LOWERED_HEIGHT（实测 %.3f）" % plate.current_height())
	assert_almost_eq(_box(plate).size.y, PressurePlate.LOWERED_HEIGHT, 0.001)
	assert_almost_eq(_mesh_node(plate).position.y - _box(plate).size.y * 0.5, 0.0, 0.001,
		"压下时板底不动、顶面下降")
	_assert_color(plate, PressurePlate.PRESSED_COLOR, "触发后应为绿色")


func test_it_returns_to_red_and_raised_when_the_player_leaves() -> void:
	_make_floor()
	var plate := _make_plate()
	var player := _spawn_player_at(Vector3(0, 1.0, 0))
	await wait_physics_frames(30)
	assert_true(plate.is_pressed(), "先确认玩家已经踩上去")

	player.global_position = Vector3(4.0, 0.0, 0.0)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(30)

	assert_false(plate.is_pressed(), "玩家离开后应松开")
	assert_almost_eq(plate.current_height(), PressurePlate.RAISED_HEIGHT, 0.001)
	_assert_color(plate, PressurePlate.UNPRESSED_COLOR, "松开后应回到红色")


## "没有物理交互"的关键读数：方块落在板上，最终中心 y≈0.5（边长 1m），而不是 0.62
## （如果板子有 0.12m 高的碰撞体，方块会被托在 y=0.62）。同时它也应该触发压力板。
func test_a_crate_presses_it_without_being_held_up_by_the_plate() -> void:
	_make_floor()
	var plate := _make_plate()
	var crate := CrateScene.instantiate() as RigidBody3D
	crate.position = Vector3(0.0, 1.5, 0.0)
	add_child_autofree(crate)
	await wait_physics_frames(90)

	assert_almost_eq(crate.global_position.y, 0.5, 0.03,
		"方块应落在地板上（y≈0.5）；被板子托住会是 y≈0.62（实测 %.3f）" % crate.global_position.y)
	assert_true(plate.is_pressed(), "落在地板上的方块也在扁平范围里，应触发压力板")
	assert_almost_eq(plate.current_height(), PressurePlate.LOWERED_HEIGHT, 0.001)


## 只判断**扁平**范围：悬在 1.5m 高的球（球底 1.2m）不在 0~0.4m 的范围内。
func test_something_above_the_flat_range_does_not_press_it() -> void:
	_make_floor()
	var plate := _make_plate()
	# 同样先设位置/冻结再进树：别让它在原点先被 Area 看到一帧
	var ball := BallScene.instantiate() as RigidBody3D
	ball.position = Vector3(0, 1.5, 0)
	ball.freeze = true
	add_child_autofree(ball)
	await wait_physics_frames(10)

	assert_false(plate.is_pressed(), "悬在扁平范围上方的球不应触发压力板")
	assert_almost_eq(plate.current_height(), PressurePlate.RAISED_HEIGHT, 0.001)


## 状态翻转只发一次信号（不是每帧广播），进入/离开各一次。
func test_it_only_emits_when_the_state_changes() -> void:
	_make_floor()
	var plate := _make_plate()
	var events: Array[bool] = []
	plate.pressed_changed.connect(func(active: bool) -> void: events.append(active))
	var player := _spawn_player_at(Vector3(0, 1.0, 0))

	await wait_physics_frames(30)
	assert_eq(events, [true] as Array[bool], "进入范围应只发一次 true")
	await wait_physics_frames(20)
	assert_eq(events, [true] as Array[bool], "一直站着不应重复发信号")

	player.global_position = Vector3(4.0, 0.0, 0.0)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(10)
	assert_eq(events, [true, false] as Array[bool], "离开范围应只发一次 false")


## 玩家能从板子正中直接走过去：板子没有任何碰撞体，不许把人挡住或垫高。
func test_the_player_can_walk_straight_through_it() -> void:
	_make_floor()
	_make_plate()
	var player := _spawn_player_at(Vector3(0, 0.2, 2.0))
	await wait_physics_frames(20)

	Input.action_press("move_forward")
	await wait_physics_frames(60)
	Input.action_release("move_forward")

	assert_lt(player.global_position.z, -1.0,
		"玩家应穿过压力板（被挡住的话会停在 z≈0.9，实测 %.3f）" % player.global_position.z)
	assert_lt(absf(player.global_position.y), 0.1, "压力板不应把玩家垫高")


## 关卡里确实摆了一块；它只触发、不接任何机关（信号没有接收方）。
func test_the_level_has_a_pressure_plate_with_no_mechanism_attached() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(3)
	var plate := chamber.get_node_or_null("PressurePlate") as PressurePlate
	assert_not_null(plate, "关卡里应有 PressurePlate 节点")
	if plate == null:
		return
	assert_almost_eq(plate.global_position.x, ChamberScript.PRESSURE_PLATE_POSITION.x, 0.001)
	assert_almost_eq(plate.global_position.z, ChamberScript.PRESSURE_PLATE_POSITION.z, 0.001)
	assert_eq(plate.pressed_changed.get_connections().size(), 0,
		"这一版压力板只触发，不接门/灯等任何机关")

	_player.global_position = plate.global_position + Vector3(0.0, 0.2, 0.0)
	_player.velocity = Vector3.ZERO
	await wait_physics_frames(30)
	assert_true(plate.is_pressed(), "关卡里的压力板在玩家站上去时应触发")
