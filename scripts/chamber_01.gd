extends Node3D

## 白盒试炼场。场景文件里只放玩家、球、方块、环境光和太阳，其余几何体全部在这里用代码生成。
##
## 开发期观测（F3 读数 / F5 刚体记录 / F12 截图）在 scripts/dev_tools.gd，不在这里；
## 本脚本在 _ready 里创建它、在 _unhandled_input 里分发按键。
## 起因：用户报"绿块上的方块能被推动/转动"，但脚本化场景（21 组）都量不出推力——只能用实机数据。
## v0.2.21 删掉了排查"深色残影"期间临时加的 F1~F4（灯光投影开关 / 球隐藏 / 5 秒诊断记录 /
## 自发光档位轮换）：结论早已定案（见 CHANGELOG v0.2.16），而"球在画面里到底在哪"现在由
## test_ball_grab.gd 的精确轮廓用例在无头环境里自动算，不再需要实机记录。需要时从 git 历史取回。

const WHITE := Color(0.949, 0.949, 0.949)
const ORANGE := Color(1.0, 0.596, 0.0)
const BLUE := Color(0.13, 0.588, 0.953)
const GLASS := Color(0.6, 0.9, 1.0, 0.15)
const GREEN := Color(0.298, 0.686, 0.314)

const FLOOR_THICKNESS := 0.5
## 露天平地的大小（v0.2.68）：原白盒房间 20×20，改成 60×60；四边不再放任何碰撞墙。
## 用户先要求"房间改成平地"，随后要求"去掉隐形墙，扩大地面"。
const GROUND_SIZE := 60.0
const GROUND_HALF := GROUND_SIZE * 0.5
## 掉出场地后的复位高度（v0.2.68 去掉隐形墙后）：地面只有 60×60，走出边缘会一直下落。
## 掉到 y < -10 就把玩家送回出生点；不判失败、不弹失败层，免得"走出边缘"变成永久卡死。
const FALL_RESET_Y := -10.0

## 白盒表面（地板/墙/平台/柱子/玻璃）的恢复系数，也就是球撞这些面时的弹性。
##
## Godot 的恢复系数是"碰撞双方**相加**再夹到 1"（实测：刚体 0.4 ⊕ 方块 0.3 → 0.70；
## 取最大值的规则会得到 0.40）。所以弹性统一放在**表面**上、刚体自身留 0：
##   球撞白盒 = 0.0 + 0.5 = 0.5，球撞弹跳方块 = 0.0 + 0.95 = 0.95。
## v0.2.29 之前球自己写着 bounce = 0.5，与弹跳方块的 0.95 相加 = 1.45 → 夹成 1.0 完全弹性，
## 球落到绿色方块上永远弹个不停（GDD 写的"逐次衰减并最终静止"不成立）。
const TERRAIN_BOUNCE := 0.5

## 4 盏天花板角落点光（v0.2.67 及之前的主力照明）。
##
## v0.2.68 起关卡改成露天平地、主光换成场景里的那盏太阳，这批点光**默认不再生成**；
## 但位置数据与 `_build_lights()` 都原样保留（用例会手动调用它，证明 4 盏灯仍建得出来）。
## 要回到旧照明，把 `INTERIOR_LIGHTS_ENABLED` 改成 true 即可。
const LIGHT_CORNERS: Array[Vector3] = [
	Vector3(-6.5, 6.8, -6.5),
	Vector3(6.5, 6.8, -6.5),
	Vector3(-6.5, 6.8, 6.5),
	Vector3(6.5, 6.8, 6.5),
]

## 默认照明模式（v0.2.68）：false = 露天平地，靠场景里的太阳（+ 0.3 的白色环境光）；
## true = 回到 v0.2.67 的 4 盏天花板角落点光。用户明确要求"原来的光源逻辑不要删"，
## 所以 `LIGHT_CORNERS` / `_build_lights()` 都留着，只由这个开关决定默认跑哪一套。
const INTERIOR_LIGHTS_ENABLED := false

## 拴在方块上的球（v0.2.35）：球是"不能拿"的那种（ball.gd 的 grabbable = false），
## 用一根**只能拉不能推的绳子**（v0.2.37）拴在横臂末端。见 scripts/tether_ball.gd 的实测刻度。
const TETHER_BALL_SCENE := preload("res://scenes/tether_ball.tscn")

