extends "res://test/scene_case.gd"

## 梯子（v0.2.79；v0.2.80 起**不吸附、不锁水平位置**；v0.2.82 攀爬中可在接触区里水平移动；
## v0.2.83 物理接触余量挡住朝里移动时也算"最里面"）：
## 玩家在**西南蓝柱东面**的梯子上攀爬。
##
## 这里钉住的规则（用户 2026-11-02 / 11-03 定的）：
## ① **方向键不会向下**，也不会脱手。在梯子上按方向键先做**水平移动**（横向沿梯宽、
##    朝外/朝里沿梯深），范围被夹在胶囊仍能碰到触发区的区域里，走不出去；
## ② **只有 Shift 向下**；Shift 与方向键同时按住时 Shift 优先（向下）；Shift 下仍可横向移动；
## ③ **朝梯子走优先水平移动**（v0.2.82 用户第 2 条）：朝里分量先让人贴向梯子，**只有贴到
##    最里面（柱面/梯面；被物理接触余量挡住也算，v0.2.83）时，朝里的速度分量才转成向上**；
##    横向/朝外分量始终水平。所以
##    背对梯子按 S、侧着按 A/D 仍然是向上，但从外侧走进来会先贴进去、再上升；
## ④ 离开梯子只有：脚碰到梯底平台（本夹具是地板）、爬到顶（翻越上柱顶）、空格跳离、
##    右键钩索成功挂上、死亡。方向键本身永远不让人离开；
## ⑤ 吸附不看视角：只看移动方向/Shift；地面、空中都能接；
## ⑥ 跳跃沿用 v0.2.77/v0.2.78：空格 = 离开 + 一次标准跳（7.6 m/s），0.35s 内不再吸附；
## ⑦ 梯子没有 PhysicsBody3D，不挡人/物，也不会接压力板/感应门；
## ⑧ **不瞬移、不固定水平位置**（v0.2.80）：吸附和攀爬都不把人拉到固定线；站在柱顶正中
##    够不到梯子（触发区不含平台内侧），要下梯得先走到东缘、迈出平台再按 Shift。
##
## 夹具：一根 0.8×4×0.8 的柱子（中心 (0,2,0)、顶面 y=4），梯子挂在它**东面**（x=0.4），
## 绕 Y +90°、朝世界 +X；**触发区 = 梯子的显示包围盒**（宽 0.7m、高 4.45m、深 0.1m，
## 梯面外 0~0.1m；胶囊重叠才算接触）。测试默认从 x=0.72（离柱面 0.32m）开始；柱面在
## x=0.70（胶囊半径 0.3 → **最里面**），梯面外 0.45m（x=0.85）已经不在触发区里。
## 翻越终点是柱顶正中 x=0。注意：GUT 的 `wait_physics_frames(n)` 实测会多推一帧（见
## test/test_case 的注释），需要精确帧数的用例用 `_wait_exact_frames()`。

const PILLAR_CENTER := Vector3(0.0, 2.0, 0.0)
const PILLAR_SIZE := Vector3(0.8, 4.0, 0.8)
const LADDER_WIDTH := 0.7
const CLIMB_SPEED := 3.0
## 接触区里的一个测试起点（离柱面 0.32m，胶囊正好贴着梯子）——**不是**固定攀爬线；
## 用例里另有侧前方起点。下面所有"走到梯子前按 W"的用例默认从这里出发。
const CONTACT_X := 0.72
## 最里面：柱面 x=0.4 + 胶囊半径 0.3（v0.2.82 起朝里分量贴到这里才转成向上；
## v0.2.83 起物理接触余量让停的位置略远时，也用"朝里走被挡住"判到）。
const INNER_X := 0.70
## 水平夹紧后的最外沿：梯面外 CATCH_DEPTH 0.1 + 胶囊半径 0.3 - 余量 0.002。
const OUTER_X := 0.798
## 最里面 + 横向圆角边缘：|local x| = 0.35 + sqrt(0.3² - 0.2²) - 0.002。
const SIDE_Z := 0.5716
const TOP_Y := 4.0
const MANTLE_DEPTH := 0.4

var _ladder: Ladder


func after_each() -> void:
	Input.action_release("move_forward")
	Input.action_release("move_back")
	Input.action_release("move_left")
	Input.action_release("move_right")
	Input.action_release("jump")
	Input.action_release("climb_down")
	# 用例里挂出来的绳子直接 free：它挂在用例节点下面，不 free 会变成 GUT 的 unfreed children
	for child in get_children():
		if child is GrappleRope:
			child.free()


## 底板 + 柱子 + 梯子。梯子的尺寸/位置和关卡里的那架一致（柱高 4.0、宽 0.7）。
func _spawn_rig() -> void:
	_make_floor()
	_make_block(PILLAR_CENTER, PILLAR_SIZE)
	_ladder = Ladder.new()
	_ladder.name = "Ladder"
	_ladder.height = PILLAR_SIZE.y
	_ladder.width = LADDER_WIDTH
	_ladder.mantle_depth = MANTLE_DEPTH
	_ladder.position = Vector3(PILLAR_SIZE.x * 0.5, 0.0, 0.0)
	_ladder.rotation.y = PI / 2.0
	add_child_autofree(_ladder)
	# 触发区是 Area：等它进物理世界再 spawn 玩家，否则第一帧查询不到
	await wait_physics_frames(2)


