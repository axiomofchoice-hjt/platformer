extends "res://test/scene_case.gd"

## 方块（边长 1m 的正方体道具）的全部契约：尺寸/静止/掉落/重力、推动、垫脚、抓取（一边飞进手里
## 一边转向玩家）、放置（面心落在射线交点、面与切面相切）、抓取与放置共用的距离限制、
## 无法放置的三种条件、落点预览（线框方块含朝向）、与球的碰撞分层。
##
## 位置类断言量的是**8 个角投影出来的屏幕范围**：方块是凸多面体，透视图形的极值一定在角上，
## 所以角投影就是精确轮廓（球是曲面，那边要解"过原点的切平面与球面相切"，见 test_ball_grab.gd）。

const CrateScene := preload("res://scenes/crate.tscn")
## 真机窗口 16:9（与 test_ball_grab.gd 同约定：keep_aspect = KEEP_HEIGHT，垂直视野与宽高比无关）
const WINDOW_ASPECT := 16.0 / 9.0
## 方块的半边长（摆放与期望值都用它）
const HALF := 0.5

var _crate: RigidBody3D


## 防止某个用例中途失败导致"按住"状态泄漏到其它用例（抓取动作是"按下一次触发一次"，
## 上一轮忘了松开的话下一轮的 action_press 不会产生 just_pressed，整条用例会静默失效）
func after_each() -> void:
	Input.action_release("grab")
	Input.action_release("move_forward")
	Input.action_release("jump")


# --- 夹具 ---------------------------------------------------------------------

func _spawn_crate(pos := Vector3.ZERO) -> RigidBody3D:
	_crate = CrateScene.instantiate()
	add_child_autofree(_crate)
	_crate.global_position = pos
	return _crate


## 地板 + 玩家站原点 + 方块在正前方 2m 的地面上（方块宽 1m，放得比球远一点）
func _setup(floor_size := Vector3(40, 1, 40)) -> void:
	_make_floor(floor_size)
	_spawn_player(Vector3(0, 0.05, 0))
	_spawn_crate(Vector3(0, HALF, -2.0))
	await wait_physics_frames(20)


## 拿起方块：瞄准 -> 单击左键 -> 等它一边飞进手里一边转到朝向玩家
func _grab_crate() -> void:
	_aim_at(_player, _crate.global_position)
	Input.action_press("grab")
	assert_true(await _wait_until_in_hand(_player, _crate), "单击左键应把方块拿起来")


func _click_again() -> void:
	Input.action_release("grab")
	Input.action_press("grab")


func _crate_size() -> Vector3:
	return (_crate.get_node("CollisionShape3D").shape as BoxShape3D).size


## 方块六个面法线里与 direction 最贴合的那个的点积（= 1 表示有一个面正对它）
func _best_face_dot(basis: Basis, direction: Vector3) -> float:
	var best := -2.0
	for axis in [basis.x, -basis.x, basis.y, -basis.y, basis.z, -basis.z]:
		best = maxf(best, axis.dot(direction))
	return best


## 手持方块在**相机坐标系**里的姿态。它是不变量：转视角/走动都不该改变它
## （目标是"朝向玩家"，而玩家在相机坐标系里永远是原点）。
func _held_basis_local() -> Basis:
	var cam: Camera3D = _player.get_node("Camera3D")
	return cam.global_transform.basis.inverse() * _crate.global_transform.basis


## 方块在画面里的**精确**范围：8 个角换算成屏幕比例（0 = 左/上，1 = 右/下）。
## 与 test_ball_grab.gd 用同一套公式（0.5 ± 0.5·(a/−z)/tan(半视野)），只是取极值的对象换成 8 个角。
## 方块此刻的**实际**尺寸：碰撞形状的尺寸 × 碰撞形状节点的缩放（手持时方块会整体缩小，
## 缩的是子节点的 scale，见 Grabbable.hold_scale）
func _crate_visual_size() -> Vector3:
	return _crate_size() * (_crate.get_node("CollisionShape3D") as CollisionShape3D).scale


func _corner_bounds(cam: Camera3D) -> Dictionary:
	var half_v := deg_to_rad(cam.fov) * 0.5
	var half_h := atan(tan(half_v) * WINDOW_ASPECT)
	var size := _crate_visual_size()
	var basis := _crate.global_transform.basis
	var bounds := {"left": INF, "right": -INF, "top": INF, "bottom": -INF}
	var center := Vector2.ZERO
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				var corner := _crate.global_position + basis * Vector3(
					sx * size.x * 0.5, sy * size.y * 0.5, sz * size.z * 0.5)
				var local := cam.global_transform.affine_inverse() * corner
				var rx := 0.5 + 0.5 * (local.x / -local.z) / tan(half_h)
				var ry := 0.5 - 0.5 * (local.y / -local.z) / tan(half_v)
				bounds.left = minf(bounds.left, rx)
				bounds.right = maxf(bounds.right, rx)
				bounds.top = minf(bounds.top, ry)
				bounds.bottom = maxf(bounds.bottom, ry)
	var local_center := cam.global_transform.affine_inverse() * _crate.global_position
	center.x = 0.5 + 0.5 * (local_center.x / -local_center.z) / tan(half_h)
	center.y = 0.5 - 0.5 * (local_center.y / -local_center.z) / tan(half_v)
	bounds["cx"] = center.x
	bounds["cy"] = center.y
	return bounds