## 压力板（v0.2.66）：放在出生点正前方 1.4m、玩家去捡球/方块时必经的位置。
## 它没有物理碰撞，不会挡路，也不接任何机关——踩上去只是变绿 + 压低。
const PRESSURE_PLATE_POSITION := Vector3(-8.0, 0.0, -1.4)

## 单侧感应滑门（v0.2.67）：在东侧那面蓝色隔断墙上开一个 1.2×2.0m 的门洞，门板往南滑进墙段。
## 门根节点在门槛中心，局部 +Z（感应正面）朝西——也就是从场地内侧走过去才开门，从东侧
## 回来时不会开（单侧）。门洞两侧的墙段与门楣由 `_build_sensor_door()` 补出来。
const SENSOR_DOOR_POSITION := Vector3(8.2, 0.0, -3.0)
const SENSOR_DOOR_ROTATION_Y := -PI / 2.0
## 原来那面整块隔断墙的尺寸（中心 (8.2, 1.25, -3)、长 5m、高 2.5m、厚 0.4m）。
## 现在按门洞把它拆成北段 + 南段 + 门楣三段。
const DOOR_WALL_THICKNESS := 0.4
const DOOR_WALL_HEIGHT := 2.5
const DOOR_WALL_LENGTH := 5.0

## 钩索的固定悬挂点（v0.2.74）：5 个可见的环，挂在内容区（±8m）上方 7.5~9m。
## 摊开摆而不是排在一条线上，是为了让「取视角方向夹角最小的」这条规则有得选：站在出生点
## 抬头，有 3 个在 `player_controller.GRAPPLE_RANGE = 14m` 以内，而且在画面里是散开的
## （不是一前一后叠在同一个方向上）。
##
## 位置说明（-Z = 北、+X = 东，与关卡里其他注释一致）：
##   ① (-8, 8, -3)     出生点上方偏北——离出生点最近的那个（7.51m）
##   ② (0, 9, 0)       场地正中，最高的一个——从任何方向走两步都够得着
##   ③ (6, 8, 3)       东侧橙色平台（中心 (4,1,0)）上方
##   ④ (-3.5, 7.5, -7) 北侧弹跳方块（中心 (0,-6)）与两根蓝柱之间——出生点朝北时选中的是它
##   ⑤ (8, 7.5, 6)     东南弹跳方块（中心 (7.5,6)）上方
## 站在出生点（落地后绳扣在 (-8, 0.9, -0.55)）到它们的距离是
## **7.51 / 11.40 / 16.09 / 10.27 / 18.51m**（按上面顺序）：①②④ 够得着，③⑤ 要往东/
## 东南走一两米才进 14m 的范围（用例钉住"开局正好 3 个"与这 5 个位置）。
const GRAPPLE_ANCHOR_POSITIONS: Array[Vector3] = [
	Vector3(-8.0, 8.0, -3.0),
	Vector3(0.0, 9.0, 0.0),
	Vector3(6.0, 8.0, 3.0),
	Vector3(-3.5, 7.5, -7.0),
	Vector3(8.0, 7.5, 6.0),
]

## 梯子（v0.2.79；v0.2.80 起接触式、不吸附）：挂在**西南蓝柱的东面**，梯子顶 = 柱顶 4.0m。
##
## 为什么复用已有的柱子、而不是新建一座高塔：GDD v0.2.74 记了「悬挂半径内不要有可以站的
## 平台」（现状 5 个锚点周围各有 14~20 个可站表面，只记录、没改）。柱顶本来就是可站表面，
## 梯子只是给它加了一条爬上去的路，**不新增任何可站表面**，也不动 60×60 地面和现有机关。
## 代价是柱顶只有 0.8×0.8m——翻越终点放在柱顶正中，站得住，但不是能走来走去的屋顶。
##
## 柱子：中心 (-3.5, 2, 5)、0.8×4×0.8，顶面 y=4.0。东面 x=-3.1。
## 梯子：根节点 (-3.1, 0, 5)，绕 Y +90°（局部 +Z 朝世界 +X，玩家从场地中央一侧往上爬）。
const LADDER_PILLAR_POSITION := Vector3(-3.5, 2.0, 5.0)
const LADDER_PILLAR_SIZE := Vector3(0.8, 4.0, 0.8)
## 梯子宽 0.7m：柱面 0.8m，两边各留 5cm；再宽就比柱子还宽了。
const LADDER_WIDTH := 0.7
const LADDER_ROTATION_Y := PI / 2.0

