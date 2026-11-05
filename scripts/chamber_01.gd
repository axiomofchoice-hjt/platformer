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

## 水池（v0.2.87「制作水，只要静态的水就行」；v0.2.88「深一点」；v0.2.89 水面动起来；
## v0.2.90 做水下渲染——池子加深到 3m，池内北壁加一架爬梯；v0.2.93 做游泳与爬出池沿）。
##
## 摆在出生点**西北侧的空地**上：中心 (-14, 0, -6)、外沿 8×6m，离出生点 (-8, 0, 0)
## 最近的一角约 3.6m。出生点朝北看时它在左前方，不挡压力板/球/方块，也不碰任何已有机关
## （水池最东边 x=-10，球在 x=-8）。
##
## **为什么是 3m**：玩家眼高 1.62m。v0.2.88 的 0.60m 水深只能到膝盖，相机永远在水面
## 以上，「水下渲染」根本没有机会出现。v0.2.90 把池底挖到 **-2.78m**（水面 0.22 → 水深
## 3.00m），玩家潜到池底时眼睛在 **-1.16m**，比水面低 **1.38m**，相机确实在水下。v0.2.93
## 起玩家会浮在水面（脚底水面下 1.35m），贴住池壁朝池壁按方向键可爬出（空格只能浮到
## 平衡位置）；池内北壁另有一架 `PoolLadder` 从池底通到池沿顶面，是北壁的常规出口。
##
## 地面按池子**内沿**（7.5×5.5）挖洞，切成南/北/东/西四块；池沿摆在洞边剩下的 0.25m
## 地板上。洞壁分两段：地面本身厚 0.50m（0 → -0.50），下面到池底 -2.78m 由四块
## `WaterWall_*` 深色实体补上（有碰撞，防止玩家从池壁下面走进地板下方的空腔）；四块
## `WaterLiner_*` 只是贴在洞壁内侧的 2cm 视觉内衬，盖住地板切出来的白色断面。
##
## 尺寸关系（改这里时保持有序）：池底顶面 **-2.78** < 地面 0 < 水面 **0.22** < 池沿顶面 **0.25**。
const WATER_CENTER := Vector3(-14.0, 0.0, -6.0)
## 池子外沿（含池沿）的宽 × 深
const WATER_SIZE := Vector2(8.0, 6.0)
const WATER_RIM_THICKNESS := 0.25
const WATER_RIM_HEIGHT := 0.25
## 水面高度：比池沿低 3cm，水不会漫出来
const WATER_SURFACE_Y := 0.22
## 水深（v0.2.90：3m，让相机站到池底时低于水面 1.38m）。池底顶面 = 0.22 − 3.00 = -2.78。
const WATER_DEPTH := 3.0
const WATER_BASIN_TOP := WATER_SURFACE_Y - WATER_DEPTH
## 池底厚度。底面 -2.78 − 0.12 = -2.90。
const WATER_BASIN_THICKNESS := 0.12
## 池壁实体（-0.50 → -2.78）的厚度：向洞外延伸，内表面和洞口边缘齐平，不占水面面积。
const WATER_WALL_THICKNESS := 0.5
## 池内爬梯：从池底到池沿顶面，宽 0.7m，贴在北壁内表面。
const WATER_LADDER_WIDTH := 0.7
const WATER_LADDER_HEIGHT := WATER_RIM_HEIGHT - WATER_BASIN_TOP
const WATER_RIM_COLOR := Color(0.63, 0.76, 0.80)
const WATER_BASIN_COLOR := Color(0.05, 0.24, 0.31)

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


## 水池内沿（水面、池底、地面洞口的共同尺寸）。池沿在它外面围一圈，所以
## 内沿 = 外沿 − 2 × 池沿厚。地面挖洞和池底都用这一个函数，避免两个地方各算一次。
static func water_inner_size() -> Vector2:
	return WATER_SIZE - Vector2(WATER_RIM_THICKNESS * 2.0, WATER_RIM_THICKNESS * 2.0)


func _ready() -> void:
	_sync_physics_to_display()
	_build_room()
	_build_water()
	_build_underwater()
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


