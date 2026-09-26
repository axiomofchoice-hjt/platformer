extends CharacterBody3D

## 5.612 = MC 冲刺速度（原 4.317 = MC 行走速度，本次整体调高约 30%）
@export var move_speed := 5.612
## 与 gravity 配套：7.8²/(2*24) ≈ 1.27m，跳高与旧参数（9.0 / 32.0）一致，只是整体变慢
@export var jump_velocity := 7.8
@export var gravity := 24.0
@export var mouse_sensitivity := 0.002
## 沿视线抓取物体的最大距离
@export var grab_range := 2.5
## 手持物体在相机坐标系中的位置：视线中心正下方一点
@export var hold_offset := Vector3(0.0, -0.25, -0.8)
## 手持物体朝目标点移动的速度上限（m/s）。必须比玩家走路速度（5.612）快，
## 否则走路时球会被越落越远；离目标远时（刚抓起、甩视角）就是"以这个固定速度移过去"
@export var hold_follow_speed := 7.0
## 跟随的一阶滞后时间常数（秒）：球永远在"赶路"，不会每帧被摆到目标点上。
## 0 = 硬贴在视角下方（看起来像粘在镜头上）；越大越像被绳子拖着，转视角/走动时明显滞后、停下后归位
@export var hold_follow_lag := 0.03
## 推动撞到的刚体的强度（1.0 = 一帧内让物体达到玩家的推动速度）
@export_range(0.0, 1.0, 0.05) var push_gain := 1.0

@onready var _camera: Camera3D = $Camera3D
@onready var _grab_ray: RayCast3D = $Camera3D/GrabRay

var _held: RigidBody3D = null
## 手持期间被临时关掉的投影（GeometryInstance3D -> 原 cast_shadow），松手时还原
var _held_shadow_backup := {}
## 视线俯角（相机绕 X 的角度），由鼠标即时输入
var _pitch := 0.0
## 相机在玩家局部空间里的偏移（= 场景里的眼高 1.62m），_ready 时从场景读一次
var _eye_offset := Vector3.ZERO

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_eye_offset = _camera.position
	_pitch = _camera.rotation.x
	# 相机的物理插值关掉：位置我们每渲染帧自己给（取玩家插值后的位置，平滑），
	# 朝向直接用鼠标输入（不被插值拖后一帧，鼠标手感不变）
	_camera.physics_interpolation_mode = Node3D.PHYSICS_INTERPOLATION_MODE_OFF
	# 射线起点在玩家胶囊体内部，必须排除自己
	_grab_ray.add_exception(self)
	_grab_ray.target_position = Vector3(0, 0, -grab_range)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		apply_mouse_look(event.relative)

func _physics_process(delta: float) -> void:
	# 每帧都施加重力。若写成 if not is_on_floor()，反弹帧之后那一帧 is_on_floor() 仍为真，
	# 会漏掉一次重力，每次弹跳白赚 g*dt，把 95% 的损失补回来，收敛成永不停止的恒定弹跳。
	velocity.y -= gravity * delta

	var dir := get_movement_input()
	velocity.x = dir.x * move_speed
	velocity.z = dir.y * move_speed

	if Input.is_action_pressed("jump") and is_on_floor():
		velocity.y = jump_velocity

	# move_and_slide 会把撞到表面的速度分量削掉，所以先用入射速度算好反弹
	var impact_velocity := velocity
	move_and_slide()
	_apply_bounce(impact_velocity)
	_push_rigid_bodies(impact_velocity)
	_update_hold()

## 手持物体按固定速度跟向手持点。
## 放在 _process（渲染帧）而不是 _physics_process（60Hz 物理帧）：相机是在输入事件里转的、
## 每渲染帧都更新，球若只在物理帧里更新，转视角时球就比视角慢一个物理帧、每帧被拽回去一次。
func _process(delta: float) -> void:
	_update_camera()
	_follow_held(delta)

## 相机每渲染帧重摆：位置取玩家**插值后**的位置（物理 60Hz，渲染在物理帧之间插值，
## 所以高刷屏上视野是连续移动的而不是 60Hz 一跳一跳），朝向用鼠标的即时输入。
## 实测（--fixed-fps 144 探针）：不做插值时相机节点位移是 0,0,0,0.0938m 的台阶，插值后每帧平滑推进。
## 注意：手持球那个"深色残影"不是这个台阶造成的——探针实测渲染用的相机姿态（get_camera_transform）
## 与节点姿态差值恒为 0.000000m，球摆在手持点上时它相对画面的位置本来就是恒定的。
## 残影是球自己的背光暗面在球面上扫，见 Ball.EMISSION_STEPS。
func _update_camera() -> void:
	var eye := get_global_transform_interpolated().origin + _eye_offset
	_camera.global_transform = Transform3D(
		Basis.from_euler(Vector3(_pitch, rotation.y, 0.0)), eye)

