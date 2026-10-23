extends "res://test/scene_case.gd"

## 方块（边长 1m 的正方体道具）的全部契约：尺寸/静止/掉落/重力、零力接触（玩家推不动）、垫脚、抓取（一边飞进手里
## 一边转向玩家）、放置（面心落在射线交点、面与切面相切）、抓取与放置共用的距离限制、
## 无法放置的三种条件、落点预览（线框方块含朝向）、与球的碰撞分层。
## 手持规格（v0.2.45 用户直接给的两条）：**中心与球的手持中心重合**（两边用的是同一个
## `player_controller.hold_offset`，没有"每个道具各自的手持位"这种东西）、
## **手持边长 = 0.85 × 球的直径**（0.51m），两条各有一条用例。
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


## 位姿下实际立方体（半边长 half）的最低角 y——用来判断方块/预览有没有沉进地面
func _lowest_corner_y(pose: Transform3D, half := HALF) -> float:
	var lowest := INF
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				lowest = minf(lowest, (pose * Vector3(sx * half, sy * half, sz * half)).y)
	return lowest


## 切面内的 4 条棱方向（±u、±v）里与 direction 最贴合的那个的点积。
## 只取与法线垂直的轴：另外两个方向是立着的棱（与法线平行），不在切面里。
func _best_in_plane_edge_dot(basis: Basis, normal: Vector3, direction: Vector3) -> float:
	var best := -2.0
	for axis in [basis.x, -basis.x, basis.y, -basis.y, basis.z, -basis.z]:
		if absf(axis.dot(normal)) < 0.5:
			best = maxf(best, axis.dot(direction))
	return best


## "落点 → 摄像头"在切面上的投影方向（单位向量）
func _planar_camera_dir(point: Vector3, normal: Vector3) -> Vector3:
	var cam: Camera3D = _player.get_node("Camera3D")
	var n := normal.normalized()
	var d := cam.global_position - point
	return (d - n * d.dot(n)).normalized()


## 落点所在长方体的两条面内边（世界方向，单位向量）；不是长方体时返回空数组。
func _support_face_axes(normal: Vector3) -> Array[Vector3]:
	var ray: RayCast3D = _player.get_node("Camera3D/GrabRay")
	ray.force_raycast_update()
	var support := Grabbable.box_basis_of(ray.get_collider() as CollisionObject3D)
	var axes: Array[Vector3] = []
	if support.determinant() == 0.0:
		return axes
	for axis: Vector3 in [support.x, support.y, support.z]:
		var planar := axis - normal * axis.dot(normal)
		if planar.length_squared() > 0.000001:
			axes.append(planar.normalized())
	return axes


## 方块贴面后的每条面内棱，与 targets 里最接近的一条的 |dot| 取最小。
## 1 = 每条棱都平行/垂直于某个长方形方向（不要求同一对边对上同一对面）。
func _worst_edge_alignment(basis: Basis, normal: Vector3, targets: Array[Vector3]) -> float:
	var worst := 1.0
	for axis in [basis.x, -basis.x, basis.y, -basis.y, basis.z, -basis.z]:
		if absf(axis.dot(normal)) < 0.5:
			var best := 0.0
			for target in targets:
				best = maxf(best, absf(axis.dot(target)))
			worst = minf(worst, best)
	return worst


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


func test_crate_gravity_matches_the_player() -> void:
	# 与球同一条：v0.2.65 起项目默认重力就是玩家的 24，道具不再按比值缩放
	var player := _spawn_player()
	var world_gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
	var crate := _spawn_crate(Vector3(0, 1.0, 0))
	assert_almost_eq(world_gravity, float(player.get("gravity")), 0.01,
		"项目默认重力 %.2f 应等于玩家 gravity %.2f（否则同一个房间两套重力）" % [
			world_gravity, float(player.get("gravity"))])
	assert_almost_eq(crate.gravity_scale, 1.0, 0.01,
		"道具不再需要逐体缩放（实测 %.4f）" % crate.gravity_scale)
	assert_almost_eq(world_gravity * crate.gravity_scale, float(player.get("gravity")), 0.01,
		"方块感受到的有效重力必须与玩家一致")


func test_crate_falls_at_the_same_rate_as_the_player() -> void:
	# 行为版：同一高度同时放手，玩家（代码里自己积分 gravity）与方块（走项目默认重力）必须同速下落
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


# --- 质量 0 的玩家（不对道具施力，但会被道具推）---------------------------------

## 玩家对道具**不施加任何力**（v0.2.55）：走过去撞方块，方块应该纹丝不动，玩家被它挡住。
## 旧实现（v0.2.39~v0.2.54）在这里会主动施加冲量把方块推走；现在推、顶、踩全部不生效。
func test_walking_into_the_crate_does_not_move_it() -> void:
	await _setup()
	var z0 := _crate.global_position.z
	await _walk_forward(60)
	assert_almost_eq(_crate.global_position.z, z0, 0.01,
		"玩家对道具不施加任何力（方块位移 %.4f m）" % (_crate.global_position.z - z0))
	assert_gt(_player.global_position.z, -1.35,
		"玩家仍应被方块挡住（实测 z=%.3f）" % _player.global_position.z)


