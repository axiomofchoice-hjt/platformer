extends "res://test/scene_case.gd"

## 钩索（v0.2.70；**v0.2.74 起连的是关卡里摆好的固定悬挂点**）：
## 按下右键把玩家和「**距离 ≤ 14m 且视线夹角最小**」的那个 `GrappleAnchor` 用一根绳子连起来，
## 绳长固定（= 按下那一刻锚点到胸前绳扣的距离），玩家被约束在锚点周围的球面以内（摆荡）；
## 再按一次右键松开，松开按钮不算。
##
## 这里钉住的数字：锚点是**世界里的固定点**（玩家怎么动都不变，用例直接平移玩家来验）；
## 够得着的范围是 **14m**（13.6 连得上、14.4 连不上）；几个都够得着时按**视线方向夹角**选，
## 不是按距离选（用例里"正前方 11.6m"要赢"右侧 9.5m"）；绳子挂在**胸前绳扣** =
## 胶囊体中心前 0.55m，所以锚点在头顶正上方 6m 时绳长 = √(6.9² + 0.55²) = **6.9219m**；
## 绷直时 16 段绳子是**严格的直线**、模拟总长恒等于绳长；摆荡/泵/阻尼/动量/死亡这些
## v0.2.71~v0.2.73 验收过的行为一位没变（夹具只是把"虚空锚点"换成了头顶正上方的固定锚点）。

const CrateScene := preload("res://scenes/crate.tscn")
## 胶囊体高 1.8（scenes/player.tscn）：中心离脚 0.9、顶端（头顶）在中心上方 0.9
const CAPSULE_HEIGHT := 1.8
## 绳子挂在胶囊体中心**前**方这么远（player_controller.GRAPPLE_HARNESS_FORWARD）。
## 用例里硬编码这个数是有意的：它同时是一个"第一人称下绳子离眼睛多远"的手感旋钮，
## 改它就该有人回来看一眼这几条断言。
const HARNESS_FORWARD := 0.55
## 玩家的走速（player_controller.move_speed）。动量用例要钉"松手后比走速快"，
## 所以这里也硬编码一份：走速改了就该有人回来看一眼。
const MOVE_SPEED := 5.612
## 钩索的最大连接距离（player_controller.GRAPPLE_RANGE）。**故意硬编码**：它是按关卡里
## 5 个锚点的位置定的（出生点正好够到 3 个），改了就该有人回来看一眼这几条断言。
const GRAPPLE_RANGE := 14.0


func after_each() -> void:
	Input.action_release("move_forward")
	Input.action_release("move_back")
	Input.action_release("jump")
	# 用例里挂出来的绳子直接 free：它挂在用例节点下面，不 free 会变成 GUT 的 unfreed children
	for child in get_children():
		if child is GrappleRope:
			child.free()


