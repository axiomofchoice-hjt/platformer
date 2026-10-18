class_name Grabbable
extends RigidBody3D

## 可抓取的刚体道具（球 scenes/ball.tscn、方块 scenes/crate.tscn）共用的行为，分三块：
##
## ① **可抓取**：`_ready` 里加入 GROUP，玩家用视线射线在这个组里找道具
##    （player_controller.gd 的 `_grabbable_under_crosshair()`）；准星指着它、且在抓取距离内时
##    被提亮成同色系的浅色（v0.2.22），作为"这个能拿"的提示。
## ② **刚体调校**：重力对齐玩家（GRAVITY_SCALE）、只在接触时生效的阻尼
##    （contact_damp / impact_keep）、线速度上限（max_speed）、禁止睡眠、接触数据开关。
##    这些刻度都是在**球**上量的（数字见各常量的注释），方块共用同一套规则。
## ③ **拿起/放下要用的几何**：支撑半径 `support()`、放置位姿 `placement_pose()`、
##    落点重叠查询的形状 `query_shape()`、落点预览 `show_preview()`。
##
## 各向同性的道具（球）与各向异性的（方块）只在**两处**不同，都由子类覆盖，别的地方两边一样：
##   - `aligned_basis()`：球原样返回；方块把"最接近目标方向的那个面"用最小旋转转正
##     （抓在手里朝向玩家、放下时贴住切面，两处共用这一条规则）；
##   - `show_preview()`：球显示线框球；方块显示线框方块（要能看出朝向）。
##
## 外观（颜色 + emission_energy_multiplier = 0.15 的自发光）定义在各自 .tscn 的材质里，
## 脚本平时不插手，只做提亮：道具离眼睛只有 0.5~1.4m，场景里只有 4 盏天花板点光，
## 朝玩家那一面偏暗，抬一点自发光把暗面顶起来，免得走动时那块暗面在表面上扫过被误认成"残影"。
##
## 道具自身的物理材质只负责摩擦（0.8），**恢复系数是 0**：Godot 把碰撞双方的恢复系数相加，
## 所以弹性统一由**表面**提供——白盒 0.5（chamber_01.gd 的 TERRAIN_BOUNCE）、
## 弹跳方块 0.95（bounce_block.gd 的 bounce_factor）。道具自己再写一个非 0 值就会叠到 ≥1，
## 变成完全弹性（v0.2.29 修的"球在弹跳方块上永远弹不停"）。
const GROUP := "grabbable"

## 可抓取提示的提亮量：原色朝白色插值多少。0.35 ≈ 明显更浅但仍是同一个色相，
## 不会浅到在白墙上糊成一片（关卡主色是 #F2F2F2）。
const HIGHLIGHT_LIGHTEN := 0.35

## 精确放置时落点沿表面法线多让开的距离（m）。球半径 0.3m、方块半边长 0.5m，4cm 在画面上看不出来；
## 留这点空隙是必要的：物理引擎判定"接触"带一个 Shape3D.margin 的余量（默认 0.04），
## 正好贴住会被重叠检测判成碰撞，那样所有贴面放置都会失败（见 query_shape）。
const PLACE_CLEARANCE := 0.04

## "落点所在物体不是长方体"的哨兵基：**零矩阵**（行列式 0），不是 Godot 默认的 `Basis()`
## ——`Basis()` 是单位阵！如果拿它当哨兵，球面支持会被误认成"朝世界轴的长方体"，
## 于是球上放置会错误地按世界轴对齐。`box_basis_of()` 找不到 BoxShape3D 时返回这个。
const NO_SUPPORT := Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)

## 这颗道具能不能被玩家抓起（v0.2.35）。false = **另一种球**：不能被拿。
##
## 实现只有一件事——`_ready` 里**不加入可抓取组**。因为"什么算可抓取"全项目只有一处定义
## （player_controller.gd 的 `_grabbable_under_crosshair()` 查 `is_in_group(GROUP)`），
## 退出这个组就同时失去了"准星指着会提亮"和"try_grab 拿得起来"两件事，玩家那边一行都不用改，
## 也不会出现"看着能拿、按下去没反应"的错位。
##
## 谁用它：拴在方块上的球（scripts/tether_ball.gd）。它被一根绳子拴着，能被拿起来的话
## 抓取就是每物理帧直接摆位置，等于与绳约束抢同一个刚体（见 TetherBall 文件头的说明）。
@export var grabbable := true