## 玩家在方块下面跳起来用头顶它：玩家质量 0，方块同样纹丝不动，玩家被它挡住。
## 夹具：2.4m 深的台沿（顶面 y=2.1），方块放在台沿边缘、朝玩家一侧探出；玩家站在台沿外，
## 跳起来头顶从下方撞到方块底面。
func test_headbutting_the_crate_does_not_move_it() -> void:
	_make_floor(Vector3(40, 1, 40))
	_make_block(Vector3(0, 2.0, -1.0), Vector3(2, 0.2, 2.4))
	_spawn_crate(Vector3(0, 2.6, 0.15))
	_spawn_player(Vector3(0, 0.05, 0.55))
	await wait_physics_frames(30)

	var start := _crate.global_transform
	var highest_player := _player.global_position.y
	Input.action_press("jump")
	for i in 90:
		await wait_physics_frames(1)
		if i == 3:
			Input.action_release("jump")
		highest_player = maxf(highest_player, _player.global_position.y)

	assert_almost_eq(_crate.global_position.distance_to(start.origin), 0.0, 0.001,
		"头顶也不能推动方块（实测位移 %.4f m）" % _crate.global_position.distance_to(start.origin))
	assert_lt(rad_to_deg(start.basis.get_rotation_quaternion().angle_to(
		_crate.global_transform.basis.get_rotation_quaternion())), 0.01,
		"头顶也不能让方块转")
	assert_lt(highest_player, 0.6,
		"玩家应该被方块底面挡住（实测最高 y=%.3f）" % highest_player)


## 反过来是**强制**的：方块朝玩家滑过来时会把玩家推开（玩家对道具没有反作用力，但道具是实心的）。
func test_a_moving_crate_pushes_the_player() -> void:
	_make_floor(Vector3(40, 1, 40))
	# 先设位姿再入树：用例基类的 _spawn_* 是先入树再设，方块会在原点嵌进地板一帧
	_crate = CrateScene.instantiate()
	_crate.position = Vector3(0, HALF, -1.0)
	add_child_autofree(_crate)
	_player = PlayerScene.instantiate()
	_player.position = Vector3(0, 0.05, 0)
	add_child_autofree(_player)
	await wait_physics_frames(20)
	_crate.linear_velocity = Vector3(0, 0, 10.0)
	await wait_physics_frames(60)
	assert_gt(_player.global_position.z, 0.1,
		"方块朝玩家滑过来应把玩家推开（实测 z=%.3f）" % _player.global_position.z)


## 站在方块上短按 WASD 不能把方块推着走（v0.2.54 用户报告「站在方块上短按 wsad 移动，方块也
## 会朝着某个方向滑动」，v0.2.55 起玩家对道具零作用力、连"冻结"都不需要，见 v0.2.57）。
## 为什么夹具要摆 5° 坡面：方块在平地上时接触法线是正上方，旧的手写推力算出来本来就是 0；
## 一有坡度法线就带上水平分量（5° → 0.087），当年正是它把方块推着滑了 **1.624m**。
func test_walking_while_standing_on_the_crate_does_not_slide_it() -> void:
	_make_floor(Vector3(60, 1, 60))
	var ramp_rot := Vector3(deg_to_rad(5.0), 0.0, 0.0)
	_make_block(Vector3.ZERO, Vector3(6, 0.3, 6), ramp_rot)
	var ramp_basis := Basis.from_euler(ramp_rot)
	var top_center := ramp_basis * Vector3(0.0, 0.15, 0.0)
	var crate_pos := top_center + ramp_basis.y * HALF
	# 位置/朝向必须在 add_child **之前**设好：测试基类的 _spawn_player/_spawn_crate 是先入树再设位姿，
	# 方块会在原点嵌进坡面一帧、玩家会在原点嵌进坡面，穿透恢复把两边都挤开（探针里就是按
	# "先设位姿再入树"跑的，测试要一致才能复现）
	_crate = CrateScene.instantiate()
	_crate.position = crate_pos
	_crate.rotation = ramp_rot
	add_child_autofree(_crate)
	_player = PlayerScene.instantiate()
	_player.position = crate_pos + Vector3(0, 1.2, 0)
	add_child_autofree(_player)
	await wait_physics_frames(90)

	var start := _crate.global_position
	var player_start_z := _player.global_position.z
	assert_true(_player.is_on_floor(), "玩家应该站在坡上的方块顶面")
	assert_almost_eq(_player.global_position.y, start.y + HALF * cos(deg_to_rad(5.0)), 0.06,
		"玩家脚底应贴在方块顶面（实测 y=%.3f，顶面≈%.3f）" % [
			_player.global_position.y, start.y + HALF * cos(deg_to_rad(5.0))])
	Input.action_press("move_forward")
	for i in 6:
		await wait_physics_frames(1)
	Input.action_release("move_forward")
	await wait_physics_frames(20)

	assert_lt(_player.global_position.z, player_start_z - 0.3,
		"玩家应该真的在坡上的方块顶面走了一段（实测 Δz=%.3f）" % (
			_player.global_position.z - player_start_z))
	assert_lt(_crate.global_position.distance_to(start), 0.02,
		"站在方块上走路不该把方块推着走（实测滑了 %.3f m）" % (
			_crate.global_position.distance_to(start)))


