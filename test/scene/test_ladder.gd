extends "res://test/scene_case.gd"

## 梯子（v0.2.79；v0.2.80 起**不吸附、不锁水平位置**；v0.2.82 攀爬中可水平移动；
## v0.2.83 物理接触余量挡住朝里移动时也算"最里面"；
## v0.2.84 空格向上 / Shift 停住 / 其余自动向下 / 方向键能走出触发区；
## **v0.2.85 到顶不再强制移动到某个位置**）。
## 玩家在**西南蓝柱东面**的梯子上攀爬。
##
## 这里钉住的规则（用户 2026-11-03 定的）：
## ① **向上**：按住空格；或者朝梯子里走、且已经贴到最里面（朝里分量转成向上，按分量）。
##    "贴到最里面"既看柱面/梯面，也看**朝里走被挡住**（物理接触余量让人停在离柱面
##    5~16mm 处，v0.2.83）；
## ② **高度不动**：按住 Shift——**优先级低于向上**（同时按 W 或空格时是向上）；
## ③ **自动向下**：其余所有情况（包括松开所有键、横向移动）都以 3.0 m/s 往下滑；
## ④ **方向键可以走出触发区**：走出去了就脱手、交给重力往下掉；不再有水平夹紧；
## ⑤ 吸附不看视角：看移动方向、Shift 或空格；地面、空中都能接；吸附不改位置；
## ⑥ 空格**不再是跳离**（用户：「原来的跳跃逻辑删了」）：在梯子上按住空格就是向上爬，
##    竖直速度是 3.0，不是起跳初速 7.6；不挂在梯子上时空格才是跳跃；
## ⑦ 滑到底：从上面下来的那一帧脚碰到梯底 → 离开梯子、站回地面；
##    在梯底（脚已在地面高度）走进梯子不算"滑到底"，否则一吸附就会掉、永远爬不上去；
## ⑧ 爬到顶**不会**被挪到任何固定位置（v0.2.85，用户「到梯子顶部不要强制移动到某个位置」）：
##    纵向到顶就停住，朝里的方向键变成水平，玩家自己走上平台顶面；胶囊中心越过平台边缘
##    0.05m 后离开梯子，之后照常普通移动（v0.2.86 删掉出口锁：**按住 W 就继续往前走**）。
##    横向（沿梯宽）位置全程不动；
## ⑨ 梯子没有 PhysicsBody3D，不挡人/物，也不会接压力板/感应门。
##
## 夹具：一根 0.8×4×0.8 的柱子（中心 (0,2,0)、顶面 y=4），梯子挂在它**东面**（x=0.4），
## 绕 Y +90°、朝世界 +X；**触发区 = 梯子的显示包围盒**（宽 0.7m、高 4.45m、深 0.1m，
## 梯面外 0~0.1m；胶囊重叠才算接触）。测试默认从 x=0.72（离柱面 0.32m）开始；柱面在
## x=0.70（胶囊半径 0.3 → **最里面**），梯面外 0.45m（x=0.85）已经不在触发区里。
## 平台顶面在 x <= 0.4（柱面），所以"走上平台"= 世界 x 从 0.70 走到 0.35 左右就停（没有
## 任何拉到 x=0 的翻越）。注意：GUT 的 `wait_physics_frames(n)` 实测会多推一帧（见
## test/test_case 的注释），需要精确帧数的用例用 `_wait_exact_frames()`。

const PILLAR_CENTER := Vector3(0.0, 2.0, 0.0)
const PILLAR_SIZE := Vector3(0.8, 4.0, 0.8)
const LADDER_WIDTH := 0.7
const CLIMB_SPEED := 3.0
## 接触区里的一个测试起点（离柱面 0.32m，胶囊正好贴着梯子）——**不是**固定攀爬线。
const CONTACT_X := 0.72
## 最里面：柱面 x=0.4 + 胶囊半径 0.3（朝里分量贴到这里才转成向上）。
const INNER_X := 0.70
## 朝外走时的脱手边界：触发区外沿 0.1 + 胶囊半径 0.3 = 0.4m（世界 x=0.8）。
## v0.2.82 的夹紧值 0.798 已经删掉，现在可以一直走到这里、然后掉下去。
const OUTWARD_EDGE_X := 0.80
## 横向脱手边界：|local x| = 梯宽/2 + sqrt(胶囊半径² - 0.2²) ≈ 0.5736（起点在 z=0.30）。
const SIDE_EDGE_Z := 0.5736
const TOP_Y := 4.0
## 走上平台后胶囊中心离平台边缘的距离（m，= 玩家侧 CLIMB_TOP_STEP）
const TOP_STEP := 0.05

