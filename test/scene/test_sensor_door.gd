extends "res://test/scene_case.gd"

## 单侧感应滑门（v0.2.67）：不透明门板嵌在墙里，左右平移打开，开到头整块滑进旁边墙段。
## 这些用例钉住四件事：
##   ① 门板是**不透明**的实心碰撞体（挡人、挡道具），尺寸与门洞一致；
##   ② 感应是**单侧**的：正面（局部 +Z）来人会开，背面来人不开；
##   ③ 门板确实滑到墙里（关卡里用轴对齐包围盒证明整块门板落在南侧墙段内部）；
##   ④ 门不会夹住站在门洞里的人（安全区），也不会因为门板滑过而把人卡住。

const CrateScene := preload("res://scenes/crate.tscn")


func _make_door(pos := Vector3.ZERO) -> SensorDoor:
	var door := SensorDoor.new()
	# 先设位置再进树：和压力板用例一样，别让 Area 在原点先记错一帧
	door.position = pos
	add_child_autofree(door)
	return door


## 先设位置再 add_child：门就在原点，反过来的话 Area 会先看到"玩家在原点"一帧。
func _spawn_player_at(pos: Vector3) -> CharacterBody3D:
	var player := PlayerScene.instantiate() as CharacterBody3D
	player.position = pos
	add_child_autofree(player)
	_player = player
	return player


func _panel(door: SensorDoor) -> StaticBody3D:
	return door.get_node("Panel") as StaticBody3D


func _mesh(door: SensorDoor) -> MeshInstance3D:
	return _panel(door).get_node("Mesh") as MeshInstance3D


func _panel_collision(door: SensorDoor) -> CollisionShape3D:
	return _panel(door).get_node("CollisionShape3D") as CollisionShape3D


func _area(door: SensorDoor, name: String) -> Area3D:
	return door.get_node(name) as Area3D


func _area_box(area: Area3D) -> BoxShape3D:
	var collision := area.get_node("CollisionShape3D") as CollisionShape3D
	return collision.shape as BoxShape3D


## 把一个带 BoxShape3D 的碰撞体换算成世界轴对齐包围盒（门是转了 -90° 的，
## 直接读 position/size 会把 x/z 弄反）。`body` 下必须有名为 CollisionShape3D 的子节点。
func _body_aabb(body: Node3D) -> AABB:
	var collision := body.get_node("CollisionShape3D") as CollisionShape3D
	var shape := collision.shape as BoxShape3D
	var half := shape.size * 0.5
	var basis := collision.global_transform.basis
	var extent := Vector3(
		absf(basis.x.x) * half.x + absf(basis.y.x) * half.y + absf(basis.z.x) * half.z,
		absf(basis.x.y) * half.x + absf(basis.y.y) * half.y + absf(basis.z.y) * half.z,
		absf(basis.x.z) * half.x + absf(basis.y.z) * half.y + absf(basis.z.z) * half.z)
	return AABB(collision.global_position - extent, extent * 2.0)


func _aabb_inside(inner: AABB, outer: AABB, tolerance := 0.001) -> bool:
	if inner.position.x < outer.position.x - tolerance:
		return false
	if inner.position.y < outer.position.y - tolerance:
		return false
	if inner.position.z < outer.position.z - tolerance:
		return false
	if inner.end.x > outer.end.x + tolerance:
		return false
	if inner.end.y > outer.end.y + tolerance:
		return false
	if inner.end.z > outer.end.z + tolerance:
		return false
	return true