# --- 尺寸、静止、掉落、重力 -----------------------------------------------------

func test_crate_mesh_matches_collision_size() -> void:
	var crate := _spawn_crate(Vector3(0, 2.0, 0))
	await wait_physics_frames(2)
	var mesh := crate.get_node("MeshInstance3D") as MeshInstance3D
	assert_not_null(mesh, "方块场景里应有 MeshInstance3D")
	var box_mesh := mesh.mesh as BoxMesh
	assert_not_null(box_mesh, "方块的可视网格应是 BoxMesh")
	var box_shape := (crate.get_node("CollisionShape3D") as CollisionShape3D).shape as BoxShape3D
	assert_not_null(box_shape, "方块的碰撞形状应是 BoxShape3D")
	assert_eq(box_shape.size, Vector3.ONE, "碰撞体应是边长 1m 的正方体")
	assert_eq(box_mesh.size, box_shape.size, "可视网格与碰撞体必须同尺寸（否则看着能踩上去其实会穿）")


func test_crate_rests_on_the_floor_at_half_height() -> void:
	await _setup()
	await wait_physics_frames(60)
	assert_almost_eq(_crate.global_position.y, HALF, 0.02,
		"边长 1m 的方块静止时中心应在半边长处（实测 y=%.4f）" % _crate.global_position.y)
	# 六个面里必须有一个朝上（躺平），否则它是在用棱角"站"着
	assert_almost_eq(_best_face_dot(_crate.global_transform.basis, Vector3.UP), 1.0, 0.001,
		"静止的方块应是某个面朝下（实测最佳面点积 %.4f）" % _best_face_dot(
			_crate.global_transform.basis, Vector3.UP))


func test_crate_gravity_scale_matches_the_player() -> void:
	# 与球同一条：项目默认重力 9.8、玩家为手感调成 24，道具必须按比值缩放，否则一个房间两个重力
	var player := _spawn_player()
	var world_gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
	var expected := float(player.get("gravity")) / world_gravity
	var crate := _spawn_crate(Vector3(0, 1.0, 0))
	assert_almost_eq(crate.gravity_scale, expected, 0.01,
		"方块的重力缩放应为 玩家重力 %.1f / 项目默认重力 %.1f = %.4f（实测 %.4f）" % [
			float(player.get("gravity")), world_gravity, expected, crate.gravity_scale])


func test_crate_falls_at_the_same_rate_as_the_player() -> void:
	# 行为版：同一高度同时放手，玩家（代码里自己积分 gravity）与方块（靠 gravity_scale）必须同速下落
	var player := _spawn_player(Vector3(0, 40, 0))
	var crate := _spawn_crate(Vector3(6, 40, 0))
	await wait_physics_frames(2)
	var player_y := player.global_position.y
	var crate_y := crate.global_position.y
	await wait_physics_frames(30)
	var player_fall := player_y - player.global_position.y
	var crate_fall := crate_y - crate.global_position.y
	assert_almost_eq(crate_fall, player_fall, 0.05,
		"同样 30 帧（0.5s）里玩家落 %.4fm、方块落 %.4fm，必须一致" % [player_fall, crate_fall])
	assert_almost_eq(crate.linear_velocity.y, player.velocity.y, 0.1,
		"末速也要一致（玩家 %.2f、方块 %.2f）" % [player.velocity.y, crate.linear_velocity.y])


func test_crate_drops_off_a_ledge_onto_the_floor() -> void:
	# "可掉落"：方块被推出平台边缘后会掉到地面并躺平
	_make_floor()
	_make_block(Vector3(0, 0.5, -3.0), Vector3(3, 1, 3))     # 平台顶面 y = 1.0
	var crate := _spawn_crate(Vector3(0, 1.5, -3.0))
	await wait_physics_frames(40)
	assert_almost_eq(crate.global_position.y, 1.5, 0.05, "方块应先停在平台上")

	crate.linear_velocity = Vector3(0, 0, -10.0)              # 朝平台外推一把
	await wait_physics_frames(120)
	assert_almost_eq(crate.global_position.y, HALF, 0.05,
		"掉到地面后中心应在半边长处（实测 y=%.4f）" % crate.global_position.y)
	assert_lt(crate.global_position.z, -4.5, "应该已经离开平台（实测 z=%.2f）" % crate.global_position.z)


# --- 推动与垫脚（可推动）-------------------------------------------------------

func test_player_pushes_the_crate_on_the_floor() -> void:
	await _setup()
	var z0 := _crate.global_position.z
	await _walk_forward(60)
	assert_lt(_crate.global_position.z, z0 - 0.3,
		"玩家走过去应能把方块推走（实测推了 %.3f m）" % (z0 - _crate.global_position.z))


func test_player_can_stand_on_the_crate() -> void:
	# 边长 1m 正好在玩家跳高 1.27m 之内：它是能踩的台阶。这条同时钉住"方块在 Layer 2、
	# 玩家的 platform_floor_layers 不含它"之后仍**能站**（不当移动平台 ≠ 不能站）
	_make_floor()
	_spawn_crate(Vector3(0, HALF, -2.0))
	await wait_physics_frames(20)
	_spawn_player(Vector3(0, 1.2, -2.0))
	await wait_physics_frames(60)
	assert_true(_player.is_on_floor(), "玩家应站在方块顶面上")
	assert_almost_eq(_player.global_position.y, 1.0, 0.05,
		"站上去后玩家脚底应贴在方块顶面 y=1.0（实测 %.3f）" % _player.global_position.y)