var _ladder: Ladder


func after_each() -> void:
	for action in ["move_forward", "move_back", "move_left", "move_right", "jump", "climb_hold"]:
		Input.action_release(action)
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


func _hold(action: String, frames: int) -> void:
	Input.action_press(action)
	await _wait_exact_frames(frames)
	Input.action_release(action)


## 按住 W 一路爬到"走上平台"（`is_climbing()` 变 false）：返回总帧数，W **不松**。
## 刚 spawn 的第一帧还没吸附，所以先等吸附成功、再判"脱离"，不能一上来就判 false。
func _climb_until_top_out(player: CharacterBody3D, limit := 180) -> int:
	Input.action_press("move_forward")
	var frames := 0
	var attached := false
	while frames < limit:
		await _wait_exact_frames(1)
		frames += 1
		if player.is_climbing():
			attached = true
		elif attached:
			break
	return frames


## 按 W 一直爬到脚高 ≥ target（松手后会自动往下滑，所以调用方自己决定下一步）。
func _climb_to(player: CharacterBody3D, target: float, limit := 140) -> int:
	Input.action_press("move_forward")
	var frames := 0
	while player.global_position.y < target and frames < limit:
		await _wait_exact_frames(1)
		frames += 1
	Input.action_release("move_forward")
	return frames


# --- 构建 / 几何 ---------------------------------------------------------------

## 梯子 = 2 根立柱 + 13 根踏棍 + 1 个不可见 Area3D；没有任何 PhysicsBody3D。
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


## 几何 API：梯面/顶端/组。没有"攀爬线"，也没有"翻越落点"——两样都是"不锁位置"的。
func test_the_ladder_geometry_points_at_the_pillar_top() -> void:
	await _spawn_rig()
	assert_almost_eq(_ladder.outward(), Vector3(1.0, 0.0, 0.0), Vector3(0.001, 0.001, 0.001),
		"旋转 +90° 后梯面朝世界 +X")
	assert_almost_eq(_ladder.bottom_y(), 0.0, 0.001)
	assert_almost_eq(_ladder.top_y(), TOP_Y, 0.001)
	assert_false(_ladder.has_method("mantle_point"),
		"v0.2.85 删掉了固定翻越落点，梯子不该再有 mantle_point()")
	assert_true(_ladder.is_in_group(Ladder.GROUP), "梯子应加入 ladders 组")


## 用户反馈「很远就碰到梯子了，我要的是梯子的显示那样的范围」：触发区就是梯子显示包围盒。
## 0.32m（胶囊贴着梯子）在区里；0.45m 已经不在。
func test_the_trigger_is_the_ladder_display_range() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	await _wait_exact_frames(2)
	assert_not_null(player.find_ladder(), "贴着梯子（0.32m）应在触发区里")
	player.global_position = Vector3(0.85, 0.0, 0.0)
	await _wait_exact_frames(2)
	assert_null(player.find_ladder(), "离梯面 0.45m 已经超出显示范围，不应再算接触")


## 输入动作 `climb_hold` 绑 KEY_SHIFT；旧的 `climb_down`（Shift 向下）已经删了。
func test_climb_hold_is_bound_to_shift() -> void:
	assert_true(InputMap.has_action("climb_hold"), "应有 climb_hold 动作")
	assert_false(InputMap.has_action("climb_down"), "旧的 climb_down（Shift 向下）应已删除")
	var events := InputMap.action_get_events("climb_hold")
	assert_eq(events.size(), 1, "climb_hold 应只绑一个键")
	if events.is_empty():
		return
	var key := events[0] as InputEventKey
	assert_not_null(key)
	if key != null:
		assert_eq(key.physical_keycode, KEY_SHIFT, "climb_hold 应绑 Shift")


# --- 吸附：方向键朝梯子 / 空格 → 向上 -------------------------------------------

