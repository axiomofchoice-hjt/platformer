extends "res://test/scene_case.gd"

## 游泳与爬出泳池（v0.2.93，用户要求「做游泳和爬出泳池动作」）。
##
## 这里钉住五件事：
## ① 掉进 3m 深的池子会**浮在水面**（脚底在水面下 SWIM_FLOAT_DEPTH，眼睛高出水面），
##    不再像 v0.2.92 那样穿过水面站到池底；
## ② 水里 WASD 是游泳（水平 3.2 m/s），空格上浮、Shift 下潜，松开 Shift 会自己浮回水面；
## ③ 下潜到镜头入水时水下效果打开，浮回水面后关闭；
## ④ **上岸只能靠方向键**（v0.2.95）：贴着池边按空格也只停在浮力平衡位置，脚底不会
##    提出水面；贴住池壁朝池壁按方向键才像梯子一样抬起来，再自己走出去。没有吸附、
##    没有自动翻越（v0.2.94 起）；
## ⑤ 池内北壁的 PoolLadder 仍然优先：在水里贴上去按 W/空格还是爬梯子，不是翻池沿。
##
## 夹具直接用关卡（真实池壁/池沿/爬梯），池子几何见 test_chamber_01。

const PlayerScript := preload("res://scripts/player_controller.gd")

## 关卡水池内沿的半宽/半深（爬出用的东壁 x 坐标）
const POOL_HALF := Vector2(3.75, 2.75)


func after_each() -> void:
	for action in ["move_forward", "move_back", "move_left", "move_right", "jump", "climb_hold"]:
		Input.action_release(action)


## 把玩家丢进池子中央，等它自己浮到水面。
func _drop_into_pool(chamber: Node3D) -> Water:
	var water := chamber.get_node("Water") as Water
	_player.global_position = Vector3(
		ChamberScript.WATER_CENTER.x, 2.0, ChamberScript.WATER_CENTER.z)
	_player.velocity = Vector3.ZERO
	await wait_physics_frames(180)
	return water


func _camera(player: CharacterBody3D) -> Camera3D:
	return player.get_node("Camera3D") as Camera3D


## ① 浮在水面：脚底在平衡深度、镜头在水面以上、不是站在池底。
func test_a_player_who_falls_into_the_pool_floats_at_the_surface() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(2)
	var water := await _drop_into_pool(chamber)
	var feet := _player.global_position.y
	var float_feet := water.surface_y() - PlayerScript.SWIM_FLOAT_DEPTH

	assert_true(_player.is_swimming(), "掉进池子后应进入游泳状态")
	assert_eq(_player.current_water(), water, "游泳状态应记住是哪一块水面")
	assert_false(_player.is_on_floor(), "浮在水面时脚下没有地板")
	assert_almost_eq(feet, float_feet, 0.10,
		"脚底应浮在水面下 %.2fm（实测 %.3f）" % [PlayerScript.SWIM_FLOAT_DEPTH, feet])
	assert_gt(feet, ChamberScript.WATER_BASIN_TOP + 0.5,
		"人应该浮起来，而不是站在 -2.78m 的池底上")
	assert_lt(absf(_player.velocity.y), 0.20, "浮力平衡后竖直速度应接近 0")
	var camera := _camera(_player)
	assert_gt(camera.global_position.y, water.surface_y() + 0.15,
		"浮在水面时镜头应高于水面（眼高 1.62m，脚底在水下 1.35m）")
	await wait_process_frames(2)
	var effect := chamber.get_node("Underwater") as UnderwaterEffect
	assert_false(effect.is_active(), "浮在水面、镜头在水面以上时不应开水下效果")

	# 池子中央按空格只回到浮力平衡位置，不会自己冲出水面（只有贴壁按方向键才抬高上限）。
	Input.action_press("jump")
	await wait_physics_frames(60)
	Input.action_release("jump")
	assert_almost_eq(_player.global_position.y, float_feet, 0.10,
		"池子中央按空格不应冲出水面（实测 %.3f）" % _player.global_position.y)


