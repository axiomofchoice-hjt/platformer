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
func _make_floor(size := Vector3(20, 1, 20)) -> void:
	var floor_body := StaticBody3D.new()
	floor_body.physics_material_override = ChamberScript.terrain_physics_material()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	floor_body.add_child(shape)
	add_child_autofree(floor_body)
	floor_body.position = Vector3(0, -0.5, 0)  # 顶面 y=0


func _make_block(pos: Vector3, size: Vector3) -> void:
	var block := StaticBody3D.new()
	block.physics_material_override = ChamberScript.terrain_physics_material()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	block.add_child(shape)
	add_child_autofree(block)
	block.position = pos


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


## 让相机（以及挂在它下面的抓取射线）指向目标
func _aim_at(player: CharacterBody3D, target: Vector3) -> void:
	var cam: Camera3D = player.get_node("Camera3D")
	var to_target := target - cam.global_position
	# 俯角由脚本掌管（相机每渲染帧会被重摆），所以要通过 set_view_pitch 改
	player.set_view_pitch(atan2(to_target.y, -to_target.z))


## 球是"以固定速度跟向手持点"的，不再瞬移，所以不能只等固定帧数——等到位为止
func _wait_until_in_hand(player: CharacterBody3D, ball: RigidBody3D, max_frames := 240) -> bool:
	for i in max_frames:
		if player.is_holding() and _camera_local(player, ball.global_position).distance_to(
				_hold_offset(player)) < 0.005:
			return true
		await wait_physics_frames(1)
	return false