## 面向梯子按 W → 吸附；先从 x=0.72 水平贴到柱面 x=0.70，然后按 3.0 m/s 向上；
## **吸附本身不瞬移**，这 2cm 是朝里走出来的。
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
## 从接触区的侧前方（x=0.7 / z=0.3）走进去，吸附和攀爬全程 x/z 都不变（贴墙后）。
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


## 朝梯子走**优先水平移动**：贴到最里面后朝里分量才转向上。
## 从 x=0.72 按 W：第 1 帧只水平贴到 x=0.70、脚不动；第 2 帧才上升。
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


## 贴到最里面后：纯 W = 全速向上（横向不动）。
func test_at_the_inner_face_walking_into_the_ladder_climbs_up() -> void:
	await _spawn_rig()
	var player := _spawn_climber(Vector3(INNER_X, 0.0, 0.0))
	Input.action_press("move_forward")
	await _wait_exact_frames(5)
	assert_almost_eq(player.velocity.y, CLIMB_SPEED, 0.001, "最里面按 W 应全速向上")
	assert_almost_eq(player.global_position.x, INNER_X, 0.001, "向上不应把人横向拉走")
	assert_almost_eq(player.global_position.z, 0.0, 0.001)
	var y: float = player.global_position.y
	assert_almost_eq(y, CLIMB_SPEED * 5.0 / 60.0, 0.01, "5 帧应上升 0.25m")
	Input.action_release("move_forward")


## 用户：「空格键往上爬」。空格 = 全速 3.0 m/s，**不再跳离**（旧逻辑已删）。
func test_space_climbs_up_at_full_speed() -> void:
	await _spawn_rig()
	var player := _spawn_climber(Vector3(INNER_X, 0.0, 0.0))
	Input.action_press("jump")
	await _wait_exact_frames(10)
	assert_true(player.is_climbing(), "按空格应抓住梯子并攀爬")
	assert_not_null(player.current_ladder())
	assert_almost_eq(player.velocity.y, CLIMB_SPEED, 0.001,
		"空格向上爬的速度应为 3.0（不是起跳初速 7.6）")
	assert_almost_eq(player.global_position.y, CLIMB_SPEED * 10.0 / 60.0, 0.01,
		"10 帧应上升 0.5m（实测 %.4f）" % player.global_position.y)
	Input.action_release("jump")


## 贴着梯子站在地面按空格：抓住 + 往上爬（不需要先按方向键）。
func test_space_at_the_bottom_starts_climbing() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	Input.action_press("jump")
	await _wait_exact_frames(10)
	assert_true(player.is_climbing(), "贴梯子按空格应抓住梯子")
	assert_gt(player.global_position.y, 0.4, "应真的往上爬（实测 %.4f）" % player.global_position.y)
	assert_almost_eq(player.global_position.x, CONTACT_X, 0.001,
		"空格向上是竖直爬，不应把人横向拉向柱面")
	Input.action_release("jump")


## 空格在梯子上**从来不会**变成 7.6 m/s 的起跳：一路按住只会以 3.0 往上升。
func test_space_while_climbing_never_jumps_off() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	await _climb_to(player, 1.4)
	var y0: float = player.global_position.y
	Input.action_press("jump")
	var max_vy := 0.0
	for i in 20:
		await _wait_exact_frames(1)
		max_vy = maxf(max_vy, player.velocity.y)
	Input.action_release("jump")
	assert_true(player.is_climbing(), "按住空格仍在梯子上")
	assert_not_null(player.current_ladder())
	assert_lt(max_vy, 4.0, "竖直速度不该出现起跳初速（实测最大 %.4f）" % max_vy)
	assert_almost_eq(player.global_position.y - y0, CLIMB_SPEED * 20.0 / 60.0, 0.01,
		"20 帧应匀速上升 1.0m（实测 %.4f）" % (player.global_position.y - y0))


# --- Shift 停住 / 自动向下 ------------------------------------------------------