## 这个道具自己的手持位（**相机坐标系**，x 右 / y 上 / -z 前）。`Vector3.INF`（默认）= 用玩家
## player_controller.gd 里的 `hold_offset`——球和方块走的都是这条（v0.2.45 起方块也继承，
## 因为用户要求「拿在手里的方块中心和拿在手里的球一样」）。
##
## 为什么要留这个覆盖口：手持位的合适距离跟**道具尺寸**绑定——球半径 0.3m 放在眼前 0.8m 处角半径
## 17.2°，而边长 1m 的方块同样放 0.8m 角半径就是 32°、垂直半视野只有 37.5°，等于糊满屏幕。
## v0.2.39~v0.2.44 的方块正是靠它给自己安排了一个更远的手持位，那一段的实测读数在 CHANGELOG 里。
@export var hold_offset := Vector3.INF

## 拿在手里时整体缩到多少倍（1.0 = 不缩，`Vector3` 之外唯一的"手持外观"旋钮）。
##
## **只影响拿在手里的样子**：放下/放置时立即还原成 1.0，而且落点位姿、落点查询形状、支撑半径、
## 落点预览**一律按原始尺寸**算（预览画的就是放下之后的真实大小）。
##
## 为什么需要它：方块边长 1m，拿在眼前 0.8m 处、贴着墙走时棱角会戳进墙里（穿模）。当前方块用
## **0.51×**（用户要求「边长是球直径的 0.85 倍」，推导见 crate.gd 的 `HOLD_SCALE`）。
##
## 缩放做在 `_scale_nodes`（视觉网格 + 碰撞形状**子节点**的 scale）上，不是刚体节点自己：
## Godot 里缩 RigidBody3D 节点本身不推荐（物理体的缩放不保证生效），而缩 CollisionShape3D
## 节点是官方推荐的做法。子节点缩放不进刚体自己的 transform，所以上面那些位姿数学一行都不用改。
@export var hold_scale := 1.0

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
## 选值刻度（球，1.00m 落下、球自身恢复系数 0、弹性全由表面提供；重力已对齐玩家）：
##   impact_keep=1.0（不吃撞击能量）→ 方块首次回弹 91.2%，**15s 内停不下来**；地板 25.8%
##   impact_keep=0.9（当前）        → 方块 75.2%，静止 375 帧；地板 21.5%，静止 152 帧
##   impact_keep=0.85               → 方块 67.9%，静止 281 帧；地板 19.5%
## 对照 v0.2.30 那套全程阻尼 0.5（球当时还是 1g）：方块 69.9%、地板 20.3%——现取值落在同一档。
## 请在**这里**调：直接改道具节点上的 linear_damp 没有意义——_ready 会把它清零，
## 衰减一律由下面的 _integrate_forces 施加。
## 用例 test_ball_appearance.gd 钉住这两条：空中保速、接触才减速。
@export_range(0.0, 5.0, 0.05) var contact_damp := 0.5

## 每次撞击后垂直速度保留的比例（1.0 = 不吃额外能量，只靠表面恢复系数）
@export_range(0.0, 1.0, 0.01) var impact_keep := 0.9

## 线速度上限（安全网，v0.2.34）。和玩家的 `max_fall_speed` 是同一类保护，同样**不是手感旋钮**：
## 道具从 8m 天花板自由落体到底也只有约 19.6 m/s（重力已对齐玩家的 24 m/s²），30 够用。
## 它防的是"位置被挤住 / 吃到异常冲量"时速度无限涨——刚体不像 CharacterBody3D 那样自己积分
## 重力，正常游玩触发不到，但这是玩家侧那条安全网的对称项（用户要求"包括玩家物体"）。
## 角速度不设上限：球滚到最快也只有 v/r ≈ 100 rad/s 量级，且接触阻尼一直在压它。
@export_range(0.0, 200.0, 1.0) var max_speed := 30.0

## 道具的重力缩放（v0.2.33）。项目默认重力 `physics/3d/default_gravity` 是 9.8，而玩家用的是
## player_controller.gd 里为手感调过的 `gravity = 24`（2.45g，见 CHANGELOG v0.2.1）——同一个房间里
## 两个重力的话球从台面掉下来会比玩家慢 2.45 倍：实测同样 0.5s，玩家落 2.90m、球只落 1.18m
## （差 1.72m），玩家凭直觉预判的落点全是错的。这里让**道具**跟上玩家：24 / 9.8 = 2.449，
## 缩放后同样 0.5s 两边都落 3.10m、末速都是 12.00 m/s（逐帧完全一致）。
##
## 玩家那个 24 是刻意的"游戏重力"——它是「1.27m 跳高 + 0.63s 滞空」两个约束反解出来的
## （关卡平台顶面 1.0m，跳不上去就得重做关卡），不该动；跟不上的是道具。
## 三个数（玩家的 gravity、项目默认重力、这里的缩放）动任何一个都要重新自洽：
## 用例 test_ball_gravity_scale_matches_the_player 按前两者反推应有的缩放，漂了立刻失败。
const GRAVITY_SCALE := 2.449