## ② 水平游泳 + 下潜/上浮。
func test_the_player_swims_horizontally_and_dives_with_shift() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(2)
	var water := await _drop_into_pool(chamber)
	var start := _player.global_position
	var float_feet := water.surface_y() - PlayerScript.SWIM_FLOAT_DEPTH

	Input.action_press("move_forward")
	await wait_physics_frames(30)
	var speed := Vector2(_player.velocity.x, _player.velocity.z).length()
	Input.action_release("move_forward")
	assert_lt(_player.global_position.z - start.z, -1.0,
		"按住 W 应往视角前方（-Z）游出至少 1m")
	assert_almost_eq(speed, PlayerScript.SWIM_SPEED, 0.05,
		"水中水平速度应稳定在 SWIM_SPEED（实测 %.3f）" % speed)
	await wait_physics_frames(45)

	Input.action_press("climb_hold")
	await wait_physics_frames(30)
	Input.action_release("climb_hold")
	var dive_feet := _player.global_position.y
	assert_lt(dive_feet, float_feet - 0.5, "按住 Shift 应真的下潜")
	assert_true(_player.is_swimming(), "下潜时仍在游泳")
	var camera := _camera(_player)
	assert_lt(camera.global_position.y, water.surface_y(), "潜到 30 帧后镜头应已入水")
	await wait_process_frames(2)
	var effect := chamber.get_node("Underwater") as UnderwaterEffect
	assert_true(effect.is_active(), "镜头在水下时水下效果应打开")

	await wait_physics_frames(180)
	var resurfaced := _player.global_position.y
	assert_almost_eq(resurfaced, float_feet, 0.12,
		"松开 Shift 后浮力应把人送回水面（实测 %.3f）" % resurfaced)
	assert_gt(_camera(_player).global_position.y, water.surface_y(), "浮回水面后镜头应回到水上")
	await wait_process_frames(2)
	assert_false(effect.is_active(), "回到水面后水下效果应关闭")


## ③ 上岸只能靠方向键（v0.2.95）：贴着池边按空格也只停在浮力平衡位置，脚底不会提出
##    水面；贴住池壁朝池壁按方向键才像梯子一样抬起来，再自己走出去。没有吸附、没有
##    自动位移，走出池子的 XZ 范围后才交给重力落到池沿/地面。
func test_only_direction_keys_climb_out_and_space_cannot_lift_the_body() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(2)
	var water := await _drop_into_pool(chamber)
	var float_feet := water.surface_y() - PlayerScript.SWIM_FLOAT_DEPTH
	var edge_x := ChamberScript.WATER_CENTER.x + POOL_HALF.x
	# 池壁会把胶囊挡在离内沿 0.30m 处；放在 0.32m 是"贴着墙游"的真实位置。
	_player.global_position = Vector3(edge_x - 0.32, float_feet,
		ChamberScript.WATER_CENTER.z)
	_player.velocity = Vector3.ZERO
	await wait_physics_frames(5)
	assert_true(_player.is_swimming(), "贴墙时应仍在游泳")
	var x0 := _player.global_position.x

	# 空格：贴着池边也只到浮力平衡位置（脚底仍在水面下 1.35m），水平一位不动。
	Input.action_press("jump")
	await wait_physics_frames(90)
	var space_y := _player.global_position.y
	Input.action_release("jump")
	assert_almost_eq(space_y, float_feet, 0.06,
		"池边按空格也只能停在浮力平衡位置（实测 %.3f）" % space_y)
	assert_lt(space_y, water.surface_y() - 0.5,
		"空格不能把脚底提出水面（实测脚底 %.3f，水面 %.3f）"
		% [space_y, water.surface_y()])
	assert_almost_eq(_player.global_position.x, x0, 0.02,
		"空格不应把玩家往池边吸（实测漂移 %.3f）"
		% (_player.global_position.x - x0))
	assert_true(_player.is_swimming(), "空格上浮后仍应是游泳状态")

	# 方向键朝池壁：和梯子一样把朝里分量转成向上，不需要空格也能开始抬起。
	Input.action_press("move_right")
	await wait_physics_frames(30)
	assert_gt(_player.global_position.y, float_feet + 0.5,
		"贴住池壁后按方向键应像梯子一样抬起来（实测 %.3f）"
		% _player.global_position.y)
	assert_true(_player.is_swimming(), "还没高过池沿时仍由游泳状态控制")

	# 继续按同一个方向键：高过池沿后自己走过池沿，离开水面范围后交给普通物理。
	await wait_physics_frames(60)
	Input.action_release("move_right")
	assert_gt(_player.global_position.x, edge_x + 0.3,
		"按方向键应真的走过池沿（实测 x=%.3f）" % _player.global_position.x)
	assert_lt(_player.global_position.y, 0.40, "越过池沿后应被重力放下来，而不是悬空")
	assert_false(_player.is_swimming(), "走出池子的 XZ 范围后应退出游泳")
	await wait_physics_frames(10)
	assert_true(_player.is_on_floor(), "落到池沿/地面上后应站得住")
	assert_gt(_camera(_player).global_position.y, water.surface_y(), "出来后镜头在水面以上")

	# 站在岸上不会又自己滑回池子
	await wait_physics_frames(40)
	assert_false(_player.is_swimming(), "站在池沿上不应重新进入游泳")