## ① 不透明 + 实心：门板尺寸就是门洞尺寸，材质 alpha=1 且没有开透明通道；
## 碰撞层是 1（地形），挡玩家（mask 3 含 1）也挡道具。
func test_the_door_is_an_opaque_solid_panel_of_the_doorway_size() -> void:
	var door := _make_door()
	await wait_physics_frames(1)

	var box := _mesh(door).mesh as BoxMesh
	assert_almost_eq(box.size.x, SensorDoor.DOOR_WIDTH, 0.001, "门宽应等于门洞宽")
	assert_almost_eq(box.size.y, SensorDoor.DOOR_HEIGHT, 0.001, "门高应等于门洞高")
	assert_almost_eq(box.size.z, SensorDoor.DOOR_THICKNESS, 0.001, "门板厚度应是 DOOR_THICKNESS")
	assert_gt(box.size.y, 1.8, "门洞要高于玩家胶囊 1.8m，走过去不碰头")
	assert_lt(box.size.z, box.size.x, "门板应是薄板，不是方块")

	var material := box.material as StandardMaterial3D
	assert_not_null(material, "门板应有材质")
	if material == null:
		return
	assert_almost_eq(material.albedo_color.a, 1.0, 0.001, "门必须不透明（alpha = 1）")
	assert_eq(material.transparency, BaseMaterial3D.TRANSPARENCY_DISABLED,
		"不能开任何透明通道")
	assert_false(material.albedo_color.is_equal_approx(Color.WHITE), "门应有自己的颜色")

	var collision := _panel_collision(door)
	var shape := collision.shape as BoxShape3D
	assert_almost_eq(shape.size.x, box.size.x, 0.001, "碰撞体应与视觉同宽")
	assert_almost_eq(shape.size.y, box.size.y, 0.001, "碰撞体应与视觉同高")
	assert_almost_eq(shape.size.z, box.size.z, 0.001, "碰撞体应与视觉同厚")
	assert_eq(_panel(door).collision_layer, 1, "门板应在地形层 1（玩家/道具会撞到它）")
	assert_almost_eq((_panel(door).physics_material_override as PhysicsMaterial).bounce,
		ChamberScript.TERRAIN_BOUNCE, 0.001, "门面的弹性应与白盒表面一致")


## ② 单侧感应的几何：正面感应盒的背面就在门洞平面 z=0，一点不往背面延伸；
## 安全区则是对称薄片（只在门开着时用来防夹）。
func test_the_approach_sensor_only_covers_the_front_side() -> void:
	var door := _make_door()
	await wait_physics_frames(1)

	var approach := _area(door, "Approach")
	assert_not_null(approach, "应有正面感应区")
	var approach_box := _area_box(approach)
	assert_almost_eq(approach_box.size.x, SensorDoor.DOOR_WIDTH, 0.001)
	assert_almost_eq(approach_box.size.y, SensorDoor.SENSE_HEIGHT, 0.001)
	assert_almost_eq(approach_box.size.z, SensorDoor.SENSE_REACH, 0.001)
	# 盒心在 +Z 半程 → 背面贴 z=0，正面到 z=+SENSE_REACH
	assert_almost_eq(approach.position.z - approach_box.size.z * 0.5, 0.0, 0.001,
		"正面感应区的背面必须正好在门洞平面（往背面延伸就会从后面开门）")
	assert_almost_eq(approach.position.z + approach_box.size.z * 0.5, SensorDoor.SENSE_REACH, 0.001)
	assert_eq(approach.collision_layer, 0, "感应区不能被射线/别的 Area 查到")
	assert_eq(approach.collision_mask, SensorDoor.SENSED_LAYERS)
	assert_eq(approach.collision_mask & 1, 0, "不能扫地形层 1")
	assert_eq(approach.collision_mask & 2, 2, "应检测道具层 2")
	assert_eq(approach.collision_mask & 4, 4, "应检测玩家层 4")
	assert_false(approach.monitorable, "感应区只监听，不对外提供信息")

	var safety := _area(door, "Safety")
	assert_not_null(safety, "应有门洞安全区")
	var safety_box := _area_box(safety)
	assert_almost_eq(safety_box.size.z, SensorDoor.DOOR_THICKNESS + SensorDoor.SAFETY_MARGIN * 2.0,
		0.001, "安全区 = 门板厚 + 两侧余量")
	assert_almost_eq(safety.position.z, 0.0, 0.001, "安全区应以门洞平面对称")
	assert_eq(safety.collision_mask, SensorDoor.SENSED_LAYERS)