## 用户：「shift 键高度不动」。按住 Shift 30 帧，高度不变、竖直速度为 0。
func test_shift_holds_the_height() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	await _climb_to(player, 0.9)
	Input.action_press("climb_hold")
	await _wait_exact_frames(1)
	var y0: float = player.global_position.y
	await _wait_exact_frames(30)
	assert_true(player.is_climbing(), "按住 Shift 仍挂在梯子上")
	assert_almost_eq(player.velocity.y, 0.0, 0.001, "Shift 的竖直速度应为 0")
	assert_almost_eq(player.global_position.y, y0, 0.001,
		"Shift 30 帧高度不应变化（实测 dy=%.4f）" % (player.global_position.y - y0))
	Input.action_release("climb_hold")


## 用户：「其他情况都自动向下爬」。松开所有键：竖直 -3.0，会自动下滑。
func test_releasing_everything_climbs_down_automatically() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	await _climb_to(player, 0.9)
	await _wait_exact_frames(1)
	var y0: float = player.global_position.y
	await _wait_exact_frames(10)
	assert_true(player.is_climbing(), "还没到底，应仍挂在梯子上")
	assert_almost_eq(player.velocity.y, -CLIMB_SPEED, 0.001, "不按键时应自动向下爬")
	assert_almost_eq(player.global_position.y - y0, -CLIMB_SPEED * 10.0 / 60.0, 0.01,
		"10 帧应下滑 0.5m（实测 %.4f）" % (player.global_position.y - y0))


## 自动下滑一直到底：脚碰到梯底 → 离开梯子、站回地面。
func test_auto_climbing_down_reaches_the_bottom_and_detaches() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	await _climb_to(player, 1.0)
	await _wait_exact_frames(40)
	assert_false(player.is_climbing(), "滑到底后应离开梯子")
	assert_null(player.current_ladder())
	assert_almost_eq(player.global_position.y, 0.0, 0.001, "应站回地面")
	assert_true(player.is_on_floor(), "应站回地面")


## 用户：「shift 键高度不动（优先级比向上爬低）」：W+Shift 同时按住时是**向上**。
func test_walking_up_wins_over_shift() -> void:
	await _spawn_rig()
	var player := _spawn_climber(Vector3(INNER_X, 0.0, 0.0))
	Input.action_press("move_forward")
	Input.action_press("climb_hold")
	await _wait_exact_frames(10)
	assert_true(player.is_climbing())
	assert_almost_eq(player.velocity.y, CLIMB_SPEED, 0.001, "W+Shift 时应向上，不是停住")
	assert_almost_eq(player.global_position.y, CLIMB_SPEED * 10.0 / 60.0, 0.01,
		"10 帧应上升 0.5m（实测 %.4f）" % player.global_position.y)
	Input.action_release("move_forward")
	Input.action_release("climb_hold")


## 空格 + Shift：空格向上优先，Shift 不会把人定住。
func test_space_wins_over_shift() -> void:
	await _spawn_rig()
	var player := _spawn_climber(Vector3(INNER_X, 0.0, 0.0))
	Input.action_press("jump")
	Input.action_press("climb_hold")
	await _wait_exact_frames(10)
	assert_true(player.is_climbing())
	assert_almost_eq(player.velocity.y, CLIMB_SPEED, 0.001, "空格+Shift 时应向上")
	assert_almost_eq(player.global_position.y, CLIMB_SPEED * 10.0 / 60.0, 0.01,
		"10 帧应上升 0.5m（实测 %.4f）" % player.global_position.y)
	Input.action_release("jump")
	Input.action_release("climb_hold")


# --- 方向键可以走出触发区（然后往下掉） ------------------------------------------

## 攀爬中横向移动：一边沿梯宽走、一边自动下滑（"其他情况都自动向下爬"）。
func test_sideways_movement_while_climbing_also_slides_down() -> void:
	await _spawn_rig()
	var player := _spawn_climber(Vector3(INNER_X, 0.0, 0.0))
	await _climb_to(player, 1.4)
	Input.action_press("move_left")
	await _wait_exact_frames(1)
	var y0: float = player.global_position.y
	await _wait_exact_frames(7)
	assert_true(player.is_climbing(), "还没走出触发区，应仍挂在梯子上")
	assert_almost_eq(player.global_position.y - y0, -CLIMB_SPEED * 7.0 / 60.0, 0.01,
		"横向移动时也应自动下滑（实测 dy=%.4f）" % (player.global_position.y - y0))
	assert_gt(absf(player.global_position.z), 0.3, "应真的在横向移动")
	Input.action_release("move_left")