## 玩家站在方块上：站着、走、连跳都**不会**动它（v0.2.55 零作用力的行为契约）。
## v0.2.55~v0.2.56 这里是靠"踩住即冻结"保证的；v0.2.57 把冻结关掉重测，十一个场景读数完全
## 相同（0.0000m / 0.000°），于是整套冻结删掉——这条用例从此钉的是**行为**（方块不动），
## 而不是机制（`freeze == true`），顺手也钉住"不需要冻结"这件事本身。
func test_standing_on_the_crate_does_not_move_it() -> void:
	_make_floor()
	_crate = CrateScene.instantiate()
	_crate.position = Vector3(0, HALF, 0)
	add_child_autofree(_crate)
	_player = PlayerScene.instantiate()
	_player.position = Vector3(0, 1.2, 0)
	add_child_autofree(_player)
	await wait_physics_frames(60)

	assert_true(_player.is_on_floor(), "玩家应站在方块上")
	# 关键区分：站在**方块顶面**（y≈1.0）而不是掉到地板（y≈0）——否则"方块不动"可能只是
	# "玩家根本没碰到它"（方块被人推走时，这条断言会先红）
	assert_almost_eq(_player.global_position.y, 1.0, 0.05,
		"玩家脚底应贴在方块顶面 y=1.0（实测 %.3f）" % _player.global_position.y)
	var start := _crate.global_transform
	# 站着不动 120 帧
	await wait_physics_frames(120)
	# 在顶面上走一小段（4 帧 ≈ 0.37m，仍在这块 1m 见方的顶面内）
	Input.action_press("move_forward")
	await wait_physics_frames(4)
	Input.action_release("move_forward")
	# 原地连跳 3 次（每次落地都是一次带速度的接触）
	for i in 3:
		Input.action_press("jump")
		await wait_physics_frames(3)
		Input.action_release("jump")
		await wait_physics_frames(40)

	assert_almost_eq(_crate.global_position.distance_to(start.origin), 0.0, 0.001,
		"站在方块上（走+连跳）不该让它移动（实测 %.4f m）"
		% _crate.global_position.distance_to(start.origin))
	assert_lt(rad_to_deg(start.basis.get_rotation_quaternion().angle_to(
		_crate.global_transform.basis.get_rotation_quaternion())), 0.1,
		"也不该让它转")
	assert_false(_crate.freeze, "方块不该被冻结——玩家对它是零作用力，不需要把物理关掉")


## 玩家胶囊**整个嵌在方块体积里**时，方块不能被求解器踢走（v0.2.60）。
## 这是实机 CSV 抓到的真凶：第 926 帧方块在一帧内从静止变成 v=2.5 m/s、ω=5.7 rad/s，
## 而当时玩家整个在方块内部（x/z 都在方块范围内、脚底 y=0.79 也在方块的高度范围内）。
## 机制：运动学体与刚体被求解器配成接触对时，刚体会被"从运动学体里挤出去"，
## 轻的箱子就会被一帧踹飞。改法是让**刚体的 mask 不含玩家层**（玩家单独 layer 4），
## 求解器根本不会把两者配对；而玩家自己的 move_and_slide 仍与方块碰撞（它的 mask 含道具层 2），
## 所以站立、阻挡、被推走这些行为一条不变。
func test_a_player_inside_the_crate_does_not_push_or_spin_it() -> void:
	# 绿块顶面 y=0.3（和实机一样让方块坐在弹跳块上，信号最大）
	var pad := BounceBlock.new()
	pad.position = Vector3(0, 0.15, 0)
	var pad_shape := CollisionShape3D.new()
	var pad_box := BoxShape3D.new()
	pad_box.size = Vector3(3, 0.3, 3)
	pad_shape.shape = pad_box
	pad.add_child(pad_shape)
	add_child_autofree(pad)
	_make_floor()
	_crate = CrateScene.instantiate()
	_crate.position = Vector3(0, HALF + 0.3, 0)
	add_child_autofree(_crate)
	_player = PlayerScene.instantiate()
	_player.position = Vector3(0, 0.79, 0.25)   # 胶囊整个落在方块体积内
	add_child_autofree(_player)
	await wait_physics_frames(5)

	var start := _crate.global_transform
	var max_spin := 0.0
	var max_speed := 0.0
	for i in 120:
		await wait_physics_frames(1)
		max_spin = maxf(max_spin, _crate.angular_velocity.length())
		max_speed = maxf(max_speed, _crate.linear_velocity.length())

	assert_eq(_player.collision_layer, 4, "玩家应单独占一层（Layer 4）")
	assert_eq(_crate.collision_mask & _player.collision_layer, 0,
		"道具的 mask 不该含玩家层——否则求解器会把刚体从玩家身体里挤出去（%d）"
		% _crate.collision_mask)
	assert_lt(max_spin, 0.35, "嵌在方块里也不能让它转起来（实测峰值 ω=%.3f rad/s）" % max_spin)
	assert_lt(max_speed, 0.40, "也不能给它速度（实测峰值 |v|=%.3f m/s）" % max_speed)
	assert_lt(rad_to_deg(start.basis.get_rotation_quaternion().angle_to(
		_crate.global_transform.basis.get_rotation_quaternion())), 1.0,
		"转过不到 1°（实机那次是 2.57°+）")
	assert_lt(_crate.global_position.distance_to(start.origin), 0.01,
		"位移 < 1cm（实测 %.4f m）" % _crate.global_position.distance_to(start.origin))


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
	var target_local: Vector3 = _hold_offset(_player)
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


## 物理服务器眼里的碰撞形状：`(局部变换, 形状)` 里的变换——手持缩放作用的正是它
## （v0.2.46 起手持期间层归零，形状查询查不到手里的道具了，所以改从物理服务器直接读，
## 这比"查询命中/不命中"更直接地证明**碰撞体真的缩了**、而不只是视觉网格）。
func _physics_shape_scale() -> Vector3:
	return PhysicsServer3D.body_get_shape_transform(_crate.get_rid(), 0).basis.get_scale()