func test_it_stays_closed_with_nothing_near_it() -> void:
	_make_floor()
	var door := _make_door()
	await wait_physics_frames(30)
	assert_false(door.is_open(), "附近没人时应保持关闭")
	assert_almost_eq(door.current_offset(), 0.0, 0.001)
	assert_almost_eq(_panel(door).position.x, 0.0, 0.001, "关闭时门板在门洞里")


func test_a_player_in_front_opens_it_and_the_panel_slides_sideways() -> void:
	_make_floor()
	var door := _make_door()
	_spawn_player_at(Vector3(0, 1.0, 1.2))
	await wait_physics_frames(60)

	assert_true(door.is_open(), "正面 1.2m 处的玩家应让门打开")
	assert_almost_eq(door.current_offset(), SensorDoor.OPEN_TRAVEL, 0.001,
		"应滑到 OPEN_TRAVEL（实测 %.3f）" % door.current_offset())
	assert_almost_eq(_panel(door).position.x, SensorDoor.OPEN_TRAVEL, 0.001,
		"门板应沿局部 +X 平移")
	assert_almost_eq(_panel(door).position.y, 0.0, 0.001, "开门不应上下移动门板")
	assert_almost_eq(_panel(door).position.z, 0.0, 0.001, "开门不应前后移动门板")


func test_it_closes_when_the_player_leaves() -> void:
	_make_floor()
	var door := _make_door()
	var player := _spawn_player_at(Vector3(0, 1.0, 1.2))
	await wait_physics_frames(40)
	assert_true(door.is_open(), "先确认门已经打开")

	player.global_position = Vector3(0, 0.2, 6.0)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(40)

	assert_false(door.is_open(), "玩家走远后应关闭")
	assert_almost_eq(door.current_offset(), 0.0, 0.001)
	assert_almost_eq(_panel(door).position.x, 0.0, 0.001)


## 单侧的核心：人站在背面（局部 z<0）时，门板保持关闭。
func test_a_player_behind_the_door_does_not_open_it() -> void:
	_make_floor()
	var door := _make_door()
	_spawn_player_at(Vector3(0, 1.0, -1.2))
	await wait_physics_frames(60)

	assert_false(door.is_open(), "背面的人不应让门打开（单侧感应）")
	assert_almost_eq(door.current_offset(), 0.0, 0.001)
	assert_almost_eq(_panel(door).position.x, 0.0, 0.001)


## 道具也算"有人"：方块停在正面范围里时门保持打开（压力板同一套层）。
func test_a_crate_in_front_holds_it_open() -> void:
	_make_floor()
	var door := _make_door()
	var crate := CrateScene.instantiate() as RigidBody3D
	crate.position = Vector3(0, 0.5, 1.2)
	add_child_autofree(crate)
	await wait_physics_frames(60)

	assert_true(door.is_open(), "正面范围里的方块应让门打开")
	assert_almost_eq(door.current_offset(), SensorDoor.OPEN_TRAVEL, 0.001)


## 状态翻转只发一次，不是每帧广播。
func test_it_only_emits_open_changed_when_the_state_flips() -> void:
	_make_floor()
	var door := _make_door()
	var events: Array[bool] = []
	door.open_changed.connect(func(opened: bool) -> void: events.append(opened))
	var player := _spawn_player_at(Vector3(0, 1.0, 1.2))

	await wait_physics_frames(30)
	assert_eq(events, [true] as Array[bool], "开门应只发一次 true")
	await wait_physics_frames(20)
	assert_eq(events, [true] as Array[bool], "一直站着不应重复发信号")

	player.global_position = Vector3(0, 0.2, 6.0)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(10)
	assert_eq(events, [true, false] as Array[bool], "关门应只发一次 false")


## 门板是实心的：从背面走过去会被关着的门挡住；同时它不会开门（再次验证单侧）。
func test_the_closed_panel_blocks_the_player_from_the_back_side() -> void:
	_make_floor()
	var door := _make_door()
	var player := _spawn_player_at(Vector3(0, 0.2, -2.0))
	await wait_physics_frames(20)

	Input.action_press("move_back")
	await wait_physics_frames(60)
	Input.action_release("move_back")

	assert_false(door.is_open(), "从背面撞门不应把门撞开")
	assert_lt(player.global_position.z, -0.3,
		"关着的门应挡住玩家（被穿过的话会到 z>0，实测 %.3f）" % player.global_position.z)
	assert_gt(player.global_position.z, -0.5, "玩家应停在门板外侧而不是穿进去")