@onready var _mesh: MeshInstance3D = $MeshInstance3D

var _material: StandardMaterial3D
## 场景里定义的原始颜色，提示关掉时还原到它
var _base_color := Color.WHITE
var _highlighted := false
## 自己的碰撞形状（球/方块各一个），_ready 时取一次
var _shape: Shape3D
## 手持期间要被缩放的节点（视觉网格 + 碰撞形状，`_ready` 时各收一份——每渲染帧都要用）
var _scale_nodes: Array[Node3D] = []
## 上一次真正施加过的缩放值（值没变就不碰节点，免得每帧白标一次 transform）
var _applied_hold_scale := 1.0
## 上一帧是否在接触（用来把 impact_keep 限制在"每次接触的第一帧"）。
## 抓到手里时道具是 freeze 的，_integrate_forces 不会被调用，这个值会停在抓之前的那个；
## 两种残留都不会出错：留 false 只会在放下落地那帧多吃一次撞击（速度≈0，无影响），
## 留 true 只会在放下时"正好贴着东西"那一帧少吃一次（等于把道具轻轻放上去，不该弹）。
var _in_contact := false


func _ready() -> void:
	# 自己的碰撞形状：放置位姿、落点查询、从玩家身上挪开都要用它
	for child in find_children("*", "CollisionShape3D", true, false):
		_shape = (child as CollisionShape3D).shape
		break
	# 手持缩放要作用的节点（见 hold_scale / set_hold_scale）
	for child in find_children("*", "MeshInstance3D", true, false):
		_scale_nodes.append(child as Node3D)
	for child in find_children("*", "CollisionShape3D", true, false):
		_scale_nodes.append(child as Node3D)

	if grabbable:
		add_to_group(GROUP)
	# 禁止睡眠：睡眠中的刚体不积分重力，也不能靠"写 linear_velocity"唤醒（Godot 里只有施加
	# 冲量/力才会）。道具是随时会被推/抓的东西，一旦因为和玩家胶囊体/墙挤在一起而睡着，就会
	# 留在半空一动不动——用户报告的"放下球时球悬空"（CHANGELOG v0.2.18）走的正是这条路径。
	can_sleep = false

	# 必须 >0，否则 _integrate_forces 里的 state.get_contact_count() **永远返回 0**
	# （实测：默认的 0 会让整个接触阻尼静默失效，球照旧滑出 50 多米）。
	# 注意真正卡住接触数据的是它，不是 contact_monitor——那个只管发不发信号，
	# 实测开着与关着 get_contact_count() 的结果完全一样，所以不必打开（省掉每帧的信号开销）。
	max_contacts_reported = 4

	# 重力与玩家一致（见 GRAVITY_SCALE 的长注释）：不改的话道具是 1g、玩家是 2.45g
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
	# 材质复制成这一颗道具独有的：提亮是"这一个"的状态，用共享材质会把场上别的道具一起点亮
	var shared := _mesh.get_surface_override_material(0) as StandardMaterial3D
	if shared != null:
		_material = shared.duplicate() as StandardMaterial3D
		_mesh.set_surface_override_material(0, _material)
		_base_color = _material.albedo_color


## 道具的每个物理帧。这里是**唯一**能安全改刚体 transform/速度的地方，所以两件事都挂在这儿：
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


## 道具在场景里定义的原始颜色（提亮前的那个）
func base_color() -> Color:
	return _base_color


# --- 拿起/放下要用的几何 -------------------------------------------------------

## 形状在 basis 姿态下沿 direction（单位向量）的**支撑半径**：中心沿 direction 到表面的距离。
## 球 = 半径（与方向无关）；方块 = Σ|局部轴·direction| × 半边长——哪个面正对 direction，
## 结果就是那个面的半厚（对齐到面法线时另外两项为 0）。
## 两个用途：① 放置位姿里的"贴面距离"（要精确）；② 从玩家胶囊体里挪出来时当外接量（要保守）。
func support(basis: Basis, direction: Vector3) -> float:
	if _shape is SphereShape3D:
		return (_shape as SphereShape3D).radius
	if _shape is BoxShape3D:
		var half := (_shape as BoxShape3D).size * 0.5
		return absf(basis.x.dot(direction)) * half.x \
			+ absf(basis.y.dot(direction)) * half.y \
			+ absf(basis.z.dot(direction)) * half.z
	return 0.3