var _materials: Dictionary[Color, StandardMaterial3D] = {}
var _block_index := 0
## 开发期观测工具（F3/F5/F12）：它自己建面板、处理记录与截图，关卡只负责按键分发
var _dev: DevTools


## 白盒表面的物理材质（摩擦沿用默认值 1.0，与弹跳方块一致）。做成静态工厂是为了让
## test/scene_case.gd 的测试地板用同一份定义，免得 0.5 这个数在两个地方各写一遍、各自漂。
static func terrain_physics_material() -> PhysicsMaterial:
	var material := PhysicsMaterial.new()
	material.bounce = TERRAIN_BOUNCE
	material.friction = 1.0
	return material


func _ready() -> void:
	_sync_physics_to_display()
	_build_room()
	_build_platforms()
	_build_ramps()
	_build_pillars()
	_build_ladder()
	_build_glass()
	_build_bounce_pads()
	_build_pressure_plate()
	_build_sensor_door()
	_build_grapple_anchors()
	_build_tether_ball()
	# v0.2.68：默认不生成室内点光（露天平地由场景里的太阳照明）；旧逻辑保留在 _build_lights()
	if INTERIOR_LIGHTS_ENABLED:
		_build_lights()
	var hud := _build_version_label()
	_build_dev_tools(hud)
	_build_pause_menu()
	_watch_player()


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	match key.keycode:
		KEY_F12:
			_dev.save_screenshot()
		KEY_F3:
			_dev.toggle_debug()
		KEY_F5:
			_dev.toggle_record()
		KEY_R:
			if _player_dead:
				get_tree().reload_current_scene()


## 开发期观测工具：面板挂在版本号那个 CanvasLayer 下，与版本号共用坐标原点
func _build_dev_tools(hud: CanvasLayer) -> void:
	_dev = DevTools.new()
	_dev.name = "DevTools"
	_dev.ui_layer = hud
	# 记录器要跑在玩家/道具的物理步**之前**（以前它是关卡自己的 _physics_process，
	# 父节点先于子节点处理）。现在它是子节点，用负优先级把顺序钉回原样，
	# 否则 CSV 里记的是这一帧积分之后的位置、与旧数据差一帧。
	_dev.process_physics_priority = -100
	add_child(_dev)


## 暂停菜单（v0.2.75，用户要求「游戏时按 Esc 后，视角变暗出现几个按钮，返回游戏，退出游戏，然后显示鼠标」）。
##
## 暂停、压暗、按钮、鼠标全在 `PauseMenu` 里（它是 `PROCESS_MODE_ALWAYS`，树暂停后只有它还收得到
## 输入，所以"再按一次 Esc 返回"是它自己接的）。关卡只接它发的信号，做三件只有关卡知道的事：
## ① 暂停时把玩家的准星收起来（准星在 `HUD`(CanvasLayer 1) 里，本来就被压暗层盖住了，但留着
## 一个十字 + 一个可见光标同时出现很怪）；② 把「退出游戏」接到 `SceneTree.quit`
## （菜单自己不知道"退出"是退出整局，还是回主菜单、回编辑器——那是关卡的立场）；
## ③ 把菜单代收的 F12 转给 `DevTools.save_screenshot`（暂停时关卡自己的 `_unhandled_input` 停了）。
func _build_pause_menu() -> void:
	var menu := PauseMenu.new()
	menu.name = "PauseMenu"
	add_child(menu)
	menu.opened.connect(_set_player_hud_visible.bind(false))
	menu.closed.connect(_set_player_hud_visible.bind(true))
	menu.quit_requested.connect(get_tree().quit)
	# 暂停时关卡的 _unhandled_input 停了，F12 由菜单代收再转到这里（否则截不到暂停菜单本身）
	menu.screenshot_requested.connect(_dev.save_screenshot)