## 接触区里的玩家（默认面向梯子，即朝 -X）。x/z 只是**起点**，吸附后不会被拉到任何线。
func _spawn_climber(pos := Vector3(CONTACT_X, 0.0, 0.0)) -> CharacterBody3D:
	var player := _spawn_player(pos)
	player.rotation.y = PI / 2.0
	player.set_view_pitch(0.0)
	return player


## 精确等 n 个物理步（GUT 的 wait_physics_frames(n) 会多等一帧）
func _wait_exact_frames(frames: int) -> void:
	for i in frames:
		await get_tree().physics_frame


## 按一次空格（按下 → 等 2 帧 → 松开；输入缓存的坑见 test_grapple.gd 的 _press_space）
func _press_space() -> void:
	Input.action_press("jump")
	await _wait_exact_frames(2)
	Input.action_release("jump")


func _hold(action: String, frames: int) -> void:
	Input.action_press(action)
	await _wait_exact_frames(frames)
	Input.action_release(action)


# --- 构建 / 几何 ---------------------------------------------------------------

## 梯子 = 2 根立柱 + 13 根踏棍 + 1 个不可见 Area3D；没有任何 PhysicsBody3D。
## 4.0m / 0.3m 的踏棍从 0.2 开始，最后一根 3.8，正好 13 根。
func test_the_ladder_builds_rails_rungs_and_a_trigger_area() -> void:
	await _spawn_rig()
	var rails := 0
	var rungs := 0
	for child in _ladder.get_children():
		assert_false(child is PhysicsBody3D, "梯子不能有物理体（否则会挡人/挡道具）")
		if child is MeshInstance3D:
			if child.name.begins_with("Rail"):
				rails += 1
			elif child.name.begins_with("Rung"):
				rungs += 1
	assert_eq(rails, 2, "应有 2 根立柱")
	assert_eq(rungs, 13, "4m / 0.3m 从 0.2 起应有 13 根踏棍")
	assert_eq(_ladder.rung_count(), 13)

	var area := _ladder.catch_area()
	assert_not_null(area, "应有触发区")
	if area == null:
		return
	assert_eq(area.collision_layer, Ladder.LAYER, "触发区应在专用层 8")
	assert_eq(area.collision_mask, 0)
	assert_false(area.monitoring, "梯子自己不需要检测任何东西")
	assert_true(area.monitorable, "要能被玩家的形状查询找到")
	var shape := area.get_child(0) as CollisionShape3D
	assert_not_null(shape)
	if shape != null:
		var box := shape.shape as BoxShape3D
		assert_not_null(box)
		if box != null:
			assert_almost_eq(box.size, Vector3(0.7, 4.45, 0.1), Vector3(0.001, 0.001, 0.001),
				"水平范围 = 梯子显示包围盒（宽 0.7 / 深 0.1）；顶部多 0.4m 是接柱顶迈出的身体")


## 几何 API：梯面/翻越点/顶端/组。v0.2.80 起**没有"攀爬线"**——攀爬不锁水平位置。
func test_the_ladder_geometry_points_at_the_pillar_top() -> void:
	await _spawn_rig()
	assert_almost_eq(_ladder.outward(), Vector3(1.0, 0.0, 0.0), Vector3(0.001, 0.001, 0.001),
		"旋转 +90° 后梯面朝世界 +X")
	assert_almost_eq(_ladder.bottom_y(), 0.0, 0.001)
	assert_almost_eq(_ladder.top_y(), TOP_Y, 0.001)
	assert_almost_eq(_ladder.mantle_point(), Vector3(0.0, TOP_Y + 0.02, 0.0),
		Vector3(0.001, 0.001, 0.001), "翻越终点是柱顶正中")
	assert_true(_ladder.is_in_group(Ladder.GROUP), "梯子应加入 ladders 组")


## 用户反馈「很远就碰到梯子了，我要的是梯子的显示那样的范围」：触发区就是梯子显示包围盒。
## 0.32m（胶囊贴着梯子）在区里；0.45m（v0.2.80 的外侧点）已经不在。
func test_the_trigger_is_the_ladder_display_range() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	await _wait_exact_frames(2)
	assert_not_null(player.find_ladder(), "贴着梯子（0.32m）应在触发区里")
	player.global_position = Vector3(0.85, 0.0, 0.0)
	await _wait_exact_frames(2)
	assert_null(player.find_ladder(), "离梯面 0.45m 已经超出显示范围，不应再算接触")


## Shift 的绑定：`climb_down` 存在，且绑的是 KEY_SHIFT（不是别的键）。
func test_climb_down_is_bound_to_shift() -> void:
	assert_true(InputMap.has_action("climb_down"), "应有 climb_down 动作")
	var events := InputMap.action_get_events("climb_down")
	assert_eq(events.size(), 1, "climb_down 应只绑一个键")
	if events.is_empty():
		return
	var key := events[0] as InputEventKey
	assert_not_null(key)
	if key != null:
		assert_eq(key.physical_keycode, KEY_SHIFT, "climb_down 应绑 Shift")