## 把球朝手持点挪一步：
## 1) 一阶滞后（指数逼近）——球永远在"赶路"，不会每帧被摆到目标点上，所以转视角/走动时
##    它在画面里会明显滞后（不是"固定在视角下面"），停下后才慢慢归位；
## 2) 再套一个速度上限——离得远时（刚抓起、甩视角）就是恒定速度 hold_follow_speed 移过去。
func _follow_held(delta: float) -> void:
	if _held == null:
		return
	var to_target := hold_point() - _held.global_position
	if to_target.length_squared() < 0.000001:
		return
	var step := to_target * (1.0 - exp(-delta / maxf(hold_follow_lag, 0.001)))
	var max_step := hold_follow_speed * delta
	if step.length() > max_step:
		step = step.normalized() * max_step
	_held.global_position += step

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
		var collider := collision.get_collider()
		if not (collider is RigidBody3D):
			continue
		var body := collider as RigidBody3D
		if body == _held or body in already_pushed:
			continue
		already_pushed.append(body)
		# 只在水平方向推，避免把物体压进地面或被行走时的法线抬起来
		var push_dir := -collision.get_normal()
		push_dir.y = 0.0
		if push_dir.length_squared() < 0.0001:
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

## 按住左键：抓起视线前方可抓取的刚体；松开左键就放下。
## 这里只管"抓/放"的判定（射线查询放物理帧更合适），球跟向手持点是 _process 里逐帧做的
func _update_hold() -> void:
	var pressing := Input.is_action_pressed("grab")
	if pressing and _held == null:
		try_grab()
	if _held != null and not pressing:
		release()

## 沿视线找可抓取刚体并抓起；成功返回 true
func try_grab() -> bool:
	_grab_ray.force_raycast_update()
	if not _grab_ray.is_colliding():
		return false
	var collider := _grab_ray.get_collider()
	if not (collider is Node) or not (collider as Node).is_in_group(Ball.GROUP):
		return false
	_held = collider as RigidBody3D
	_held.freeze = true
	# 手持期间位置由 _follow_held 每帧直接设定，若让物理插值也参与，球会被渲染在
	# "上一个物理帧"的位置上，快速转视角时会拖出一道残影
	_held.physics_interpolation_mode = Node3D.PHYSICS_INTERPOLATION_MODE_OFF
	# 手持点随视线转动时会转到玩家身下/身后（视线垂直向下时约在下方 0.8m、身后 0.25m），
	# 若不豁免这一对碰撞，玩家自己的 move_and_slide 会把穿插的球当成障碍物，把玩家顶开
	_held.add_collision_exception_with(self)
	_set_held_shadows(false)
	# 注意这里不再把球瞬移到手持点：由 _follow_held 以 hold_follow_speed 把它收进手里
	return true

## 手持期间关掉球的投影（松手时还原）。
## 球离眼睛只有约 0.5m，它投在地面/墙上的影子会以同样的速度跟着扫过去，而球本身又挡住了
## 影子的大半、只露出边缘——在视野里就是"球周围/下方有一块深色残影跟着"（用户实测反馈）。
## 第一人称手里的东西本来也不该给场景投这么大一块影子。
func _set_held_shadows(restore: bool) -> void:
	if restore:
		for geometry in _held_shadow_backup:
			if is_instance_valid(geometry):
				geometry.cast_shadow = _held_shadow_backup[geometry]
		_held_shadow_backup.clear()
		return
	if _held == null:
		return
	for child in _held.find_children("*", "GeometryInstance3D", true, false):
		var geometry := child as GeometryInstance3D
		_held_shadow_backup[geometry] = geometry.cast_shadow
		geometry.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

## 放下手持物体，并让它继承玩家当前速度（走路时撒手会顺势抛出）
func release() -> void:
	if _held == null:
		return
	_set_held_shadows(true)
	_held.remove_collision_exception_with(self)
	_held.freeze = false
	_held.physics_interpolation_mode = Node3D.PHYSICS_INTERPOLATION_MODE_INHERIT
	# 位置是我们逐帧直接设的，不重置插值的话放手瞬间会从上一个物理帧位置插过来（看着像往回弹）
	_held.reset_physics_interpolation()
	_held.linear_velocity = velocity
	_held = null

func is_holding() -> bool:
	return _held != null

func held_body() -> RigidBody3D:
	return _held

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

func get_movement_input() -> Vector2:
	var input_vec := Input.get_vector("move_left", "move_right", "move_back", "move_forward")
	var basis := global_transform.basis
	var dir := basis.x * input_vec.x + -basis.z * input_vec.y
	return Vector2(dir.x, dir.z)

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