## ④ 贴住池壁后继续按方向键朝池壁走，和梯子一样把朝里分量转成向上；
## 不需要空格也能开始抬起，但水平仍被池壁挡住，不会瞬移。
func test_walking_into_the_edge_lifts_the_player_like_a_ladder() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(2)
	var water := await _drop_into_pool(chamber)
	var float_feet := water.surface_y() - PlayerScript.SWIM_FLOAT_DEPTH
	var edge_x := ChamberScript.WATER_CENTER.x + POOL_HALF.x
	_player.global_position = Vector3(edge_x - 0.32, float_feet,
		ChamberScript.WATER_CENTER.z)
	_player.velocity = Vector3.ZERO
	await wait_physics_frames(5)
	var y0 := _player.global_position.y
	assert_true(_player.is_swimming(), "贴墙时应仍在游泳")

	Input.action_press("move_right")
	await wait_physics_frames(30)
	var raised := _player.global_position.y - y0
	Input.action_release("move_right")
	assert_gt(raised, 0.5,
		"贴住池壁后按方向键应像梯子一样抬起来（实测 +%.3f）" % raised)
	assert_lt(_player.global_position.x, edge_x - 0.2,
		"抬起过程中水平仍被池壁挡住，不应穿到池沿上")
	assert_true(_player.is_swimming(), "还没高过池沿时仍由游泳状态控制")


## ⑤ 池内爬梯仍然优先：在水里贴到北壁的 PoolLadder 按 W 就爬，不是翻池沿。
func test_the_pool_ladder_still_works_from_the_water() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(2)
	var water := await _drop_into_pool(chamber)
	var float_feet := water.surface_y() - PlayerScript.SWIM_FLOAT_DEPTH
	var ladder := chamber.get_node("PoolLadder") as Ladder
	var inner := ChamberScript.water_inner_size()
	var ladder_z := ChamberScript.WATER_CENTER.z - inner.y * 0.5
	# 梯面在 z=-8.75，玩家在池内一侧 z=-8.45（局部 z=0.30，贴着触发区）。
	_player.global_position = Vector3(ChamberScript.WATER_CENTER.x, float_feet, ladder_z + 0.30)
	_player.velocity = Vector3.ZERO
	_player.rotation.y = 0.0  # W = 世界 -Z = 朝北壁的梯子
	await wait_physics_frames(5)
	assert_true(_player.is_swimming(), "贴梯子时还在水里")

	Input.action_press("move_forward")
	await wait_physics_frames(10)
	assert_true(_player.is_climbing(), "在水里朝梯子走应吸附到 PoolLadder")
	assert_eq(_player.current_ladder(), ladder, "吸附的应是池内北壁那架爬梯")
	Input.action_release("move_forward")

	Input.action_press("jump")
	await wait_physics_frames(40)
	Input.action_release("jump")
	assert_true(_player.is_climbing(), "空格应沿梯子爬到顶（还没走上池沿）")
	assert_almost_eq(_player.global_position.y, ChamberScript.WATER_RIM_HEIGHT, 0.06,
		"爬梯顶应停在池沿顶面 %.2fm（实测 %.3f）"
		% [ChamberScript.WATER_RIM_HEIGHT, _player.global_position.y])

	Input.action_press("move_forward")
	await wait_physics_frames(25)
	Input.action_release("move_forward")
	assert_false(_player.is_climbing(), "到顶后按 W 应自己走上池沿、离开梯子")
	assert_true(_player.is_on_floor(), "走上池沿后应站得住")