func test_the_crate_shrinks_while_being_picked_up_and_grows_back_when_placed() -> void:
	# 用户要求「边长是球直径的 0.85 倍」⇒ 手持边长 0.51m（球的直径 2 × 0.3m = 0.6m）。
	# 缩的是**子节点的 scale**（视觉网格 + 碰撞形状），刚体节点自己不动——所以放置位姿、
	# 落点查询、支撑半径这些数学一行都不用改，放下时再设回 1.0（放下的必须是真实尺寸的方块）。
	await _setup()
	_aim_at(_player, _crate.global_position)
	var target_scale: float = _crate.hold_scale
	var target_local: Vector3 = _hold_offset(_player)
	assert_almost_eq(target_scale, 0.51, 0.001, "方块的手持缩放应是 0.51（实测 %.3f）" % target_scale)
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
		assert_almost_eq(scaled.x, 0.51, 0.001,
			"%s 应缩到 0.51（实测 %.4f）" % [node_name, scaled.x])
		assert_true(scaled.is_equal_approx(Vector3.ONE * scaled.x), "%s 应是等比缩放" % node_name)
	assert_true(_crate.scale.is_equal_approx(Vector3.ONE),
		"刚体节点自己的 scale 不该被改（放置数学靠它，实测 %s）" % _crate.scale)
	# 碰撞体也跟着缩了（不只是视觉）：物理服务器里的形状变换也是 0.51 —— 这就是"小了不容易穿模"
	# 真正生效的地方（子节点的 scale 会写进 body 的形状变换）
	assert_almost_eq(_physics_shape_scale().x, 0.51, 0.001,
		"物理服务器里的碰撞形状也应缩到 0.51（实测 %.4f）" % _physics_shape_scale().x)

	# 放下时必须还原：不然放下的是个 30cm 的小方块
	_click_again()
	await wait_physics_frames(2)
	assert_false(_player.is_holding(), "应已放置")
	assert_eq(_crate_visual_size(), _crate_size(), "放下后应还原成原始尺寸 1m")
	assert_almost_eq(_physics_shape_scale().x, 1.0, 0.001, "物理服务器里的碰撞形状也应还原成 1m")
	await wait_physics_frames(60)
	assert_almost_eq(_crate.global_position.y, HALF, 0.06,
		"还原成 1m 后应躺在半边长处（实测 %.3f）" % _crate.global_position.y)


## 用户要求「拿起动画过程，那个物体不应该和其他物体有物理交互」。
## 方块在"飞进手里"的那几十帧里是**冻结**刚体（Godot 里冻结刚体 ≈ 静态碰撞体），它从别的道具身上
## 扫过去就会把它们顶飞；所以 `Grabbable.set_held_collisions_disabled(true)` 在**拿起的那一帧**就把
## 层与 mask 都归零，整段手持期间它不参与任何碰撞，放下/放置时再原样恢复。
## 这条用例量三件：① 飞行途中就已经不参与碰撞；② 手里的方块对别的道具没有接触力；
## ③ 放下后碰撞原样回来（否则放下的是个"幽灵"）。
func test_the_crate_does_not_interact_with_anything_while_being_picked_up() -> void:
	await _setup()
	_aim_at(_player, _crate.global_position)
	assert_ne(_crate.collision_layer, 0, "拿起来之前它当然在正常碰撞层上（层 %d）" % _crate.collision_layer)
	Input.action_press("grab")

	var saw_held := false
	for i in 120:
		await wait_physics_frames(1)
		if not _player.is_holding():
			continue
		if not saw_held:
			saw_held = true
			assert_eq(_crate.collision_layer, 0, "拿起的当帧层就该归零（飞行过程不参与碰撞）")
			assert_eq(_crate.collision_mask, 0, "拿起的当帧 mask 就该归零")
			var to_hand := _camera_local(_player, _crate.global_position).distance_to(
				_hold_offset(_player))
			assert_gt(to_hand, 0.05,
				"这一帧它应该还在飞（实测离手持点 %.3f m，否则这条没测到动画过程）" % to_hand)
		if _camera_local(_player, _crate.global_position).distance_to(_hold_offset(_player)) < 0.002:
			break
	assert_true(saw_held, "应该在 120 帧内拿起来")

	# ② 从正上方丢一颗球到（已经拿在手里的）方块上：旧行为下它会**稳稳停在方块顶上**——方块此刻
	# 是个"冻结的静态碰撞体"，球站得住；现在必须直接穿过去落到地面（球落地 y ≈ 0.3，方块顶上是 ≈ 1.8）。
	# 先把视线放平：拿在手里的方块是跟着相机转的，俯着看时它的顶面是斜的、球会自己滚下去，
	# 那样这条用例就白测了。
	_player.set_view_pitch(0.0)
	await wait_physics_frames(5)
	var ball := _spawn_ball(_crate.global_position + Vector3(0.0, 1.2, 0.0))
	await wait_physics_frames(60)
	assert_lt(ball.global_position.y, 1.0,
		"球应穿过手里的方块落到地面（实测 y=%.3f；停在方块顶上会是 %.2f）" % [
			ball.global_position.y,
			_crate.global_position.y + _crate_visual_size().x * 0.5 + _ball_radius(ball)])

	# ③ 把球挪走（不然落点被它占住、放不下去），放下方块，碰撞原样回来
	ball.global_position = Vector3(0.0, 0.3, -14.0)
	await wait_physics_frames(2)
	_player.set_view_pitch(deg_to_rad(-45.0))
	await wait_physics_frames(2)
	_click_again()
	await wait_physics_frames(2)
	assert_false(_player.is_holding(), "应已放置")
	assert_eq(_crate.collision_layer, 2, "放下后方块应回到道具层 2（实测 %d）" % _crate.collision_layer)
	assert_eq(_crate.collision_mask, 3, "放下后方块的 mask 应回到 3（实测 %d）" % _crate.collision_mask)
	await wait_physics_frames(60)
	assert_almost_eq(_crate.global_position.y, HALF, 0.06, "放下后它还是照常躺在地面上")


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
## 两件事分别定，**都是用户 v0.2.45 直接给的**：
##   **位置**——方块用的就是玩家的手持点 (0.50, −0.38, −0.80)（全项目只有这一个定义），
##   也就是**球的手持点**，所以两者的屏幕中心重合（见
##   `test_the_held_crate_center_matches_the_held_ball_center`）；
##   **大小**——`HOLD_SCALE = 0.51`（边长 = 0.85 × 球的直径 0.6m，见
##   `test_the_held_crate_edge_is_0_85_of_the_ball_diameter`）。
## 实测（16:9，正对屏幕，探针 `probe_crate_hold_screen.gd` 同一轮里量了球作对照）：
##   方块：横向 58.5%~100.8% 屏宽、纵向 57.7%~125.9% 屏高、中心 **(72.9%, 80.9%)**、占 68.2% 屏高
##   球　：横向 58.8%~94.5% 屏宽、纵向 56.4%~115.6% 屏高、中心 (72.9%, 80.9%)、占 59.2% 屏高（下沿越出底边 15.6%）
## 中心对上了（这正是"和球一样"）。**方块下沿切得比球多**（越出底边 25.9% vs 球的 15.6%、
## 右角还越出右边缘 0.8%）：球的切是半径 0.3m 决定的，而方块 0.51m 的**半对角线是 0.442m**
## （1.47 倍），投影轮廓按角算——所以屏幕上它反而比球"大"（68.2% vs 59.2%），这就是"边长 0.85
## 倍"这条规格的几何后果，不是调参失误。历史读数：v0.2.44 (0.41,−0.30,−0.85)×0.3 时
## 59.5%~79.3% / 59.7%~91.8%、中心 (67.6%, 72.9%)、占 32.1%。
func test_held_crate_sits_in_the_bottom_right_of_the_view() -> void:
	await _setup()
	await _grab_crate()
	await wait_physics_frames(5)
	var cam: Camera3D = _player.get_node("Camera3D")
	var bounds := _corner_bounds(cam)
	print("      方块轮廓 屏 x[%.1f%%, %.1f%%] y[%.1f%%, %.1f%%]、中心 (%.1f%%, %.1f%%)、占 %.1f%% 屏高（16:9）" % [
		100.0 * bounds.left, 100.0 * bounds.right, 100.0 * bounds.top, 100.0 * bounds.bottom,
		100.0 * bounds.cx, 100.0 * bounds.cy, 100.0 * (bounds.bottom - bounds.top)])

	# 中心 = 球的手持点投影出来的位置（72.9%, 80.9%），这同时钉住了"位置"这一半规格
	assert_almost_eq(bounds.cx, 0.729, 0.01, "方块中心的横向应落在球的手持点上（实测 %.1f%%）"
		% (100.0 * bounds.cx))
	assert_almost_eq(bounds.cy, 0.809, 0.01, "方块中心的纵向应落在球的手持点上（实测 %.1f%%）"
		% (100.0 * bounds.cy))
	# 仍然在右下角、不挡准星（准星在 (50%, 50%)）：左沿和上沿都在中线之外
	assert_gt(bounds.left, 0.50, "方块不该盖住准星（实测左沿 %.1f%%）" % (100.0 * bounds.left))
	assert_gt(bounds.top, 0.50, "方块不该盖住准星（实测上沿 %.1f%%）" % (100.0 * bounds.top))
	# 大小契约：0.51m 的方块在 0.8m 处 = 68% 屏高（球是 59%，见上面注释里为什么方块反而更大）
	assert_almost_eq(bounds.bottom - bounds.top, 0.682, 0.02,
		"边长 0.51m 的方块在球的手持点上应占约 68%% 屏高（实测 %.1f%%）"
		% (100.0 * (bounds.bottom - bounds.top)))
	# 切边是几何后果，钉住它免得以后有人说"方块怎么被切了"却查不出是谁改的
	assert_gt(bounds.bottom, 1.0, "方块的角必然越出底边（实测 %.1f%%）" % (100.0 * bounds.bottom))
	assert_almost_eq(bounds.bottom, 1.259, 0.02,
		"下沿应越出底边约 25.9%%（实测 %.1f%%）" % (100.0 * (bounds.bottom - 1.0)))


