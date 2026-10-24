extends CharacterBody3D

## 5.612 = MC 冲刺速度（原 4.317 = MC 行走速度，本次整体调高约 30%）
@export var move_speed := 5.612
## 与 gravity 配套：7.8²/(2*24) ≈ 1.27m，跳高与旧参数（9.0 / 32.0）一致，只是整体变慢
@export var jump_velocity := 7.8
@export var gravity := 24.0
## 下落速度上限（安全网，v0.2.34）。**这不是手感旋钮**：关卡里最高可见点是 4.1m 的拴球横臂，
## 自由落体到底也只有 sqrt(2·24·4.1) ≈ 14 m/s（即使按原 8m 净高算也只有 19.6 m/s），
## 取 30 对正常游玩永远不生效（用例里钉了这条余量）。
## 它防的是**位置被卡住时的速度累积**：玩家被塞进窄缝这类"楔住"状态时 `move_and_slide()`
## 会取消全部位移（含竖直方向），但 `velocity.y` 每帧仍被重力加下去、无人清零——
## 实测 120 帧就累积到 **−48 m/s**，一旦哪一帧解楔就会以这个速度砸出去。
## 水平方向不用管：`velocity.x/z` 每帧都由输入直接赋值，上限就是 `move_speed`。
@export var max_fall_speed := 30.0
@export var mouse_sensitivity := 0.002
## 沿视线交互的最大距离：抓取射线（GrabRay）的长度就是它，所以「能拿起」「能放置」「给不给
## 可抓取提示」三件事共用这一个数——射线打得到 = 够得着。v0.2.28 按用户要求由 2.5m 调大到 4.0m。
@export var grab_range := 4.0
## 手持物体在相机坐标系中的位置：视角**右下角**（x 向右、y 向上、-z 向前）。
## 球和方块**共用这一个点**（v0.2.45 用户要求「拿在手里的方块中心和拿在手里的球一样」；
## 道具自己的覆盖口 `Grabbable.hold_offset` 因此成了没人用的分支，v0.2.56 删掉了）。
## 所以这里一改，两个道具一起走。
## 历次取值：v0.2.17 (0.38,-0.28,-0.8) → v0.2.19 (0.50,-0.30,-0.8) → v0.2.20 (0.50,-0.38,-0.8)，
## 后两次是用户"再往右下一点 / 更下"的要求。
##
## 精确轮廓（过原点的切平面与球面相切，见 test_ball_grab.gd 的 _silhouette_bounds）实测：
## 球心在屏幕 (72.9%, 81.0%)，横向覆盖 58.7%~94.2% 屏宽、纵向 56.4%~115.6% 屏高——下沿在屏幕
## 底边之外约 15.6% 屏高（屏幕上只看得到球的上面约 3/4）。这是几何必然而非调参失误：半径 0.3m
## 的球离眼睛 0.8m，角半径 17.2°，而垂直半视野只有 37.5°，球心最多下探到视轴下方约 20°；
## 想"完整不被切"得把球心抬到屏幕 72% 高，那就不叫右下角了。
## 旋钮刻度：y 每减 0.02，球心往下约 1.6% 屏高，同时也多切掉约 1.6% 屏高。
## 用例 test_held_ball_sits_in_the_bottom_right_corner_of_the_view 钉住这些数字。
@export var hold_offset := Vector3(0.50, -0.38, -0.8)
## 手持物体朝目标点移动的速度上限（m/s）。这是**球相对画面**的速度（目标在相机坐标系里），
## 也就是玩家真正看得见的速度；离目标远时（刚抓起）就是"以这个固定速度移过去"
@export var hold_follow_speed := 7.0
## 跟随的一阶滞后时间常数（秒）：球永远在"赶路"，不会每帧被摆到目标点上。
## 0 = 硬贴在视角下方（看起来像粘在镜头上）；越大越像被绳子拖着，刚抓起时能明显看到它飞进手里
@export var hold_follow_lag := 0.03

## 投掷雪球（v0.2.69）：右键生成一颗 `scenes/snowball.tscn`。雪球自己的速度/重力/
## 命中消失都在 snowball.gd 里，这里只负责"从眼睛前方沿视线扔出去"。
const SNOWBALL_SCENE := preload("res://scenes/snowball.tscn")
## 出手点沿视线向前多远（m）。0.3 是玩家胶囊体半径，水平看时 0.6 保证出生点已经在身体外；
## 低头 90° 时它会落在胶囊体内部，靠雪球的 mask（不含玩家层 4）+ 投掷者豁免处理。
## 顶着墙扔时出生点可能已经在墙里，那一下会按"碰到东西"立刻消失——这是预期行为。
const THROW_ORIGIN_OFFSET := 0.6

## 把道具挪出玩家胶囊体时留的余量（放下/放置都用它，见 _clear_of_player）
const CAPSULE_CLEARANCE := 0.02
## 落点不合法时返回的哨兵位姿（origin = INF）：用 `origin.is_finite()` 判有没有落点
const INVALID_POSE := Transform3D(Basis(), Vector3.INF)