## 当前姿态下的支撑半径（见 support）
func support_here(direction: Vector3) -> float:
	return support(global_transform.basis, direction)


## 道具"最正的那个面朝向 direction"之后的姿态。球各向同性、朝向无意义，原样返回；
## 方块覆盖它（Crate.aligned_basis）。这只是放置朝向的**第一步**：它保证有一个面正对
## direction，但绕这个法线还能自由转。完整的放置姿态走下面的 `placement_basis()`。
## （手持姿态是另一条规则，见下面的 held_basis_local：v0.2.39 起初两处共用本函数，
## 实机发现「面朝向眼睛那个点」会让方块在屏幕上滚转，见 Crate.held_basis_local 的说明。）
func aligned_basis(_direction: Vector3) -> Basis:
	return global_transform.basis


## 放置时的完整朝向：先把一个面转正贴到切面（`aligned_basis`），再决定绕法线的面内朝向。
## 默认只做第一步（球朝向无意义）；方块覆盖它（Crate.placement_basis）：
##   - 落点所在物体是长方体（support_basis 非零）→ 棱对齐到长方形的两条边（v0.2.48）；
##   - 否则 → 一条棱尽量指向摄像头（v0.2.47）。
## support_basis = 落点所在碰撞体的世界姿态（`box_basis_of()` 给的）；`NO_SUPPORT`（零基）
## = 不是长方体。
func placement_basis(_point: Vector3, normal: Vector3, _eye_position: Vector3,
		_support_basis := NO_SUPPORT) -> Basis:
	return aligned_basis(normal)


## 落点所在碰撞体如果是一个长方体（BoxShape3D），返回它碰撞形状的世界姿态（去掉缩放）；
## 不是长方体（球、胶囊等）或没有碰撞体时返回 `NO_SUPPORT`（零基，不是 `Basis()`）。
##
## 为什么看碰撞形状而不是节点：关卡里的白盒、平台、墙、坡道全是带 BoxShape3D 的
## StaticBody3D，方块自己是带 BoxShape3D 的 RigidBody3D——"这个面是不是长方形"只能由
## 形状回答。当前项目每个刚体只有一个碰撞形状，所以取第一个 BoxShape3D 就够；以后有多形状的
## 物体要按射线命中的 shape index 细分（`RayCast3D.get_collider_shape()`）。
static func box_basis_of(collider: CollisionObject3D) -> Basis:
	if collider == null:
		return NO_SUPPORT
	for child in collider.find_children("*", "CollisionShape3D", true, false):
		var shape_node := child as CollisionShape3D
		if shape_node.shape is BoxShape3D:
			return shape_node.global_transform.basis.orthonormalized()
	return NO_SUPPORT


## 手持期间"我该以什么姿态待在手里"，用**相机坐标系**表达（和位置目标同一套坐标：
## 转视角时它跟着视角一起转，所以在画面里纹丝不动）。
##
## 默认 = 保持抓起来时的世界姿态：各向同性的球走这条（朝向看不见，「完全不碰姿态」最省事，
## 已实机验收的 v0.2.20 行为一位不变——玩家侧据此把 _held_rotating 判成 false）。
## 有朝向的道具覆盖它：方块的 `held_basis_local()` 返回单位阵 = **正对屏幕**。
func held_basis_local(camera_basis: Basis) -> Basis:
	return camera_basis.inverse() * global_transform.basis


## 把"视线与障碍的交点 point + 表面法线 normal"变成"我放下后的位姿"：
## 朝向 = placement_basis(point, normal, eye_position, support_basis)，
## 位置 = 交点 + 法线 × (支撑半径 + 余量)。
##   - 球：支撑半径 = 半径 ⇒ 球心离面一个半径，球面与切面相切；
##   - 方块：支撑半径 = 被转正的那个面的半厚 ⇒ **这个面的面心正好落在交点处**，
##     且这个面躺在切面里（面法线 = normal），方块整体在表面外侧。
## eye_position = 摄像头位置；support_basis = 落点所在长方体的世界姿态（`box_basis_of()`）。
## 两者用途不同：支持面是长方体时优先按它的棱对齐，否则才看摄像头（见 placement_basis）。
## 省略时分别传 INF / 零基，方块退化成只对齐面法线（给不关心面内朝向的调用方留的兼容路径）。
func placement_pose(point: Vector3, normal: Vector3,
		eye_position := Vector3.INF, support_basis := NO_SUPPORT) -> Transform3D:
	var n := normal.normalized()
	var basis := placement_basis(point, n, eye_position, support_basis)
	return Transform3D(basis, point + n * (support(basis, n) + PLACE_CLEARANCE))