## 用户：「方向键可以脱离梯子范围，这样就会往下掉」。一直横向走会走出触发区：
## 脱手（不再是攀爬状态），然后落到地面。**在脚还没到梯底的时候就脱手**，所以
## 这一条钉的是"走出触发区"，不是"滑到底"。
func test_walking_sideways_out_of_the_range_makes_you_fall() -> void:
	await _spawn_rig()
	var player := _spawn_climber(Vector3(INNER_X, 0.0, 0.0))
	await _climb_to(player, 1.4)
	Input.action_press("move_left")
	await _wait_exact_frames(8)
	assert_true(player.is_climbing(), "还没走到横向边界，应仍挂在梯子上")
	await _wait_exact_frames(6)
	Input.action_release("move_left")
	assert_false(player.is_climbing(), "走出触发区后应脱手")
	assert_null(player.current_ladder())
	assert_null(player.find_ladder(), "人已经在触发区外")
	assert_gt(player.global_position.y, 0.45, "脱手时应还在半空（不是滑到底才脱离）")
	assert_gt(absf(player.global_position.z), SIDE_EDGE_Z - 0.02,
		"应已经越过横向边界（实测 z=%.4f）" % player.global_position.z)
	await _wait_exact_frames(40)
	assert_almost_eq(player.global_position.y, 0.0, 0.01, "应掉到地面上")
	assert_true(player.is_on_floor())


## 用户：「方向键可以脱离梯子范围，这样就会往下掉」。朝外走（S）同样会脱手、往下掉。
func test_walking_outward_out_of_the_range_makes_you_fall() -> void:
	await _spawn_rig()
	var player := _spawn_climber(Vector3(INNER_X, 0.0, 0.0))
	await _climb_to(player, 1.4)
	Input.action_press("move_back")
	await _wait_exact_frames(4)
	assert_false(player.is_climbing(), "朝外走出触发区后应脱手")
	assert_null(player.current_ladder())
	assert_gt(player.global_position.x, OUTWARD_EDGE_X - 0.02,
		"应已经越过朝外边界（实测 x=%.4f）" % player.global_position.x)
	Input.action_release("move_back")
	await _wait_exact_frames(60)
	assert_almost_eq(player.global_position.y, 0.0, 0.01, "应掉到地面上")
	assert_true(player.is_on_floor())


# --- 空中 / 平台顶 ---------------------------------------------------------------

## 空中下落时朝梯子走也能接住（"地面、空中都能接"）；接住后是向上爬。
func test_a_falling_player_can_catch_the_ladder_by_moving_toward_it() -> void:
	await _spawn_rig()
	var player := _spawn_climber(Vector3(CONTACT_X, 1.5, 0.0))
	Input.action_press("move_forward")
	await _wait_exact_frames(2)
	assert_true(player.is_climbing(), "空中朝梯子走应能接住")
	assert_almost_eq(player.velocity.y, CLIMB_SPEED, 0.01, "接住后应改成向上爬")
	assert_false(player.is_on_floor())


## 空中按 Shift 抓住梯子：抓住后是**高度不动**（不是向下），松开 Shift 才自动下滑。
func test_shift_in_the_air_grabs_and_holds_the_height() -> void:
	await _spawn_rig()
	var player := _spawn_climber(Vector3(CONTACT_X, 2.0, 0.0))
	Input.action_press("climb_hold")
	await _wait_exact_frames(3)
	assert_true(player.is_climbing(), "空中按 Shift 应抓住梯子")
	assert_almost_eq(player.velocity.y, 0.0, 0.001, "抓住后应停住")
	var y0: float = player.global_position.y
	await _wait_exact_frames(20)
	assert_almost_eq(player.global_position.y, y0, 0.001, "按住 Shift 高度不应变化")
	Input.action_release("climb_hold")
	await _wait_exact_frames(10)
	assert_true(player.is_climbing(), "松开 Shift 仍挂在梯子上")
	assert_almost_eq(player.velocity.y, -CLIMB_SPEED, 0.001, "松开 Shift 应自动下滑")
	assert_almost_eq(player.global_position.y - y0, -CLIMB_SPEED * 10.0 / 60.0, 0.01,
		"松开 Shift 10 帧应下滑 0.5m（实测 %.4f）" % (player.global_position.y - y0))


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


