extends CharacterBody3D

## 5.612 = MC 冲刺速度（原 4.317 = MC 行走速度，本次整体调高约 30%）
@export var move_speed := 5.612
## 与 gravity 配套：7.8²/(2*24) ≈ 1.27m，跳高与旧参数（9.0 / 32.0）一致，只是整体变慢
@export var jump_velocity := 7.8
@export var gravity := 24.0
## 下落速度上限（安全网，v0.2.34）。**这不是手感旋钮**：关卡从 8m 天花板自由落体到底也只有
## sqrt(2·24·8) ≈ 19.6 m/s，取 30 对正常游玩永远不生效（用例里钉了这条余量）。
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
## 推动撞到的刚体的强度（1.0 = 一帧内让物体达到玩家的推动速度）
@export_range(0.0, 1.0, 0.05) var push_gain := 1.0

## 精确放置时落点沿表面法线多让开的距离（m）。球半径 0.3m，4cm 在画面上看不出来；
## 留这点空隙是必要的：物理引擎判定"接触"带一个 Shape3D.margin 的余量（默认 0.04），
## 正好贴住会被重叠检测判成碰撞，那样所有贴面放置都会失败。
const PLACE_CLEARANCE := 0.04
## 把球挪出玩家胶囊体时留的余量（放下/放置都用它，见 _clear_of_player）
const CAPSULE_CLEARANCE := 0.02

@onready var _camera: Camera3D = $Camera3D
@onready var _grab_ray: RayCast3D = $Camera3D/GrabRay

var _held: RigidBody3D = null
## 当前被"可抓取"提示点亮的球（null = 没点亮任何球）
var _highlighted: Ball = null
## 落点预览（"球框架"）
var _place_preview: PlacementPreview
## 手持球在**相机坐标系**里的位置。目标存在局部空间，是"球不在画面里乱跑"的关键：
## 转视角/走动都不改变这个局部偏移，所以球在画面里的位置纹丝不动（残影就是它滑出来的）；
## 只有刚抓起那一瞬间（局部偏移还停在球原来所在的方向和距离上）才需要"按固定速度赶路"。
var _held_local := Vector3.ZERO
## 手持期间被临时关掉的投影（GeometryInstance3D.cast_shadow），松手时还原
var _held_shadow_backup: Dictionary[GeometryInstance3D, int] = {}
## 视线俯角（相机绕 X 的角度），由鼠标即时输入
var _pitch := 0.0
## 相机在玩家局部空间里的偏移（= 场景里的眼高 1.62m），_ready 时从场景读一次
var _eye_offset := Vector3.ZERO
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
	# 放置预览（经线 + 赤道的线框球）挂在世界坐标下：top_level 让它不受玩家/相机变换影响
	_place_preview = PlacementPreview.new()
	_place_preview.name = "PlacementPreview"
	_place_preview.top_level = true
	add_child(_place_preview)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		apply_mouse_look(event.relative)

func _physics_process(delta: float) -> void:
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
	_push_rigid_bodies(impact_velocity)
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

## 把球朝手持点挪一步。目标在**相机坐标系**里（hold_offset），不是世界坐标：
## 1) 一阶滞后（指数逼近）——永远在"赶路"，不会一帧贴到目标点上；
## 2) 再套速度上限——离得远时（刚抓起）就是恒定速度 hold_follow_speed 移过去。
## 因为目标是局部量，转视角/走动都不会让球在画面里滑动；只有抓起的瞬间球会飞进来。
func _follow_held(delta: float) -> void:
	if _held == null:
		return
	var to_target := hold_offset - _held_local
	if not to_target.is_zero_approx():
		var step := to_target * (1.0 - exp(-delta / maxf(hold_follow_lag, 0.001)))
		var max_step := hold_follow_speed * delta
		if step.length() > max_step:
			step = step.normalized() * max_step
		_held_local += step
	# 世界位置每渲染帧都由「相机变换 × 局部偏移」重算。局部偏移不变时（走动、转视角）
	# 这一步也是必须的：球得跟着相机一起走，否则它会留在原地、画面里就滑走了。
	_held.global_position = _camera.global_transform * _held_local