func test_ball_rests_on_top_of_the_crate() -> void:
	# 球与方块都在 Layer 2（"道具层"），必须**双向**都扫到对方才会互撞：
	# 实测只把方块设成 mask 3、球留 mask 1 时，球会直接穿过方块落到地板（y=0.29）。
	# 这条钉住 ball.tscn 的 collision_mask = 3 这个决定。
	_make_floor()
	_spawn_crate(Vector3(0, HALF, 0))
	await wait_physics_frames(10)
	_spawn_ball(Vector3(0, 2.2, 0))
	await wait_physics_frames(120)
	assert_almost_eq(_ball.global_position.y, 1.0 + _ball_radius(_ball), 0.05,
		"球应停在方块顶面上（y ≈ 1.3），而不是穿过去落在地板（实测 y=%.3f）" % _ball.global_position.y)


# --- 抓取：一边飞进手里一边转向玩家 ---------------------------------------------

func test_crate_is_grabbable_and_never_sleeps() -> void:
	var crate := _spawn_crate(Vector3(0, HALF, -2.0))
	assert_true(crate.is_in_group(Grabbable.GROUP), "玩家靠这个组找可抓取道具")
	assert_false(crate.can_sleep, "方块不该睡眠（睡眠刚体不积分重力，会挂半空）")
	assert_true(crate.hold_offset.is_finite(),
		"方块要覆盖玩家的默认手持位（边长 1m 放 0.8m 处会糊满屏幕）")


func test_grabbing_the_crate_turns_a_face_square_to_the_screen() -> void:
	# 实机 F12 截图反馈「拿在手里的方向不对」：v0.2.39 最初把面转向"眼睛所在的那个点"，
	# 而方块悬在画面右下角、眼睛在它的左上方，于是方块在屏幕上**滚转 12.4°**（截图里方格上沿
	# 斜率约 11°），而且滚多少取决于抓它时你站在哪、方块当时怎么躺着。
	# 现在手持姿态在相机坐标系里固定 = 单位阵：一个面正对**视线方向**、棱与屏幕上下左右平行。
	await _setup()
	await _grab_crate()
	# 再等几帧：跟随是"永远在赶路"的一阶滞后，位置到位的当帧姿态还差 0.1 度左右
	await wait_physics_frames(5)
	var cam: Camera3D = _player.get_node("Camera3D")
	var local := cam.global_transform.basis.inverse() * _crate.global_transform.basis
	var tilt := rad_to_deg(local.get_rotation_quaternion().angle_to(Quaternion()))
	assert_lt(tilt, 0.05,
		"手持姿态在相机坐标系里应是单位阵（实测偏了 %.3f 度，欧拉 %s）" % [tilt, local.get_euler() * 180.0 / PI])
	assert_almost_eq(_best_face_dot(_crate.global_transform.basis, -cam.global_transform.basis.z),
		1.0, 0.001, "必须有一个面正对视线方向（实测最佳面点积 %.5f）" % _best_face_dot(
			_crate.global_transform.basis, -cam.global_transform.basis.z))
	# 屏幕内的滚转：正对屏幕的那个面的"上边缘"在屏幕坐标系里的倾斜角，必须是 0
	var face_axis := Vector3.BACK
	var best := -2.0
	for axis in [local.x, -local.x, local.y, -local.y, local.z, -local.z]:
		if axis.dot(Vector3.BACK) > best:
			best = axis.dot(Vector3.BACK)
			face_axis = axis
	var up_edge := Vector3.UP
	var best_up := -2.0
	for axis in [local.x, -local.x, local.y, -local.y, local.z, -local.z]:
		if absf(axis.dot(face_axis)) < 0.5 and axis.dot(Vector3.UP) > best_up:
			best_up = axis.dot(Vector3.UP)
			up_edge = axis
	assert_almost_eq(rad_to_deg(atan2(up_edge.x, up_edge.y)), 0.0, 0.01,
		"正对屏幕的那个面不该在屏幕里滚转（实测 %.2f 度）" % rad_to_deg(atan2(up_edge.x, up_edge.y)))


func test_the_held_pose_does_not_depend_on_how_the_crate_was_sitting() -> void:
	# 实机反馈的根子：旧规则"把面转向眼睛所在的那个点"下，同一个方块**每次拿起来的样子都不一样**
	# ——滚多少取决于抓它时你站在哪、朝哪看、方块当时是躺着还是歪着。
	# 现在手持姿态在相机坐标系里是固定值，所以"歪着抓"与"正着抓"拿到手里必须一模一样。
	await _setup()
	# 让方块躺得歪一点（绕 Y 转 30°；只转 Y 才站得稳，绕 X 会自己倒平），玩家也从斜侧方看它
	_crate.global_transform = Transform3D(Basis.from_euler(Vector3(0.0, deg_to_rad(30.0), 0.0)),
		Vector3(1.2, HALF, -1.8))
	await wait_physics_frames(30)
	var cam: Camera3D = _player.get_node("Camera3D")
	# 目标偏在右前方 1.2m：_aim_at 只管俯角，水平朝向得自己摆（否则射线从它旁边打过去）
	var to_target := _crate.global_position - cam.global_position
	_player.rotation.y = atan2(-to_target.x, -to_target.z)
	_aim_at(_player, _crate.global_position)
	await wait_physics_frames(2)
	Input.action_press("grab")
	assert_true(await _wait_until_in_hand(_player, _crate), "歪着躺的方块也应能拿起来")
	await wait_physics_frames(5)
	var local := cam.global_transform.basis.inverse() * _crate.global_transform.basis
	var tilt := rad_to_deg(local.get_rotation_quaternion().angle_to(Quaternion()))
	assert_lt(tilt, 0.05,
		"不管方块抓起来时是什么姿态，拿在手里都应正对屏幕（实测偏 %.3f 度，欧拉 %s）" % [
			tilt, local.get_euler() * 180.0 / PI])