# --- 到顶 / 从顶下爬 -------------------------------------------------------------

## 用户 v0.2.85：「到梯子顶部不要强制移动到某个位置」。一路按住 W：到顶后纵向停住，
## 朝里的输入变成水平，**玩家自己**走完梯面外那 0.3m 站上平台；胶囊中心越过平台边缘
## （0.05m）就离开梯子。落点**不是**柱顶正中 x=0，而是平台边缘内侧约 5cm。
func test_climbing_to_the_top_walks_onto_the_pillar_without_a_fixed_point() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	Input.action_press("move_forward")
	var frames := 0
	var attached := false
	var x := 0.0
	var z := 0.0
	while frames < 180:
		await _wait_exact_frames(1)
		frames += 1
		if player.is_climbing():
			attached = true
		elif attached:
			# 脱离那一帧的位置就是落点（W 还按着，下一帧起会继续往前走）
			x = player.global_position.x
			z = player.global_position.z
			break
	Input.action_release("move_forward")
	await _wait_exact_frames(2)
	assert_true(attached, "应真的爬到顶并走上平台（等了 %d 帧）" % frames)
	assert_almost_eq(player.global_position.y, TOP_Y, 0.01, "应站在平台顶面（脚 4.0）")
	assert_true(player.is_on_floor(), "应站在柱顶上")
	assert_lt(x, 0.4 - TOP_STEP + 0.02, "胶囊中心应已走进平台顶面（实测 x=%.4f）" % x)
	assert_gt(x, 0.15, "不应被拉到柱顶正中 x=0（实测 x=%.4f）" % x)
	assert_almost_eq(z, 0.0, 0.001, "横向（沿梯宽）不应被挪动")


## 从柱顶正中按 Shift：正中不在接触区（触发区不含平台内侧），不应吸附。
## 柱顶只有 0.8m，玩家要先走到东缘、迈出平台，再按 Shift。
func test_shift_at_the_pillar_center_does_not_attach() -> void:
	await _spawn_rig()
	var player := _spawn_player(Vector3(0.0, TOP_Y, 0.0))
	player.rotation.y = -PI / 2.0
	await _wait_exact_frames(5)
	assert_true(player.is_on_floor(), "先确认站在柱顶正中")
	Input.action_press("climb_hold")
	await _wait_exact_frames(10)
	assert_false(player.is_climbing(), "柱顶正中够不到梯子，不应吸附")
	Input.action_release("climb_hold")


## 从柱顶朝外走 + 按住 Shift：必须等胶囊真的越过柱顶边缘（中心到梯面外 ≥ 胶囊半径）才吸附；
## 抓住后**松开方向键**（Shift 还按着）就停在原高度——这就是 v0.2.84 的下梯方式。
func test_walking_off_the_pillar_with_shift_catches_and_holds() -> void:
	await _spawn_rig()
	var player := _spawn_player(Vector3(0.0, TOP_Y, 0.0))
	player.rotation.y = PI / 2.0  # 面向 -X；S = 世界 +X（往柱顶外走）
	await _wait_exact_frames(5)
	Input.action_press("move_back")
	Input.action_press("climb_hold")
	var frames := 0
	while not player.is_climbing() and frames < 60:
		await _wait_exact_frames(1)
		frames += 1
	assert_true(player.is_climbing(), "迈出平台后应抓住梯子（等了 %d 帧）" % frames)
	# 测试柱面 x=0.4；胶囊半径 0.3 → 吸附时中心应至少在 x=0.68
	assert_gte(player.global_position.x, 0.68 - 0.01, "不能在胶囊还压在柱顶时就吸附")
	Input.action_release("move_back")
	await _wait_exact_frames(1)
	var y0: float = player.global_position.y
	await _wait_exact_frames(20)
	assert_almost_eq(player.global_position.y, y0, 0.001,
		"松开方向键、按住 Shift 应停在原高度（实测 dy=%.4f）" % (player.global_position.y - y0))
	Input.action_release("climb_hold")
	await _wait_exact_frames(20)
	assert_lt(player.global_position.y, y0 - 0.9, "松开 Shift 后应自动往下爬")