## 推动撞到的刚体。CharacterBody3D 是运动学的，move_and_slide 不会给刚体施加任何力，
## 不主动推的话球只会把玩家挡住（实测平地和方块顶面都推不动，且球保持睡眠）。
## 做法是让物体的水平速度向玩家的推动速度靠拢；只在需要加速时施加，玩家停下后由摩擦自然减速。
## 注意必须用移动前的速度：move_and_slide 已经把撞向物体的那个分量削成 0，
## 用它算推动速度会永远得到 0（和反弹那里是同一个坑）。
func _push_rigid_bodies(pre_velocity: Vector3) -> void:
	# 同一刚体可能被多次滑动迭代重复报告，重复施加会让冲量叠加，故去重（防御性，当前未观测到重复）
	var already_pushed: Array[RigidBody3D] = []
	for i in get_slide_collision_count():
		var collision := get_slide_collision(i)
		var body := collision.get_collider() as RigidBody3D
		if body == null or body == _held or body in already_pushed:
			continue
		already_pushed.append(body)
		# 只在水平方向推，避免把物体压进地面或被行走时的法线抬起来
		var push_dir := Vector3(-collision.get_normal().x, 0.0, -collision.get_normal().z)
		if push_dir.is_zero_approx():
			continue
		push_dir = push_dir.normalized()
		var want := push_dir.dot(Vector3(pre_velocity.x, 0.0, pre_velocity.z))
		var have := push_dir.dot(Vector3(body.linear_velocity.x, 0.0, body.linear_velocity.z))
		var delta_v := want - have
		if delta_v <= 0.0:
			continue
		body.sleeping = false
		# 冲量 = 质量 × 速度增量，所以实际速度增量是 delta_v × push_gain。
		# 注：曾试过在接触点施力以产生力矩，但接触点相对球心的偏移与推力方向平行（叉积为 0），
		# 数学上等同于中心冲量，实测也没有改善，故保持中心冲量。
		body.apply_central_impulse(push_dir * body.mass * delta_v * push_gain)

## 单击左键：空手时拿起视线前方可抓取的刚体；已经在手里时**精确放置**（放到准星所指的表面上）。
## 这里只管"抓/放"的判定（射线查询放物理帧更合适），球跟向手持点是 _process 里逐帧做的
func _handle_grab_click() -> void:
	if not Input.is_action_just_pressed("grab"):
		return
	if _held == null:
		try_grab()
	else:
		try_place()

## 准星此刻指着的可抓取球（没有就是 null）。
## 射线长度就是 grab_range，所以"打得到"与"够得着"本来就是同一件事；被墙/玻璃挡住时射线先
## 打到墙，这里自然是 null。try_grab 与 _update_grab_highlight 共用它——"什么算可抓取"只有
## 这一处定义，两边的判定不会各自漂。
func _grabbable_under_crosshair() -> Ball:
	_grab_ray.force_raycast_update()
	var ball := _grab_ray.get_collider() as Ball
	if ball != null and ball.is_in_group(Ball.GROUP):
		return ball
	return null

## 沿视线找可抓取刚体并抓起；成功返回 true
func try_grab() -> bool:
	if _held != null:
		return false
	var ball := _grabbable_under_crosshair()
	if ball == null:
		return false
	_held = ball
	_held.freeze = true
	# 手持期间位置由 _follow_held 每渲染帧直接设定：若让引擎的物理插值也参与，球会被渲染在
	# "上一个物理帧"的位置上，快速转视角时会拖出一道残影
	_held.physics_interpolation_mode = Node3D.PHYSICS_INTERPOLATION_MODE_OFF
	# 手持点随视线转动时会转到玩家身下/身后（视线垂直向下时约在下方 0.8m、身后 0.25m），
	# 若不豁免这一对碰撞，玩家自己的 move_and_slide 会把穿插的球当成障碍物，把玩家顶开
	_held.add_collision_exception_with(self)
	# 手里的球不该挡住放置射线（它在准星右下角，正常打不到，但转视角时可能扫过射线）
	_grab_ray.add_exception(_held)
	_hide_held_shadows()
	# 记住球此刻在相机坐标系里的位置：球不瞬移，由 _follow_held 以 hold_follow_speed
	# 从这儿"飞"到手持点（这就是玩家要看到的"按固定速度移向目标位置"）
	_held_local = _camera.global_transform.affine_inverse() * _held.global_position
	return true