## v0.2.68：用户要求「房间改成平地」「去掉隐形墙，扩大地面」——60×60 的地板（顶面 y=0），
## 天花板、四面墙、以及第一版临时加的四方隐形碰撞墙全部删掉。走出边缘会掉下去，由
## `_physics_process` 的掉落复位送回出生点（`FALL_RESET_Y`）。
##
## v0.2.88：水池要「深一点」，所以地面按水池**内沿**挖了一个 7.5×5.5m 的洞，切成四块
## （北/南通长、东/西夹在洞口两侧）。池沿（外沿 8×6m、内沿 7.5×5.5m）摆在洞边剩下的
## 0.25m 宽地板上；v0.2.90 挖到 3m 后，地面这 0.5m 以下到池底 -2.78m 由 `_build_water()`
## 的四块 `WaterWall_*` 补成有碰撞的深色井壁，池底 `WaterBasin` 封住底面。
## 四块地板的顶面仍然全是 y=0，所以场地本身还是 60×60，只是水池那一块能掉下去。
func _build_room() -> void:
	var inner := water_inner_size()
	var hole_min := Vector2(
		WATER_CENTER.x - inner.x * 0.5, WATER_CENTER.z - inner.y * 0.5)
	var hole_max := Vector2(
		WATER_CENTER.x + inner.x * 0.5, WATER_CENTER.z + inner.y * 0.5)
	var edge := GROUND_SIZE * 0.5
	var y := -FLOOR_THICKNESS * 0.5

	# 北/南两条通长（x 覆盖整个 60m），东/西两条只补洞口那 5.5m 深
	var north := _spawn_block(
		Vector3(0.0, y, (-edge + hole_min.y) * 0.5),
		Vector3(GROUND_SIZE, FLOOR_THICKNESS, hole_min.y + edge), WHITE)
	north.name = "Ground_North"
	var south := _spawn_block(
		Vector3(0.0, y, (hole_max.y + edge) * 0.5),
		Vector3(GROUND_SIZE, FLOOR_THICKNESS, edge - hole_max.y), WHITE)
	south.name = "Ground_South"
	var west := _spawn_block(
		Vector3((-edge + hole_min.x) * 0.5, y, WATER_CENTER.z),
		Vector3(hole_min.x + edge, FLOOR_THICKNESS, inner.y), WHITE)
	west.name = "Ground_West"
	var east := _spawn_block(
		Vector3((hole_max.x + edge) * 0.5, y, WATER_CENTER.z),
		Vector3(edge - hole_max.x, FLOOR_THICKNESS, inner.y), WHITE)
	east.name = "Ground_East"