## 到顶不是瞬移：整个过程（含走上平台那几帧）每帧最多走 3.0/60 = 0.05m，
## 而且**没有任何一步是横向被拉走**（v0.2.85 删掉了固定落点的翻越）。
func test_topping_out_does_not_teleport() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	Input.action_press("move_forward")
	var prev: Vector3 = player.global_position
	var max_step := 0.0
	var frames := 0
	var attached := false
	while frames < 180:
		await _wait_exact_frames(1)
		frames += 1
		max_step = maxf(max_step, (player.global_position - prev).length())
		prev = player.global_position
		if player.is_climbing():
			attached = true
		elif attached:
			break
	Input.action_release("move_forward")
	assert_almost_eq(max_step, CLIMB_SPEED / 60.0, 0.005,
		"每帧位移应正好是一个攀爬步长 0.05m（实测最大 %.4f）" % max_step)
	assert_gt(player.global_position.x, 0.15, "没有瞬移到柱顶正中")


## 用户实机反馈 v0.2.86：「按住W到顶后无法继续向前走」——v0.2.85 的"出口锁"会在走上平台后
## 把方向键输入吃掉，人停在边缘。现在删掉锁：**按住 W 就照常往前走**，想停就松手
## （平台顶只有 0.8m，一直按住 W 会从另一侧走下去——那是普通移动，不再被锁住）。
func test_holding_w_after_the_top_out_keeps_walking_forward() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	var frames := await _climb_until_top_out(player)
	assert_false(player.is_climbing(), "一路 W 到顶后应自己走上平台（等了 %d 帧）" % frames)
	var x0: float = player.global_position.x
	await _wait_exact_frames(3)
	var x1: float = player.global_position.x
	assert_almost_eq(player.global_position.y, TOP_Y, 0.01)
	assert_true(player.is_on_floor(), "应站在平台上")
	assert_lt(x1, x0 - 0.2, "按住 W 到顶后应继续往前走（实测 %.4f -> %.4f）" % [x0, x1])
	Input.action_release("move_forward")
	await _wait_exact_frames(2)
	var x2: float = player.global_position.x
	await _wait_exact_frames(10)
	assert_almost_eq(player.global_position.x, x2, 0.001, "松开 W 就应该停住")


## 用户 v0.2.85：「到梯子顶部不要强制移动到某个位置」。爬到顶后**不按方向键**（只按住 Shift
## 停住）：位置原样不动——x 还是接触点 0.70、y 还是梯顶 4.0，不会再被挪到柱顶正中 x=0。
func test_reaching_the_top_does_not_move_you_by_itself() -> void:
	await _spawn_rig()
	var player := _spawn_climber()
	await _climb_to(player, TOP_Y)
	Input.action_press("climb_hold")
	await _wait_exact_frames(2)
	var x0: float = player.global_position.x
	var y0: float = player.global_position.y
	await _wait_exact_frames(20)
	assert_true(player.is_climbing(), "停在梯顶时应仍挂在梯子上")
	assert_almost_eq(player.global_position.x, x0, 0.001,
		"到顶不应横向移动（实测 dx=%.4f）" % (player.global_position.x - x0))
	assert_almost_eq(player.global_position.y, y0, 0.001, "到顶不应纵向移动")
	assert_gt(player.global_position.x, 0.5,
		"到顶不应被拉到柱顶正中（实测 x=%.4f）" % player.global_position.x)
	Input.action_release("climb_hold")


## 走上平台时**横向（沿梯宽）位置原样保留**：从 z=0.25 爬上去，落点还是 z=0.25，
## 不会被拉到梯子中心 z=0（旧翻越会连横向一起带到柱顶正中）。
func test_topping_out_keeps_your_lateral_position() -> void:
	await _spawn_rig()
	var player := _spawn_climber(Vector3(INNER_X, 0.0, 0.25))
	var frames := await _climb_until_top_out(player)
	Input.action_release("move_forward")
	assert_false(player.is_climbing(), "应已走上平台（等了 %d 帧）" % frames)
	await _wait_exact_frames(3)
	assert_true(player.is_on_floor())
	assert_almost_eq(player.global_position.z, 0.25, 0.01,
		"横向位置应原样保留（实测 z=%.4f）" % player.global_position.z)
	assert_lt(player.global_position.x, 0.4, "应已走进平台顶面")