# --- 吸附：方向键朝梯子 → 向上 -------------------------------------------------

## 面向梯子按 W（人朝 -X 走）→ 吸附；先从 x=0.72 水平贴到柱面 x=0.70（第 2 条规则），
## 然后按 3.0 m/s 向上；**吸附本身不瞬移**，这 2cm 是朝里走出来的。
func test_walking_toward_the_ladder_attaches_and_climbs_up() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	Input.action_press("move_forward")
	await _wait_exact_frames(10)
	var y1: float = player.global_position.y
	await _wait_exact_frames(20)
	var y2: float = player.global_position.y

	assert_true(player.is_climbing(), "朝梯子走应吸附")
	assert_almost_eq(player.velocity.y, CLIMB_SPEED, 0.001, "攀爬速度应为 3.0 m/s")
	assert_almost_eq(y2 - y1, CLIMB_SPEED * 20.0 / 60.0, 0.01,
		"20 帧应上升 1.0m（实测 %.4f）" % (y2 - y1))
	assert_almost_eq(player.global_position.x, INNER_X, 0.002,
		"朝里走应贴到柱面（实测 x=%.4f）" % player.global_position.x)
	assert_almost_eq(player.global_position.z, 0.0, 0.001)


## 用户要求「不要瞬移，不要固定在一个水平位置才能爬，只要接触到梯子就可以」：
## 从接触区的侧前方（x=0.7 / z=0.3）走进去，吸附和攀爬全程 x/z 都不变。
func test_climbing_starts_where_you_contact_the_ladder_without_snapping() -> void:
	await _spawn_rig()
	var player := _spawn_climber(Vector3(0.7, 0.0, 0.3))
	Input.action_press("move_forward")
	await _wait_exact_frames(2)
	assert_true(player.is_climbing(), "侧前方接触也应吸附")
	assert_almost_eq(player.global_position.x, 0.7, 0.001, "吸附不应瞬移 x")
	assert_almost_eq(player.global_position.z, 0.3, 0.001, "吸附不应瞬移 z")
	await _wait_exact_frames(20)
	assert_true(player.is_climbing())
	assert_almost_eq(player.global_position.x, 0.7, 0.001, "攀爬中也不应被拉回中心线")
	assert_almost_eq(player.global_position.z, 0.3, 0.001)
	assert_gt(player.global_position.y, 0.8, "应真的在往上爬")


## 用户明确要求：**背对梯子按 S**（人实际朝梯子退）也要向上。
func test_backing_toward_the_ladder_climbs_up() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	player.rotation.y = -PI / 2.0  # 背对梯子：面朝 +X，S 往 -X（梯子）退
	Input.action_press("move_back")
	await _wait_exact_frames(20)
	assert_true(player.is_climbing(), "背对梯子按 S、人实际朝梯子退，应吸附并向上")
	assert_gt(player.global_position.y, 0.5)


## 用户明确要求：**侧着按 A/D**（人实际朝梯子平移）也要向上。
## 这里面向北（-Z），梯子在左边（-X），按 A 往西平移。
func test_strafing_toward_the_ladder_climbs_up() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	player.rotation.y = 0.0  # 面向 -Z；梯子在 -X
	Input.action_press("move_left")
	await _wait_exact_frames(20)
	assert_true(player.is_climbing(), "侧着按 A、人实际朝梯子平移，应吸附并向上")
	assert_gt(player.global_position.y, 0.5)


# --- v0.2.82：攀爬中在接触区里水平移动 / 朝里优先 ---------------------------------

## 用户 2026-11-03 第 2 条：朝梯子走**优先水平移动**，贴到最里面后朝里分量才转向上。
## 从 x=0.72（离柱面 0.32m）按 W：第 1 帧只水平贴到 x=0.70、feet 不动；第 2 帧才上升。
func test_walking_toward_moves_inward_before_climbing_up() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	Input.action_press("move_forward")
	await _wait_exact_frames(1)
	assert_true(player.is_climbing(), "第 1 帧应吸附")
	assert_almost_eq(player.global_position.x, INNER_X, 0.002,
		"第 1 帧应先水平贴到柱面（实测 x=%.4f）" % player.global_position.x)
	assert_almost_eq(player.global_position.y, 0.0, 0.001, "还没贴到最里面，不应向上")
	assert_almost_eq(player.velocity.y, 0.0, 0.001, "这一帧竖直速度应为 0")
	await _wait_exact_frames(1)
	assert_almost_eq(player.velocity.y, CLIMB_SPEED, 0.001, "贴到最里面后朝里分量转为向上")
	assert_almost_eq(player.global_position.y, CLIMB_SPEED / 60.0, 0.005,
		"第 2 帧才应上升一个步长（实测 %.4f）" % player.global_position.y)
	Input.action_release("move_forward")