## 暂停时收起准星，返回游戏时原样放回（玩家节点可能还没就绪，所以取不到就什么都不做）
func _set_player_hud_visible(visible: bool) -> void:
	var hud := get_node_or_null("Player/HUD") as CanvasLayer
	if hud != null:
		hud.visible = visible


## 让物理和渲染同步：物理频率直接取显示器刷新率（拿不到就保持项目里的 60Hz）。
## 这样正常情况下每个渲染帧正好推进一个物理帧，相机手动插值的 alpha 接近 1：既不会多出
## 一帧延迟，也不存在"60Hz 物理 vs 144Hz 渲染"的错位。
## 无头环境（测试/CI）拿不到刷新率，保持 60Hz，物理相关用例的期望值才稳定可复现。
func _sync_physics_to_display() -> void:
	var refresh := DisplayServer.screen_get_refresh_rate()
	if refresh < 30.0:
		return
	var ticks := clampi(int(round(refresh)), 30, 240)
	if ticks == Engine.physics_ticks_per_second:
		return
	Engine.physics_ticks_per_second = ticks
	print("物理频率 = %d Hz（显示器 %.2f Hz）" % [ticks, refresh])


# --- 几何体生成 ---------------------------------------------------------------

## 生成一个白盒方块：静态碰撞体 + 同尺寸的视觉网格。bounce = true 时换成弹跳方块。
func _spawn_block(pos: Vector3, size: Vector3, color: Color,
		bounce := false, rot := Vector3.ZERO) -> StaticBody3D:
	var body: StaticBody3D = BounceBlock.new() if bounce else StaticBody3D.new()
	_block_index += 1
	body.name = "%s_%d" % ["BouncePad" if bounce else "Box", _block_index]
	body.position = pos
	body.rotation = rot
	# 弹性由表面提供（刚体自身恢复系数是 0，见 TERRAIN_BOUNCE）。弹跳方块不在这里设：
	# BounceBlock._ready() 会按自己的 bounce_factor 覆盖 physics_material_override。
	if not bounce:
		body.physics_material_override = terrain_physics_material()

	var mesh := MeshInstance3D.new()
	mesh.name = "Mesh"
	var box := BoxMesh.new()
	box.size = size
	box.material = _material(color)
	mesh.mesh = box
	# 半透明方块（玻璃）不投实心阴影：否则它会把挡住的画面压暗，看起来像不透明
	if color.a < 1.0:
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var collision := CollisionShape3D.new()
	collision.name = "CollisionShape3D"
	var shape := BoxShape3D.new()
	shape.size = size
	collision.shape = shape

	body.add_child(mesh)
	body.add_child(collision)
	add_child(body)
	return body


## 同色方块共用一份材质（玻璃额外要透明度 + 低粗糙度）。Color 本身可作字典键，
## 不用再转成 HTML 字符串（转字符串反而会把颜色精度截到 8 位）。
func _material(color: Color) -> StandardMaterial3D:
	if not _materials.has(color):
		var mat := StandardMaterial3D.new()
		mat.albedo_color = color
		if color.a < 1.0:
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			mat.roughness = 0.1
		_materials[color] = mat
	return _materials[color]


## v0.2.68：用户要求「房间改成平地」「去掉隐形墙，扩大地面」——只保留一块 60×60 的地板
## （顶面 y=0），天花板、四面墙、以及第一版临时加的四方隐形碰撞墙全部删掉。
## 走出地面边缘会掉下去，由 `_physics_process` 的掉落复位送回出生点（`FALL_RESET_Y`）。
func _build_room() -> void:
	_spawn_block(Vector3(0, -FLOOR_THICKNESS / 2.0, 0),
		Vector3(GROUND_SIZE, FLOOR_THICKNESS, GROUND_SIZE), WHITE)  # 地板


func _build_platforms() -> void:
	_spawn_block(Vector3(-6.0, 0.25, 1.5), Vector3(3, 0.5, 3), ORANGE)
	_spawn_block(Vector3(-6.0, 0.75, -1.5), Vector3(3, 0.5, 3), ORANGE)
	_spawn_block(Vector3(4.0, 0.5, 0), Vector3(4, 1, 4), ORANGE)
	_spawn_block(Vector3(0.0, 0.4, 3.0), Vector3(2.5, 0.8, 2.5), ORANGE)