func test_the_crate_rotates_while_it_flies_into_the_hand() -> void:
	# 用户要求"一边飞到手里一边转，两个动画时间一致"：位置完成的百分比与姿态转过的百分比
	# 必须每一帧都对得上。这条同时挡住两种错法——抓起当帧瞬间摆正（姿态进度 1、位置进度还很小）、
	# 以及"先飞到位再原地转"（位置进度 1、姿态进度还很小）。
	await _setup()
	_aim_at(_player, _crate.global_position)
	var cam: Camera3D = _player.get_node("Camera3D")
	var target_local: Vector3 = _crate.get("hold_offset")
	Input.action_press("grab")

	var target_basis := Basis()
	var start_remaining := 0.0
	var total_angle := 0.0
	var worst := 0.0
	var first_pos_progress := 1.0
	var recorded := false
	for i in 120:
		if not recorded and _player.is_holding():
			var start_local := cam.global_transform.affine_inverse() * _crate.global_position
			start_remaining = maxf(start_local.distance_to(target_local), 0.001)
			target_basis = cam.global_transform.basis * _player._held_basis_local
			total_angle = rad_to_deg(_crate.global_transform.basis.get_rotation_quaternion().angle_to(
				target_basis.get_rotation_quaternion()))
			recorded = true
			assert_gt(total_angle, 1.0, "这个抓取姿势下本来就该转一点（否则这条用例什么也没测到）")
		if recorded:
			var local := cam.global_transform.affine_inverse() * _crate.global_position
			var pos_progress := 1.0 - local.distance_to(target_local) / start_remaining
			var angle := rad_to_deg(_crate.global_transform.basis.get_rotation_quaternion().angle_to(
				target_basis.get_rotation_quaternion()))
			var rot_progress := 1.0 - angle / total_angle
			first_pos_progress = minf(first_pos_progress, pos_progress)
			worst = maxf(worst, absf(pos_progress - rot_progress))
			if local.distance_to(target_local) < 0.002:
				break
		await wait_physics_frames(1)

	assert_true(recorded, "应该在 120 帧内拿起来")
	assert_lt(first_pos_progress, 0.9, "应该采到「还在飞」的中间帧（否则两个进度都到 1，什么都测不到）")
	assert_lt(worst, 0.15,
		"位置与转向的完成进度必须同步（实测最大差 %.3f：瞬间摆正或先飞到位再转都会超）" % worst)

	assert_almost_eq(_best_face_dot(_crate.global_transform.basis, -cam.global_transform.basis.z),
		1.0, 0.001, "到位时朝向应已经转正（正对屏幕）")


## 手持时"拿在手里"的整体缩放（子节点的 scale，视觉网格与碰撞形状各一份）
func _held_scales() -> Array[Vector3]:
	return [(_crate.get_node("MeshInstance3D") as Node3D).scale,
		(_crate.get_node("CollisionShape3D") as Node3D).scale]


## 某个世界坐标点是否被（冻结在手里的）方块占住：半径 2cm、margin 0 的小球查询。
## 用来验证"手持缩放**也作用到碰撞体**"——只缩视觉的话，离手持点 0.35m 处照样会命中。
func _overlaps_crate(point: Vector3) -> bool:
	var sphere := SphereShape3D.new()
	sphere.radius = 0.02
	sphere.margin = 0.0
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = sphere
	query.transform = Transform3D(Basis(), point)
	query.collision_mask = 3
	query.collide_with_areas = false
	return not _crate.get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()