## 把球**精确放置**到准星所指的障碍表面上：落点 = 视线与障碍的交点 + 表面法线 × 球半径
## （球正好贴住那个面，再让开一点间隙 PLACE_CLEARANCE，免得一放下就触发穿透恢复）。
## 落点不合法时什么都不做——球继续留在手里，玩家可以再瞄一次。
func try_place() -> bool:
	var target := _placement_target()
	if not target.is_finite():
		return false
	# 静止落下：放置不继承玩家速度（走路时放下的球应该待在原地，而不是被甩出去）
	_detach(target, Vector3.ZERO)
	return true

## 当前手持球的合法落点。三条前提缺一不可，任一条不满足就返回 Vector3.INF
## （用 Vector3.is_finite() 判——这也是"看不到框 = 按下去什么都不会发生"的依据）：
##   ① 视线在交互距离内打到东西（射线长度就是 grab_range，打空 = 太远或对着空气）；
##   ② 落点处的球不与任何碰撞体重叠（用略小的球做形状查询，见 _is_place_spot_clear）；
##   ③ 落点不与玩家自己重叠（低头放脚下就是这样）。
func _placement_target() -> Vector3:
	if _held == null:
		return Vector3.INF
	_grab_ray.force_raycast_update()
	if not _grab_ray.is_colliding():
		return Vector3.INF
	var radius := _held_radius()
	var target := _grab_ray.get_collision_point() \
		+ _grab_ray.get_collision_normal() * (radius + PLACE_CLEARANCE)
	if not _is_place_spot_clear(target, radius):
		return Vector3.INF
	return target

## 放置预览：落点合法时在落点画一个「球框架」（经线 + 赤道），空手或落点不合法时收起来。
## 判定与 try_place 共用 _placement_target()，所以玩家看到框就一定放得下去、看不到就一定没反应。
func _update_place_preview() -> void:
	var target := _placement_target()
	if target.is_finite():
		_place_preview.show_at(target, _held_radius())
	else:
		_place_preview.visible = false

## 落点是否放得下球：查询球比实际球小一点（PLACE_CLEARANCE）——落点是"正好贴住"目标表面的，
## 而物理引擎判定接触带一个 Shape3D.margin 的余量（默认 0.04），不缩小的话所有贴面放置都会被
## 判成重叠。玩家单独用胶囊体算法判（_capsule_gap 是精确的，不吃 margin）。
func _is_place_spot_clear(center: Vector3, radius: float) -> bool:
	var sphere := SphereShape3D.new()
	sphere.radius = maxf(radius - PLACE_CLEARANCE, 0.05)
	sphere.margin = 0.0
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = sphere
	query.transform = Transform3D(Basis(), center)
	query.collision_mask = 3           # 地形层 1 + 球层 2（玩家单独判，见下）
	query.collide_with_areas = false
	query.exclude = [get_rid(), _held.get_rid()]
	if not get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty():
		return false
	return _capsule_gap(center, radius) >= 0.0

## "可抓取"提示：准星指着可抓取的球、且它在抓取距离内（射线只走 grab_range）时，把那颗球提亮成
## 同色系的浅色。被墙/玻璃挡住的球不会亮——射线先打到墙，压根没碰到球。
## 手持期间一律不亮：手里的球不是抓取目标（它就在准星前面，射线本来也会打到它），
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

## 放下手持物体，并让它继承玩家当前速度（走路时撒手会顺势抛出）
func release() -> void:
	if _held == null:
		return
	_detach(_held.global_position, velocity)

## 解除手持：把球摆到 position、以 launch_velocity 交给物理，并清掉手持期间的所有临时状态。
## 位置要先挪出玩家胶囊体（否则会把它困在里面，见 _clear_of_player）。
func _detach(position: Vector3, launch_velocity: Vector3) -> void:
	_restore_held_shadows()
	_held.remove_collision_exception_with(self)
	_grab_ray.remove_exception(_held)
	_held.global_position = _clear_of_player(position, _held_radius())
	_held.freeze = false
	# 显式唤醒：睡眠刚体不积分重力，写 linear_velocity 也不会唤醒它（见 Ball.can_sleep 的说明）
	_held.sleeping = false
	_held.physics_interpolation_mode = Node3D.PHYSICS_INTERPOLATION_MODE_INHERIT
	# 位置是我们逐帧直接设的，不重置插值的话放手瞬间会从上一个物理帧位置插过来（看着像往回弹）
	_held.reset_physics_interpolation()
	_held.linear_velocity = launch_velocity
	_held = null
	_held_local = Vector3.ZERO

