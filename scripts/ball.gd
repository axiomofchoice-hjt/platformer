class_name Ball
extends RigidBody3D

## 可抓取的球。玩家用视线射线在 GROUP 里找它（见 player_controller.gd 的 try_grab）：
## 准星指着它、且在抓取距离内时会被提亮成同色系的浅色（v0.2.22），作为"这个能拿"的提示。
##
## 外观（颜色 + emission_energy_multiplier = 0.15 的自发光）定义在 scenes/ball.tscn 的材质里，
## 脚本平时不插手：球离眼睛只有 0.8m，场景里又只有 4 盏天花板点光，朝玩家那一面偏暗，
## 抬一点自发光把暗面顶起来，免得走动时那块暗面在球面上扫过被误认成"残影"。
##
## 球自身的物理材质只负责摩擦（0.8），**恢复系数是 0**：Godot 把碰撞双方的恢复系数相加，
## 所以弹性统一由**表面**提供——白盒 0.5（chamber_01.gd 的 TERRAIN_BOUNCE）、
## 弹跳方块 0.95（bounce_block.gd 的 bounce_factor）。球自己再写一个非 0 值就会叠到 ≥1，
## 变成完全弹性（v0.2.29 修的"球在弹跳方块上永远弹不停"）。
const GROUP := "grabbable"

## 可抓取提示的提亮量：原色朝白色插值多少。0.35 ≈ 明显更浅但仍是同一个色相，
## 不会浅到在白墙上糊成一片（关卡主色是 #F2F2F2）。
const HIGHLIGHT_LIGHTEN := 0.35

## 这颗球能不能被玩家抓起（v0.2.35）。false = **另一种球**：不能被拿。
##
## 实现只有一件事——`_ready` 里**不加入可抓取组**。因为"什么算可抓取"全项目只有一处定义
## （player_controller.gd 的 `_grabbable_under_crosshair()` 查 `is_in_group(GROUP)`），
## 退出这个组就同时失去了"准星指着会提亮"和"try_grab 拿得起来"两件事，玩家那边一行都不用改，
## 也不会出现"看着能拿、按下去没反应"的错位。
##
## 谁用它：拴在方块上的球（scripts/tether_ball.gd）。它被一根绳子拴着，能被拿起来的话
## 抓取就是每物理帧直接摆位置，等于与绳约束抢同一个刚体（见 TetherBall 文件头的说明）。
@export var grabbable := true

## 外部约束的挂点（v0.2.37）：拴球的 TetherBall 用它把"只能拉不能推"的绳约束塞进**物理步内**。
##
## 为什么不从外面写：`PhysicsServer3D.body_set_force_integration_callback()` 会被 RigidBody3D
## 节点自己的回调**覆盖**——实测挂上去之后一次都没被调用（连同 `custom_integrator = true`），
## 而节点上唯一会跑的就是这个 `_integrate_forces`。而且刚体的 transform 只有在
## `_integrate_forces` 里改才会被物理服务器当成约束采纳（在 `_physics_process` 里改等于
## 每物理帧瞬移一次刚体）。回调签名与 `_integrate_forces` 相同：`func(state)`。
var integrate_hook: Callable