## 用户要求「拿在手里的方块中心和拿在手里的球一样」。实现上**不是把球的数字抄一份**：全项目只有
## 一个手持位（玩家的 `hold_offset`），v0.2.56 连"道具覆盖手持位"的入口都删掉了，所以这条用例量
## 的是**两个道具真的落在同一个点**：同一个场景里先拿球、再拿方块，比较相机坐标系里的中心。
##
## 顺序是"先球后方块"，两个原因（都是本轮实测出来的）：
##   ① 1m 的方块**拿在手里时棱角就盖住玩家胶囊体**（手持期间互相豁免碰撞，玩法上无感），
##      但走 `release()` 那条路时豁免一解除，玩家会在当帧被顶出去 **0.30m**（探针 `probe_shove.gd`
##      逐帧记录：x 0 → −0.3009 一帧到位，之后又慢慢到 −0.4098）。方块一旦先被 release，
##      后面所有"按 x=0 算"的瞄准都会偏掉——最初这条用例就是这么红的（球停在 2.4m 外没被拿起来）。
##      球没有这个问题：球心离胶囊轴 0.94m，球的表面离轴还有 0.64m > 胶囊半径 0.3m。
##   ② 顺带把"先放球再放方块"的顺序钉住：两条测量互不干扰，读起来也是"球是基准"。
## 玩法上不受 ① 影响：游戏里左键是 `try_place()`，落点检查（mask 3，含玩家）会先拒绝压在自己
## 身上的落点；`release()` 这个原语目前只有用例在用。
func test_the_held_crate_center_matches_the_held_ball_center() -> void:
	await _setup()
	var cam: Camera3D = _player.get_node("Camera3D")

	# 先把方块挪到射线够不着的地方（它这会儿还没被拿起来，纯粹是让路）
	_crate.global_position = Vector3(0.0, HALF, -14.0)
	await wait_physics_frames(2)
	var ball := _spawn_ball(Vector3(0, 0.5, -2.0))
	await wait_physics_frames(20)
	_aim_at(_player, ball.global_position)
	Input.action_press("grab")
	assert_true(await _wait_until_in_hand(_player, ball), "球应能拿起来")
	await wait_physics_frames(5)
	var ball_center := cam.global_transform.affine_inverse() * ball.global_position
	assert_almost_eq(ball_center.distance_to(_hold_offset(_player)), 0.0, 0.01,
		"球的手持中心应落在玩家的默认手持点上（实测 %s）" % ball_center)

	# 把球放掉、删掉（它落下的位置正好在准星前面，会挡住方块）
	_player.release()
	ball.queue_free()
	await wait_physics_frames(2)

	_crate.global_position = Vector3(0.0, HALF, -2.0)
	await wait_physics_frames(20)
	# 目标可能在侧前方（上一步的 release 有可能把玩家顶偏一点），所以水平朝向也要自己摆——
	# 夹具的 _aim_at() 只管俯角
	var to_crate := _crate.global_position - cam.global_position
	_player.rotation.y = atan2(-to_crate.x, -to_crate.z)
	_aim_at(_player, _crate.global_position)
	_click_again()
	assert_true(await _wait_until_in_hand(_player, _crate), "方块应能拿起来")
	await wait_physics_frames(5)
	var crate_center := cam.global_transform.affine_inverse() * _crate.global_position
	assert_almost_eq(crate_center.distance_to(_hold_offset(_player)), 0.0, 0.01,
		"方块的手持中心应落在玩家的默认手持点上（实测 %s）" % crate_center)
	assert_almost_eq(crate_center.distance_to(ball_center), 0.0, 0.01,
		"方块与球的手持中心必须重合（实测差 %.4f m；球 %s，方块 %s）" % [
			crate_center.distance_to(ball_center), ball_center, crate_center])