func test_the_crate_shrinks_while_being_picked_up_and_grows_back_when_placed() -> void:
	# 用户要求「拿起的动作要缩小，缩小也是动画，大了太容易穿模，缩小到 0.3 倍」。
	# 缩的是**子节点的 scale**（视觉网格 + 碰撞形状），刚体节点自己不动——所以放置位姿、
	# 落点查询、支撑半径这些数学一行都不用改，放下时再设回 1.0（放下的必须是真实尺寸的方块）。
	await _setup()
	_aim_at(_player, _crate.global_position)
	var target_scale: float = _crate.hold_scale
	var target_local: Vector3 = _crate.get("hold_offset")
	assert_almost_eq(target_scale, 0.3, 0.001, "方块的手持缩放应是 0.3（实测 %.3f）" % target_scale)
	Input.action_press("grab")

	var start_scale := 1.0
	var start_remaining := 0.0
	var worst := 0.0
	var smallest := 1.0
	var recorded := false
	for i in 120:
		if not recorded and _player.is_holding():
			var cam: Camera3D = _player.get_node("Camera3D")
			start_remaining = maxf((cam.global_transform.affine_inverse()
				* _crate.global_position).distance_to(target_local), 0.001)
			start_scale = _held_scales()[0].x
			recorded = true
			assert_gt(start_scale, 0.9, "刚拿起来时应该还没缩到位（实测 %.3f）" % start_scale)
		if recorded:
			var cam2: Camera3D = _player.get_node("Camera3D")
			var local := cam2.global_transform.affine_inverse() * _crate.global_position
			var pos_progress := 1.0 - local.distance_to(target_local) / start_remaining
			var scale := _held_scales()[0].x
			var scale_progress := (start_scale - scale) / (start_scale - target_scale)
			smallest = minf(smallest, scale)
			worst = maxf(worst, absf(pos_progress - scale_progress))
			if local.distance_to(target_local) < 0.002:
				break
		await wait_physics_frames(1)

	assert_true(recorded, "应该在 120 帧内拿起来")
	assert_lt(smallest, 0.9, "应该采到「还在缩」的中间帧（否则缩小是瞬间发生的）")
	assert_lt(worst, 0.15,
		"缩小与飞进手里必须同步（实测最大差 %.3f：瞬缩或先飞到位再缩都会超）" % worst)

	# 再等几帧让一阶滞后收敛（和姿态那条一样：位置到位的当帧缩放还差千分之几）
	await wait_physics_frames(5)
	for node_name in ["MeshInstance3D", "CollisionShape3D"]:
		var scaled := (_crate.get_node(node_name) as Node3D).scale
		assert_almost_eq(scaled.x, 0.3, 0.001,
			"%s 应缩到 0.3（实测 %.4f）" % [node_name, scaled.x])
		assert_true(scaled.is_equal_approx(Vector3.ONE * scaled.x), "%s 应是等比缩放" % node_name)
	assert_true(_crate.scale.is_equal_approx(Vector3.ONE),
		"刚体节点自己的 scale 不该被改（放置数学靠它，实测 %s）" % _crate.scale)
	# 碰撞体也跟着缩了（不只是视觉）：离手持点 0.35m 处查不到东西——0.3× 的方块半径只有 0.15m，
	# 而 1m 的方块（半径 0.5m）会查到。这就是"小了不容易穿模"真正生效的地方。
	assert_false(_overlaps_crate(_crate.global_position + _crate.global_transform.basis.x * 0.35),
		"手持时碰撞体也应缩小（0.35m 处不该还有方块）")
	assert_true(_overlaps_crate(_crate.global_position), "手持点本身应查得到（证明这个查询有效）")

	# 放下时必须还原：不然放下的是个 30cm 的小方块
	_click_again()
	await wait_physics_frames(2)
	assert_false(_player.is_holding(), "应已放置")
	assert_eq(_crate_visual_size(), _crate_size(), "放下后应还原成原始尺寸 1m")
	await wait_physics_frames(60)
	assert_almost_eq(_crate.global_position.y, HALF, 0.06,
		"还原成 1m 后应躺在半边长处（实测 %.3f）" % _crate.global_position.y)


func test_turning_the_view_does_not_spin_the_held_crate() -> void:
	await _setup()
	await _grab_crate()
	var before := _held_basis_local()
	_player.apply_mouse_look(Vector2(400.0, 0.0))
	await wait_physics_frames(30)
	_player.apply_mouse_look(Vector2(0.0, 300.0))
	await wait_physics_frames(30)
	var after := _held_basis_local()
	assert_lt(rad_to_deg(before.get_rotation_quaternion().angle_to(
		after.get_rotation_quaternion())), 0.5,
		"转视角时方块相对画面的姿态不该变（否则它在画面里自己转，看着像在挣扎）")
	# 而且它仍然正对屏幕（相机坐标系里的目标是固定的，所以这条自动成立）
	var cam: Camera3D = _player.get_node("Camera3D")
	assert_almost_eq(_best_face_dot(_crate.global_transform.basis, -cam.global_transform.basis.z),
		1.0, 0.01, "转完视角仍然正对屏幕")


func test_held_crate_does_not_fall_while_held() -> void:
	await _setup()
	await _grab_crate()
	var y0 := _crate.global_position.y
	await wait_physics_frames(60)
	assert_almost_eq(_crate.global_position.y, y0, 0.01, "手持期间方块不该往下掉")
	assert_true(_crate.freeze, "手持期间方块是冻结的")


# --- 手持位与画面占幅 ----------------------------------------------------------