## 阻尼分两套，都**只在碰到东西时**才生效（v0.2.32）——球在空中完全不衰减。
## v0.2.30 用的是引擎的 linear_damp/angular_damp，那是**全程**生效的（含飞行途中），
## 等于给球加了空气阻力：抛出去、掉下平台之后球会在半空中自己掉速，
## 而玩家（CharacterBody3D）本来就没有空气阻力，同一个世界里两套手感。
##
##   ① 滚动阻尼 contact_damp：接触期间每个物理帧衰减**水平速度 (x,z) 与角速度**，
##      刻度与引擎 linear_damp 相同（1/s，v *= 1 - damp·dt）。
##      水平与角速度共用同一个系数是有意的：球一旦在地上滚起来，线速度与角速度满足
##      v = ω·r，只衰减线速度会被接触摩擦立刻拉回去（摩擦把滚动重新配平回 v = ω·r），
##      衰减被抵消掉一大半；两个按同一比例衰减才真正等价于"滚动阻力"。
##   ② 撞击阻尼 impact_keep：每次接触的**第一帧**把**垂直速度**再乘一次这个比例，
##      相当于在表面恢复系数之外再吃掉一次撞击能量。
##      用"每次"而不是"每秒"是因为实测一次弹跳的接触只持续 **1 个物理帧**
##      （落地帧 contacts=1，下一帧已分离）：按秒算的 0.5/s 在 1/60s 里只吃掉 0.8%、
##      等于没有；按次算还与物理帧率无关。持续接触不会被反复吃（30° 斜坡上实测
##      impact_keep 取 0.5 与 1.0 的沿坡速度相同）。
##
## 接触时读到的速度是**求解器处理完之后**的（反弹后的速度），所以乘上去就是干净的一次
## 恢复系数损失；切向分量一点不动，与 bounce_block.gd 的 reflect_velocity 保持一致。
##
## 选值刻度（1.00m 落下、球自身恢复系数 0、弹性全由表面提供；重力已对齐玩家，见 GRAVITY_SCALE）：
##   impact_keep=1.0（不吃撞击能量）→ 方块首次回弹 91.2%，**15s 内停不下来**；地板 25.8%
##   impact_keep=0.9（当前）        → 方块 75.2%，静止 375 帧；地板 21.5%，静止 152 帧
##   impact_keep=0.85               → 方块 67.9%，静止 281 帧；地板 19.5%
## 对照 v0.2.30 那套全程阻尼 0.5（球当时还是 1g）：方块 69.9%、地板 20.3%——现取值落在同一档。
## 请在**这里**调：直接改球节点上的 linear_damp 没有意义——_ready 会把它清零，
## 衰减一律由下面的 _integrate_forces 施加。
## 用例 test_ball_appearance.gd 钉住这两条：空中保速、接触才减速。
@export_range(0.0, 5.0, 0.05) var contact_damp := 0.5

## 每次撞击后垂直速度保留的比例（1.0 = 不吃额外能量，只靠表面恢复系数）
@export_range(0.0, 1.0, 0.01) var impact_keep := 0.9

## 线速度上限（安全网，v0.2.34）。和玩家的 `max_fall_speed` 是同一类保护，同样**不是手感旋钮**：
## 球从 8m 天花板自由落体到底也只有约 19.6 m/s（球的重力已对齐玩家的 24 m/s²），30 够用。
## 它防的是"位置被挤住 / 吃到异常冲量"时速度无限涨——刚体不像 CharacterBody3D 那样自己积分
## 重力，正常游玩触发不到，但这是玩家侧那条安全网的对称项（用户要求"包括玩家物体"）。
## 角速度不设上限：球滚到最快也只有 v/r ≈ 100 rad/s 量级，且接触阻尼一直在压它。
@export_range(0.0, 200.0, 1.0) var max_speed := 30.0

## 球的重力缩放（v0.2.33）。项目默认重力 `physics/3d/default_gravity` 是 9.8，而玩家用的是
## player_controller.gd 里为手感调过的 `gravity = 24`（2.45g，见 CHANGELOG v0.2.1）——同一个房间里
## 两个重力的话球从台面掉下来会比玩家慢 2.45 倍：实测同样 0.5s，玩家落 2.90m、球只落 1.18m
## （差 1.72m），玩家凭直觉预判的落点全是错的。这里让**球**跟上玩家：24 / 9.8 = 2.449，
## 缩放后同样 0.5s 两边都落 3.10m、末速都是 12.00 m/s（逐帧完全一致）。
##
## 玩家那个 24 是刻意的"游戏重力"——它是「1.27m 跳高 + 0.63s 滞空」两个约束反解出来的
## （关卡平台顶面 1.0m，跳不上去就得重做关卡），不该动；跟不上的是球。
## 三个数（玩家的 gravity、项目默认重力、这里的缩放）动任何一个都要重新自洽：
## 用例 test_ball_gravity_scale_matches_the_player 按前两者反推应有的缩放，漂了立刻失败。
const GRAVITY_SCALE := 2.449

@onready var _mesh: MeshInstance3D = $MeshInstance3D

var _material: StandardMaterial3D
## 场景里定义的原始颜色，提示关掉时还原到它
var _base_color := Color.WHITE
var _highlighted := false
## 上一帧是否在接触（用来把 impact_keep 限制在"每次接触的第一帧"）。
## 抓到手里时球是 freeze 的，_integrate_forces 不会被调用，这个值会停在抓之前的那个；
## 两种残留都不会出错：留 false 只会在放下落地那帧多吃一次撞击（速度≈0，无影响），
## 留 true 只会在放下时"正好贴着东西"那一帧少吃一次（等于把球轻轻放上去，不该弹）。
var _in_contact := false