## 柱顶按方向键**不会**开始向下爬（v0.2.84 里方向键朝外只会把人带出触发区然后掉下去）；
## 柱顶正中也不在触发区里，所以不吸附。
func test_direction_keys_on_the_pillar_top_do_not_attach() -> void:
	await _spawn_rig()
	var player := _spawn_player(Vector3(0.0, TOP_Y, 0.0))
	player.rotation.y = -PI / 2.0
	await _wait_exact_frames(2)
	Input.action_press("move_back")
	await _wait_exact_frames(2)
	assert_false(player.is_climbing(), "柱顶方向键不应触发吸附/攀爬")
	Input.action_release("move_back")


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


## 关卡里有**两架**梯子：西南蓝柱的 Ladder（顶=柱顶 4.0m）和 3m 深水池北壁的 PoolLadder
## （顶=池沿顶面 0.25m，v0.2.90 加；v0.2.93 起游泳也能从其他三面爬出，这架仍是北壁出口）。
func test_the_level_has_two_ladders_pillar_and_pool() -> void:
	var chamber := _spawn_chamber()
	await wait_physics_frames(2)
	var ladders := 0
	for child in chamber.get_children():
		if child is Ladder:
			ladders += 1
	assert_eq(ladders, 2, "关卡里应恰好有 2 架梯子（柱子 + 水池）")
	var ladder := chamber.get_node_or_null("Ladder") as Ladder
	assert_not_null(ladder, "柱子梯子节点应叫 Ladder")
	if ladder == null:
		return
	assert_almost_eq(ladder.global_position, Vector3(-3.1, 0.0, 5.0),
		Vector3(0.001, 0.001, 0.001), "梯子应在西南蓝柱东面")
	assert_almost_eq(ladder.outward(), Vector3(1.0, 0.0, 0.0),
		Vector3(0.001, 0.001, 0.001), "梯面应朝场地中央（+X）")
	assert_almost_eq(ladder.top_y(), 4.0, 0.001, "梯子顶应等于柱顶")
	assert_false(ladder.has_method("mantle_point"), "梯子不该再有固定翻越落点（v0.2.85）")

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


## 用户实机反馈（v0.2.83）：「一直直着走向梯子，没有上去」。这里在**真关卡**里从梯面外
## 2m 直着走过去，必须真的爬上去，而不是贴在梯子上原地走（v0.2.84 换了竖直规则后仍成立）。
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


## v0.2.90：水池 3m 深，玩家掉进去必须能靠北壁的 PoolLadder 爬出来。
## v0.2.93 起玩家会先浮到水面，但仍只按 W：朝北游到梯子、吸附后自动向上爬、到顶走上池沿。
func test_the_pool_ladder_gets_the_player_out_of_the_deep_pool() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(3)
	var player := _player
	player.global_position = Vector3(
		ChamberScript.WATER_CENTER.x, ChamberScript.WATER_BASIN_TOP, ChamberScript.WATER_CENTER.z)
	player.rotation.y = 0.0  # 面向 -Z（北壁的梯子）
	player.set_view_pitch(0.0)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(3)
	assert_lt(player.global_position.y, ChamberScript.WATER_SURFACE_Y,
		"起点应在水面以下（池底）")

	var highest := player.global_position.y
	Input.action_press("move_forward")
	for i in 360:
		await get_tree().physics_frame
		highest = maxf(highest, player.global_position.y)
		# 已经站上池沿/地面（离开梯子）就松手，别继续往北走出 60×60 地面。
		if player.global_position.y > -0.2 and not player.is_climbing():
			break
	Input.action_release("move_forward")
	await wait_physics_frames(30)

	assert_gte(highest, ChamberScript.WATER_RIM_HEIGHT - 0.03,
		"按 W 应能沿池内爬梯爬到池沿高度（实测最高 %.3f）" % highest)
	assert_gt(player.global_position.y, -0.2,
		"应已经站到池沿/地面上（实测 feet=%.3f）" % player.global_position.y)
	assert_true(player.is_on_floor(), "爬出后应站在实体上，而不是又掉回池底")
	assert_false(player.is_climbing(), "到顶/走出触发区后应回到普通移动")
