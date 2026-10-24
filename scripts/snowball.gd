class_name Snowball
extends CharacterBody3D

## 投掷雪球（v0.2.69，用户要求「做投掷雪球，抛物线但是弹道比较直，可以触发压力板，
## 碰到东西就消失，绑定右键」）。
##
## 为什么是 CharacterBody3D 而不是 RigidBody3D：
##   ① 弹道要由我们自己定（恒定重力、不跟刚体积分器/接触阻尼/反弹打架）；
##   ② `move_and_collide()` 是**扫掠**的——60Hz 下一帧走 0.5m，薄墙/门板也不会被穿过去；
##   ③ 它仍然是 `PhysicsBody3D`，在层 2 上，压力板的 `Area3D`（mask 6 = 道具 2 + 玩家 4）
##      能像看见球/方块一样看见它，不需要给压力板开任何特例。
##
## 弹道：出手速度 SPEED = 30 m/s 沿视线方向；之后每物理帧只受 GRAVITY = 4.5 m/s²
## （玩家/世界重力的 18.75%）→ 是**真抛物线**，但 20m 只掉 1.00m（约 2.9°），
## 10m 只掉 0.25m。正常交战距离（几米到十几米）看起来几乎是一条直线。
## 用真实世界重力 24 的话 10m 就要掉 1.33m，弧线会明显到需要抬枪口。
##
## 命中即消失：`move_and_collide()` 返回非空就说明碰到了地形/道具/门（层 1 + 2）。
## 雪球自己的 mask **不含玩家层 4**，所以从玩家身体里/脚下出手也不会撞到自己；
## 玩家侧还会对投掷者做一次碰撞豁免（见 player_controller.throw_snowball），
## 免得玩家反向把雪球当成障碍物。
##
## 命中后身体再多留 IMPACT_LINGER = 0.2s 再 `queue_free()`：
## 压力板是每物理帧读一次 `Area3D` 的 overlap，而雪球命中当帧的 overlap 要到下一次
## 物理步才结算。实测只留 0.05s 时压力板只按下 2 帧、还没压到底（0.107/0.12）就松开了；
## 留 0.2s 足够它走完 0.1s 的行程、完整变绿。这段时间里**只关 mask 不关 layer**
## （不再参与任何碰撞，但仍在道具层 2），压力板就把"雪球命中"读成一次正常的按压。
## 视觉网格在命中的那一帧已经隐藏，所以玩家看到的就是"碰到东西的瞬间雪球没了"。

## 场景树里所有雪球都在这个组里（测试用来找/清点，不影响玩法）
const GROUP := "snowball"

## 出手速度（m/s）。与 GRAVITY 一起决定弹道有多直：20m 下坠 = 0.5·g·(20/v)² = 1.00m。
const SPEED := 30.0

## 投掷专用重力（m/s²），刻意远小于玩家/世界的 24：抛物线但弹道很直。
const GRAVITY := 4.5

## 雪球半径（m）。场景里的 SphereShape3D / SphereMesh 与它一致（用例钉住）。
const RADIUS := 0.09

## 最长飞行时间（s）。用户要求「雪球 5 秒还没碰到东西就消失」：
## 30m/s × 5s = 150m，比 60×60 场地对角线（≈84.9m）还长；没命中的雪球 5 秒后回收。
const LIFETIME := 5.0

## 命中后保留碰撞体的时长（s）：留给压力板结算 overlap 并走完压下动画（见文件头）。
const IMPACT_LINGER := 0.2

## 掉到这个高度以下直接回收（和关卡 FALL_RESET_Y 同一量级；打空掉出地面边缘时用）
const DESPAWN_Y := -10.0

## 雪球所在的层：道具层 2（压力板/感应门都按 2 检测飞行物）。
const LAYER := 2

## 地形层 1 + 道具层 2。**故意不含玩家层 4**：雪球从玩家身体里/脚下出手时不能撞自己。
const MASK := 1 | 2

## 碰到的瞬间发一次（point = 接触点，normal = 接触面法线）。当前工程里没有接收方，
## 留给以后做命中音效/雪痕；玩法只依赖"命中即消失"。
signal hit(point: Vector3, normal: Vector3)

var _velocity := Vector3.ZERO
var _age := 0.0
var _linger := 0.0
var _spent := false
var _mesh: MeshInstance3D


func _ready() -> void:
	collision_layer = LAYER
	collision_mask = MASK
	add_to_group(GROUP)
	_mesh = get_node_or_null("MeshInstance3D") as MeshInstance3D


## 由玩家在生成后立刻调用：沿 direction 以 SPEED 出手（direction 会被归一化）。
## 不继承玩家速度——投掷方向和"我瞄准的点"一致，跑动中扔也不会偏。
func launch(direction: Vector3) -> void:
	_velocity = direction.normalized() * SPEED


## 当前速度（m/s）。测试量弹道、调试看读数用。
func velocity() -> Vector3:
	return _velocity


## 是否已经命中（命中后到真正消失之间为 true）
func is_spent() -> bool:
	return _spent


func _physics_process(delta: float) -> void:
	if _spent:
		# 命中后的"余留帧"：已经不动了，只等压力板把 overlap 结算完
		_linger -= delta
		if _linger <= 0.0:
			queue_free()
		return

	_age += delta
	if _age >= LIFETIME:
		queue_free()
		return

	# 半隐式欧拉：先加速度、再位移。与玩家跳跃/掉落的积分方式一致。
	_velocity.y -= GRAVITY * delta
	var collision := move_and_collide(_velocity * delta)
	if collision != null:
		_impact(collision)
		return
	if global_position.y < DESPAWN_Y:
		queue_free()


## 碰到任何东西：停下、隐藏、只关 mask（layer 2 保留给压力板），发出 hit 信号。
## `move_and_collide` 已经把节点停在接触位置（球心离面一个半径），这里不用再挪。
func _impact(collision: KinematicCollision3D) -> void:
	_spent = true
	_velocity = Vector3.ZERO
	_linger = IMPACT_LINGER
	# 不再与任何东西碰撞，但仍然是层 2 的 PhysicsBody3D → 压力板还能看见它
	collision_mask = 0
	if _mesh != null:
		_mesh.visible = false
	hit.emit(collision.get_position(), collision.get_normal())