@onready var _camera: Camera3D = $Camera3D
@onready var _grab_ray: RayCast3D = $Camera3D/GrabRay
## 玩家胶囊体（"落点会不会和玩家重叠"的判定用它算间隙，见 _clear_of_player）。形状不会变，
## 所以在 _ready 前取一次
@onready var _capsule_node: CollisionShape3D = $CollisionShape3D
@onready var _capsule: CapsuleShape3D = _capsule_node.shape as CapsuleShape3D

var _held: Grabbable = null
## 当前被"可抓取"提示点亮的道具（null = 没点亮任何道具）
var _highlighted: Grabbable = null
## 落点预览（球的线框球 / 方块的线框方块，同一个节点按手里的道具切换）
var _place_preview: PlacementPreview
## 手持物在**相机坐标系**里的位置。目标存在局部空间，是"球不在画面里乱跑"的关键：
## 转视角/走动都不改变这个局部偏移，所以球在画面里的位置纹丝不动（残影就是它滑出来的）；
## 只有刚抓起那一瞬间（局部偏移还停在球原来所在的方向和距离上）才需要"按固定速度赶路"。
var _held_local := Vector3.ZERO
## 手持期间"朝向玩家"那个姿态，同样存在**相机坐标系**里：抓起的瞬间算好（用道具自己的
## held_basis_local，球是"原样不动"），之后每渲染帧由「相机变换 × 它」还原成世界姿态。
## 和位置一样放在相机坐标系里，转视角/走动才不会让道具在画面里一边转一边晃。
var _held_basis_local := Basis()
## 手持期间要不要转：球是各向同性的，抓起来时朝向已经"对齐"（目标 = 当前），这里保持 false，
## 于是球完全不被碰姿态（v0.2.20 那条已验收的行为一位都不变）
var _held_rotating := false
## 手持期间**当前**的整体缩放（1.0 = 原尺寸）。目标来自道具自己的 `Grabbable.hold_scale`，
## 每渲染帧按"位置动画的同一个进度"推进，所以缩小/放大与"飞进手里、转正"同时开始、同时结束。
var _held_scale := 1.0
## 手持期间被临时关掉的投影（GeometryInstance3D.cast_shadow），松手时还原
var _held_shadow_backup: Dictionary[GeometryInstance3D, int] = {}
## 视线俯角（相机绕 X 的角度），由鼠标即时输入
var _pitch := 0.0
## 相机在玩家局部空间里的偏移（= 场景里的眼高 1.62m），_ready 时从场景读一次
var _eye_offset := Vector3.ZERO
## 被夹（压碎）判定的连续帧数与死亡状态（v0.2.61）
const CRUSH_FRAMES := 3
var _crush_frames := 0
var _dead := false
## 被两个对向物体夹住、玩家被压碎时发出（chamber_01 接它，切失败状态）
signal crushed

## 手动插值用的两个物理位置快照（上一步 / 当前步，都是玩家节点位置）
var _prev_physics_position := Vector3.ZERO
var _curr_physics_position := Vector3.ZERO

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_eye_offset = _camera.position
	_pitch = _camera.rotation.x
	_prev_physics_position = global_position
	_curr_physics_position = global_position
	# 相机的物理插值关掉：相机位置由我们每渲染帧手动插值（见 _update_camera），
	# 朝向直接用鼠标输入（不被插值拖后一帧，鼠标手感不变）
	_camera.physics_interpolation_mode = Node3D.PHYSICS_INTERPOLATION_MODE_OFF
	# 射线起点在玩家胶囊体内部，必须排除自己
	_grab_ray.add_exception(self)
	_grab_ray.target_position = Vector3(0, 0, -grab_range)
	# 放置预览（球的线框球 / 方块的线框方块，按手里的道具切换）挂在世界坐标下：
	# top_level 让它不受玩家/相机变换影响
	_place_preview = PlacementPreview.new()
	_place_preview.name = "PlacementPreview"
	_place_preview.top_level = true
	# 预览的姿态由我们每**渲染帧**（_process）直接设定，和相机、手持物是同一类"画面上的东西"：
	# 关掉引擎的物理插值，否则渲染用的是"上一次显示时的姿态 → 这一次的姿态"的插值结果。
	# 实测（build/.tmp-check/probe_flash.gd）：隐藏 30 帧后第一次显示，alpha=0，渲染姿态仍是
	# **上一次显示时的旧姿态**（原点差 88.13m、朝向差 40.00°），下一帧才慢慢往正确姿态走；
	# 而落点合法往往只维持一两帧（用户实测：拿着方块看拴球横臂，特定角度方框闪一帧、
	# 角度完全不对，下一帧就消失），于是永远只看到那一帧错的。相机/手持物/绳子早就这样关掉了。
	_place_preview.physics_interpolation_mode = Node3D.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(_place_preview)