## 用户要求「边长是球直径的 0.85 倍」。两个数都从**运行时的实际几何**读：方块读碰撞形状的尺寸 ×
## 形状子节点的缩放（手持缩放的落点），球读场景里 SphereShape3D 的半径 × 2。关系写死在断言里，
## 所以以后谁把球的半径改了而忘了跟方块的 HOLD_SCALE，这条会红。
func test_the_held_crate_edge_is_0_85_of_the_ball_diameter() -> void:
	await _setup()
	await _grab_crate()
	await wait_physics_frames(5)
	var ball: RigidBody3D = BallScene.instantiate()
	var shape := ball.get_node("CollisionShape3D") as CollisionShape3D
	var diameter: float = (shape.shape as SphereShape3D).radius * 2.0 * shape.scale.x
	ball.free()                                  # 只是借它的形状，不进树、马上还回去
	var edge := _crate_visual_size().x
	assert_almost_eq(edge / diameter, 0.85, 0.002,
		"手持方块的边长应是球直径的 0.85 倍（实测 边长 %.4f / 直径 %.4f = %.4f）" % [
			edge, diameter, edge / diameter])
	assert_true(_crate_visual_size().is_equal_approx(Vector3.ONE * edge),
		"手持缩放应是等比的（边长 %.4f，实测 %s）" % [edge, _crate_visual_size()])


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


func test_wall_placement_is_rejected_when_the_crate_would_sink_below_the_floor() -> void:
	# v0.2.49：看墙足够低时，方块的底部会低于地面（比看地时的底部 0 还低）。
	# 以前落点查询形状缩了 4cm，这个容差会让"底部已经扎进地板"的落点通过；
	# 现在用实际尺寸查、并排除支撑面本身，所以必须拒绝（预览也不显示）。
	await _setup()
	_make_block(Vector3(0, 2.0, -3.0), Vector3(4, 4, 0.5))
	await wait_physics_frames(2)
	await _grab_and_pitch(deg_to_rad(-22.5))    # 墙面 z=-2.75、眼高 1.62 → 交点 y≈0.481
	var cam: Camera3D = _player.get_node("Camera3D")
	var ray: RayCast3D = _player.get_node("Camera3D/GrabRay")
	ray.force_raycast_update()
	var hit := ray.get_collision_point()
	var normal := ray.get_collision_normal()
	assert_almost_eq(normal.dot(Vector3.BACK), 1.0, 0.01, "这条用例必须看墙")

	var support := Grabbable.box_basis_of(ray.get_collider() as CollisionObject3D)
	var candidate: Transform3D = _crate.placement_pose(
		hit, normal, cam.global_position, support)
	var bottom := _lowest_corner_y(candidate)
	assert_lt(bottom, -0.001,
		"这个俯角下实际方块底部应低于地面（实测 %.4f）" % bottom)
	assert_false(_player._placement_pose().origin.is_finite(),
		"方块底部低于地面时不该有合法落点")
	assert_false(_preview().visible, "方块底部低于地面时不该显示预览")

	_click_again()
	await wait_physics_frames(1)
	assert_true(_player.is_holding(), "方块底部低于地面时按左键不该放出去")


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
	# 面内朝向（v0.2.48）：坡面是长方体，棱要对齐它的两条面内边
	var axes := _support_face_axes(normal)
	assert_eq(axes.size(), 2, "坡面应该被识别为长方体（两条面内边）")
	assert_almost_eq(_worst_edge_alignment(pose.basis, normal, axes), 1.0, 0.01,
		"方块的棱应平行/垂直于坡面的两条边（实测最小对齐 %.4f）" % _worst_edge_alignment(
			pose.basis, normal, axes))
	# 而且是在四个候选里选转角最小的那个：相对"只贴面"的姿态，绕法线 ≤45°
	var face := Crate.align_face(_crate.global_transform.basis, normal)
	assert_lte(rad_to_deg(face.get_rotation_quaternion().angle_to(
		pose.basis.get_rotation_quaternion())), 45.01,
		"面内转角应取四个候选里最小的（≤45°）")

	_click_again()
	await wait_physics_frames(1)
	assert_almost_eq(_crate.global_position.distance_to(pose.origin), 0.0, 0.06,
		"方块应该落在算好的位姿上（位姿 %s，方块 %s）" % [pose.origin, _crate.global_position])
	assert_almost_eq(_best_face_dot(_crate.global_transform.basis, normal), 1.0, 0.02,
		"放下后那个面仍然贴着坡面")


