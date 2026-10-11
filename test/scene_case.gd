extends GutTest

## 场景/单元用例的公共搭建代码（基类）。
##
## GUT 只收集文件名以 test_ 开头的脚本（addons/gut/gut.gd 里的 _file_prefix = 'test_'），
## 所以本文件不会被当成用例跑。子类写法：
##     extends "res://test/scene_case.gd"
##
## 约定：`_spawn_player` / `_spawn_ball` 会把生成出来的节点记到 `_player` / `_ball`，
## 方便大多数只有一个玩家/一个球的用例直接引用。

const PlayerScene := preload("res://scenes/player.tscn")
const BallScene := preload("res://scenes/ball.tscn")
const ChamberScene := preload("res://scenes/levels/chamber_01.tscn")
const ChamberScript := preload("res://scripts/chamber_01.gd")

var _player: CharacterBody3D
var _ball: RigidBody3D


## 测试里的地板/方块要和关卡的白盒表面同材质：弹性由表面提供（球自身恢复系数是 0），
## 不铺这层材质的话用例中的球会比游戏里更不弹，量出来的落地/静止行为就与关卡不一致。
## pos 是方块中心，rot 是欧拉角（斜面类用例用）。
##
## **先设 position 再 add_child**：反过来的话，方块会以 (0,0,0) 的身份进物理世界一帧——
## 玩家正站在原点附近时就等于被一块大方块嵌进身体里，穿透恢复会把他顶出去。实测：
## 加一堵 4×4×1 的墙（中心 (0,2,-1.1)）会把站在原点的玩家沿 +z 顶退 **0.80m**，
## 于是射线打到的位置全变了（v0.2.39 排查一条用例时踩到，见 probe_push.gd）。
func _make_block(pos: Vector3, size: Vector3, rot := Vector3.ZERO) -> void:
	var block := StaticBody3D.new()
	block.physics_material_override = ChamberScript.terrain_physics_material()
	block.position = pos
	block.rotation = rot
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	block.add_child(shape)
	add_child_autofree(block)


## 默认地面：顶面 y=0
func _make_floor(size := Vector3(20, 1, 20)) -> void:
	_make_block(Vector3(0, -0.5, 0), size)


func _spawn_player(pos := Vector3.ZERO) -> CharacterBody3D:
	_player = PlayerScene.instantiate()
	add_child_autofree(_player)
	_player.global_position = pos
	return _player


func _spawn_ball(pos := Vector3.ZERO) -> RigidBody3D:
	_ball = BallScene.instantiate()
	add_child_autofree(_ball)
	_ball.global_position = pos
	return _ball


## 生成关卡；它的 Player / Ball 是场景里摆好的节点
func _spawn_chamber() -> Node3D:
	var chamber := ChamberScene.instantiate()
	add_child_autofree(chamber)
	return chamber


## 生成关卡并把它的玩家/球登记到 _player/_ball（用例里的端到端场景）
func _spawn_chamber_with_player() -> Node3D:
	var chamber := _spawn_chamber()
	_player = chamber.get_node("Player")
	_ball = chamber.get_node("Ball")
	return chamber


func _ball_radius(ball: RigidBody3D) -> float:
	return (ball.get_node("CollisionShape3D").shape as SphereShape3D).radius


func _player_radius(player: CharacterBody3D) -> float:
	return (player.get_node("CollisionShape3D").shape as CapsuleShape3D).radius


func _camera_local(player: CharacterBody3D, world_pos: Vector3) -> Vector3:
	return player.get_node("Camera3D").global_transform.affine_inverse() * world_pos


func _hold_offset(player: CharacterBody3D) -> Vector3:
	return player.get("hold_offset")


func _max(values: Array[float]) -> float:
	var m := -INF
	for v in values:
		m = maxf(m, v)
	return m


## 让相机的**俯角**对准目标（水平朝向由 `rotation.y` 决定——放在原点的目标都在正前方，
## 所以绝大多数用例只设俯角就够；**目标偏在侧面的用例必须自己先摆 `rotation.y`**，
## 否则射线会从目标旁边打过去、看着像「抓取失败」。v0.2.40 写方块用例时踩过一次）
func _aim_at(player: CharacterBody3D, target: Vector3) -> void:
	var cam: Camera3D = player.get_node("Camera3D")
	var to_target := target - cam.global_position
	# 俯角由脚本掌管（相机每渲染帧会被重摆），所以要通过 set_view_pitch 改
	player.set_view_pitch(atan2(to_target.y, -to_target.z))


## 按住前进若干帧（推动类用例的公共动作）
func _walk_forward(frames := 60) -> void:
	Input.action_press("move_forward")
	await wait_physics_frames(frames)
	Input.action_release("move_forward")


## 道具是"以固定速度跟向手持点"的，不再瞬移，所以不能只等固定帧数——等到位为止。
## 目标偏移优先用道具自己的（Grabbable.hold_offset 会覆盖玩家的默认值，方块就是这种情况；
## 球是 Vector3.INF = 用玩家的默认值）。判断的是"相机坐标系里的偏差 < 5mm"。
func _wait_until_in_hand(player: CharacterBody3D, body: RigidBody3D, max_frames := 240) -> bool:
	var offset: Vector3 = body.get("hold_offset")
	if not offset.is_finite():
		offset = _hold_offset(player)
	for i in max_frames:
		if player.is_holding() and _camera_local(player, body.global_position).distance_to(
				offset) < 0.005:
			return true
		await wait_physics_frames(1)
	return false