func _unhandled_input(event: InputEvent) -> void:
	# 死了以后**仍然**可以转视角（v0.2.62）：失败画面上还能四处看看，只是不能移动/抓放
	if event is InputEventMouseMotion:
		apply_mouse_look(event.relative)
	elif event.is_action_pressed("throw_snowball"):
		# 只认"按下"这一沿（is_action_pressed）：松开的事件不会进这里，投掷与松开无关。
		throw_snowball()

func _physics_process(delta: float) -> void:
	if _update_crush():
		return
	# 每帧都施加重力。若写成 if not is_on_floor()，反弹帧之后那一帧 is_on_floor() 仍为真，
	# 会漏掉一次重力，每次弹跳白赚 g*dt，把 95% 的损失补回来，收敛成永不停止的恒定弹跳。
	velocity.y -= gravity * delta
	# 速度上限（见 max_fall_speed）：只削"被卡住时累积出来的"下坠速度，正常跌落到不了这个值
	velocity.y = maxf(velocity.y, -max_fall_speed)

	var dir := movement_direction()
	velocity.x = dir.x * move_speed
	velocity.z = dir.y * move_speed

	if Input.is_action_pressed("jump") and is_on_floor():
		velocity.y = jump_speed(delta)

	# move_and_slide 会把撞到表面的速度分量削掉，所以先用入射速度算好反弹
	var impact_velocity := velocity
	move_and_slide()
	_apply_bounce(impact_velocity)
	_handle_grab_click()
	_update_grab_highlight()
	# 手动插值的两个快照：这一物理帧结束时的位置成为"当前"，上一帧的成为"上一步"
	_prev_physics_position = _curr_physics_position
	_curr_physics_position = global_position

## 手持物体按固定速度跟向手持点。
## 放在 _process（渲染帧）而不是 _physics_process（60Hz 物理帧）：相机是在输入事件里转的、
## 每渲染帧都更新，球若只在物理帧里更新，转视角时球就比视角慢一个物理帧、每帧被拽回去一次。
func _process(delta: float) -> void:
	_update_camera()
	_follow_held(delta)
	_update_place_preview()

## 相机位置**手动插值**：物理 60Hz、渲染 144Hz，取两个物理快照按
## Engine.get_physics_interpolation_fraction() 插值，视野就是连续的（不再是 0,0,0,0.0938 的台阶）。
## 不用引擎自带的 Node3D 插值/ get_global_transform_interpolated()，是为了让"渲染帧看到什么"完全由
## 我们自己的代码决定（也因此世界上其它物体的平滑与否都不影响手里的球）。朝向用鼠标即时输入，
## 不被插值拖后一帧。
func _update_camera() -> void:
	var alpha := clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0)
	var eye := _prev_physics_position.lerp(_curr_physics_position, alpha) + _eye_offset
	_camera.global_transform = Transform3D(
		Basis.from_euler(Vector3(_pitch, rotation.y, 0.0)), eye)

## 把手持物朝手持点挪一步，并同时转正它的朝向。两个目标都在**相机坐标系**里
## （位置 = hold_offset，姿态 = _held_basis_local），不是世界坐标：
## 1) 一阶滞后（指数逼近）——永远在"赶路"，不会一帧贴到目标点上；
## 2) 再套速度上限——离得远时（刚抓起）就是恒定速度 hold_follow_speed 移过去；
## 3) 姿态用**同一帧、同一个进度比例**推进（fraction = 这一帧位置走了剩下的百分之几）——
##    这就是用户要的"一边飞到手里一边转，两个动画时间一致"：位置到位的那一帧姿态也正好到位。
## 因为目标都是局部量，转视角/走动都不会让道具在画面里滑动或自转；只有抓起的瞬间它会飞进来。
func _follow_held(delta: float) -> void:
	if _held == null:
		return
	var to_target := hold_offset - _held_local
	var fraction := 1.0
	if not to_target.is_zero_approx():
		var step := to_target * (1.0 - exp(-delta / maxf(hold_follow_lag, 0.001)))
		var max_step := hold_follow_speed * delta
		if step.length() > max_step:
			step = step.normalized() * max_step
		# 进度比例对两种动画都成立：位置走掉的比例 = 姿态该转过的比例
		fraction = step.length() / to_target.length()
		_held_local += step
	# 缩放（同样是动画：用上面那个进度比例，与位置/姿态同时到位）。目标 = 道具自己的
	# hold_scale（球是 1.0，set_hold_scale 会直接早退，等于完全不碰）
	_held_scale = lerpf(_held_scale, _held.hold_scale, fraction)
	_held.set_hold_scale(_held_scale)
	# 世界位置每渲染帧都由「相机变换 × 局部偏移」重算。局部偏移不变时（走动、转视角）
	# 这一步也是必须的：道具得跟着相机一起走，否则它会留在原地、画面里就滑走了。
	if _held_rotating:
		var target := _camera.global_transform.basis * _held_basis_local
		_held.global_transform = Transform3D(
			_held.global_transform.basis.slerp(target, fraction),
			_camera.global_transform * _held_local)
	else:
		_held.global_position = _camera.global_transform * _held_local