func test_placing_on_the_floor_aligns_edges_with_the_floor() -> void:
	# v0.2.48：地板是一个大 BoxShape3D（长方体），放置时棱要对齐它的两条面内边。
	# 平地 + 正对镜头时 v0.2.47 的摄像头规则也会给出同样的朝向（几何巧合），所以这条用例
	# 只钉"位姿 / 预览 / 实际放置三者一致 + 棱对齐地板"；真正的分界用例是下面的扭转坡面。
	await _setup()
	await _grab_and_pitch(deg_to_rad(-45.0))
	var ray: RayCast3D = _player.get_node("Camera3D/GrabRay")
	ray.force_raycast_update()
	var hit := ray.get_collision_point()
	var normal := ray.get_collision_normal()
	var axes := _support_face_axes(normal)
	assert_eq(axes.size(), 2, "地板应该被识别为长方体（两条面内边）")

	var pose: Transform3D = _player._placement_pose()
	assert_true(pose.origin.is_finite(), "地板上应该有合法落点")
	assert_almost_eq(_worst_edge_alignment(pose.basis, normal, axes), 1.0, 0.01,
		"放置位姿应让棱平行/垂直于地板的两条边（实测最小对齐 %.4f）" % _worst_edge_alignment(
			pose.basis, normal, axes))

	var preview := _preview()
	assert_true(preview.visible, "落点合法时应显示预览")
	assert_almost_eq(_worst_edge_alignment(preview.box_node().global_transform.basis,
			normal, axes), 1.0, 0.01, "落点预览必须画出同一个面内朝向")

	_click_again()
	await wait_physics_frames(1)
	assert_almost_eq(_worst_edge_alignment(_crate.global_transform.basis, normal, axes),
			1.0, 0.02, "放下后棱仍应平行/垂直于地板（实测最小对齐 %.4f）" % _worst_edge_alignment(
				_crate.global_transform.basis, normal, axes))


func test_placing_on_a_twisted_ramp_aligns_edges_with_the_rectangle() -> void:
	# 扭转坡面是长方体（BoxShape3D）：v0.2.48 起优先把方块的棱对齐到它的两条面内边，
	# 而不是 v0.2.47 的"指向摄像头"。这里同时钉住两件事：棱对上了长方形的边，
	# 且镜头投影方向对不上（否则这条用例就区分不出两条规则）。
	# 坡面放大到 10×1×5，避免方块落到坡边、与地板重叠而放不下。
	await _setup()
	_make_block(Vector3(0, 0.5, -3.0), Vector3(10, 1, 5), Vector3(
		deg_to_rad(20.0), deg_to_rad(30.0), deg_to_rad(15.0)))
	await wait_physics_frames(4)
	await _grab_and_pitch(deg_to_rad(-45.0))

	var ray: RayCast3D = _player.get_node("Camera3D/GrabRay")
	ray.force_raycast_update()
	var hit := ray.get_collision_point()
	var normal := ray.get_collision_normal()
	var planar := _planar_camera_dir(hit, normal)
	var axes := _support_face_axes(normal)
	var pose: Transform3D = _player._placement_pose()
	assert_true(pose.origin.is_finite(), "扭转坡面上应该放得下去")
	assert_almost_eq(_best_face_dot(pose.basis, normal), 1.0, 0.001,
		"贴上去的那个面必须与切面相切")
	assert_eq(axes.size(), 2, "扭转坡面应该被识别为长方体（两条面内边）")
	assert_almost_eq(_worst_edge_alignment(pose.basis, normal, axes), 1.0, 0.01,
		"方块的棱应平行/垂直于坡面的两条边（实测最小对齐 %.4f）" % _worst_edge_alignment(
			pose.basis, normal, axes))
	var camera_dot := _best_in_plane_edge_dot(pose.basis, normal, planar)
	assert_lt(camera_dot, 0.999,
		"长方体支持面应该按它的边放，而不是按摄像头（实测棱·投影 %.4f）" % camera_dot)

	# 这条用例必须真的用到"绕法线再转一次"：相对只贴面的姿态，转角应 >1° 且 ≤45°
	var face := Crate.align_face(_crate.global_transform.basis, normal)
	var yaw := rad_to_deg(face.get_rotation_quaternion().angle_to(
		pose.basis.get_rotation_quaternion()))
	assert_gt(yaw, 1.0, "扭转坡面上应该真的转一点（实测 %.4f°）" % yaw)
	assert_lte(yaw, 45.01, "面内转角应取四个候选里最小的（≤45°，实测 %.4f°）" % yaw)

	_click_again()
	await wait_physics_frames(1)
	assert_almost_eq(_worst_edge_alignment(_crate.global_transform.basis, normal, axes),
			1.0, 0.02, "放下后棱仍应平行/垂直于坡面（实测最小对齐 %.4f）" % _worst_edge_alignment(
				_crate.global_transform.basis, normal, axes))