func _build_ramps() -> void:
	_spawn_block(Vector3(-6.0, 0.08, 5.5), Vector3(3, 0.3, 3), ORANGE, false, Vector3(-0.15, 0, 0))
	# 这条坡道 v0.2.67 往北挪了 2.5m：它原来的东端就在感应门门前（顶面 y≈0.8m），
	# 玩家站在坡道上时头会顶到 2.0m 高的门楣、过不去。挪到 z=-6.5 后门前是平地。
	_spawn_block(Vector3(6.0, 0.35, -6.5), Vector3(3.2, 0.3, 3), ORANGE, false, Vector3(0.0, 0, 0.2))


func _build_pillars() -> void:
	# 西北蓝柱：拴球横臂挂在它上面（_build_tether_ball），位置不能动
	_spawn_block(Vector3(-3.5, 2.0, -5.0), Vector3(0.8, 4, 0.8), BLUE)
	_spawn_block(Vector3(3.5, 2.0, -5.0), Vector3(0.8, 4, 0.8), BLUE)
	# 西南蓝柱：梯子挂在它的东面（见 _build_ladder）
	_spawn_block(LADDER_PILLAR_POSITION, LADDER_PILLAR_SIZE, BLUE)
	_spawn_block(Vector3(3.5, 2.0, 5.0), Vector3(0.8, 4, 0.8), BLUE)
	_spawn_block(Vector3(-3.0, 1.25, 8.2), Vector3(5, 2.5, 0.4), BLUE)
	# 东侧那面隔断墙不再整块生成：它要给感应门让出 1.2×2.0m 的门洞，
	# 由 `_build_sensor_door()` 拆成北段 + 南段 + 门楣。


## 梯子（v0.2.79；v0.2.80 起接触式、不吸附）：挂在西南蓝柱的东面，见 LADDER_PILLAR_POSITION 的注释。
## 高度/翻越深度都从柱子尺寸推出来，保证"梯子顶 = 柱顶"；以后改柱子尺寸，梯子跟着变。
func _build_ladder() -> void:
	var base := Vector3(
		LADDER_PILLAR_POSITION.x + LADDER_PILLAR_SIZE.x * 0.5,
		LADDER_PILLAR_POSITION.y - LADDER_PILLAR_SIZE.y * 0.5,
		LADDER_PILLAR_POSITION.z)
	var ladder := Ladder.new()
	ladder.name = "Ladder"
	ladder.height = LADDER_PILLAR_SIZE.y
	ladder.width = LADDER_WIDTH
	# 翻越到柱顶正中：从东面往西挪半个柱宽
	ladder.mantle_depth = LADDER_PILLAR_SIZE.x * 0.5
	ladder.position = base
	ladder.rotation.y = LADDER_ROTATION_Y
	add_child(ladder)


func _build_glass() -> void:
	for x in [-1.0, 0.0, 1.0]:
		_spawn_block(Vector3(x, 0.5, -1.0), Vector3(1, 1, 1), GLASS)


## 放在空地上，四周留出 > 玩家直径(0.6m) 的余量，避免卡缝
func _build_bounce_pads() -> void:
	_spawn_block(Vector3(0.0, 0.15, -6.0), Vector3(3, 0.3, 3), GREEN, true)
	_spawn_block(Vector3(7.5, 0.15, 6.0), Vector3(3, 0.3, 3), GREEN, true)


## 压力板是纯触发器：节点自己建视觉与 Area3D，不参与碰撞（见 scripts/pressure_plate.gd）。
func _build_pressure_plate() -> void:
	var plate := PressurePlate.new()
	plate.name = "PressurePlate"
	plate.position = PRESSURE_PLATE_POSITION
	add_child(plate)