## 手持方块在画面里的位置契约（用 8 个角的**精确轮廓**，尺寸算上手持缩放——见 Grabbable.hold_scale）。
## 两件事分别定：**位置/远近**由 HOLD_OFFSET (0.41, −0.30, −0.85) 定（横向在右下角、完整可见；
## 竖直按用户"拿着的时候方块低一点"，中心落在屏幕 73% 高处；远近按用户"离摄像头近一点"→"再近"
## 两次把三个分量同乘 0.6、再到 0.5——**同乘一个系数屏幕上位置不变、只是变大**）；
## **大小**由 HOLD_SCALE = 0.3 定（用户要求"拿起的动作要缩小…大了太容易穿模"，1m → 0.3m）。
## 实测（16:9；正对屏幕；两个旋钮的完整刻度见 crate.gd 的注释）：
##   当前：横向 59.5%~79.3% 屏宽、纵向 59.7%~91.8% 屏高、中心 (67.6%, 72.9%)、占 32.1% 屏高
##   v0.2.43（乘 0.6）：60.6%~76.9% / 61.6%~88.1%、占 26.5%；v0.2.42：63.2%~72.9% / 65.8%~81.5%、占 15.7%
##   v0.2.41（未缩小、未拉近）：55.3%~90.3% / 52.9%~109.6%、占 56.7%、下沿越出底边 9.6%
## 注意"中心"只由手持位的**方向**决定、不随远近或尺寸变，所以两条刻度（竖直位置、拉近系数）
## 互不干扰。
func test_held_crate_sits_in_the_bottom_right_of_the_view() -> void:
	await _setup()
	await _grab_crate()
	var cam: Camera3D = _player.get_node("Camera3D")
	var bounds := _corner_bounds(cam)
	print("      方块轮廓 屏 x[%.1f%%, %.1f%%] y[%.1f%%, %.1f%%]、中心 (%.1f%%, %.1f%%)、占 %.1f%% 屏高（16:9）" % [
		100.0 * bounds.left, 100.0 * bounds.right, 100.0 * bounds.top, 100.0 * bounds.bottom,
		100.0 * bounds.cx, 100.0 * bounds.cy, 100.0 * (bounds.bottom - bounds.top)])

	assert_gt(bounds.cx, 0.62, "方块中心应在画面右侧 62%% 之外（实测 %.1f%%）" % (100.0 * bounds.cx))
	assert_gt(bounds.cy, 0.70, "方块中心应在画面 70%% 高度以下（实测 %.1f%%）" % (100.0 * bounds.cy))
	assert_gt(bounds.left, 0.55, "方块应整体在右侧、不碰准星（实测左沿 %.1f%%）" % (100.0 * bounds.left))
	assert_lt(bounds.right, 0.85, "方块应留在画面内且不贴着右边缘（实测 %.1f%% 宽）" % (100.0 * bounds.right))
	assert_gt(bounds.top, 0.55, "方块应在画面中线以下（实测上沿 %.1f%% 高）" % (100.0 * bounds.top))
	assert_lt(bounds.bottom, 0.95, "方块应完整可见（实测下沿 %.1f%% 高）" % (100.0 * bounds.bottom))
	# 大小契约：0.3× 的方块 = 约 16% 屏高
	assert_almost_eq(bounds.bottom - bounds.top, 0.321, 0.03,
		"缩到 0.3× 又拉近两次之后应占约 32%% 屏高（实测 %.1f%%）" % (100.0 * (bounds.bottom - bounds.top)))


# --- 精确放置：面心落在交点、面与切面相切 ---------------------------------------

## 先拿起方块（夹具内部会瞄准），再把俯角摆到想测的角度。顺序不能反：_grab_crate 会覆盖俯角。
func _grab_and_pitch(pitch: float) -> void:
	await _grab_crate()
	_player.set_view_pitch(pitch)
	await wait_physics_frames(2)


func test_clicking_while_holding_places_the_crate_on_the_floor_ahead() -> void:
	await _setup()
	await _grab_and_pitch(deg_to_rad(-45.0))
	var ray: RayCast3D = _player.get_node("Camera3D/GrabRay")
	ray.force_raycast_update()
	var hit := ray.get_collision_point()
	var normal := ray.get_collision_normal()
	assert_almost_eq(normal.dot(Vector3.UP), 1.0, 0.001, "45° 俯角应打在地板上")

	_click_again()
	await wait_physics_frames(1)
	assert_false(_player.is_holding(), "手持时单击左键应把方块放到准星所指的表面上")
	assert_false(_crate.freeze, "放置后应恢复物理")

	# 面心在交点：方块中心 = 交点 + 法线 ×（半边长 + 余量）
	assert_almost_eq(_crate.global_position.z, hit.z, 0.05,
		"面心应落在射线交点上（交点 z=%.3f，方块中心 z=%.3f）" % [hit.z, _crate.global_position.z])
	assert_almost_eq(_crate.global_position.y, hit.y + HALF + Grabbable.PLACE_CLEARANCE, 0.05,
		"方块中心应在交点上方「半边长 + 余量」处（实测 %.3f）" % _crate.global_position.y)
	assert_almost_eq(_best_face_dot(_crate.global_transform.basis, normal), 1.0, 0.01,
		"贴在切面上的那个面的法线应等于表面法线")

	await wait_physics_frames(60)
	assert_almost_eq(_crate.global_position.y, HALF, 0.06, "放置后应在地面上躺平")


func test_clicking_while_holding_places_the_crate_against_a_wall() -> void:
	# 正前方的墙（近侧墙面 z = -2.75）：水平视线打上去，方块中心离墙面「半边长 + 余量」
	await _setup()
	_make_block(Vector3(0, 2.0, -3.0), Vector3(4, 4, 0.5))
	await wait_physics_frames(2)
	await _grab_and_pitch(0.0)
	var cam: Camera3D = _player.get_node("Camera3D")

	_click_again()
	await wait_physics_frames(1)
	assert_false(_player.is_holding(), "墙上也该能放")
	assert_almost_eq(_crate.global_position.z, -2.75 + HALF + Grabbable.PLACE_CLEARANCE, 0.06,
		"方块中心应离墙面「半边长 + 余量」（实测 z=%.3f）" % _crate.global_position.z)
	assert_almost_eq(_crate.global_position.y, cam.global_position.y, 0.1,
		"落点应正对视线（实测 y=%.2f）" % _crate.global_position.y)
	assert_almost_eq(_best_face_dot(_crate.global_transform.basis, Vector3.BACK), 1.0, 0.01,
		"贴墙的那个面法线应水平朝 +z")