## --- 被夹（压碎）----------------------------------------------------------------
##
## 判定（v0.2.61）：① 玩家的胶囊与某个**道具**（layer 2）重叠；② 从道具中心指向玩家的方向
## 上、玩家的**另一侧**有支撑（地板/墙/别的道具）。两条同时成立才算"被两个对向的物体夹住"。
##
## 为什么这样判：实机里玩家被砸时，`move_and_slide` 的穿透恢复会把他**瞬移**出去（实测方块砸头
## 位移 0.801m、球砸头**向下 1.0m 穿过地板**），这不能靠"接触法线"抓——那一下根本不出现在
## `get_slide_collision()` 里（只有地板那条）。所以用形状查询直接看"有没有和道具重叠"。
## 验证（`build/.tmp-check/probe_crush2.gd`）：站地上被方块砸 **12/90 帧**、靠墙被滚球撞
## **8/120 帧**命中；正常走过去顶方块、站在方块上、空地上被球撞 **0 帧**（不会误杀）。
##
## 连续 CRUSH_FRAMES 帧才判死：避免"擦一下"就死（60Hz 下 3 帧 = 50ms）。
func _update_crush() -> bool:
	if _dead:
		return true
	if not _overlaps_a_prop():
		_crush_frames = 0
		return false
	_crush_frames += 1
	if _crush_frames < CRUSH_FRAMES:
		return false
	_die()
	return true

## 胶囊与道具重叠，且被挤向的那一侧有支撑 → 被夹。返回 true 表示这一帧"被夹"
func _overlaps_a_prop() -> bool:
	var space := get_world_3d().direct_space_state
	var center := _capsule_node.global_position
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _capsule
	query.transform = Transform3D(Basis(), center)
	query.collision_mask = 2
	query.exclude = [get_rid()]
	for hit in space.intersect_shape(query, 8):
		var body := hit.get("collider") as RigidBody3D
		if body == null:
			continue
		var direction := center - body.global_position
		if direction.length_squared() < 0.0001:
			continue
		direction = direction.normalized()
		# 胶囊在这个方向上的支撑距离（朝下时是 0.9、水平时是 0.3）
		var reach := _capsule.radius \
			+ (_capsule.height * 0.5 - _capsule.radius) * absf(direction.y)
		var sphere := SphereShape3D.new()
		sphere.radius = 0.06
		var probe := PhysicsShapeQueryParameters3D.new()
		probe.shape = sphere
		probe.transform = Transform3D(Basis(), center + direction * (reach + 0.02))
		probe.collision_mask = 3          # 地形 1 + 道具 2
		probe.exclude = [get_rid()]
		if not space.intersect_shape(probe, 1).is_empty():
			return true
	return false

## 被压碎：停掉物理，但**保留视角控制**，通知关卡切失败状态
func _die() -> void:
	if _dead:
		return
	_dead = true
	velocity = Vector3.ZERO
	set_physics_process(false)
	set_process(false)
	# 鼠标保持捕获：死了也还能转视角（鼠标移到窗口外就没法看了）
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	crushed.emit()

func is_dead() -> bool:
	return _dead


## --- 与弹跳方块的接触 ---------------------------------------------------------
##
## 玩家对道具**不施加任何力**（v0.2.55 用户要求：推、顶、踩都不动）。这不是"把力调小"，而是
## **没有那条路径**：脚本里除抓/放之外，没有一行会改道具的物理状态。玩家是运动学体
## （CharacterBody3D），`move_and_slide()` 只解算自己的位移——站稳时速度被清零、也不穿透，
## 求解器手里根本没有能作用到刚体上的冲量。
## v0.2.55~v0.2.56 曾在踩上道具时把它 `freeze = true`（怕求解器为了支撑玩家在接触点给它冲量）。
## v0.2.57 把冻结整个关掉重测（探针 `probe_nofreeze.gd`，同一套夹具跑两遍）：站在方块上 300 帧、
## 在顶面走、连跳 3 次、从 3.5m 砸下来、站在两层方块上、站在球上——方块/球的位移恒为
## **0.0000m**、转角 **0.000°**，冻结与不冻结**读数完全相同**。于是整套冻结（连同"下方 6cm
## 有没有支撑"的探针）删掉：玩家对道具零作用力现在不需要任何机制去保证。
##
## 反方向仍然成立——道具朝玩家运动时会把他推开（`move_and_slide` 对重叠刚体的挤出，引擎行为）。
##
## 所以这里只剩一件事：撞到弹跳方块时沿碰撞面法线反弹（在顶面横移不会被减速，见 BounceBlock）。
## `move_and_slide` 会把撞到表面的速度分量削掉，所以入射速度要先存一份再传进来。
func _apply_bounce(impact_velocity: Vector3) -> void:
	for i in get_slide_collision_count():
		var collision := get_slide_collision(i)
		var collider := collision.get_collider()
		if collider is BounceBlock:
			var normal := collision.get_normal()
			if collider.should_bounce(impact_velocity, normal):
				velocity = collider.reflect_velocity(impact_velocity, normal)
				return