## 贴到最里面后：纯 W = 全速向上（横向不动）；纯 A/D = 只横移、不升不降。
func test_inside_the_contact_zone_inward_turns_into_up_and_sideways_stays_horizontal() -> void:
	await _spawn_rig()
	var player := _spawn_climber(Vector3(INNER_X, 0.0, 0.0))
	Input.action_press("move_forward")
	await _wait_exact_frames(5)
	assert_almost_eq(player.velocity.y, CLIMB_SPEED, 0.001, "最里面按 W 应全速向上")
	assert_almost_eq(player.global_position.x, INNER_X, 0.001, "向上不应把人横向拉走")
	assert_almost_eq(player.global_position.z, 0.0, 0.001)
	Input.action_release("move_forward")
	var y: float = player.global_position.y
	await _hold("move_left", 20)
	assert_almost_eq(player.global_position.y, y, 0.001, "纯横向不应向上/向下")
	assert_gt(absf(player.global_position.z), 0.2, "应真的在横向移动")
	assert_almost_eq(player.velocity.y, 0.0, 0.001, "横向移动时竖直速度应为 0")


## 攀爬中横向移动：沿梯宽走，到"胶囊仍能碰到触发区"的圆角边缘就停住，不会脱手。
func test_climbing_sideways_moves_along_the_ladder_and_stops_at_the_contact_edge() -> void:
	await _spawn_rig()
	var player := _spawn_climber(Vector3(INNER_X, 0.0, 0.0))
	Input.action_press("move_forward")
	await _wait_exact_frames(2)  # 吸附 + 上升一点
	Input.action_release("move_forward")
	var y: float = player.global_position.y
	Input.action_press("move_left")
	await _wait_exact_frames(60)
	assert_almost_eq(absf(player.global_position.z), SIDE_Z, 0.002,
		"横向应停在接触区圆角边缘（实测 z=%.4f）" % player.global_position.z)
	assert_almost_eq(player.global_position.x, INNER_X, 0.001, "横向移动不应改变离梯面的距离")
	assert_almost_eq(player.global_position.y, y, 0.001, "横向移动不应上升/下降")
	assert_almost_eq(player.velocity.y, 0.0, 0.001)
	assert_true(player.is_climbing(), "到边缘仍应挂在梯子上")
	assert_not_null(player.find_ladder(), "边缘位置仍应能接触到触发区")
	var z: float = player.global_position.z
	await _wait_exact_frames(30)
	assert_almost_eq(player.global_position.z, z, 0.001, "不能横向走出接触区")
	Input.action_release("move_left")


## 攀爬中朝外走：到触发区外沿就停住；不会脱手。
func test_climbing_outward_stops_at_the_outer_contact_edge() -> void:
	await _spawn_rig()
	var player := _spawn_climber(Vector3(INNER_X, 0.0, 0.0))
	Input.action_press("move_forward")
	await _wait_exact_frames(2)
	Input.action_release("move_forward")
	var y: float = player.global_position.y
	Input.action_press("move_back")
	await _wait_exact_frames(60)
	assert_almost_eq(player.global_position.x, OUTER_X, 0.002,
		"朝外应停在触发区外沿（实测 x=%.4f）" % player.global_position.x)
	assert_almost_eq(player.global_position.z, 0.0, 0.001)
	assert_almost_eq(player.global_position.y, y, 0.001, "朝外移动不应上升/下降")
	assert_almost_eq(player.velocity.y, 0.0, 0.001)
	assert_true(player.is_climbing(), "到外沿仍应挂在梯子上")
	assert_not_null(player.find_ladder(), "外沿位置仍应能接触到触发区")
	var x: float = player.global_position.x
	await _wait_exact_frames(30)
	assert_almost_eq(player.global_position.x, x, 0.001, "不能朝外走出接触区")
	Input.action_release("move_back")


## 在横向边缘再朝外：圆角会先挡住，不能从角上钻出去。
func test_the_contact_corner_does_not_let_the_player_leave() -> void:
	await _spawn_rig()
	var player := _spawn_climber(Vector3(INNER_X, 0.0, SIDE_Z))
	Input.action_press("move_forward")
	await _wait_exact_frames(2)
	Input.action_release("move_forward")
	var y: float = player.global_position.y
	Input.action_press("move_back")
	await _wait_exact_frames(30)
	assert_true(player.is_climbing(), "角上朝外也不能脱手")
	assert_almost_eq(absf(player.global_position.z), SIDE_Z, 0.003, "横向仍被夹在边缘")
	assert_lt(player.global_position.x, INNER_X + 0.01, "角上朝外几乎走不动（圆角）")
	assert_almost_eq(player.global_position.y, y, 0.001)
	assert_not_null(player.find_ladder())
	Input.action_release("move_back")