func test_placing_on_a_ramp_lies_flat_on_the_tangent_plane() -> void:
	# 用户要的"斜面"这条：射线打在 20° 坡面上时，方块要把最接近坡面法线的那个面转正贴上去——
	# 面心在交点、面与切面相切、方块整体在坡面外侧。
	await _setup()
	_make_block(Vector3(0, 0.3, -2.5), Vector3(6, 0.6, 3), Vector3(deg_to_rad(20.0), 0, 0))
	await wait_physics_frames(4)
	await _grab_and_pitch(deg_to_rad(-45.0))

	var ray: RayCast3D = _player.get_node("Camera3D/GrabRay")
	ray.force_raycast_update()
	var hit := ray.get_collision_point()
	var normal := ray.get_collision_normal()
	assert_lt(normal.dot(Vector3.UP), 0.99, "这条用例必须打在斜面上（实测 |n·Y| = %.4f）" % normal.dot(Vector3.UP))

	var pose: Transform3D = _player._placement_pose()
	assert_true(pose.origin.is_finite(), "坡面上应该放得下去（有合法落点）")
	assert_almost_eq(_best_face_dot(pose.basis, normal), 1.0, 0.001,
		"贴上去的那个面必须与切面相切（面法线 = 表面法线）")
	assert_almost_eq(pose.origin.distance_to(hit), HALF + Grabbable.PLACE_CLEARANCE, 0.001,
		"面心在交点：中心到交点的距离 = 半边长 + 余量（实测 %.4f）" % pose.origin.distance_to(hit))
	assert_almost_eq((pose.origin - hit).normalized().dot(normal), 1.0, 0.001,
		"而且这个偏移方向就是表面法线（面心正对交点）")
	# 面内朝向由物体自己的朝向定（最小旋转）：转角不超过"最近的面"与法线的夹角上界
	assert_lt(rad_to_deg(_crate.global_transform.basis.get_rotation_quaternion().angle_to(
		pose.basis.get_rotation_quaternion())), 55.0,
		"贴到坡面上只需要把最接近的那个面转过一点（最小旋转）")

	_click_again()
	await wait_physics_frames(1)
	assert_almost_eq(_crate.global_position.distance_to(pose.origin), 0.0, 0.06,
		"方块应该落在算好的位姿上（位姿 %s，方块 %s）" % [pose.origin, _crate.global_position])
	assert_almost_eq(_best_face_dot(_crate.global_transform.basis, normal), 1.0, 0.02,
		"放下后那个面仍然贴着坡面")


# --- 抓取/放置的距离限制（与球共用 grab_range）---------------------------------

func test_grab_and_place_share_the_ball_grab_range() -> void:
	# 射线长度就是 grab_range，所以「能不能拿起」「能不能放置」共用同一个数。
	# 方块的半对角线会让"够不够得着"比球宽松一点：射线打到的是它**朝向玩家的那个面**，
	# 所以只要面在 grab_range 内就行（中心可以更远一点）。
	await _setup(Vector3(80, 1, 80))
	var reach: float = _player.grab_range

	# 面刚好在射程内：方块中心比 grab_range 还远半米，但近侧面在射程内
	var far_center := reach - HALF + 0.5
	_crate.global_position = Vector3(0, HALF, -_horizontal_distance_for_center(far_center))
	await wait_physics_frames(5)
	_aim_at(_player, _crate.global_position)
	await wait_physics_frames(2)
	assert_true(_player.try_grab(),
		"方块近侧面在 grab_range %.2fm 内就该抓得到（中心距 %.2fm）" % [reach, far_center])

	# 整个方块都在射程外
	Input.action_release("grab")
	_player.release()
	await wait_physics_frames(30)
	_crate.global_position = Vector3(0, HALF, -(reach + 1.0))
	await wait_physics_frames(5)
	_aim_at(_player, _crate.global_position)
	await wait_physics_frames(2)
	assert_false(_player.try_grab(),
		"整个方块都在 grab_range %.2fm 之外时不该抓得到" % reach)


## 方块中心离相机 center_distance 时，它该摆在多远的 z 上（相机比方块中心高 dy）
func _horizontal_distance_for_center(center_distance: float) -> float:
	var cam: Camera3D = _player.get_node("Camera3D")
	var dy := cam.global_position.y - HALF
	return sqrt(maxf(center_distance * center_distance - dy * dy, 0.0))


func test_place_does_nothing_when_the_view_hits_nothing_in_range() -> void:
	await _setup()
	await _grab_and_pitch(0.6)      # 抬头看天：射线打空
	_click_again()
	await wait_physics_frames(2)
	assert_true(_player.is_holding(), "视线打空时不该把方块放出去")
	assert_true(_crate.freeze, "方块应仍被冻结在手里")


func test_place_does_nothing_when_the_spot_is_occupied() -> void:
	# 落点处不能和别的物体重叠。这里瞄准地板、但落点正好抵着一堵**悬空**的墙根，
	# 方块放下去会嵌进墙里 → 不该放（墙必须悬空，否则射线先打到墙面本身）
	await _setup()
	await _grab_crate()
	_make_block(Vector3(0, 2.1, -1.0), Vector3(4, 4, 1))   # 近侧墙面 z = -0.5、底面 y = 0.1
	_player.set_view_pitch(deg_to_rad(-70.0))              # 射线从墙下穿过、打在地板上 z ≈ -0.6
	await wait_physics_frames(2)

	_click_again()
	await wait_physics_frames(2)
	assert_true(_player.is_holding(), "落点会嵌进墙里时不该把方块放出去")