## 用**真实鼠标事件**按/松右键（钩索走 _unhandled_input，只认输入事件）。
## 先松开一次，避免上一条用例留下按下状态。
func _send_right_mouse(pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_RIGHT
	event.pressed = pressed
	Input.parse_input_event(event)


## 按一次右键（按下 + 松开），等 frames 个物理帧
func _click_right(frames := 2) -> void:
	_send_right_mouse(false)
	_send_right_mouse(true)
	await _wait_exact_frames(1)
	_send_right_mouse(false)
	await _wait_exact_frames(frames - 1)


## 精确等 n 个物理步（GUT 的 wait_physics_frames(n) 实测会多等一帧）
func _wait_exact_frames(frames: int) -> void:
	for i in frames:
		await get_tree().physics_frame


## 按一次空格。`Input.action_press()` 压进去的事件是**缓存**的（Godot 在下一个物理帧开头才
## flush，见 build/.tmp-check/probe_just.gd：按下那一帧 `is_action_pressed` 已经是 true、
## `is_action_just_pressed` 还是 false，再等一帧才是 true），所以"按下"要到下一帧的
## `_physics_process` 才被看到——等 **2** 帧再松手，读到的就已经是跳完的状态。
func _press_space() -> void:
	Input.action_press("jump")
	await _wait_exact_frames(2)
	Input.action_release("jump")


## 绳子各段中点到"锚点→挂点"这条直线的最大偏离（绷直时应 ≈0，松弛时就是垂下来的幅度）
func _bend(rope: GrappleRope) -> float:
	var a := rope.anchor
	var b := rope.render_end()
	var axis := b - a
	var worst := 0.0
	for segment in rope.segments():
		var p: Vector3 = segment.global_position
		var t := (p - a).dot(axis) / maxf(axis.length_squared(), 0.0001)
		worst = maxf(worst, p.distance_to(a + axis * clampf(t, 0.0, 1.0)))
	return worst


## 胶囊体中心（身体轴线上、脚上方 0.9m）的世界位置
func _capsule_center(player: CharacterBody3D) -> Vector3:
	return (player.get_node("CollisionShape3D") as CollisionShape3D).global_position


## 胶囊体顶端（头顶）的世界位置
func _head(player: CharacterBody3D) -> Vector3:
	return _capsule_center(player) + Vector3(0.0, CAPSULE_HEIGHT * 0.5, 0.0)


## 无地板的高空玩家（摆荡/坠落/选择类用例的夹具）
func _spawn_airborne(y := 20.0) -> CharacterBody3D:
	var player := _spawn_player(Vector3(0, y, 0))
	await _wait_exact_frames(2)
	return player


## 在**世界坐标** pos 摆一个固定悬挂点（v0.2.74：锚点是场景里的节点，不再是按玩家算出来的点）。
## GUT 的 autofree 负责回收；`_enter_tree` 会把它加进 GrappleAnchor.GROUP，玩家随即能找到它。
func _add_anchor(pos: Vector3) -> GrappleAnchor:
	var anchor := GrappleAnchor.new()
	anchor.position = pos
	add_child_autofree(anchor)
	return anchor


## 夹角（弧度）：视线方向 -Z 与"相机 → 锚点"方向之间。用例自己算一遍，不借用玩家的实现。
func view_angle(player: CharacterBody3D, point: Vector3) -> float:
	var camera := player.get_node("Camera3D") as Camera3D
	var view := -camera.global_transform.basis.z
	return view.angle_to((point - camera.global_position).normalized())


## 在玩家头顶（胶囊体顶端）正上方 rise 米摆一个锚点：v0.2.70~v0.2.73 的"虚空锚点"就是这个位置，
## 所以摆荡/绳长那几条用例的夹具与数值都不用改。
func _add_anchor_above_head(player: CharacterBody3D, rise := 6.0) -> GrappleAnchor:
	return _add_anchor(_head(player) + Vector3(0.0, rise, 0.0))


# --- 右键绑定 ----------------------------------------------------------------

func test_the_grapple_is_bound_to_the_right_mouse_button() -> void:
	assert_true(InputMap.has_action("grapple"), "应有独立的钩索动作")
	var buttons: Array[int] = []
	for event in InputMap.action_get_events("grapple"):
		if event is InputEventMouseButton:
			buttons.append((event as InputEventMouseButton).button_index)
	assert_eq(buttons, [MOUSE_BUTTON_RIGHT] as Array[int], "钩索应绑定右键，且只绑右键")

	# 左键仍然是抓/放，不能被钩索顶掉
	var grab_buttons: Array[int] = []
	for event in InputMap.action_get_events("grab"):
		if event is InputEventMouseButton:
			grab_buttons.append((event as InputEventMouseButton).button_index)
	assert_eq(grab_buttons, [MOUSE_BUTTON_LEFT] as Array[int], "左键仍应是抓取")


# --- 锚点与绳长 --------------------------------------------------------------

## 用户要的「连接玩家 - 天花板的某个位置的绳子」：右键连到场景里那个固定锚点上。
## 这条钉住四件事：绳子的锚点就是那个节点、绳长 = 锚点到胸前绳扣、绳扣在中心前 0.55m、
## 绳子节点挂在关卡（玩家父节点）下而不是玩家身上。
func test_right_click_attaches_a_rope_to_a_nearby_fixed_anchor() -> void:
	_make_floor()
	var player := _spawn_player(Vector3(0, 0.05, 0))
	await wait_physics_frames(20)

	var anchor_node := _add_anchor_above_head(player)
	assert_false(player.is_grappling(), "还没按右键时不该挂着")
	await _click_right()

	assert_true(player.is_grappling(), "按下右键应挂上钩索")
	assert_not_null(player.grapple_rope(), "应生成绳子节点")

	var anchor: Vector3 = player.grapple_anchor()
	assert_almost_eq(anchor.distance_to(anchor_node.global_position), 0.0, 1e-4,
		"绳子的锚点必须是那个固定悬挂点的世界坐标")
	var head := _head(player)
	assert_almost_eq(anchor.y - head.y, 6.0, 1e-4,
		"锚点在头顶正上方 6.00m（实测 %.4f）" % (anchor.y - head.y))

	# 绳长 = 锚点到**胸前绳扣**的距离 = √(6.9² + 0.55²)。竖直那 6.9m = 头顶 6 + 半截胶囊 0.9
	var pivot: Vector3 = player.rope_pivot()
	assert_almost_eq(anchor.y - pivot.y, 6.9, 1e-4,
		"锚点在绳扣上方 6.90m（实测 %.4f）" % (anchor.y - pivot.y))
	var expected := sqrt(6.9 * 6.9 + HARNESS_FORWARD * HARNESS_FORWARD)
	assert_almost_eq(player.grapple_length(), expected, 1e-3,
		"绳长应是 6.9219m（实测 %.4f）" % player.grapple_length())
	assert_almost_eq(anchor.distance_to(pivot), player.grapple_length(), 1e-4,
		"挂上那一刻绳子必须正好绷直（不会被拽一下）")

	# 绳扣在胶囊体中心**前**方 0.55m（不是身体轴线上）：这是第一人称下绳子不穿过相机的关键
	var forward := -player.global_transform.basis.z
	var offset := pivot - _capsule_center(player)
	assert_almost_eq(offset.dot(forward), HARNESS_FORWARD, 1e-4,
		"绳扣应在胶囊体中心前方 0.55m（实测 %.4f）" % offset.dot(forward))
	assert_almost_eq(offset.y, 0.0, 1e-4, "绳扣与胶囊体中心同高")

	var rope: GrappleRope = player.grapple_rope()
	assert_eq(rope.get_parent(), player.get_parent(),
		"绳子挂在关卡（玩家父节点）下，不是玩家的子节点——否则会被玩家拖着一起舞")
	assert_almost_eq(rope.anchor.distance_to(anchor), 0.0, 1e-4, "rope 节点的锚点要和玩家报的一致")
	assert_almost_eq(rope.rope_length, player.grapple_length(), 1e-4)


## 绳子是"视觉的"：16 段深灰圆柱从锚点拉到玩家胸前绳扣，锚点处有个钩子标记。
## 绷直时 16 段全在锚点→挂点那条直线上，模拟总长恒等于绳长（绳子拉不长）。
func test_the_rope_is_drawn_from_the_anchor_to_the_player() -> void:
	_make_floor()
	var player := _spawn_player(Vector3(0, 0.05, 0))
	await wait_physics_frames(20)
	_add_anchor_above_head(player)
	await _click_right()
	var rope: GrappleRope = player.grapple_rope()
	await _wait_exact_frames(2)

	var anchor: Vector3 = player.grapple_anchor()
	var pivot: Vector3 = player.rope_pivot()
	assert_eq(rope.segments().size(), GrappleRope.SEGMENTS, "16 段（与拴球那根绳一致）")
	assert_almost_eq(rope.hook().global_position.distance_to(anchor), 0.0, 1e-4,
		"锚点处应有钩子标记，否则绳子看起来凭空断在天上")
	assert_almost_eq(rope.physics_end().distance_to(pivot), 0.0, 1e-4, "绳子下端挂在胸前绳扣上")
	assert_almost_eq(rope.simulated_length(), player.grapple_length(), 0.01,
		"绷直时模拟总长应等于绳长（实测 %.4f）" % rope.simulated_length())

	# 每一段都在"锚点→挂点"这条直线上、方向沿绳、并且均匀分布（绷直时不允许有 PBD 残差）
	var axis := pivot - anchor
	var count := rope.segments().size()
	for i in count:
		var segment := rope.segments()[i]
		var midpoint: Vector3 = segment.global_position
		var t := (midpoint - anchor).dot(axis) / axis.length_squared()
		assert_between(t, 0.0, 1.0, "第 %d 段应在锚点与玩家之间" % i)
		assert_almost_eq(midpoint.distance_to(anchor + axis * t), 0.0, 0.001,
			"第 %d 段离开了绳子那条直线（绷直时绳子必须是直的）" % i)
		assert_almost_eq(segment.global_transform.basis.y.normalized().dot(axis.normalized()),
			1.0, 0.001, "第 %d 段应沿绳子方向（从锚点指向玩家）" % i)
		assert_almost_eq(t * float(count), float(i) + 0.5, 0.05,
			"第 %d 段的中点应落在 %d/%d 处" % [i, i, count])


## 选择锚点**不打射线**、绳子**没有碰撞体**：头顶上压着一块厚板也照样连得上（板子在锚点下面、
## 绳子要穿过它），绳子不挡玩家/道具，也不会被板子挡住。
## 这条与 v0.2.70 的"锚点不看几何"是同一个契约，只是锚点现在是从场景里选出来的。
func test_the_rope_has_no_collision_and_ignores_geometry() -> void:
	_make_floor()
	# 头顶 2.5~3.5m 一块 4×1×4 的板：锚点（头顶上方 6m）在板上方，绳子必须穿过它才到得了玩家
	_make_block(Vector3(0, 3, 0), Vector3(4, 1, 4))
	var player := _spawn_player(Vector3(0, 0.05, 0))
	await wait_physics_frames(20)

	var anchor_node := _add_anchor_above_head(player)
	await _click_right()
	assert_true(player.is_grappling(), "头顶有板挡着也应连得上（选锚点不看几何、不打射线）")
	assert_almost_eq(player.grapple_anchor().distance_to(anchor_node.global_position), 0.0, 1e-4)

	var rope: GrappleRope = player.grapple_rope()
	# 整根绳子（含钩子）下面没有任何物理体：它不挡人、不挡道具、不会被墙挡住
	assert_true(rope.find_children("*", "PhysicsBody3D", true, false).is_empty(),
		"绳子不该有碰撞体")
	assert_true(rope.find_children("*", "Area3D", true, false).is_empty(),
		"绳子也不该有 Area3D（不该触发压力板/感应门）")


## 用户要求「玩家距离它足够近的时候才能右键连接」：范围外的锚点一个都不能连。
func test_an_anchor_out_of_range_can_not_be_connected() -> void:
	var player := await _spawn_airborne()
	_add_anchor(player.rope_pivot() + Vector3(0.0, GRAPPLE_RANGE + 2.0, 0.0))
	await _click_right()

	assert_false(player.is_grappling(), "16m 外的锚点连不上（右键什么都不做）")
	assert_null(player.grapple_rope(), "不该生成绳子节点")
	assert_null(player.find_grapple_anchor(), "范围外不该有候选锚点")


## 范围边界：14m 是**绳扣到锚点**的距离，13.6m 连得上、14.4m 连不上。
func test_the_range_limit_is_fourteen_metres() -> void:
	var player := await _spawn_airborne()
	var near := _add_anchor(player.rope_pivot() + Vector3(0.0, GRAPPLE_RANGE - 0.4, 0.0))
	await _click_right()
	assert_true(player.is_grappling(), "13.6m 应够得着")
	assert_almost_eq(player.grapple_anchor().distance_to(near.global_position), 0.0, 1e-4)

	await _click_right()
	assert_false(player.is_grappling(), "再按一次应松开")
	# 同一个锚点挪到范围外 0.4m：这次右键什么都不该发生
	var pivot: Vector3 = player.rope_pivot()
	near.global_position = pivot + Vector3(0.0, GRAPPLE_RANGE + 0.4, 0.0)
	var overshoot := near.global_position.distance_to(player.rope_pivot())
	await _click_right()
	assert_false(player.is_grappling(),
		"%.2fm 已超出 14m 的范围，不该连得上" % overshoot)


## 用户要求「如果有多个可以连就取玩家视角方向夹角最小的」：
## 正前方那个 **11.6m** 要赢右前方那个 **9.5m**——如果按"最近"选，就会选错。
## 随后把视角朝东转 90°，同一个场景里选择必须换成原来偏右的那个（证明看的是**当前视角**）。
func test_the_view_direction_decides_which_anchor_is_connected() -> void:
	var player := await _spawn_airborne()
	# 视线里那个（正前方，稍远）与偏右 72° 那个（更近）
	var ahead := _add_anchor(Vector3(0.0, 22.5, -12.0))
	var to_the_right := _add_anchor(Vector3(9.0, 22.5, -3.0))
	var pivot: Vector3 = player.rope_pivot()
	var ahead_distance := ahead.global_position.distance_to(pivot)
	var right_distance := to_the_right.global_position.distance_to(pivot)
	assert_gte(right_distance, 8.0, "偏右那个也要在 14m 内（实测 %.2f）" % right_distance)
	assert_gt(ahead_distance, right_distance + 1.0,
		"正前方那个必须明显更远（%.2f vs %.2f），这条才是在测夹角而不是距离"
			% [ahead_distance, right_distance])

	await _click_right()
	assert_true(player.is_grappling(), "两个都够得着时应挂上一个")
	assert_almost_eq(player.grapple_anchor().distance_to(ahead.global_position), 0.0, 1e-4,
		"应选视线夹角最小的那个（正前方 %.1f° vs 偏右 %.1f°）" % [
			rad_to_deg(view_angle(player, ahead.global_position)),
			rad_to_deg(view_angle(player, to_the_right.global_position))])
	assert_gt(player.grapple_anchor().distance_to(to_the_right.global_position), 1.0,
		"不该按距离选")

	# 松开、朝东转 90°：偏右那个现在正对视线，选择应换成它
	await _click_right()
	player.rotation.y = -PI / 2.0
	await _wait_exact_frames(2)
	await _click_right()
	assert_true(player.is_grappling(), "转过来之后应能挂上")
	var picked: Vector3 = player.grapple_anchor()
	assert_almost_eq(picked.distance_to(to_the_right.global_position), 0.0, 1e-4,
		"朝东看时应选东边那个（夹角 %.1f° vs %.1f°）" % [
			rad_to_deg(view_angle(player, to_the_right.global_position)),
			rad_to_deg(view_angle(player, ahead.global_position))])


## 「悬挂点是一个固定点」：锚点是世界里的节点，玩家怎么动、被挪到哪，绳子都挂在那一个点上。
## 这里直接把玩家平移 3m（不经过输入/物理），再让约束把人拉回球面。
func test_the_anchor_stays_where_it_is_when_the_player_moves() -> void:
	var player := await _spawn_airborne()
	var anchor := _add_anchor_above_head(player)
	await _click_right()
	var anchor_before := anchor.global_position
	var rope: GrappleRope = player.grapple_rope()
	var length_before: float = player.grapple_length()

	player.global_position += Vector3(3.0, 0.0, 0.0)
	await _wait_exact_frames(2)

	assert_almost_eq(anchor.global_position.distance_to(anchor_before), 0.0, 1e-6,
		"锚点节点自己不该移动")
	assert_almost_eq(player.grapple_anchor().distance_to(anchor_before), 0.0, 1e-6,
		"绳子的锚点仍是那个世界坐标（不是按玩家算出来的）")
	assert_almost_eq(rope.hook().global_position.distance_to(anchor_before), 0.0, 1e-4,
		"绳子的钩子仍挂在那一个点上")
	assert_almost_eq(player.grapple_length(), length_before, 1e-6, "绳长按下那一刻就固定了")
	assert_lte(player.rope_pivot().distance_to(anchor_before), length_before + 1e-3,
		"平移之后被拉回球面：离锚点不超过绳长（实测 %.4f）"
			% player.rope_pivot().distance_to(anchor_before))


# --- 挂上 / 松开 -------------------------------------------------------------

## 用户对右键的一贯要求是「按下就触发，不是松开」：这条钉住按下/松开两个边沿。
func test_pressing_again_releases_the_rope() -> void:
	var player := await _spawn_airborne()
	_add_anchor_above_head(player)
	await _click_right()
	assert_true(player.is_grappling(), "按下右键应挂上")
	var rope: GrappleRope = player.grapple_rope()

	await _click_right()
	assert_false(player.is_grappling(), "再按一次右键应松开")
	assert_null(player.grapple_rope(), "松开后玩家不再持有绳子")
	await _wait_exact_frames(2)
	assert_false(is_instance_valid(rope), "绳子节点应被回收")
	assert_almost_eq(player.grapple_length(), 0.0, 1e-6, "松开后绳长清零")

	# 松手后自由下落（速度不被清零，只是不再有约束）
	var before := player.global_position.y
	await _wait_exact_frames(20)
	assert_lt(player.global_position.y, before - 0.5,
		"松开后应自由下落（20 帧掉了 %.3f m）" % (before - player.global_position.y))


## 松开右键**不算**松开绳子：挂上以后松手，绳子应该还在。
func test_releasing_the_button_does_not_drop_the_rope() -> void:
	_make_floor()
	var player := _spawn_player(Vector3(0, 0.05, 0))
	await wait_physics_frames(20)
	_add_anchor_above_head(player)
	_send_right_mouse(true)
	await _wait_exact_frames(1)
	_send_right_mouse(false)
	await _wait_exact_frames(5)

	assert_true(player.is_grappling(), "松开右键不该把绳子放掉")
	assert_not_null(player.grapple_rope(), "绳子应还在场")


# --- 摆荡 --------------------------------------------------------------------

## 从 12m/s 的下坠里挂上：绳子把坠落接住——径向速度被投掉、人停在球面上（实测 vy 12 → 0）。
func test_a_falling_player_is_caught_by_the_rope() -> void:
	var player := await _spawn_airborne()
	_add_anchor_above_head(player)
	await _wait_exact_frames(28)
	assert_lt(player.velocity.y, -8.0, "先确认在快速下坠（实测 %.2f）" % player.velocity.y)

	await _click_right()
	var pivot: Vector3 = player.rope_pivot()
	var radial: Vector3 = (pivot - player.grapple_anchor()).normalized()
	assert_almost_eq(player.velocity.dot(radial), 0.0, 0.01,
		"挂上后沿绳方向的速度应被投掉（实测 %.4f）" % player.velocity.dot(radial))
	assert_almost_eq(pivot.distance_to(player.grapple_anchor()), player.grapple_length(), 0.01,
		"人应停在球面上")

	# 挂住不动：60 帧里不掉下去（没有地板，纯靠绳子）
	var held_y := player.global_position.y
	var worst := 0.0
	for i in 60:
		await _wait_exact_frames(1)
		worst = maxf(worst, player.rope_pivot().distance_to(player.grapple_anchor()))
	assert_almost_eq(player.global_position.y, held_y, 0.01,
		"挂住 60 帧应停在原地（实测 delta %.4f）" % (player.global_position.y - held_y))
	assert_almost_eq(worst, player.grapple_length(), 0.001,
		"绳子没被拉长（最远 %.5f，绳长 %.5f）" % [worst, player.grapple_length()])


## 摆荡的核心：给一个切向初速（相当于"从别处荡过来"），玩家应当被绳子约束在球面上、
## 摆到最高点再荡回竖直——是振荡，不是 v0.2.70 那种"匀速沿球面往上滑"。
## 实测（10m/s 切向初速，60Hz）：最远 6.92189（= 绳长，每一帧都恰好）、最高升 2.08m、峰值后最低 0.03m。
func test_a_swinging_player_stays_on_the_sphere_and_comes_back() -> void:
	var player := await _spawn_airborne()
	_add_anchor_above_head(player)
	await _click_right()
	var anchor: Vector3 = player.grapple_anchor()
	var rope_length: float = player.grapple_length()
	var bottom := anchor.y - rope_length
	var start: Vector3 = player.rope_pivot()
	player.velocity = Vector3(0.0, 0.0, -10.0)
	var worst := 0.0
	var highest := start.y
	var peak_frame := -1
	var lowest_after_peak := 999.0
	# 速度必须和这一帧真实走过的方向一致：约束只投径向分量，切向原样保留，所以松手带走的
	# 就是眼前这段运动（不是某个"攒出来"的假速度）。
	var checked := 0
	var aligned := 0
	for i in 240:
		var before: Vector3 = player.global_position
		await _wait_exact_frames(1)
		var pivot: Vector3 = player.rope_pivot()
		worst = maxf(worst, pivot.distance_to(anchor))
		if pivot.y > highest + 0.0001:
			highest = pivot.y
			peak_frame = i
		elif peak_frame >= 0:
			lowest_after_peak = minf(lowest_after_peak, pivot.y - bottom)
		var moved: Vector3 = player.global_position - before
		if moved.length() > 0.01 and player.velocity.length() > 1.0:
			checked += 1
			if moved.normalized().dot(player.velocity.normalized()) > 0.99:
				aligned += 1

	assert_almost_eq(worst, rope_length, 0.001,
		"任何一帧都不该比绳长更远（最远 %.5f，绳长 %.5f）" % [worst, rope_length])
	assert_gt(highest - start.y, 1.5,
		"10m/s 的切向初速应摆上去（实测最高 %.4f m）" % (highest - start.y))
	assert_gt(peak_frame, 30, "应当在摆荡中途出现最高点（实测第 %d 帧）" % peak_frame)
	assert_lt(lowest_after_peak, 0.3,
		"摆到最高点之后应荡回竖直——这是「摆」，不是「爬到顶就不下来」（峰值后最低 dy %.4f m）"
			% lowest_after_peak)
	assert_gt(checked, 100, "应采到足够多的帧来比对速度与位移（实测 %d 帧）" % checked)
	assert_eq(aligned, checked, "速度必须与真实位移同向：投掉径向分量后 velocity 才是眼前这段运动")
	assert_true(player.is_grappling(), "摆完还挂着")


## 方向键的劲（v0.2.72 两次调小，v0.2.73 到 4m/s²）：**按住一个方向只给很小的摆幅**。
## 用户两轮反馈「方向键对速度影响太大了」「再小点」——这条把它钉住：
## ① 摆幅 < 0.6m（实测 0.19m；v0.2.71 的 16m/s² 是 3.66m）；
## ② 方向键蹬出来的速度**不会超过走速**（实测 1.0m/s 量级，走速 5.612）；
## ③ 不会爬到锚点高度（能量上限 50 J/kg 保证）。
func test_holding_a_direction_only_nudges_the_swing() -> void:
	var player := await _spawn_airborne()
	_add_anchor_above_head(player)
	await _click_right()
	var anchor: Vector3 = player.grapple_anchor()
	var rope_length: float = player.grapple_length()
	Input.action_press("move_forward")
	var max_rise := 0.0
	var max_speed := 0.0
	for i in 300:
		await _wait_exact_frames(1)
		max_rise = maxf(max_rise, player.rope_pivot().y - (anchor.y - rope_length))
		max_speed = maxf(max_speed, player.velocity.length())
	Input.action_release("move_forward")

	assert_gt(max_rise, 0.05, "按下方向还是应当有点摆（实测 %.3f m）" % max_rise)
	assert_lt(max_rise, 0.6,
		"方向键只该给很小的摆幅（实测 %.3f m，v0.2.71 的 16m/s² 是 3.66m）" % max_rise)
	assert_lt(max_speed, MOVE_SPEED * 0.75,
		"方向键不该把速度蹬到接近走速（实测 %.3f，走速 %.3f）" % [max_speed, MOVE_SPEED])


## 方向键的额度是「挂上那一刻的机械能 + 50 J/kg」（v0.2.74 的回归用例）。
## 锚点变成固定点之后常常斜在玩家上方：挂上时人已经在球的**侧面**，相对球面最低点的机械能
## 有 **106 J/kg**，比 50 的绝对上限高——按绝对值算，方向键一挂上就是"额度用尽"，
## 实测按住方向 240 帧**一动不动**（v0.2.74 的探针抓到的）。这条钉住"额度从挂上那一刻算起"：
## 同样姿势下按住前进能把摆荡抬起来（实测最高比挂上点高 **2.16m**，撞到相对上限 156 J/kg 为止；
## 按绝对上限算是 **0.00m**——只能靠重力自己荡，永远回不到挂上点以上）。
func test_the_energy_budget_starts_from_the_attach_point() -> void:
	var player := await _spawn_airborne()
	# 锚点在头顶斜前方（水平 9m、高 7m）：挂上时人已经在球的侧面，机械能 106 J/kg
	_add_anchor(player.rope_pivot() + Vector3(0.0, 7.0, -9.0))
	await _click_right()
	assert_true(player.is_grappling(), "11.4m 的斜上方锚点应够得着")

	assert_gt(player._swing_energy_base, 50.0,
		"这个姿势下挂上时的机械能就该超过 50 J/kg（实测 %.1f）"
			% player._swing_energy_base)

	var start: Vector3 = player.rope_pivot()
	Input.action_press("move_forward")
	var max_rise := 0.0
	for i in 180:
		await _wait_exact_frames(1)
		max_rise = maxf(max_rise, player.rope_pivot().y - start.y)
	Input.action_release("move_forward")

	assert_gt(max_rise, 0.8,
		"额度相对挂上那一刻算，方向键在这个姿势下能往上摆（实测 %.3f m；按绝对上限算是 0.00）"
			% max_rise)


## 松手带走的动量（v0.2.71）：从绳子上松手之后，摆出来的水平速度必须还在。
## v0.2.70 的空中控制是每帧 `velocity.x/z = 输入 × move_speed`，松手一帧后就被抹平
## （不按方向键直接归 0、按着也只剩 5.612）——摆了一圈什么也带不走。
##
## 这里直接给一个 **10m/s 的切向初速**代替"从别处荡过来"：v0.2.72 把方向键推力降到 8m/s² 之后，
## 光靠按键自己蹬只有 3.2m/s（比走速还慢），测不出"保留的是比走速快的那一段"。
## 实测：松手帧 **9.55m/s** → 3 帧后 **9.55m/s**（旧代码这一帧只剩 5.612）。
func test_releasing_the_rope_carries_the_swing_momentum() -> void:
	var player := await _spawn_airborne()
	_add_anchor_above_head(player)
	await _click_right()
	# 最低点处水平方向就是切向，直接给速度等价于"带着这么大的动量荡过来"
	player.velocity = Vector3(0.0, 0.0, -10.0)
	Input.action_press("move_forward")
	await _wait_exact_frames(10)
	# 用真实的右键松手（`_air_momentum` 就是在 release_grapple 里打开的）；方向键一直按着，
	# 所以"松手后仍然比走速快"这件事只可能来自摆出来的动量——旧代码会把它按回 5.612
	await _click_right()
	var released_h: float = Vector2(player.velocity.x, player.velocity.z).length()
	await _wait_exact_frames(3)
	var later_h: float = Vector2(player.velocity.x, player.velocity.z).length()
	Input.action_release("move_forward")

	assert_false(player.is_grappling(), "再按一次右键应松开")
	assert_gt(released_h, MOVE_SPEED + 0.2,
		"松手那一刻应带着摆出来的水平速度（实测 %.3f，走速 %.3f）" % [released_h, MOVE_SPEED])
	assert_gt(later_h, released_h * 0.9,
		"松手 3 帧后水平速度应还在（%.3f → %.3f）" % [released_h, later_h])
	assert_gt(later_h, MOVE_SPEED + 0.2,
		"松手后保留的是摆出来的速度，不是被空中控制按回走速（实测 %.3f）" % later_h)


## 方向键的"蹬"有能量上限（`GRAPPLE_MAX_ENERGY = 50 J/kg`，等价于最低点 10m/s、振幅 2.08m）：
## 顺着摆动方向来回按能泵得比按住更高，但泵到 2.1m 就到顶——不然光靠按键就能绕着锚点转圈。
## 实测（60Hz，8 秒）：1.70s:1.65 → 3.33s:2.11 → 5.08s:2.13 → 6.85s:2.13 → 8.62s:2.12。
func test_pumping_raises_the_swing_but_hits_the_energy_cap() -> void:
	var player := await _spawn_airborne()
	_add_anchor_above_head(player)
	await _click_right()
	var anchor: Vector3 = player.grapple_anchor()
	var rope_length: float = player.grapple_length()
	var bottom := anchor.y - rope_length
	var max_rise := 0.0
	var holding := false
	for i in 480:
		# 顺着摆动方向按：向前荡就按前进，往回荡就按后退（这就是"荡秋千"的泵）
		var forward := player.velocity.z < 0.0
		if forward != holding:
			holding = forward
			if holding:
				Input.action_release("move_back")
				Input.action_press("move_forward")
			else:
				Input.action_release("move_forward")
				Input.action_press("move_back")
		await _wait_exact_frames(1)
		max_rise = maxf(max_rise, player.rope_pivot().y - bottom)
	Input.action_release("move_forward")
	Input.action_release("move_back")

	assert_gt(max_rise, 1.8,
		"顺着摆动来回按应当泵得比按住更高（按住只到 1.10m，实测 %.3f m）" % max_rise)
	assert_lt(max_rise, 2.6,
		"泵到能量上限就该停，不该一路加到绕着锚点转圈（实测 %.3f m）" % max_rise)


## 没人蹬的时候摆幅会自己衰减：`GRAPPLE_DAMP`（0.05/s，与拴球同一个数）+ 约束本身的数值损耗。
## 实测（探针 build/.tmp-check/probe_swing_decay.gd，60Hz，初速 10m/s、之后不按方向键）：
## 峰值高度 1.884 → 1.548 → 1.274 → 1.052 → 0.870 → 0.720（9.5s 剩 38%）；
## 把 GRAPPLE_DAMP 改成 0 同样 9.5s 还剩 **58%**（1.137/1.965）——所以这条钉得住"阻尼在起作用"。
func test_the_swing_dies_down_when_you_stop_pushing() -> void:
	var player := await _spawn_airborne()
	_add_anchor_above_head(player)
	await _click_right()
	var anchor: Vector3 = player.grapple_anchor()
	var rope_length: float = player.grapple_length()
	# 给一个切向初速代替"蹬起来"的那一段（之后一帧输入都不按）
	player.velocity = Vector3(10.0, 0.0, 0.0)
	var heights: Array[float] = []
	for i in 480:
		await _wait_exact_frames(1)
		heights.append(player.rope_pivot().y - (anchor.y - rope_length))
	var peaks: Array[float] = []
	for i in range(1, heights.size() - 1):
		if heights[i] > heights[i - 1] and heights[i] >= heights[i + 1] and heights[i] > 0.2:
			peaks.append(heights[i])

	assert_gt(peaks.size(), 3, "8 秒里应摆过好几个峰（实测 %d 个）" % peaks.size())
	var ratio := peaks[-1] / peaks[0]
	assert_lt(ratio, 0.55,
		"不蹬的时候摆幅应明显衰减（第一峰 %.3f → 末峰 %.3f，剩 %.1f%%）"
			% [peaks[0], peaks[-1], ratio * 100.0])


## 动量保护只属于"从绳子上松手"：普通跳跃松方向键仍然立刻停（v0.2.70 的手感一位不变）。
func test_the_momentum_rule_does_not_change_normal_jumping() -> void:
	_make_floor()
	var player := _spawn_player(Vector3(0, 0.05, 0))
	await wait_physics_frames(20)
	Input.action_press("move_forward")
	await wait_physics_frames(20)
	assert_almost_eq(absf(player.velocity.z), MOVE_SPEED, 0.01, "先跑起来")
	Input.action_press("jump")
	await _wait_exact_frames(1)
	Input.action_release("jump")
	Input.action_release("move_forward")
	await _wait_exact_frames(2)
	assert_almost_eq(player.velocity.z, 0.0, 0.01,
		"空中松方向键应立刻把水平速度归 0（实测 %.4f）" % player.velocity.z)
	assert_gt(player.velocity.y, 0.0, "松方向键不该影响这次跳跃")


## 比绳长更靠近锚点时绳子松下来垂成一圈（RopeSim 的形状），玩家不会被拽住。
##
## v0.2.77 之前这里用"按空格跳起来"制造松弛；空格改成"松绳跳"之后那条路径没有绳子了，
## 于是换成实机同样走得到的另一条：**斜着挂上、朝锚点走**。锚点摆在头顶（胶囊体顶端）上方
## 7m、正前方 9m，绳扣到锚点 = √(7.9² + 8.45²) = **11.5677m**；按住前进沿地面走向锚点 60 帧，
## 距离缩到 **10.2863m**（走松 1.28m），多出来的绳长在重力下垂下来（各段中点偏离直线 1.8731m）。
## v0.2.74 的探针也是这么把绳子走松的（10.2668 → 9.0109m）。
func test_the_rope_goes_slack_when_the_player_walks_towards_the_anchor() -> void:
	_make_floor()
	var player := _spawn_player(Vector3(0, 0.05, 0))
	await wait_physics_frames(20)
	_add_anchor(_head(player) + Vector3(0.0, 7.0, -9.0))
	await _click_right()
	var rope: GrappleRope = player.grapple_rope()
	var length: float = player.grapple_length()
	assert_almost_eq(length, player.rope_pivot().distance_to(player.grapple_anchor()), 1e-4,
		"挂上时绳子应正好绷直（绳长 %.4f）" % length)
	assert_almost_eq(length, 11.5677, 0.01,
		"锚点在头顶斜前方：√(7.9² + 8.45²)（实测 %.4f）" % length)

	Input.action_press("move_forward")
	var nearest := 999.0
	var bend := 0.0
	for i in 60:
		await _wait_exact_frames(1)
		nearest = minf(nearest, player.rope_pivot().distance_to(player.grapple_anchor()))
		bend = maxf(bend, _bend(rope))
	Input.action_release("move_forward")

	assert_lt(nearest, length - 0.5,
		"朝锚点走应比绳长更靠近锚点（最近 %.4f，绳长 %.4f）" % [nearest, length])
	assert_gt(bend, 0.1, "松弛时绳子要垂下来（各段中点偏离直线 %.4f m）" % bend)
	assert_true(player.is_grappling(), "走松绳子不等于松手，绳子仍挂着手")


# --- 空格：悬挂中松绳 + 起跳（v0.2.77）--------------------------------------

## 用户要求「悬挂状态，按空格解除悬挂并跳一次（即使在空中）」。
## 空中也跳是这条的核心：无地板、锚点在头顶，挂上后按空格 → 绳子收掉、人朝上跳一次。
## 竖直速度就是 `jump_speed(Δt) = 7.8 − 24·Δt/2` = **7.6000**，所以跳高与地面那一跳逐位相同
## （实测最高点比起跳点高 **1.2665m**，地面那一条是 1.267m）。
func test_space_while_hanging_releases_the_rope_and_jumps_in_mid_air() -> void:
	var player := await _spawn_airborne()
	_add_anchor_above_head(player)
	await _click_right()
	assert_true(player.is_grappling(), "先挂上")
	var rope: GrappleRope = player.grapple_rope()
	assert_false(player.is_on_floor(), "确认是在空中挂着（这才是「即使在空中」）")

	var start: float = player.global_position.y
	await _press_space()

	assert_false(player.is_grappling(), "按空格应解除悬挂")
	assert_null(player.grapple_rope(), "绳子应立刻从玩家身上摘掉")
	assert_almost_eq(player.velocity.y, player.jump_speed(1.0 / 60.0), 0.01,
		"竖直速度应是一次标准起跳（实测 %.4f）" % player.velocity.y)

	var apex := start
	for i in 60:
		await _wait_exact_frames(1)
		apex = maxf(apex, player.global_position.y)
	assert_almost_eq(apex - start, 1.25, 0.04,
		"空中那一跳的跳高必须和地面跳一样（实测 %.4f m）" % (apex - start))
	await _wait_exact_frames(2)
	assert_false(is_instance_valid(rope), "绳子节点应被回收")


## 松绳跳**带走摆出来的动量**——它走的是和"再按一次右键松手"同一条路径（release_grapple），
## 所以 `_air_momentum` 同样打开、切向速度一样留着。
## 实测：给 10m/s 切向初速后按空格，松手那一刻水平速度 **9.8375**（10 掉到 9.84 是挂着的那两帧里
## 摆荡/径向投影的损耗，不是松手造成的），之后 3 帧仍是 **9.8375**——一个字都不掉；
## 按旧代码（每帧 `velocity.x/z = 输入 × move_speed`）这一帧只剩 5.612。
func test_the_mid_air_jump_carries_the_swing_momentum() -> void:
	var player := await _spawn_airborne()
	_add_anchor_above_head(player)
	await _click_right()
	# 最低点处水平方向就是切向：直接给速度等价于"带着这么大的动量荡过来"
	player.velocity = Vector3(0.0, 0.0, -10.0)
	await _press_space()
	var horizontal: float = Vector2(player.velocity.x, player.velocity.z).length()
	await _wait_exact_frames(3)
	var later: float = Vector2(player.velocity.x, player.velocity.z).length()

	assert_false(player.is_grappling(), "按空格应解除悬挂")
	assert_gt(horizontal, 9.5, "松绳跳应保留摆出来的水平速度（实测 %.3f）" % horizontal)
	assert_gt(later, horizontal * 0.99,
		"松手 3 帧后水平速度不该被抹掉（%.3f → %.3f）" % [horizontal, later])
	assert_true(player._air_momentum,
		"空中松绳应打开动量保护（方向键只补速度、不覆盖，见 GRAPPLE_AIR_ACCEL）")


## "跳**一次**"：按住空格不放，空中只得到那一次推力（不会一帧补一次，也不是二段跳）。
## 逐帧数 `velocity.y` 的上升沿，实测只有 **1** 次（就是跳的那一帧），之后一路被重力减下去；
## 90 帧（1.5s）里最高点只比起跳点高 1.267m（= 一跳的跳高），没有任何第二次加速。
func test_holding_space_while_hanging_only_jumps_once() -> void:
	var player := await _spawn_airborne()
	_add_anchor_above_head(player)
	await _click_right()
	var start: float = player.global_position.y
	Input.action_press("jump")
	var boosts := 0
	var prev: float = player.velocity.y
	var apex := start
	for i in 90:
		await _wait_exact_frames(1)
		if player.velocity.y > prev + 0.001:
			boosts += 1
		prev = player.velocity.y
		apex = maxf(apex, player.global_position.y)
	Input.action_release("jump")

	assert_eq(boosts, 1, "按住空格在悬挂里只该跳一次（实测 %d 个上升沿）" % boosts)
	assert_false(player.is_grappling(), "按住空格也应在第一下就松绳")
	assert_almost_eq(apex - start, 1.25, 0.04,
		"最高点只该到一跳的高度（实测 %.4f m，按住不放也没有第二跳）" % (apex - start))


## "只认按下这一沿"的另一面：**先按住空格再挂上**，不该刚连上就被弹开。
## 若这里用 `is_action_pressed`（按住就算），挂上的那一帧会同时满足"悬挂中按空格"，
## 人刚连上绳子就被松绳跳甩出去——按住空格进钩索的玩家会以为绳子是坏的。
func test_holding_space_before_attaching_does_not_release_the_rope() -> void:
	var player := await _spawn_airborne()
	_add_anchor_above_head(player)
	Input.action_press("jump")
	await _wait_exact_frames(2)
	assert_null(player.grapple_rope(), "挂上之前绳子是 null")
	await _click_right()
	await _wait_exact_frames(3)
	assert_true(player.is_grappling(), "按住空格挂上来不该被空格弹开")
	assert_not_null(player.grapple_rope(), "绳子应还挂在身上")
	Input.action_release("jump")


## 空中跳**只属于悬挂**：没挂绳子时空中按空格什么都不发生（不然就成了二段跳，
## 空中能无限往上，跳跃高度/平台可达性全部作废）。
func test_space_in_the_air_without_the_rope_is_not_a_double_jump() -> void:
	var player := await _spawn_airborne()
	await _wait_exact_frames(5)
	var before: float = player.velocity.y
	await _press_space()

	assert_lt(before, 0.0, "先确认在往下掉（实测 %.3f）" % before)
	assert_lt(player.velocity.y, 0.0, "空中按空格不该起跳（实测 %.3f）" % player.velocity.y)
	assert_lt(player.velocity.y, before,
		"重力照常把它往下加（%.3f → %.3f）" % [before, player.velocity.y])


## 站在地上挂着绳子按空格：**只跳一次**（悬挂跳与地面跳互斥），绳子同时松开。
## 两条若写成互不排斥的两个 if，这一下会先给一次悬挂跳、再被地面跳覆盖成同一个值——
## 数值上看不出差别，但"补偿算了两遍"之类的手感 bug 就是这么长出来的，所以这里把
## "起跳初速 = 一次 jump_speed" 和"人已经离地"一起钉住。
func test_space_while_hanging_on_the_ground_releases_and_jumps_once() -> void:
	_make_floor()
	var player := _spawn_player(Vector3(0, 0.05, 0))
	await wait_physics_frames(20)
	assert_true(player.is_on_floor(), "先站到地板上")
	_add_anchor_above_head(player)
	await _click_right()
	assert_true(player.is_grappling(), "先挂上")

	await _press_space()

	assert_false(player.is_grappling(), "悬挂中按空格应松绳")
	assert_almost_eq(player.velocity.y, player.jump_speed(1.0 / 60.0), 0.02,
		"应是一次标准起跳，不是两次叠加（实测 %.4f）" % player.velocity.y)
	await _wait_exact_frames(2)
	assert_false(player.is_on_floor(), "人应已经离地")


# --- 死亡 --------------------------------------------------------------------

## 被压死时绳子必须一起收掉：失败画面里不该还挂在天上。
func test_a_crushed_player_releases_the_rope() -> void:
	_make_floor()
	var player := _spawn_player(Vector3(0, 0.05, 0))
	await wait_physics_frames(20)
	_add_anchor_above_head(player)
	await _click_right()
	var rope: GrappleRope = player.grapple_rope()
	assert_true(player.is_grappling())

	var crate := CrateScene.instantiate() as RigidBody3D
	# 先设位置再进树（与 scene_case 的方块用例同一约定：否则它会先在原点嵌进玩家一帧）
	crate.position = player.global_position + Vector3(0.0, 3.5, 0.0)
	add_child_autofree(crate)
	crate.linear_velocity = Vector3.ZERO
	crate.angular_velocity = Vector3.ZERO
	await wait_physics_frames(150)

	assert_true(player.is_dead(), "方块砸在头上应判定被夹住（失败）")
	assert_false(player.is_grappling(), "死后应松开钩索")
	await _wait_exact_frames(2)
	assert_false(is_instance_valid(rope), "绳子节点应被回收")