## 斜着朝梯子走（W+A）：朝里分量转成向上、横向分量留下，各 3.0/√2；总量仍是 3.0。
func test_a_diagonal_toward_input_splits_into_up_and_sideways() -> void:
	await _spawn_rig()
	var player := _spawn_climber(Vector3(INNER_X, 0.0, 0.0))
	Input.action_press("move_forward")
	Input.action_press("move_left")
	await _wait_exact_frames(10)
	var expected := CLIMB_SPEED / sqrt(2.0)
	assert_almost_eq(player.velocity.y, expected, 0.02, "朝里分量应转成向上")
	var horizontal_speed := Vector2(player.velocity.x, player.velocity.z).length()
	assert_almost_eq(horizontal_speed, expected, 0.02, "横向分量应留下")
	assert_almost_eq(player.global_position.y, expected * 10.0 / 60.0, 0.01)
	assert_almost_eq(absf(player.global_position.z), expected * 10.0 / 60.0, 0.01)
	assert_almost_eq(player.global_position.x, INNER_X, 0.001)
	Input.action_release("move_forward")
	Input.action_release("move_left")


## Shift 向下时仍可横向移动（规则 1）；Shift 只管竖直方向。
func test_shift_down_still_allows_sideways_movement() -> void:
	await _spawn_rig()
	var player := _spawn_climber(Vector3(INNER_X, 0.0, 0.0))
	Input.action_press("move_forward")
	await _wait_exact_frames(10)
	Input.action_release("move_forward")
	var y: float = player.global_position.y
	Input.action_press("climb_down")
	Input.action_press("move_left")
	await _wait_exact_frames(5)
	assert_true(player.is_climbing())
	assert_almost_eq(player.global_position.y, y - CLIMB_SPEED * 5.0 / 60.0, 0.01,
		"Shift 5 帧应下降 0.25m")
	assert_gt(absf(player.global_position.z), 0.1, "Shift 向下时仍应能横向移动")
	assert_almost_eq(player.velocity.y, -CLIMB_SPEED, 0.001)
	assert_almost_eq(player.global_position.x, INNER_X, 0.001)
	Input.action_release("climb_down")
	Input.action_release("move_left")


## 空中下落时朝梯子走也能接住（方案里的“地面、空中都能接”）。
func test_a_falling_player_can_catch_the_ladder_by_moving_toward_it() -> void:
	await _spawn_rig()
	var player := _spawn_climber(Vector3(CONTACT_X, 1.5, 0.0))
	Input.action_press("move_forward")
	await _wait_exact_frames(2)
	assert_true(player.is_climbing(), "空中朝梯子走应能接住")
	assert_almost_eq(player.velocity.y, CLIMB_SPEED, 0.01, "接住后应改成向上爬")
	assert_false(player.is_on_floor())


## 朝远离梯子走：不吸附。
func test_walking_away_from_the_ladder_does_not_attach() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	player.rotation.y = -PI / 2.0  # 面朝 +X（背对梯子），W 往 +X 走
	Input.action_press("move_forward")
	await _wait_exact_frames(30)
	assert_false(player.is_climbing(), "朝远离梯子走不应吸附")
	assert_gt(player.global_position.x, CONTACT_X + 1.0, "人应真的走开了")


## 沿梯子前侧垂直走过：点乘≈0，不吸附；梯子没有碰撞体，不能挡路。
func test_walking_past_the_ladder_does_not_attach_or_block() -> void:
	await _spawn_rig()
	var player := _spawn_player(Vector3(CONTACT_X, 0.0, -1.5))
	player.rotation.y = 0.0  # 面向 -Z；梯子在左边
	Input.action_press("move_forward")
	await _wait_exact_frames(30)
	assert_false(player.is_climbing(), "垂直走过不应吸附")
	assert_lt(player.global_position.z, -3.0, "梯子不应挡住玩家（没有碰撞体）")


# --- 停在原地 / 方向键不向下 / Shift 向下 --------------------------------------

## 松开方向键：挂在原处不动（不会自己下滑）。
func test_no_input_hangs_in_place() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	Input.action_press("move_forward")
	await _wait_exact_frames(30)
	Input.action_release("move_forward")
	var y: float = player.global_position.y
	await _wait_exact_frames(30)
	assert_true(player.is_climbing(), "松开方向键仍挂在梯子上")
	assert_almost_eq(player.velocity.y, 0.0, 0.001, "没有输入时竖直速度应为 0")
	assert_almost_eq(player.global_position.y, y, 0.001, "挂在原处，不能下滑")


## 用户要求「按方向键不会导致向下、也不会离开梯子」：爬到一半按 S（朝远离梯子方向），
## 30 帧后仍挂在原高度、仍是攀爬状态。
func test_back_key_does_not_descend_or_let_go() -> void:
	await _spawn_rig()
	var player := _spawn_climber()  # 面向 -X（梯子）
	Input.action_press("move_forward")
	await _wait_exact_frames(30)
	Input.action_release("move_forward")
	var y: float = player.global_position.y
	Input.action_press("move_back")  # 朝 +X（远离梯子）
	await _wait_exact_frames(30)
	assert_true(player.is_climbing(), "方向键不应让玩家离开梯子")
	assert_almost_eq(player.global_position.y, y, 0.001, "方向键不应让玩家向下")
	assert_almost_eq(player.velocity.y, 0.0, 0.001)