## 手持球的碰撞半径（从它的 CollisionShape3D 读，读不到就用设计值 0.3）
func _held_radius() -> float:
	if _held == null:
		return 0.0
	for child in _held.find_children("*", "CollisionShape3D", true, false):
		var shape := (child as CollisionShape3D).shape
		if shape is SphereShape3D:
			return (shape as SphereShape3D).radius
	return 0.3

## 玩家胶囊体在世界空间里的轴线两端点
func _capsule_axis() -> Array[Vector3]:
	var shape_node := $CollisionShape3D as CollisionShape3D
	var capsule := shape_node.shape as CapsuleShape3D
	var center := shape_node.global_position
	var half := maxf(capsule.height * 0.5 - capsule.radius, 0.0)
	return [center + Vector3(0.0, -half, 0.0), center + Vector3(0.0, half, 0.0)]

## 球心 center、半径 radius 时，球面与玩家胶囊体之间的间隙（负值 = 两者重叠）
func _capsule_gap(center: Vector3, radius: float) -> float:
	var axis := _capsule_axis()
	var capsule_radius := ($CollisionShape3D.shape as CapsuleShape3D).radius
	var closest := Geometry3D.get_closest_point_to_segment(center, axis[0], axis[1])
	return center.distance_to(closest) - (capsule_radius + radius)

## 把一个球从玩家胶囊体里挪出来（只沿水平方向推，竖直方向推会把它顶进地板/天花板）。
## 为什么必须做：手持点是相机坐标系里的右下 0.8m，低头时会转到玩家胶囊体内部；手持期间这一对
## 碰撞被豁免了，一放下豁免就取消，物理引擎只能靠穿透恢复把球挤出去——实测偶尔会把它整个困在
## 胶囊体里：球停在半空一动不动（用户报告的"放下时球悬空"，30 次重复能复现 2 次）。
func _clear_of_player(sphere_pos: Vector3, sphere_radius: float) -> Vector3:
	if _capsule_gap(sphere_pos, sphere_radius) >= CAPSULE_CLEARANCE:
		return sphere_pos
	var axis := _capsule_axis()
	var capsule_radius := ($CollisionShape3D.shape as CapsuleShape3D).radius
	var closest := Geometry3D.get_closest_point_to_segment(sphere_pos, axis[0], axis[1])
	var need := capsule_radius + sphere_radius + CAPSULE_CLEARANCE
	# 朝远离胶囊体的水平方向推；球正好在轴线上时（水平分量为 0）退到相机的水平朝向前方
	var away := Vector3(sphere_pos.x - closest.x, 0.0, sphere_pos.z - closest.z)
	if away.is_zero_approx():
		away = Vector3(-_camera.global_transform.basis.z.x, 0.0, -_camera.global_transform.basis.z.z)
	if away.is_zero_approx():
		away = Vector3.FORWARD
	return closest + away.normalized() * need

func is_holding() -> bool:
	return _held != null

## 手持球此刻离手持点多远（m）：局部空间里的偏差，也是它在画面里"没到位"多少
func held_local_deviation() -> float:
	if _held == null:
		return 0.0
	return _held_local.distance_to(hold_offset)

## 手持点在全局空间中的位置（视线中心下方）。
## 相机自己的物理插值被关掉了（见 _ready），所以它的节点变换就是渲染时用的变换
## （探针实测 get_camera_transform() 与节点变换差值恒为 0.000000m），用它算目标不会差一帧。
func hold_point() -> Vector3:
	return _camera.global_transform * hold_offset

# 撞到弹跳方块时沿碰撞面法线反弹（在方块顶面横移不会被减速，见 BounceBlock.reflect_velocity）
func _apply_bounce(impact_velocity: Vector3) -> void:
	for i in get_slide_collision_count():
		var collision := get_slide_collision(i)
		var collider := collision.get_collider()
		if collider is BounceBlock:
			var normal := collision.get_normal()
			if collider.should_bounce(impact_velocity, normal):
				velocity = collider.reflect_velocity(impact_velocity, normal)
				return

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