## 单击左键：空手时拿起视线前方可抓取的刚体；已经在手里时**精确放置**（放到准星所指的表面上）。
## 这里只管"抓/放"的判定（射线查询放物理帧更合适），球跟向手持点是 _process 里逐帧做的
func _handle_grab_click() -> void:
	if not Input.is_action_just_pressed("grab"):
		return
	if _held == null:
		try_grab()
	else:
		try_place()


## 沿视线扔出一颗雪球，返回刚生成的节点（测试用；正常输入只关心副作用）。
## 出生点 = 摄像头位置 + 视线方向 × THROW_ORIGIN_OFFSET，速度方向就是视线方向（见 Snowball）：
## 所以准星指哪、雪球就往哪飞，弹道下坠由雪球自己的小重力产生，玩家不需要抬枪口。
## 雪球挂在玩家父节点（关卡）下，而不是玩家子节点——否则它会被玩家的移动/转向拖着走。
func throw_snowball() -> Snowball:
	if not is_inside_tree() or _dead:
		return null
	var direction := -_camera.global_transform.basis.z
	var snowball := SNOWBALL_SCENE.instantiate() as Snowball
	var parent := get_parent()
	if parent == null:
		snowball.queue_free()
		return null
	parent.add_child(snowball)
	# 进树之后再写 global_position：父节点若有变换（目前关卡根在原点，但别把这当前提），
	# 写局部 position 会落到错误的位置。雪球本帧还没跑 _physics_process，不会先在世界原点待一帧。
	snowball.global_position = _camera.global_position + direction * THROW_ORIGIN_OFFSET
	# 玩家自己的 mask 含道具层 2，而雪球的 mask 不含玩家层 4；Godot 里只要一侧匹配就会成对
	# 检测，所以这里显式豁免投掷者——否则从脚下/身体里出手时，玩家会把雪球当障碍物、甚至被它顶一下。
	snowball.add_collision_exception_with(self)
	snowball.launch(direction)
	return snowball

## 准星此刻指着的可抓取道具（没有就是 null）。
## 射线长度就是 grab_range，所以"打得到"与"够得着"本来就是同一件事；被墙/玻璃挡住时射线先
## 打到墙，这里自然是 null。try_grab 与 _update_grab_highlight 共用它——"什么算可抓取"只有
## 这一处定义（可抓取组，见 Grabbable.GROUP），两边的判定不会各自漂。
func _grabbable_under_crosshair() -> Grabbable:
	_grab_ray.force_raycast_update()
	var body := _grab_ray.get_collider() as Grabbable
	if body != null and body.is_in_group(Grabbable.GROUP):
		return body
	return null

## 沿视线找可抓取刚体并抓起；成功返回 true
func try_grab() -> bool:
	if _held != null:
		return false
	var body := _grabbable_under_crosshair()
	if body == null:
		return false
	_held = body
	_held.freeze = true
	# 手持期间位置由 _follow_held 每渲染帧直接设定：若让引擎的物理插值也参与，道具会被渲染在
	# "上一个物理帧"的位置上，快速转视角时会拖出一道残影
	_held.physics_interpolation_mode = Node3D.PHYSICS_INTERPOLATION_MODE_OFF
	# **手持期间它不参与任何碰撞**（层与 mask 归零，见 Grabbable.set_held_collisions_disabled）：
	# 从这一刻起"飞进手里"的那几十帧里，它既不会被别的道具推、也不会把扫过的道具顶飞。
	# 用户要求「拿起动画过程，那个物体不应该和其他物体有物理交互」。
	_held.set_held_collisions_disabled(true)
	# 玩家这一对仍单独豁免一次：上面那次归零走物理服务器，这一句是**当帧**就生效的保险
	# （层归零若晚一帧，move_and_slide 就会把穿插的道具当障碍物、把玩家顶开——v0.2.6 修过这个）
	_held.add_collision_exception_with(self)
	# 手里的道具不该挡住放置射线（它在准星右下角，正常打不到，但转视角时可能扫过射线）
	_grab_ray.add_exception(_held)
	_hide_held_shadows()
	# 记住道具此刻在相机坐标系里的位置：它不瞬移，由 _follow_held 以 hold_follow_speed
	# 从这儿"飞"到手持点（这就是玩家要看到的"按固定速度移向目标位置"）
	_held_local = _camera.global_transform.affine_inverse() * _held.global_position
	# 刚拿起来时一定是原尺寸（放下/放置时会还原），缩放在 _follow_held 里按进度推进
	_held_scale = 1.0
	# 朝向（球是各向同性的：目标姿态 = 当前姿态，下面那个 _held_rotating 就是 false，
	# 球完全不被碰姿态；方块则是"正对屏幕"，见 Crate.held_basis_local 上记的实机数据）。
	# 目标由道具自己给、存在**相机坐标系**里，之后每渲染帧由相机变换还原——转视角时它跟着
	# 视角一起转，不会在画面里自己转。
	var camera_basis := _camera.global_transform.basis
	_held_basis_local = _held.held_basis_local(camera_basis)
	_held_rotating = not _held.global_transform.basis.is_equal_approx(
		camera_basis * _held_basis_local)
	return true

