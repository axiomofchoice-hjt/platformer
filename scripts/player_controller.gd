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
## 手持物体的跟随速度（m/s）。不设上限时球会随视角瞬移（一帧跳到手持点），
## 甩视角时看着像残影；限制成固定速度后球是"跟"过去的，约 950°/s 以内的转视角速度能完全跟上
@export var hold_follow_speed := 14.0
## 推动撞到的刚体的强度（1.0 = 一帧内让物体达到玩家的推动速度）
@export_range(0.0, 1.0, 0.05) var push_gain := 1.0

@onready var _camera: Camera3D = $Camera3D
@onready var _grab_ray: RayCast3D = $Camera3D/GrabRay

var _held: RigidBody3D = null
## 手持期间被临时关掉的投影（GeometryInstance3D -> 原 cast_shadow），松手时还原
var _held_shadow_backup := {}

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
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
## 每渲染帧都更新，球若只在物理帧里更新，高刷屏上球相对视角会一顿一顿地跳（就是"残影"）。
func _process(delta: float) -> void:
	_follow_held(delta)

## 把球朝手持点挪一步，位移不超过 hold_follow_speed * delta：
## 甩视角时球会短暂落后再追上来，而不是瞬移过去。
func _follow_held(delta: float) -> void:
	if _held == null:
		return
	_held.global_position = _held.global_position.move_toward(
		hold_point(), hold_follow_speed * delta)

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
	# 手持期间位置由 _follow_held 每帧直接设定，物理插值会把它渲染在"上一个物理帧"的位置上，
	# 快速转视角时会拖出一道残影（项目当前没开物理插值，这两行是防止以后开了踩坑）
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

## 手持点在全局空间中的位置（视线中心下方）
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
	_camera.rotation.x = clampf(_camera.rotation.x - relative.y * mouse_sensitivity, -PI / 2.0, PI / 2.0)