func test_place_does_nothing_when_the_crate_would_overlap_the_player() -> void:
	# 低头看自己脚下：落点就在玩家胶囊体里，不该放
	await _setup()
	await _grab_and_pitch(deg_to_rad(-89.0))
	_click_again()
	await wait_physics_frames(2)
	assert_true(_player.is_holding(), "落点在玩家胶囊体里时不该把方块放出去")


# --- 落点预览（线框方块，含朝向）------------------------------------------------

func _preview() -> PlacementPreview:
	return _player.get_node("PlacementPreview") as PlacementPreview


func test_preview_is_a_wireframe_cube_at_the_landing_pose() -> void:
	await _setup()
	await _grab_and_pitch(deg_to_rad(-45.0))
	var preview := _preview()
	assert_true(preview.visible, "落点合法时应显示预览")
	assert_false(preview.sphere_node().visible, "手里是方块时不该画球框架")
	assert_true(preview.box_node().visible, "手里是方块时应画线框方块")
	assert_eq(preview.box_node().get_child_count(), PlacementPreview.EDGE_COUNT,
		"线框方块 = EDGE_COUNT 条棱")
	assert_eq(preview.box_node().scale, _crate_size(), "线框方块的尺寸应等于方块尺寸")
	# 手里是缩小过的（0.3×），但预览画的是**放下后的真实尺寸**——预览的意义就是"松手会变成这样"
	assert_lt(_crate_visual_size().x, _crate_size().x * 0.5,
		"手持时方块应缩小（实测 %.2fm）" % _crate_visual_size().x)

	var pose: Transform3D = _player._placement_pose()
	assert_almost_eq(preview.box_node().global_position.distance_to(pose.origin), 0.0, 0.001,
		"预览框的位置就是落点")
	assert_almost_eq(_best_face_dot(preview.box_node().global_transform.basis, pose.basis.z), 1.0, 0.001,
		"预览框的朝向就是放下后的朝向（让玩家看得出会以哪个面、什么角度落下）")

	_click_again()
	await wait_physics_frames(1)
	assert_almost_eq(_crate.global_position.distance_to(pose.origin), 0.0, 0.06,
		"方块应该落在框里")
	assert_false(preview.visible, "放下后手里没东西了，预览应消失")


func test_preview_hides_when_the_landing_spot_is_invalid() -> void:
	await _setup()
	await _grab_and_pitch(0.6)                  # 打空
	assert_false(_preview().visible, "视线打空时不该显示预览")
	await _grab_and_pitch(deg_to_rad(-89.0))    # 落点在玩家胶囊体里
	assert_false(_preview().visible, "落点和玩家重叠时不该显示预览")


func test_preview_hides_when_not_holding() -> void:
	await _setup()
	assert_false(_preview().visible, "空手时不该显示预览")
	_aim_at(_player, _crate.global_position)
	await wait_physics_frames(2)
	assert_false(_preview().visible, "只是瞄准方块（还没拿起来）时也不该显示预览")


# --- 提示提亮 -----------------------------------------------------------------

func test_crate_is_highlighted_when_aimed_at() -> void:
	await _setup()
	var mesh := _crate.get_node("MeshInstance3D") as MeshInstance3D
	var material := mesh.get_surface_override_material(0) as StandardMaterial3D
	assert_not_null(material, "方块应带 surface_material_override/0 上的材质（提亮改的就是它）")
	var base: Color = _crate.base_color()

	_aim_at(_player, _crate.global_position)
	await wait_physics_frames(2)
	assert_true(_crate.is_highlighted(), "准星指着方块时应提亮")
	assert_gt(material.albedo_color.get_luminance(), base.get_luminance(), "提亮后必须更浅")

	_player.set_view_pitch(0.6)
	await wait_physics_frames(2)
	assert_false(_crate.is_highlighted(), "准星移开后应还原")
	assert_true(material.albedo_color.is_equal_approx(base), "还原成原色")


# --- 关卡里的方块 ---------------------------------------------------------------

func test_chamber_contains_one_crate() -> void:
	var chamber := _spawn_chamber()
	await wait_physics_frames(2)
	var crates := 0
	for child in chamber.get_children():
		if child is Crate:
			crates += 1
	assert_eq(crates, 1, "关卡里应有 1 个方块")


func test_grab_crate_in_level() -> void:
	# 端到端：站到方块旁边 -> 瞄准 -> 单击左键抓起
	var chamber := _spawn_chamber()
	var player: CharacterBody3D = chamber.get_node("Player")
	var crate: RigidBody3D = chamber.get_node("Crate")
	await wait_physics_frames(60)
	assert_almost_eq(crate.global_position.y, HALF, 0.05, "关卡里的方块应躺在地上")

	player.global_position = crate.global_position + Vector3(0, 0.05, 1.6)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(5)
	_aim_at(player, crate.global_position)

	Input.action_press("grab")
	await wait_physics_frames(4)
	assert_true(player.is_holding(), "在关卡里应能抓起方块")
	assert_true(crate.freeze)
	Input.action_release("grab")