## 用户要求「只有 Shift 才会向下」：Shift 向下速度 3.0，一路到底后自动脱离、站回地面。
func test_shift_climbs_down_to_the_bottom_and_detaches() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	Input.action_press("move_forward")
	await _wait_exact_frames(30)
	Input.action_release("move_forward")
	var y1: float = player.global_position.y
	Input.action_press("climb_down")
	await _wait_exact_frames(10)
	var y2: float = player.global_position.y
	assert_almost_eq(y1 - y2, CLIMB_SPEED * 10.0 / 60.0, 0.02,
		"按 Shift 10 帧应下降 0.5m（实测 %.4f）" % (y1 - y2))
	assert_true(player.is_climbing(), "还没到底，应仍在梯子上")

	await _wait_exact_frames(30)
	assert_false(player.is_climbing(), "脚碰到梯底平台后应离开梯子")
	assert_almost_eq(player.global_position.y, 0.0, 0.01,
		"应站回地面（实测 %.4f）" % player.global_position.y)
	await _wait_exact_frames(5)
	assert_true(player.is_on_floor(), "应站回地面")


## Shift 与方向键同时按住：Shift 优先（向下），不会被方向键拉成向上。
func test_shift_wins_over_a_direction_key() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	Input.action_press("move_forward")
	await _wait_exact_frames(30)
	Input.action_release("move_forward")
	var y: float = player.global_position.y
	Input.action_press("move_forward")
	Input.action_press("climb_down")
	await _wait_exact_frames(10)
	assert_true(player.is_climbing())
	assert_almost_eq(player.global_position.y, y - CLIMB_SPEED * 10.0 / 60.0, 0.02,
		"同时按住 W+Shift 时 Shift 优先，应下降")


# --- 到顶 / 从顶下爬 / 跳离 -----------------------------------------------------

## 一直向上爬到顶：0.25s 翻越，最后站在柱顶（y=4）、脚在柱顶正中（x=0）、不再攀爬。
func test_climbing_to_the_top_mantles_onto_the_pillar() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	Input.action_press("move_forward")
	var frames := 0
	while not player.is_mantling() and frames < 140:
		await _wait_exact_frames(1)
		frames += 1
	# 翻越一旦开始就松开 W：否则翻上柱顶后 W 会继续把人往西走，走出 0.8m 的柱顶
	Input.action_release("move_forward")
	assert_true(player.is_mantling(), "爬到顶后应进入翻越动画（等了 %d 帧）" % frames)
	await _wait_exact_frames(25)
	assert_false(player.is_climbing(), "到顶翻越后应离开梯子")
	assert_false(player.is_mantling(), "翻越动画应已结束")
	assert_almost_eq(player.global_position.y, TOP_Y, 0.02)
	assert_almost_eq(player.global_position.x, 0.0, 0.02, "应落在柱顶正中")
	assert_true(player.is_on_floor(), "应站在柱顶上")


## 从柱顶正中按 Shift：正中不在接触区（触发区不含平台内侧），不应吸附。
## 柱顶只有 0.8m，玩家要先走到东缘、迈出平台，再按 Shift。
func test_shift_at_the_pillar_center_does_not_attach() -> void:
	await _spawn_rig()
	var player := _spawn_player(Vector3(0.0, TOP_Y, 0.0))
	player.rotation.y = -PI / 2.0
	await _wait_exact_frames(5)
	assert_true(player.is_on_floor(), "先确认站在柱顶正中")
	Input.action_press("climb_down")
	await _wait_exact_frames(10)
	assert_false(player.is_climbing(), "柱顶正中够不到梯子，不应吸附")
	Input.action_release("climb_down")


## 从柱顶朝外走 + 按住 Shift：必须等胶囊真的越过柱顶边缘（中心到梯面外 ≥ 胶囊半径）才吸附；
## 吸附后应能往下爬（不能卡在柱顶边上）。这条钉住"太早吸附会卡住"的边界。
func test_walking_off_the_pillar_with_shift_only_catches_after_clearing_the_edge() -> void:
	await _spawn_rig()
	var player := _spawn_player(Vector3(0.0, TOP_Y, 0.0))
	player.rotation.y = PI / 2.0  # 面向 -X；S = 世界 +X（往柱顶外走）
	await _wait_exact_frames(5)
	Input.action_press("move_back")
	Input.action_press("climb_down")
	var frames := 0
	while not player.is_climbing() and frames < 60:
		await _wait_exact_frames(1)
		frames += 1
	assert_true(player.is_climbing(), "迈出平台后应抓住梯子（等了 %d 帧）" % frames)
	# 测试柱面 x=0.4；胶囊半径 0.3 → 吸附时中心应至少在 x=0.68
	assert_gte(player.global_position.x, 0.68 - 0.01, "不能在胶囊还压在柱顶时就吸附")
	var y: float = player.global_position.y
	await _wait_exact_frames(60)
	assert_lt(player.global_position.y, y - 1.0, "抓住后应真的往下爬，而不是卡在柱顶边上")
	Input.action_release("move_back")
	Input.action_release("climb_down")