## 把道具**精确放置**到准星所指的障碍表面上：位姿由道具自己算（Grabbable.placement_pose），
## 球是"球心离面一个半径"、方块是"最接近表面法线的那个面转正贴上去（面心落在交点、面与切面相切）"；
## 方块绕面法线的朝向：落点所在物体是长方体时棱平行/垂直于它（v0.2.48），否则按摄像头位置定、
## 让一条棱尽量指向玩家（v0.2.47）。落点不合法时什么都不做——道具继续留在手里，玩家可以再瞄一次。
func try_place() -> bool:
	var pose := _placement_pose()
	if not pose.origin.is_finite():
		return false
	# 静止落下：放置不继承玩家速度（走路时放下的球应该待在原地，而不是被甩出去）
	_detach(pose, Vector3.ZERO)
	return true

## 当前手持道具的合法落点位姿。三条前提缺一不可，任一条不满足就返回 INVALID_POSE
## （用 `origin.is_finite()` 判——这也是"看不到框 = 按下去什么都不会发生"的依据）：
##   ① 视线在交互距离内打到东西（射线长度就是 grab_range，打空 = 太远或对着空气）；
##   ② 落点处的道具不与任何碰撞体重叠（用略小的形状做查询，见 _is_place_spot_clear）；
##   ③ 落点不与玩家自己重叠（低头放脚下就是这样）。
func _placement_pose() -> Transform3D:
	if _held == null:
		return INVALID_POSE
	_grab_ray.force_raycast_update()
	if not _grab_ray.is_colliding():
		return INVALID_POSE
	var support_basis := Grabbable.box_basis_of(
		_grab_ray.get_collider() as CollisionObject3D)
	var pose := _held.placement_pose(_grab_ray.get_collision_point(),
		_grab_ray.get_collision_normal(), _camera.global_position, support_basis)
	if not _is_place_spot_clear(pose):
		return INVALID_POSE
	return pose

## 放置预览：落点合法时让道具画出"放下后长什么样"（球 = 线框球，方块 = 线框方块含朝向），
## 空手或落点不合法时收起来。判定与 try_place 共用 _placement_pose()，
## 所以玩家看到框就一定放得下去、看不到就一定没反应。
func _update_place_preview() -> void:
	var pose := _placement_pose()
	if pose.origin.is_finite():
		_held.show_preview(_place_preview, pose)
	else:
		_place_preview.visible = false

## 落点是否放得下：用道具**实际尺寸**的形状（`query_shape(0.0)`，margin 归零）做一次查询，
## mask = 地形层 1 + 道具层 2。排除两样东西：
##   ① 手里的道具自己（它悬在镜头前，不是落点障碍）；
##   ② **射线命中的支撑物**（墙/地板/坡道…）——落点本来就离它的表面 PLACE_CLEARANCE，
##      支撑面自身的 Shape3D.margin 余量会把这 4cm 判成接触；排除它以后就能用实际尺寸，
##      于是"方块底部扎进地板"这种真实重叠会被下面的其它地形抓住（v0.2.49 修的：
##      以前查询形状缩了 4cm，方块底部可以借这个容差沉进地板而不被拒绝）。
## 玩家自己是层 1、不排除，所以"落点与玩家重叠"由同一个查询一起判掉。
func _is_place_spot_clear(pose: Transform3D) -> bool:
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _held.query_shape(0.0)
	query.transform = pose
	# 地形层 1 + 道具层 2 + **玩家层 4**（v0.2.60 起玩家单独一层，故意不排除）
	query.collision_mask = 7
	query.collide_with_areas = false
	var excluded: Array[RID] = [_held.get_rid()]
	var support := _grab_ray.get_collider() as CollisionObject3D
	if support != null:
		excluded.append(support.get_rid())
	query.exclude = excluded
	return get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()

## "可抓取"提示：准星指着可抓取的道具、且它在抓取距离内（射线只走 grab_range）时，把它提亮成
## 同色系的浅色。被墙/玻璃挡住的道具不会亮——射线先打到墙，压根没碰到它。
## 手持期间一律不亮：手里的道具不是抓取目标（它就在准星前面，射线本来也会打到它），
## 而且它已经在玩家手上了，再提示"可以抓"就是错的。
## 每物理帧跑一次，且紧跟在 _handle_grab_click() 之后：抓起/放下的当帧提示状态就跟着变。
func _update_grab_highlight() -> void:
	var target := _grabbable_under_crosshair() if _held == null else null
	if target == _highlighted:
		return
	if is_instance_valid(_highlighted):
		_highlighted.set_highlighted(false)
	_highlighted = target
	if _highlighted != null:
		_highlighted.set_highlighted(true)