func _ready() -> void:
	if grabbable:
		add_to_group(GROUP)
	# 禁止睡眠：睡眠中的刚体不积分重力，也不能靠"写 linear_velocity"唤醒（Godot 里只有施加
	# 冲量/力才会）。球是随时会被推/抓的道具，一旦因为和玩家胶囊体/墙挤在一起而睡着，就会
	# 留在半空一动不动——用户报告的"放下球时球悬空"（CHANGELOG v0.2.18）走的正是这条路径。
	can_sleep = false

	# 必须 >0，否则 _integrate_forces 里的 state.get_contact_count() **永远返回 0**
	# （实测：默认的 0 会让整个接触阻尼静默失效，球照旧滑出 50 多米）。
	# 注意真正卡住接触数据的是它，不是 contact_monitor——那个只管发不发信号，
	# 实测开着与关着 get_contact_count() 的结果完全一样，所以不必打开（省掉每帧的信号开销）。
	max_contacts_reported = 4

	# 重力与玩家一致（见 GRAVITY_SCALE 的长注释）：不改的话球是 1g、玩家是 2.45g
	gravity_scale = GRAVITY_SCALE

	# 引擎的 linear_damp/angular_damp 是全程生效的（含空中），所以必须归零，
	# 衰减全部由 _integrate_forces 在接触时施加。mode 仍设 REPLACE：
	# 否则 COMBINE 会把项目里的 physics/3d/default_linear_damp(0.1) 重新加回来。
	linear_damp_mode = DAMP_MODE_REPLACE
	angular_damp_mode = DAMP_MODE_REPLACE
	linear_damp = 0.0
	angular_damp = 0.0

	if _mesh == null:
		return
	# 材质复制成这一颗球独有的：提亮是"这一颗"的状态，用共享材质会把场上其它球一起点亮
	var shared := _mesh.get_surface_override_material(0) as StandardMaterial3D
	if shared != null:
		_material = shared.duplicate() as StandardMaterial3D
		_mesh.set_surface_override_material(0, _material)
		_base_color = _material.albedo_color


## 球的每个物理帧。这里是**唯一**能安全改刚体 transform/速度的地方，所以两件事都挂在这儿：
## ① 外部的绳约束（`integrate_hook`，见那个变量的注释）；② 接触阻尼。
## 放这里而不是 _physics_process：一是刚体速度只该在这个回调里改
## （_physics_process 里写会和求解器抢同一帧的状态），二是接触信息只有这里拿得到。
## 接触查询**不需要** contact_monitor（四种组合实测：开/关它都不影响 get_contact_count()），
## 卡住接触数据的是 _ready 里那个 max_contacts_reported，所以信号保持关闭、省掉每帧开销。
func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	# 拴球的外部绳约束先跑（见 integrate_hook）：它可能把球拉回球面并改线性速度，
	# 后面的速度上限/接触阻尼读的是同一份 state，顺序上放最前面最直观
	if integrate_hook.is_valid():
		integrate_hook.call(state)

	# 速度上限（见 max_speed）：安全网，正常游玩触发不到
	var speed := state.linear_velocity.length()
	if speed > max_speed:
		state.linear_velocity *= max_speed / speed

	if state.get_contact_count() == 0:
		_in_contact = false
		return

	var v := state.linear_velocity
	# 接触的第一帧 = 一次撞击：此刻 v 已经是求解器反弹后的速度，乘上去就是额外的一次恢复系数损失
	if not _in_contact:
		_in_contact = true
		v.y *= impact_keep

	# 接触期间：水平与旋转按秒衰减（与引擎 linear_damp 同刻度）
	var keep := maxf(0.0, 1.0 - contact_damp * state.step)
	v.x *= keep
	v.z *= keep
	state.linear_velocity = v
	# 复合赋值在 Object 属性上是"读-乘-写回"，实测有效（导出的包内脚本同样生效）
	state.angular_velocity *= keep


## 切换"可抓取"提亮。由 player_controller 每物理帧按准星射线调用（重复调用不会重复设置）
func set_highlighted(on: bool) -> void:
	if _highlighted == on or _material == null:
		return
	_highlighted = on
	var color := _base_color.lightened(HIGHLIGHT_LIGHTEN) if on else _base_color
	_material.albedo_color = color
	# 自发光颜色跟着本体颜色走（场景里的不变量），否则提亮后自发光会留在原来的深色上
	_material.emission = color


func is_highlighted() -> bool:
	return _highlighted


## 球体在场景里定义的原始颜色（提亮前的那个）
func base_color() -> Color:
	return _base_color