func test_placing_on_a_sphere_falls_back_to_the_camera_rule() -> void:
	# 支持面不是长方体时（球），v0.2.48 的"棱对齐长方形"不适用，必须回退到 v0.2.47 的
	# "一条棱尽量指向摄像头投影"。这条用例同时钉住 box_basis_of() 对 SphereShape3D 返回零基。
	await _setup()
	var sphere := StaticBody3D.new()
	var sphere_shape := SphereShape3D.new()
	sphere_shape.radius = 2.0
	var shape := CollisionShape3D.new()
	shape.shape = sphere_shape
	sphere.add_child(shape)
	sphere.position = Vector3(0, 1.5, -5.5)
	add_child_autofree(sphere)
	await wait_physics_frames(4)
	await _grab_crate()
	_aim_at(_player, Vector3(0, 1.5, -5.5))
	await wait_physics_frames(2)

	var ray: RayCast3D = _player.get_node("Camera3D/GrabRay")
	ray.force_raycast_update()
	var hit := ray.get_collision_point()
	var normal := ray.get_collision_normal()
	assert_true(_support_face_axes(normal).is_empty(),
		"球不是长方体，box_basis_of() 应返回零基")
	var pose: Transform3D = _player._placement_pose()
	assert_true(pose.origin.is_finite(), "球面上应该放得下去")
	var planar := _planar_camera_dir(hit, normal)
	assert_almost_eq(_best_in_plane_edge_dot(pose.basis, normal, planar), 1.0, 0.01,
		"非长方体支持面应回退到摄像头规则（实测棱·投影 %.4f）" % _best_in_plane_edge_dot(
			pose.basis, normal, planar))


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


## 落点检查通过的位姿**不许再被挪动**（v0.2.63）：预览框画在哪，方块就必须落在哪。
##
## 用户报的原话：「拿着方块在平地上跳，并且视角朝下，然后在特定位置放下，方块就会出现在前面
## 而不是脚下」+「预览框在那儿，方块却落到别处」。根因在 `_detach()`：它对**所有**放下路径都调
## `_clear_of_player()`，而那个判断是"道具中心到胶囊体**轴线**的距离"（球/胶囊的保守外接），
## **看不见竖直方向的间隙**；落点检查却是按真实形状算的。于是"方块正好塞在脚下"这种**合法**
## 位姿会被它判成"在胶囊体里"，挪到"轴线最近点 + 0.82m"：
##   脚高 1.06m（方块顶面 1.04m ⇒ 脚下 2cm 的缝，落点检查**通过**）
##   位姿 (0.000, 0.540, 0.000) → 推送后 (0.000, **1.353**, −0.820)，位移 **1.155m**
##   y=1.353 = 脚高 + 0.3（胶囊体下半球球心）；方向是世界 −z——低头到 −90° 时"相机水平前方"
##   退化成零，兜底退到世界 FORWARD，跟玩家朝哪看都没关系
## 实机就是：预览框在脚下，方块却出现在**胸口前方、悬空**，然后掉到地上。
## 修法：放置路径不再调 `_clear_of_player()`（位姿已经过真实形状检查），只有 `release()` 还调。
##
## 这里直接喂 `_detach()` 那个**合法**位姿（不经过鼠标：走鼠标时落点由 _placement_pose() 算，
## 而这台机器上"正好塞在脚下 2cm"那个窗口只存在于跳跃弧线的一两帧里，做不成确定性用例）。
func test_a_validated_placement_pose_is_not_nudged() -> void:
	await _setup()
	await _grab_and_pitch(deg_to_rad(-90.0))
	# 正下方、方块顶面 1.04m 对脚高 1.06m 的**合法**落点
	var pose := Transform3D(Basis(), Vector3(0.0, 0.54, 0.0))
	_player.global_position = Vector3(0.0, 1.06, 0.0)
	_player.velocity = Vector3.ZERO
	_player._detach(pose, Vector3.ZERO)

	var off := _crate.global_position.distance_to(pose.origin)
	assert_almost_eq(off, 0.0, 0.001, "合法位姿必须原样使用（实测偏 %.3fm）" % off)
	assert_lt(Vector2(_crate.global_position.x, _crate.global_position.z).length(), 0.001,
		"方块应落在脚下，不该被推到前面（实测 x=%.3f z=%.3f）" % [
			_crate.global_position.x, _crate.global_position.z])
	assert_almost_eq(_crate.global_position.y, 0.54, 0.001,
		"方块不该被抬到胸口高度（实测 y=%.3f）" % _crate.global_position.y)


# --- 落点预览（线框方块，含朝向）------------------------------------------------

func _preview() -> PlacementPreview:
	return _player.get_node("PlacementPreview") as PlacementPreview


## 预览框每**渲染帧**都由 player_controller._process 直接摆位，绝不能交给引擎的物理插值：
## 插值开启时渲染用的是"上一次显示时的姿态 → 这一次的姿态"的插值结果，而隐藏期间姿态没被更新，
## 于是隐藏一段时间后第一次显示的那一帧画的是**上一次显示时的旧姿态**。实测（探针：先把预览摆到
## (50,50,50)/绕 Y 40°，隐藏 30 帧后再摆到 (-3.5,2,-1)/0°）：alpha=0，渲染姿态仍是
## 旧姿态 —— 原点差 88.132m、朝向差 40.000°，下一帧才往正确姿态走。实机表现就是
## 「拿着方块看拴球横臂，特定角度方框闪一帧、角度完全不对，下一帧消失」。相机、手持物、
## 绳子都因为同一个原因关掉了插值，预览是漏掉的那一个。
func test_the_preview_is_not_physics_interpolated() -> void:
	await _setup()
	var preview := _preview()
	assert_false(preview.is_physics_interpolated(),
		"预览框由 _process 每渲染帧摆位，必须关掉物理插值（否则第一帧画的是旧姿态）")
	assert_false(preview.box_node().is_physics_interpolated(),
		"线框方块要继承 OFF，否则闪的就是它")
	assert_false(preview.sphere_node().is_physics_interpolated(),
		"线框球同理（球的预览之前也会迟一帧）")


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
	# 手里是缩小过的（0.51×），但预览画的是**放下后的真实尺寸**——预览的意义就是"松手会变成这样"
	assert_lt(_crate_visual_size().x, _crate_size().x - 0.1,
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
