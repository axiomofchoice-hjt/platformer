extends GutTest

const CrosshairScene := preload("res://scenes/ui/crosshair.tscn")
const CrosshairScript := preload("res://scripts/crosshair.gd")
const PlayerScene := preload("res://scenes/player.tscn")

var _crosshair: Crosshair


func _setup() -> void:
	_crosshair = CrosshairScene.instantiate() as Crosshair
	add_child_autofree(_crosshair)
	# 布局是延迟计算的，等两帧才能拿到真实的 size（不然中心会是 (0,0)）
	await wait_process_frames(2)


func test_crosshair_covers_the_whole_view() -> void:
	await _setup()
	var view := _crosshair.get_viewport_rect().size
	assert_almost_eq(_crosshair.size.x, view.x, 0.5, "准星应铺满视口宽度")
	assert_almost_eq(_crosshair.size.y, view.y, 0.5, "准星应铺满视口高度")


func test_crosshair_is_centered_on_the_view() -> void:
	await _setup()
	var c := _crosshair.center()
	assert_almost_eq(c.x, _crosshair.size.x * 0.5, 0.001, "中心应是视口水平中点")
	assert_almost_eq(c.y, _crosshair.size.y * 0.5, 0.001, "中心应是视口垂直中点")

	# 四条臂的包围盒中心也要落在视口中心，否则准星整体是偏的
	var min_p := Vector2(INF, INF)
	var max_p := Vector2(-INF, -INF)
	for segment in _crosshair.arm_segments():
		for p in segment:
			min_p = Vector2(minf(min_p.x, p.x), minf(min_p.y, p.y))
			max_p = Vector2(maxf(max_p.x, p.x), maxf(max_p.y, p.y))
	assert_almost_eq((min_p.x + max_p.x) * 0.5, c.x, 0.001, "准星应水平居中")
	assert_almost_eq((min_p.y + max_p.y) * 0.5, c.y, 0.001, "准星应垂直居中")


func test_crosshair_is_a_four_armed_cross() -> void:
	await _setup()
	var c := _crosshair.center()
	var segments := _crosshair.arm_segments()
	assert_eq(segments.size(), 4, "十字应正好是 4 条臂")

	var inner: Array[float] = []
	var outer: Array[float] = []
	for segment in segments:
		var a: Vector2 = segment[0]
		var b: Vector2 = segment[1]
		var near := a if a.distance_to(c) <= b.distance_to(c) else b
		var far := b if near == a else a
		inner.append(near.distance_to(c))
		outer.append(far.distance_to(c))
		# 每条臂都必须落在过中心的水平/垂直轴线上（斜着画出来就不是十字了）
		assert_true(is_equal_approx(near.x, c.x) or is_equal_approx(near.y, c.y),
			"准星的臂应沿过中心的轴线")
	for i in segments.size():
		assert_almost_eq(inner[i], inner[0], 0.001, "第 %d 条臂的内端距离应与其它臂一致" % i)
		assert_almost_eq(outer[i], outer[0], 0.001, "第 %d 条臂的外端距离应与其它臂一致" % i)


func test_crosshair_leaves_the_aim_point_clear() -> void:
	await _setup()
	var c := _crosshair.center()
	var segment := _crosshair.arm_segments()[0]
	var gap_px: float = segment[1].distance_to(c)
	var arm_px: float = segment[0].distance_to(segment[1])
	assert_gt(gap_px, 0.5, "中心要留出空隙，瞄准点不能被准星本身盖住")
	assert_gt(arm_px, 0.0, "臂长应大于 0")


func test_crosshair_scales_with_view_height() -> void:
	await _setup()
	_crosshair.size = Vector2(1280, 720)
	var base: float = _crosshair.arm_segments()[0][0].distance_to(_crosshair.arm_segments()[0][1])
	_crosshair.size = Vector2(1920, 1080)
	var big: float = _crosshair.arm_segments()[0][0].distance_to(_crosshair.arm_segments()[0][1])
	assert_almost_eq(big / base, 1.5, 0.01, "1080p 下准星应比 720p 大 1.5 倍")
	# 视口再小也不能缩到看不见
	_crosshair.size = Vector2(1280, 200)
	assert_almost_eq(_crosshair.ui_scale(), CrosshairScript.MIN_SCALE, 0.001,
		"过小的视口不应把准星缩到看不见")


func test_crosshair_contrasts_with_the_white_room() -> void:
	await _setup()
	# 关卡主色是白盒，浅色准星在白墙上看不见；深色本体 + 亮色描边兼顾深色方块
	assert_lt(_crosshair.color.get_luminance(), 0.5, "准星本体应是深色")
	assert_gt(_crosshair.outline_color.get_luminance(), 0.5, "描边应是亮色")


func test_crosshair_does_not_take_mouse_input() -> void:
	await _setup()
	assert_eq(_crosshair.mouse_filter, Control.MOUSE_FILTER_IGNORE)


func test_player_scene_ships_a_visible_crosshair() -> void:
	var player: CharacterBody3D = PlayerScene.instantiate()
	add_child_autofree(player)
	await wait_process_frames(2)

	var hud := player.get_node_or_null("HUD") as CanvasLayer
	assert_not_null(hud, "玩家场景应带一个 HUD 层")
	var reticle := player.get_node_or_null("HUD/Crosshair") as Control
	assert_not_null(reticle, "HUD 里应挂着准星")
	assert_true(reticle.visible, "准星默认应可见")
	assert_eq(reticle.mouse_filter, Control.MOUSE_FILTER_IGNORE)
	# 准星必须铺满视口，否则 arm_segments 算出的中心不是视线中心
	assert_almost_eq(reticle.size.y, reticle.get_viewport_rect().size.y, 0.5,
		"玩家场景里的准星也应铺满视口")