## 水池（v0.2.87；v0.2.88 挖深；v0.2.90 挖到 3m 并给池壁补实体）：池底 + 四段池沿 +
## 四块池壁 + 四块内衬 + 一块会动的水面 + 一架池内爬梯。尺寸全部从 `WATER_*` 常量推出来，
## 没有写死的第二份 8×6 或 0.25——改常量时地面洞口、池沿、池底、池壁、水面会一起跟着变。
##
## 池沿的南北两条通长、东西两条夹在中间（四角不重复生成）；水面只盖池沿内沿那一块，
## 边缘被池沿挡住，不会看到"悬空的一张蓝色薄片"。池底顶面 -2.78m、厚 0.12m，封住池底。
func _build_water() -> void:
	var half := WATER_SIZE * 0.5
	var rim := WATER_RIM_THICKNESS
	var inner := water_inner_size()
	var rim_center_y := WATER_RIM_HEIGHT * 0.5
	var hole_min := Vector2(
		WATER_CENTER.x - inner.x * 0.5, WATER_CENTER.z - inner.y * 0.5)
	var hole_max := Vector2(
		WATER_CENTER.x + inner.x * 0.5, WATER_CENTER.z + inner.y * 0.5)

	# 池底：深色，玩家/道具落在它上面（顶面 y = WATER_BASIN_TOP）
	var basin := _spawn_block(
		Vector3(WATER_CENTER.x,
			WATER_BASIN_TOP - WATER_BASIN_THICKNESS * 0.5, WATER_CENTER.z),
		Vector3(inner.x, WATER_BASIN_THICKNESS, inner.y), WATER_BASIN_COLOR)
	basin.name = "WaterBasin"

	# 池壁实体（v0.2.90）：地面只有 0.5m 厚，3m 深的洞在地面以下那 2.28m 没有碰撞。
	# 四块深色实体从 -0.50 填到池底 -2.78，**向洞外**延伸（内表面与洞口边缘齐平），
	# 玩家在池里横着走时会被池壁挡住，不会钻进地板下方的空腔。
	# 顶面 -0.50 与地板底面齐平，所以不会被"顶面 y=0 的地板"用例误数成地面。
	# 只有池底低于地板底面时才需要补这段井壁；浅池（池底在 -0.50 以上）跳过，
	# 否则 wall_height 会变成负数（BoxMesh 会报 size < 0）。
	if WATER_BASIN_TOP < -FLOOR_THICKNESS:
		var wall_height := -FLOOR_THICKNESS - WATER_BASIN_TOP
		var wall_y := (WATER_BASIN_TOP - FLOOR_THICKNESS) * 0.5
		var wall_thickness := WATER_WALL_THICKNESS
		var wall_x_span := inner.x + wall_thickness * 2.0
		_water_wall("North",
			Vector3(WATER_CENTER.x, wall_y, hole_min.y - wall_thickness * 0.5),
			Vector3(wall_x_span, wall_height, wall_thickness))
		_water_wall("South",
			Vector3(WATER_CENTER.x, wall_y, hole_max.y + wall_thickness * 0.5),
			Vector3(wall_x_span, wall_height, wall_thickness))
		_water_wall("West",
			Vector3(hole_min.x - wall_thickness * 0.5, wall_y, WATER_CENTER.z),
			Vector3(wall_thickness, wall_height, inner.y))
		_water_wall("East",
			Vector3(hole_max.x + wall_thickness * 0.5, wall_y, WATER_CENTER.z),
			Vector3(wall_thickness, wall_height, inner.y))

	# 洞口四壁本来是地板切出来的**白色断面**：从低角度看过去，会透过半透明水面看到
	# 一条白带（v0.2.88 挖深后实测截图里就是这样）。给洞口铺一圈深色内衬（纯视觉、
	# 没有碰撞），水下看到的才是深色池壁。顶面到 y=0（地面），底面接池底 -2.78。
	var liner_height := -WATER_BASIN_TOP
	var liner_y := WATER_BASIN_TOP + liner_height * 0.5
	var liner_thickness := 0.02
	_water_liner("North", Vector3(WATER_CENTER.x, liner_y, hole_min.y + liner_thickness * 0.5),
		Vector3(inner.x, liner_height, liner_thickness))
	_water_liner("South", Vector3(WATER_CENTER.x, liner_y, hole_max.y - liner_thickness * 0.5),
		Vector3(inner.x, liner_height, liner_thickness))
	_water_liner("West", Vector3(hole_min.x + liner_thickness * 0.5, liner_y, WATER_CENTER.z),
		Vector3(liner_thickness, liner_height, inner.y - liner_thickness * 2.0))
	_water_liner("East", Vector3(hole_max.x - liner_thickness * 0.5, liner_y, WATER_CENTER.z),
		Vector3(liner_thickness, liner_height, inner.y - liner_thickness * 2.0))

	# 南/北两条池沿通长铺满外沿，东/西两条只补中间那段
	var north := _spawn_block(
		Vector3(WATER_CENTER.x, rim_center_y, WATER_CENTER.z - half.y + rim * 0.5),
		Vector3(WATER_SIZE.x, WATER_RIM_HEIGHT, rim), WATER_RIM_COLOR)
	north.name = "WaterRim_North"
	var south := _spawn_block(
		Vector3(WATER_CENTER.x, rim_center_y, WATER_CENTER.z + half.y - rim * 0.5),
		Vector3(WATER_SIZE.x, WATER_RIM_HEIGHT, rim), WATER_RIM_COLOR)
	south.name = "WaterRim_South"
	var west := _spawn_block(
		Vector3(WATER_CENTER.x - half.x + rim * 0.5, rim_center_y, WATER_CENTER.z),
		Vector3(rim, WATER_RIM_HEIGHT, inner.y), WATER_RIM_COLOR)
	west.name = "WaterRim_West"
	var east := _spawn_block(
		Vector3(WATER_CENTER.x + half.x - rim * 0.5, rim_center_y, WATER_CENTER.z),
		Vector3(rim, WATER_RIM_HEIGHT, inner.y), WATER_RIM_COLOR)
	east.name = "WaterRim_East"

	# 池内爬梯（v0.2.90）：贴在**北壁内表面**，局部 +Z 朝南（池内），从池底 -2.78 通到
	# 池沿顶面 0.25。玩家在水里游到北壁、按 W/空格就能爬回池沿；v0.2.95 起其他三面
	# 要贴住池壁朝池壁按方向键才能把身体抬出水面（空格只能浮到平衡位置），这架梯子仍是
	# 北壁的常规出口。
	# 梯面 z = hole_min.y（北壁内表面），到顶后朝里（北）走是池沿的 0.25m 顶面，再上地面。
	var ladder := Ladder.new()
	ladder.name = "PoolLadder"
	ladder.height = WATER_LADDER_HEIGHT
	ladder.width = WATER_LADDER_WIDTH
	ladder.position = Vector3(WATER_CENTER.x, WATER_BASIN_TOP, hole_min.y)
	add_child(ladder)

	# 水面：纯视觉、没有碰撞；起伏/法线由 shader 用 TIME 在 GPU 上算（v0.2.89）。
	# 节点原点 = 水面中心，所以 y 直接就是水位。
	var water: Water = Water.new()
	water.name = "Water"
	water.size = inner
	water.position = Vector3(WATER_CENTER.x, WATER_SURFACE_Y, WATER_CENTER.z)
	add_child(water)