## 手持期间关掉球的投影（松手时还原）。
## 球离眼睛只有约 0.5m，它投在地面/墙上的影子会以同样的速度跟着扫过去，而球本身又挡住了
## 影子的大半、只露出边缘——在视野里就是"球周围/下方有一块深色残影跟着"（用户实测反馈）。
## 第一人称手里的东西本来也不该给场景投这么大一块影子。
func _hide_held_shadows() -> void:
	if _held == null:
		return
	for child in _held.find_children("*", "GeometryInstance3D", true, false):
		var geometry := child as GeometryInstance3D
		_held_shadow_backup[geometry] = geometry.cast_shadow
		geometry.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _restore_held_shadows() -> void:
	for geometry in _held_shadow_backup:
		if is_instance_valid(geometry):
			geometry.cast_shadow = _held_shadow_backup[geometry]
	_held_shadow_backup.clear()

## 放下手持物体，并让它继承玩家当前速度（走路时撒手会顺势抛出）。
## 和放置的区别：这里没有"落点检查"，位置就是手持位——低头时手持位在玩家胶囊体内部，
## 所以**只有这条路径**要先把它挪出胶囊体（见 _clear_of_player）。
func release() -> void:
	if _held == null:
		return
	_detach(Transform3D(_held.global_transform.basis,
		_clear_of_player(_held.global_position, _held.global_transform.basis)), velocity)

## 解除手持：把道具**原样**摆到 pose（位置 + 朝向）、以 launch_velocity 交给物理，并清掉手持期间
## 的所有临时状态。朝向照 pose 给：放置用的是算好的落点姿态（方块要"这个面贴住切面"），
## release 用的是它当前姿态。
##
## pose **不允许在这里再被挪动**（v0.2.63）。放置路径的 pose 已经过 `_is_place_spot_clear()`
## 的真实形状检查（含玩家层），一定是合法的；在这里再按"到胶囊体轴线的距离"做一次保守的
## 挤出（旧代码调的 `_clear_of_player()`）会把**合法落点**挪走：脚高 1.06m 时方块正好塞在脚下
## 2cm 的缝里（合法），那个判断看不见竖直间隙，把方块挪到"胶囊体轴线最近点 +0.82m"——
## 实测位移 **1.155m**、y 从 0.540 变成 1.353（胶囊体下半球球心高度）、方向是世界 −z。
## 于是玩家看到的是"预览框画在脚下、方块却出现在胸口前方（悬空）、再掉到地上"（用户报的
## 「拿着方块跳起来低头放下，方块出现在前面而不是脚下」）。落点预览画的也是 pose，
## 所以这条同时保证"框在哪、方块就落在哪"。`release()` 那条没有落点检查，自己挪（见那里）。
func _detach(pose: Transform3D, launch_velocity: Vector3) -> void:
	_restore_held_shadows()
	# 尺寸还原成原样：拿着时是缩小过的（见 Grabbable.hold_scale），放下/放置必须回到真实大小
	_held.set_hold_scale(1.0)
	_held_scale = 1.0
	_held.remove_collision_exception_with(self)
	# 碰撞恢复：放下/放置的那一刻它立刻又能与地形、别的道具（和玩家）碰撞
	_held.set_held_collisions_disabled(false)
	_grab_ray.remove_exception(_held)
	_held.global_transform = pose
	_held.freeze = false
	# 显式唤醒：睡眠刚体不积分重力，写 linear_velocity 也不会唤醒它（见 Grabbable.can_sleep 的说明）
	_held.sleeping = false
	_held.physics_interpolation_mode = Node3D.PHYSICS_INTERPOLATION_MODE_INHERIT
	# 位置是我们逐帧直接设的，不重置插值的话放手瞬间会从上一个物理帧位置插过来（看着像往回弹）
	_held.reset_physics_interpolation()
	_held.linear_velocity = launch_velocity
	_held = null
	_held_local = Vector3.ZERO
	_held_rotating = false

## 道具中心到玩家胶囊体轴线的最近点（"它离胶囊体多远"就是这个点到线段的距离）
func _capsule_closest(center: Vector3) -> Vector3:
	var half := maxf(_capsule.height * 0.5 - _capsule.radius, 0.0)
	var middle := _capsule_node.global_position
	return Geometry3D.get_closest_point_to_segment(center,
			middle + Vector3(0.0, -half, 0.0), middle + Vector3(0.0, half, 0.0))