## 单侧感应滑门（v0.2.67）：把东侧那面蓝色隔断墙拆成"北段 + 南段 + 门楣"，门洞 1.2m 宽、
## 2.0m 高；门板关闭时正好填满门洞，打开时整块往南滑进南侧墙段（墙厚 0.4m > 门板 0.12m，
## 所以从两面都看不到门板）。
##
## 三段墙的尺寸都从门洞算出来，改 `SensorDoor.DOOR_WIDTH/DOOR_HEIGHT` 时门洞跟着变，不用
## 在关卡里再抄一遍 1.2/2.0。门根节点的旋转让局部 +Z（感应正面）朝西（房间内）、+X（滑开
## 方向）朝南（世界 +Z），所以门往南墙段里收。
func _build_sensor_door() -> void:
	var half := DOOR_WALL_LENGTH * 0.5
	var opening_half := SensorDoor.DOOR_WIDTH * 0.5
	var side_length := half - opening_half
	var north_z := SENSOR_DOOR_POSITION.z - opening_half - side_length * 0.5
	var south_z := SENSOR_DOOR_POSITION.z + opening_half + side_length * 0.5
	var lintel_height := DOOR_WALL_HEIGHT - SensorDoor.DOOR_HEIGHT
	var lintel_y := SensorDoor.DOOR_HEIGHT + lintel_height * 0.5

	var north := _spawn_block(Vector3(SENSOR_DOOR_POSITION.x, DOOR_WALL_HEIGHT * 0.5, north_z),
		Vector3(DOOR_WALL_THICKNESS, DOOR_WALL_HEIGHT, side_length), BLUE)
	north.name = "DoorWall_North"
	var south := _spawn_block(Vector3(SENSOR_DOOR_POSITION.x, DOOR_WALL_HEIGHT * 0.5, south_z),
		Vector3(DOOR_WALL_THICKNESS, DOOR_WALL_HEIGHT, side_length), BLUE)
	south.name = "DoorWall_South"
	var lintel := _spawn_block(Vector3(SENSOR_DOOR_POSITION.x, lintel_y, SENSOR_DOOR_POSITION.z),
		Vector3(DOOR_WALL_THICKNESS, lintel_height, SensorDoor.DOOR_WIDTH), BLUE)
	lintel.name = "DoorWall_Lintel"

	var door := SensorDoor.new()
	door.name = "SensorDoor"
	door.position = SENSOR_DOOR_POSITION
	door.rotation.y = SENSOR_DOOR_ROTATION_Y
	add_child(door)


## 摆钩索的固定悬挂点（v0.2.74）：`GRAPPLE_ANCHOR_POSITIONS` 里每个位置一个 `GrappleAnchor`，
## 节点自己建那个紫色发光环。位置在 add_child 之前设好，锚点从第一帧起就是最终位置
## （`_enter_tree` 入组，玩家一进树就能按 `GrappleAnchor.GROUP` 找到它们）。
##
## 锚点**没有碰撞体**：它们只是"这里能钩"的标记，不该挡跳/挡球。抬到 7.5~9m 是因为
## 玩家身高 1.8m、跳跃 1.27m——挂得再低就会撞头。
func _build_grapple_anchors() -> void:
	for i in GRAPPLE_ANCHOR_POSITIONS.size():
		var anchor := GrappleAnchor.new()
		anchor.name = "GrappleAnchor_%d" % (i + 1)
		anchor.position = GRAPPLE_ANCHOR_POSITIONS[i]
		add_child(anchor)


## 拴在方块上的球（v0.2.35）。从西侧柱子（中心 -3.5,2,-5、顶面 y=4）的顶端伸出一根横臂
## （方块 0.4×0.4×2.6，臂底 y=3.7），球用 2.4m 的绳拴在横臂末端 → **球心悬在 (-3.5, 1.3, -2.6)**。
##
## 为什么必须挂在"伸出去的臂"上、而不是直接挂柱子顶：绳子的锚点在方块上时球是**垂直吊在
## 锚点正下方**的，挂柱子顶中心的话球整个落在柱子内部（柱子 y∈[0,4] 是实心的），开局第一帧
## 就会被穿透恢复挤飞。挂横臂末端，球下方就是空地。
##
## 低位（球心 1.3m，球体范围 1.0~1.6m）是刻意的：玩家站在地上时胶囊体占 y∈[0,1.8]，
## 走路正好用胸口撞到它，能看着它荡起来。但**撞不开**它：v0.2.55 起玩家对道具零作用力，
## 球是被绳子拉住、靠自己的动量摆动的。球在 x=-3.5 这一列、z=-2.6，底下没有别的几何。
func _build_tether_ball() -> void:
	var arm := _spawn_block(Vector3(-3.5, 3.9, -3.7), Vector3(0.4, 0.4, 2.6), BLUE)
	var tether: TetherBall = TETHER_BALL_SCENE.instantiate()
	# 位置必须在 add_child 之前设好：TetherBall._ready() 会用**当时的**全局位置当锚点、并据此取绳长
	tether.position = Vector3(0.0, -0.2, 1.1)
	arm.add_child(tether)