## 池壁实体：深色、有碰撞（`_spawn_block` 同时建 Mesh + CollisionShape）。顶面 -0.50，
## 底面接池底；玩家在池里横着走时挡在洞口边缘。
func _water_wall(part: String, pos: Vector3, size: Vector3) -> void:
	var body := _spawn_block(pos, size, WATER_BASIN_COLOR)
	body.name = "WaterWall_" + part


## 水池洞口的深色内衬：只是一块 `MeshInstance3D`，没有碰撞（玩家/道具由池壁与池底挡）。
## 目的见 `_build_water()` 里的注释——盖住地板切出来的白色断面。
func _water_liner(part: String, pos: Vector3, size: Vector3) -> void:
	var mesh := MeshInstance3D.new()
	mesh.name = "WaterLiner_" + part
	var box := BoxMesh.new()
	box.size = size
	box.material = _material(WATER_BASIN_COLOR)
	mesh.mesh = box
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mesh.position = pos
	add_child(mesh)


## 水下渲染（v0.2.90）：相机进入水池水面以下时自动打开青蓝色调/雾/屏幕扭曲。
## 只在关卡里建一个；它自己每帧读当前相机位置，不依赖玩家脚本。
func _build_underwater() -> void:
	var effect := UnderwaterEffect.new()
	effect.name = "Underwater"
	effect.water = get_node_or_null("Water") as Water
	effect.world_environment = get_node_or_null("WorldEnvironment") as WorldEnvironment
	add_child(effect)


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
## 高度从柱子尺寸推出来，保证"梯子顶 = 柱顶"；以后改柱子尺寸，梯子跟着变。
## v0.2.85 起梯子不再有"翻越落点"：到顶后玩家自己按方向键走上柱顶，没有固定位置。
func _build_ladder() -> void:
	var base := Vector3(
		LADDER_PILLAR_POSITION.x + LADDER_PILLAR_SIZE.x * 0.5,
		LADDER_PILLAR_POSITION.y - LADDER_PILLAR_SIZE.y * 0.5,
		LADDER_PILLAR_POSITION.z)
	var ladder := Ladder.new()
	ladder.name = "Ladder"
	ladder.height = LADDER_PILLAR_SIZE.y
	ladder.width = LADDER_WIDTH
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