## 把道具从玩家胶囊体里挪出来（**只沿水平方向推**，竖直方向推会把它顶进地板/天花板）。
##
## 只有 `release()` 用它（v0.2.63）：放置路径的落点已经过真实形状检查，不该再被挪（见 _detach）。
## release 为什么必须做：手持点是相机坐标系里的右下 0.8~1.6m，低头时会转到玩家胶囊体内部；手持期间
## 这一对碰撞被豁免了，一放下豁免就取消，物理引擎只能靠穿透恢复把它挤出去——实测偶尔会把它整个困在
## 胶囊体里：球停在半空一动不动（用户报告的"放下时球悬空"，30 次重复能复现 2 次）。
## 外接量用形状在"推开方向"上的**支撑半径**（球 = 半径；方块 = 那个方向上半边长之和，比球宽，
## 同一个点可能要推更远才不贴着）——它同时是支撑函数，正好只用一处定义。
##
## 返回值的 **y 用道具自己的 y**，不用胶囊体轴线最近点的 y（v0.2.63 修）：最近点可能落在轴线的
## **端点**上——放置路径以前踩到的那个例子是 y 从 0.540 直接变成 1.353（= 脚高 + 0.3，胶囊体
## 下半球球心）。放置路径现在已经不调这个函数了，但"只沿水平方向推"是它自己的约定，
## 留着"顺手把竖直方向也摆到端点高度"的写法就是陷阱（朝上看时最近点会落在轴线的**上端**）。
func _clear_of_player(position: Vector3, basis: Basis) -> Vector3:
	var closest := _capsule_closest(position)
	# 朝远离胶囊体的水平方向推；道具正好在轴线上时（水平分量为 0）退到**玩家自己**的水平朝向前方。
	# 不能再退到相机的水平前方：低头到 −90° 时相机前向是纯竖直的，水平分量也是零，
	# 那样就会落到世界 −z 上（跟玩家朝哪看毫无关系）。玩家的 basis 永远有水平分量。
	var away := Vector3(position.x - closest.x, 0.0, position.z - closest.z)
	if away.is_zero_approx():
		away = Vector3(-global_transform.basis.z.x, 0.0, -global_transform.basis.z.z)
	if away.is_zero_approx():
		away = Vector3.FORWARD
	away = away.normalized()
	var radius := _held.support(basis, away)
	# 间隙 = 中心到胶囊体的距离 −（胶囊半径 + 道具在这个方向上的外接量）
	var flat := Vector3(closest.x, position.y, closest.z)
	if position.distance_to(closest) - (_capsule.radius + radius) >= CAPSULE_CLEARANCE:
		return position
	return flat + away * (_capsule.radius + radius + CAPSULE_CLEARANCE)

func is_holding() -> bool:
	return _held != null

## 手持物此刻离手持点多远（m）：局部空间里的偏差，也是它在画面里"没到位"多少
func held_local_deviation() -> float:
	if _held == null:
		return 0.0
	return _held_local.distance_to(hold_offset)

## 手持点在全局空间中的位置（视线中心下方）。
## 相机自己的物理插值被关掉了（见 _ready），所以它的节点变换就是渲染时用的变换
## （探针实测 get_camera_transform() 与节点变换差值恒为 0.000000m），用它算目标不会差一帧。
func hold_point() -> Vector3:
	return _camera.global_transform * hold_offset

## 本帧的移动输入，转成世界空间的水平方向（x = 世界 x，y = 世界 z）
func movement_direction() -> Vector2:
	var input_vec := Input.get_vector("move_left", "move_right", "move_back", "move_forward")
	var basis := global_transform.basis
	var dir := basis.x * input_vec.x + -basis.z * input_vec.y
	return Vector2(dir.x, dir.z)

## 这次起跳实际要设的竖直初速：把 jump_velocity 按物理步长补偿掉半个步长的过冲。
##
## 半隐式欧拉下"逐帧采样到的最高点"是 v²/2g + v·Δt/2，比设计跳高高出 v·Δt/2
## （60Hz 实测 1.3341m，而 jump_velocity 对应的设计值是 1.2675m）。先把 gravity·Δt/2 减掉，
## 采样最高点就回到 v²/2g（残差 g·Δt²/8，30Hz 也只有 3mm）。
##
## 这一步是必须的：关卡启动时会把物理频率设成显示器刷新率
## （chamber_01._sync_physics_to_display），不补偿的话同一跳在 30Hz 屏上是 1.4006m、
## 在 240Hz 屏上是 1.2845m，跨设备差 11.6cm——同一个 1.0m 平台的可跳余量会随显示器变。
## 用例 test_jump_apex_is_physics_rate_independent 钉住这条公式，
## test_measured_jump_apex_matches_the_design_target 钉住实跳结果。
func jump_speed(delta: float) -> float:
	return jump_velocity - gravity * delta * 0.5

func apply_mouse_look(relative: Vector2) -> void:
	rotate_y(-relative.x * mouse_sensitivity)
	_pitch = clampf(_pitch - relative.y * mouse_sensitivity, -PI / 2.0, PI / 2.0)
	# 输入一到就立刻重摆相机（而不是等 _process）：鼠标手感不被任何相位拖后
	if is_node_ready():
		_update_camera()

## 视线俯角（弧度）
func view_pitch() -> float:
	return _pitch

## 设置视线俯角（钳制同上）；测试用它代替直接改相机
func set_view_pitch(value: float) -> void:
	_pitch = clampf(value, -PI / 2.0, PI / 2.0)
	if is_node_ready():
		_update_camera()