## 从正面走过去：门先开、人穿过去、人在背面后门自动关上；全程不卡住。
func test_the_player_walks_through_and_the_door_closes_behind() -> void:
	_make_floor()
	var door := _make_door()
	var player := _spawn_player_at(Vector3(0, 0.2, 2.3))
	await wait_physics_frames(20)

	Input.action_press("move_forward")
	await wait_physics_frames(120)
	Input.action_release("move_forward")

	assert_lt(player.global_position.z, -1.0,
		"玩家应穿过门洞走到背面（实测 %.3f）" % player.global_position.z)
	assert_false(door.is_open(), "人过去之后门应自动关闭")
	assert_almost_eq(door.current_offset(), 0.0, 0.001)


## 安全区：门开着时，人站在门洞里（背面 0.35m、已经不在正面感应范围内）门不许关；
## 人离开门洞后才关。没有安全区的话这一帧就会夹住玩家。
func test_the_door_does_not_close_on_someone_in_the_doorway() -> void:
	_make_floor()
	var door := _make_door()
	var player := _spawn_player_at(Vector3(0, 1.0, 1.2))
	await wait_physics_frames(40)
	assert_true(door.is_open(), "先让门打开")

	player.global_position = Vector3(0, 0.2, -0.35)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(40)
	assert_true(door.is_open(), "人站在门洞里（背面）时门应保持打开，不能夹人")
	assert_almost_eq(door.current_offset(), SensorDoor.OPEN_TRAVEL, 0.001)

	player.global_position = Vector3(0, 0.2, -2.0)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(40)
	assert_false(door.is_open(), "人离开门洞后门应关闭")


## 关卡集成①：东侧隔断墙中间确实有一个 1.2m 宽、2.0m 高的门洞；门板关闭时正好填满它，
## 感应正面朝西（房间内）。
func test_the_level_has_a_doorway_in_the_east_partition() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(3)

	var door := chamber.get_node_or_null("SensorDoor") as SensorDoor
	assert_not_null(door, "关卡里应有 SensorDoor 节点")
	var north := chamber.get_node_or_null("DoorWall_North") as StaticBody3D
	var south := chamber.get_node_or_null("DoorWall_South") as StaticBody3D
	var lintel := chamber.get_node_or_null("DoorWall_Lintel") as StaticBody3D
	assert_not_null(north, "门洞北侧应有墙段")
	assert_not_null(south, "门洞南侧应有墙段")
	assert_not_null(lintel, "门洞上方应有门楣")
	if door == null or north == null or south == null or lintel == null:
		return

	var north_aabb := _body_aabb(north)
	var south_aabb := _body_aabb(south)
	var lintel_aabb := _body_aabb(lintel)
	assert_almost_eq(south_aabb.position.z - north_aabb.end.z, SensorDoor.DOOR_WIDTH, 0.001,
		"两段墙之间应留出门洞宽度")
	assert_almost_eq(lintel_aabb.position.y, SensorDoor.DOOR_HEIGHT, 0.001,
		"门楣下沿应正好在门洞高度")
	assert_almost_eq(lintel_aabb.size.z, SensorDoor.DOOR_WIDTH, 0.001, "门楣应盖住门洞宽度")

	var panel_aabb := _body_aabb(_panel(door))
	assert_almost_eq(panel_aabb.position.z, north_aabb.end.z, 0.001, "关闭的门板应填满门洞北边")
	assert_almost_eq(panel_aabb.end.z, south_aabb.position.z, 0.001, "关闭的门板应填满门洞南边")
	assert_gt(panel_aabb.position.x, north_aabb.position.x, "门板应嵌在墙厚里，不凸出墙面")
	assert_lt(panel_aabb.end.x, north_aabb.end.x, "门板应嵌在墙厚里，不凸出另一面")

	# 局部 +Z（感应正面）在世界里应指向 −X（房间一侧，西）
	var front := door.global_transform.basis.z
	assert_lt(front.x, -0.99, "感应正面应朝西（房间内）")
	assert_lt(absf(front.y), 0.01)
	assert_lt(absf(front.z), 0.01)