## 左上角的版本号（v0.2.58 起）。实机反馈时必须能一眼确认"跑的是哪个包"——之前只能靠猜
## （用户报的"绿块上的方块能推动/转动"在当前代码里复现不出来，而症状与 v0.2.52 的手写推力
## 一模一样，见 CHANGELOG v0.2.58）。版本号的唯一来源是 project.godot 的
## `application/config/version`，这里只负责显示；导出包里同一个字符串也在。
func _build_version_label() -> CanvasLayer:
	var version := str(ProjectSettings.get_setting("application/config/version", "?"))
	print("platformer v%s" % version)
	var layer := CanvasLayer.new()
	layer.name = "VersionLabel"
	var label := Label.new()
	label.name = "Label"
	label.text = "v%s" % version
	label.position = Vector2(10.0, 6.0)
	label.add_theme_font_size_override("font_size", 14)
	# 关卡主色是 #F2F2F2：深灰半透明在白墙上看得见、又不抢视线（准星在画面中心）
	label.add_theme_color_override("font_color", Color(0.25, 0.25, 0.25, 0.6))
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(label)
	add_child(layer)
	return layer


## 玩家被两个对向的物体夹住时切失败状态（v0.2.61）：压停 + 红屏提示 + R 重开。
## 判定在 player_controller 里（见那边的长注释），这里只管"死给你看"。
var _player_dead := false
## v0.2.68 掉落复位：记下玩家与出生点（地面扩大、四边不再有隐形墙）
var _player: CharacterBody3D
var _spawn_position := Vector3.ZERO


func _watch_player() -> void:
	_player = get_node_or_null("Player") as CharacterBody3D
	if _player == null:
		return
	_spawn_position = _player.global_position
	if _player.has_signal("crushed"):
		_player.crushed.connect(_on_player_crushed)


## 走出 60×60 地面边缘后会一直下落；掉到 `FALL_RESET_Y` 以下就送回出生点。
## 不判失败、也不弹失败层——这不是"被压碎"，只是防止无限下落把游戏卡死。
func _physics_process(_delta: float) -> void:
	if _player == null or _player_dead:
		return
	if _player.global_position.y >= FALL_RESET_Y:
		return
	_player.global_position = _spawn_position
	_player.velocity = Vector3.ZERO
	print("掉出场地：回到出生点")


func _on_player_crushed() -> void:
	if _player_dead:
		return
	_player_dead = true
	var layer := CanvasLayer.new()
	layer.name = "FailOverlay"
	layer.layer = 20
	var tint := ColorRect.new()
	tint.color = Color(0.25, 0.0, 0.0, 0.45)
	tint.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(tint)
	var label := Label.new()
	label.name = "Message"
	label.text = "被压碎了\n\n按 R 重开"
	label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 42)
	label.add_theme_color_override("font_color", Color(1.0, 0.95, 0.95))
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(label)
	add_child(layer)
	print("玩家被夹住了：失败（按 R 重开）")


func is_player_dead() -> bool:
	return _player_dead


## 旧的点光照明（v0.2.67 及之前的主力，v0.2.68 起默认不调用）。
##
## **不是死代码**：`INTERIOR_LIGHTS_ENABLED = true` 就恢复这套照明；用例也会手动调用一次，
## 断言 4 盏灯、每盏都投影——用户明确要求"原来的光源逻辑不要删"。
func _build_lights() -> void:
	for corner in LIGHT_CORNERS:
		var light := OmniLight3D.new()
		light.position = corner
		light.omni_range = 14.0
		light.omni_attenuation = 0.8
		light.light_energy = 2.5
		light.shadow_enabled = true
		add_child(light)