## 落点重叠查询用的形状：margin 归零，并按 clearance 缩小（默认 PLACE_CLEARANCE）。
## `clearance = 0` 就是**实际尺寸**——v0.2.49 起落点检查用它做严格判定，避免方块底部
## 借"缩小 4cm"的容差扎进地板；支撑面本身在查询里排除，所以贴面的 4cm 余量不会被误判。
## 球缩半径、方块三个方向各缩 2×clearance（保守：贴面方向留够，切向也不多占）。
func query_shape(clearance := PLACE_CLEARANCE) -> Shape3D:
	if _shape is SphereShape3D:
		var sphere := SphereShape3D.new()
		sphere.radius = maxf((_shape as SphereShape3D).radius - clearance, 0.05)
		sphere.margin = 0.0
		return sphere
	if _shape is BoxShape3D:
		var size := (_shape as BoxShape3D).size
		var shrunk := BoxShape3D.new()
		shrunk.size = Vector3(
			maxf(size.x - clearance * 2.0, 0.05),
			maxf(size.y - clearance * 2.0, 0.05),
			maxf(size.z - clearance * 2.0, 0.05))
		shrunk.margin = 0.0
		return shrunk
	return _shape


## 把"拿在手里"的缩放施加到视觉与碰撞形状上（缩的是**子节点的 scale**，见 hold_scale 的说明）。
## 由玩家每渲染帧按"位置动画的同一个进度"驱动，所以它和"飞进手里/转正"同时开始、同时结束；
## 放下/放置时玩家把它设回 1.0。值没变就直接返回，免得每帧白标一次 transform（球永远是 1.0，
## 因此它一次都不会碰）。
func set_hold_scale(value: float) -> void:
	if is_equal_approx(value, _applied_hold_scale):
		return
	_applied_hold_scale = value
	var size := Vector3.ONE * value
	for node in _scale_nodes:
		node.scale = size


## 让落点预览画出"我放下后长什么样"。默认 = 线框球（各向同性的道具，朝向看不出来）；
## 方块类覆盖它、改画线框方块（要能看出最终朝向）。
func show_preview(preview: PlacementPreview, pose: Transform3D) -> void:
	preview.show_sphere(pose.origin, support(pose.basis, Vector3.UP))


## 手持期间把碰撞**彻底关掉**（层与 mask 都归零），放下/放置时原样恢复。玩家在拿起/放下时调它。
##
## 为什么不是"只豁免玩家"：物体在**飞进手里**的那几十帧里是**冻结**的刚体，而 Godot 里冻结刚体
## 相当于一个静态碰撞体——它从别的道具身上扫过去就会把它们顶飞（两个刚体要相撞，双方的 mask 都得
## 含对方所在的层，见 scenes/ball.tscn 里 collision_mask 的注释）。用户要求「拿起动画过程，那个
## 物体不应该和其他物体有物理交互」，所以整段手持期间的规则是**它不参与任何碰撞**：
## 层归零 ⇒ 谁的 mask 都匹配不到它（既不会被它推、也不会挡住它），mask 归零 ⇒ 它也不去匹配别人。
##
## 这不影响抓取判定与放置：准星射线本来就把手里这个排除在外，落点检查是"拿它自己的形状按 mask 3
## 问空间"、并且也显式排除了它的 RID——两处都不看它自己的层。放下时恢复成场景里写的值
## （方块/球都是层 2、mask 3），所以放下的那一刻它立刻又能与地形和别的道具碰撞。
var _held_collisions_off := false
var _saved_collision_layer := 0
var _saved_collision_mask := 0


func set_held_collisions_disabled(disabled: bool) -> void:
	if disabled == _held_collisions_off:
		return
	_held_collisions_off = disabled
	if disabled:
		_saved_collision_layer = collision_layer
		_saved_collision_mask = collision_mask
		collision_layer = 0
		collision_mask = 0
	else:
		collision_layer = _saved_collision_layer
		collision_mask = _saved_collision_mask