## 翻越是 0.25s 的平滑移动，不是把人瞬移到柱顶中心：第一帧只从实际接触位置（约 0.70）
## 走到约 0.69。
func test_the_mantle_is_a_smooth_move_not_a_teleport() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	Input.action_press("move_forward")
	var frames := 0
	while not player.is_mantling() and frames < 140:
		await _wait_exact_frames(1)
		frames += 1
	assert_true(player.is_mantling(), "应进入翻越（等了 %d 帧）" % frames)
	var x0: float = player.global_position.x
	await _wait_exact_frames(1)
	var x1: float = player.global_position.x
	assert_almost_eq(x0, CONTACT_X, 0.02, "翻越应从玩家实际接触的位置开始")
	assert_lt(x1, x0 - 0.001, "翻越第一帧就应开始往平台里移动")
	assert_gt(x1, 0.5, "第一帧只走一小步，不是瞬移到中心（实测 %.4f）" % x1)
	Input.action_release("move_forward")
	await _wait_exact_frames(25)
	assert_almost_eq(player.global_position.x, 0.0, 0.02, "翻越结束才到柱顶正中")


## 柱顶只有 0.8m：玩家是**按住 W** 爬完全程的，翻越结束后如果 W 还按着，普通移动会立刻
## 把人从另一侧带走（4 帧就走出 0.4m 边缘）。出口锁保证"必须松开一次方向键"才恢复行走。
func test_holding_w_through_the_mantle_does_not_walk_off_the_pillar_top() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	Input.action_press("move_forward")
	var frames := 0
	while not player.is_mantling() and frames < 140:
		await _wait_exact_frames(1)
		frames += 1
	assert_true(player.is_mantling(), "应进入翻越（等了 %d 帧）" % frames)
	# 故意不松 W：翻越结束后应被锁在柱顶正中，而不是走过 0.4m 边缘掉下去
	await _wait_exact_frames(25)
	assert_true(player.is_on_floor(), "出口锁应让人站在柱顶")
	assert_almost_eq(player.global_position.x, 0.0, 0.02,
		"按住 W 翻越后不应直接走掉（实测 x=%.4f）" % player.global_position.x)
	# 松开一次方向键 → 解锁；再按 W 就能正常走（2 帧 ≈ 0.19m，仍在柱顶）
	Input.action_release("move_forward")
	await _wait_exact_frames(2)
	assert_almost_eq(player.global_position.x, 0.0, 0.02, "松手后不应自己移动")
	Input.action_press("move_forward")
	await _wait_exact_frames(2)
	assert_lt(player.global_position.x, -0.1, "解锁后按 W 应能正常走")


## 柱顶下梯：走到东缘、迈出平台（进入梯面外 0~0.1m 的接触区）再按 Shift。
## v0.2.80 起没有吸附瞬移：抓住时 x 保持 0.7，不会被拉回梯子中心/攀爬线。
func test_shift_after_stepping_off_the_pillar_top_grabs_the_ladder_without_snapping() -> void:
	await _spawn_rig()
	var player := _spawn_player(Vector3(0.7, TOP_Y, 0.0))
	player.rotation.y = -PI / 2.0
	await _wait_exact_frames(2)
	assert_false(player.is_on_floor(), "先确认脚已经离开柱顶（迈出平台）")

	Input.action_press("climb_down")
	await _wait_exact_frames(2)
	assert_true(player.is_climbing(), "在接触区按 Shift 应抓住梯子")
	assert_almost_eq(player.global_position.x, 0.7, 0.01,
		"抓住时不应把 x 瞬移到梯子/中心线")
	var y: float = player.global_position.y
	await _wait_exact_frames(20)
	assert_lt(player.global_position.y, y - 0.9, "应真的往下爬")


## 柱顶按方向键**不会**开始向下（用户要求只有 Shift 向下）；也不会在顶端向上吸附。
func test_direction_keys_on_the_pillar_top_do_not_start_climbing_down() -> void:
	await _spawn_rig()
	var player := _spawn_player(Vector3(0.0, TOP_Y, 0.0))
	player.rotation.y = -PI / 2.0
	await _wait_exact_frames(2)
	Input.action_press("move_back")
	await _wait_exact_frames(2)
	assert_false(player.is_climbing(), "柱顶方向键不应触发下爬")
	Input.action_release("move_back")


## 空格：离开梯子 + 一次标准跳（7.6 m/s，跳高 1.2665m）；不按方向键不会再吸附。
func test_space_while_climbing_leaves_the_ladder_and_jumps() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	Input.action_press("move_forward")
	await _wait_exact_frames(30)
	Input.action_release("move_forward")
	var start: float = player.global_position.y

	await _press_space()
	assert_false(player.is_climbing(), "按空格应离开梯子")
	assert_null(player.current_ladder())
	assert_almost_eq(player.velocity.y, player.jump_speed(1.0 / 60.0), 0.01,
		"竖直速度应是一次标准起跳（实测 %.4f）" % player.velocity.y)

	var apex := start
	for i in 60:
		await _wait_exact_frames(1)
		apex = maxf(apex, player.global_position.y)
	assert_almost_eq(apex - start, 1.25, 0.04,
		"跳高必须和地面跳同一套公式（实测 %.4f m）" % (apex - start))