## 关卡集成②：从房间一侧（西）站到门前 → 门开，整块门板（含碰撞体）都落在南侧墙段内部，
## 也就是"嵌进墙里"；随后从东侧窄道靠近时门保持关闭。
func test_opening_the_level_door_slides_it_fully_inside_the_wall() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(3)
	var door := chamber.get_node_or_null("SensorDoor") as SensorDoor
	var south := chamber.get_node_or_null("DoorWall_South") as StaticBody3D
	assert_not_null(door)
	assert_not_null(south)
	if door == null or south == null:
		return

	# 房间一侧、门洞正前方 1.2m（门局部 +Z 朝西）
	_player.global_position = door.global_position + Vector3(-1.2, 0.2, 0.0)
	_player.velocity = Vector3.ZERO
	await wait_physics_frames(40)
	assert_true(door.is_open(), "从房间一侧靠近时门应打开")
	assert_almost_eq(door.current_offset(), SensorDoor.OPEN_TRAVEL, 0.001)

	var panel_aabb := _body_aabb(_panel(door))
	var south_aabb := _body_aabb(south)
	assert_true(_aabb_inside(panel_aabb, south_aabb),
		"打开后整块门板应落在南侧墙段内部（门板 %s / 墙 %s）" % [panel_aabb, south_aabb])
	assert_gt(panel_aabb.position.z, south_aabb.position.z,
		"门板北沿应已让开原来的门洞")

	# 东侧窄道：单侧感应不认这一侧，门已在关闭后保持关闭
	_player.global_position = door.global_position + Vector3(1.2, 0.2, 0.0)
	_player.velocity = Vector3.ZERO
	await wait_physics_frames(40)
	assert_false(door.is_open(), "从东侧窄道靠近不应开门（单侧感应）")
	assert_almost_eq(door.current_offset(), 0.0, 0.001)


## 关卡集成③：从东侧窄道往西走会被关着的门挡住，不会穿墙/穿门。
func test_the_closed_level_door_blocks_the_corridor_side() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(3)
	var door := chamber.get_node_or_null("SensorDoor") as SensorDoor
	assert_not_null(door)
	if door == null:
		return

	_player.global_position = door.global_position + Vector3(1.0, 0.2, 0.0)
	_player.velocity = Vector3.ZERO
	await wait_physics_frames(20)
	Input.action_press("move_left")
	await wait_physics_frames(60)
	Input.action_release("move_left")

	assert_false(door.is_open(), "从东侧推门不应把它打开")
	assert_gt(_player.global_position.x, 8.45,
		"玩家应停在关着的门东侧（实测 x=%.3f）" % _player.global_position.x)


## 关卡集成④：从房间里**实际走过**门洞（不是只传送到门前），门要开、人要过去、门在背后关上。
## 这条挡的是"门前有坡道/台阶把玩家头顶到门楣"这类关卡几何问题——v0.2.67 写用例时，
## 东侧坡道的东端正好在门前，玩家站在坡道上（脚高 0.77m）头顶 2.57m > 门洞 2.0m，被门楣卡住。
func test_the_player_can_walk_through_the_level_door() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(3)
	var door := chamber.get_node_or_null("SensorDoor") as SensorDoor
	assert_not_null(door)
	if door == null:
		return

	_player.global_position = door.global_position + Vector3(-1.2, 0.2, 0.0)
	_player.velocity = Vector3.ZERO
	await wait_physics_frames(10)
	Input.action_press("move_right")
	await wait_physics_frames(120)
	Input.action_release("move_right")

	assert_gt(_player.global_position.x, 8.5,
		"玩家应穿过门洞进入东侧窄道（实测 x=%.3f，被门楣/门板挡住会停在 7.7 左右）"
		% _player.global_position.x)
	assert_false(door.is_open(), "玩家过去之后门应自动关闭")
	assert_almost_eq(door.current_offset(), 0.0, 0.001)