## 跳离后 0.35s 内不会立刻重新吸附；如果一直按着朝梯子的方向键，冷却过后会重新抓住。
func test_the_jump_off_has_a_short_reattach_cooldown() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	Input.action_press("move_forward")
	await _wait_exact_frames(30)
	await _press_space()  # W 一直按着
	assert_false(player.is_climbing(), "跳离的当帧应离开梯子")
	await _wait_exact_frames(6)
	assert_false(player.is_climbing(), "0.1s 内不应立刻重新吸附（冷却 0.35s）")
	await _wait_exact_frames(30)
	assert_true(player.is_climbing(), "冷却过后、又一直按着朝梯子走，应重新抓住")


# --- 钩索交接 / 关卡摆放 -------------------------------------------------------

## 攀爬中右键钩索：找到锚点才离开梯子去挂绳（找不到就继续爬）。
func test_grappling_while_climbing_leaves_the_ladder() -> void:
	await _spawn_rig()
	var anchor := GrappleAnchor.new()
	anchor.position = Vector3(0.0, 8.0, 0.0)
	add_child_autofree(anchor)
	var player := _spawn_climber()
	Input.action_press("move_forward")
	await _wait_exact_frames(20)
	assert_true(player.is_climbing(), "先爬到梯子上")
	assert_true(player.try_grapple(), "14m 内有锚点，应能挂上")
	assert_false(player.is_climbing(), "挂上钩索后应离开梯子")
	assert_true(player.is_grappling())


## 关卡里恰好一架梯子，挂在西南蓝柱的东面，梯子顶 = 柱顶 4.0m。
func test_the_level_has_one_ladder_on_the_southwest_pillar() -> void:
	var chamber := _spawn_chamber()
	await wait_physics_frames(2)
	var ladders := 0
	for child in chamber.get_children():
		if child is Ladder:
			ladders += 1
	assert_eq(ladders, 1, "关卡里应恰好有 1 架梯子")
	var ladder := chamber.get_node_or_null("Ladder") as Ladder
	assert_not_null(ladder, "梯子节点应叫 Ladder")
	if ladder == null:
		return
	assert_almost_eq(ladder.global_position, Vector3(-3.1, 0.0, 5.0),
		Vector3(0.001, 0.001, 0.001), "梯子应在西南蓝柱东面")
	assert_almost_eq(ladder.outward(), Vector3(1.0, 0.0, 0.0),
		Vector3(0.001, 0.001, 0.001), "梯面应朝场地中央（+X）")
	assert_almost_eq(ladder.top_y(), 4.0, 0.001, "梯子顶应等于柱顶")
	assert_almost_eq(ladder.mantle_depth, 0.4, 0.001, "翻越终点应在柱顶正中")

	# 柱顶（从柱子的 BoxMesh 反算）必须和梯子顶一样高——否则"爬到顶"会差一截
	var pillar: StaticBody3D = null
	for child in chamber.get_children():
		if child is StaticBody3D and child.position.is_equal_approx(Vector3(-3.5, 2.0, 5.0)):
			pillar = child as StaticBody3D
	assert_not_null(pillar, "西南蓝柱应还在原位")
	if pillar == null:
		return
	var mesh := pillar.get_node_or_null("Mesh") as MeshInstance3D
	assert_not_null(mesh)
	if mesh == null:
		return
	var box := mesh.mesh as BoxMesh
	assert_not_null(box)
	if box != null:
		assert_almost_eq(pillar.position.y + box.size.y * 0.5, ladder.top_y(), 0.001,
			"梯子顶必须等于柱顶")
	# 4.0m 远高于跳高 1.267m：这架梯子不是"跳一下就能上去"的装饰
	assert_gt(ladder.top_y(), 1.267 + 0.5, "柱顶应高于跳高上限，必须爬梯子")


## 用户实机反馈（v0.2.83）：「一直直着走向梯子，没有上去」。原因：物理引擎的接触余量
## 让胶囊停在离柱面 5~16mm 的地方（真关卡实测局部 z=0.3164），几何上的"最里面"判据
## （z ≤ 0.305）永远等不到。这里在**真关卡**里从梯面外 2m 直着走过去，必须真的爬上去，
## 而不是贴在梯子上原地走。
func test_walking_straight_at_the_level_ladder_climbs_up() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(3)
	var ladder := chamber.get_node("Ladder") as Ladder
	var player := _player
	player.global_position = ladder.global_position + ladder.outward() * 2.0
	player.rotation.y = PI / 2.0  # 面向 -X（梯子）
	player.set_view_pitch(0.0)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(3)
	assert_false(player.is_climbing(), "起点应在梯子触发区外")

	Input.action_press("move_forward")
	for i in 180:
		await get_tree().physics_frame
		if player.global_position.y > 0.5:
			break
	Input.action_release("move_forward")
	var feet: float = player.global_position.y
	assert_gt(feet, 0.5,
		"从 2m 外直着走向梯子应真的爬上去（实测 feet=%.4f）" % feet)
	assert_true(player.is_climbing(), "上升时应挂在梯子上")
