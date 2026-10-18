extends GutTest

## 方块朝向的**纯数学**契约：`Crate.align_face()` —— 把"最接近目标方向的那个面"用**最小旋转**
## 转正；`Crate.align_face_toward()`（v0.2.47）—— 贴面之后再绕法线转一次，让切面内的一条棱
## 尽量指向摄像头。放置用的是后者（场景级行为见 test/scene/test_crate.gd）。
##
## 这两条都是纯几何，不碰物理：贴面算错、面内转角算错，场景用例会一起红，但在这里能
## 直接量"四个候选里选了哪个""投影方向对不对"，不用等物理帧。

const EPS := 0.0001
## 六个面法线里离目标最近的那个，与目标的夹角上界：acos(1/√3) = 54.7356°
const MAX_ANGLE := 54.7356


## 把一个姿态的六个面法线都取出来（用来找"哪个面指向目标"）
func _face_normals(basis: Basis) -> Array[Vector3]:
	return [basis.x, -basis.x, basis.y, -basis.y, basis.z, -basis.z]


## 六个面里与 direction 最贴合的那个的点积（= 1 表示某个面正好指向它）
func _best_face_dot(basis: Basis, direction: Vector3) -> float:
	var best := -2.0
	for axis in _face_normals(basis):
		best = maxf(best, axis.dot(direction))
	return best


## 两次姿态之间的转角（度）
func _angle_between(from: Basis, to: Basis) -> float:
	return rad_to_deg(from.get_rotation_quaternion().angle_to(to.get_rotation_quaternion()))


## 切面内的 4 条棱方向（±u、±v）里与 direction 最贴合的那个的点积。
## 只取与法线垂直的轴：另外两个方向是立着的棱（与法线平行），不在切面里。
func _best_in_plane_edge_dot(basis: Basis, normal: Vector3, direction: Vector3) -> float:
	var best := -2.0
	for axis in _face_normals(basis):
		if absf(axis.dot(normal)) < 0.5:
			best = maxf(best, axis.dot(direction))
	return best


## "落点 → 摄像头"在切面上的投影方向（单位向量）
func _planar_camera_dir(point: Vector3, normal: Vector3, eye: Vector3) -> Vector3:
	var n := normal.normalized()
	var d := eye - point
	return (d - n * d.dot(n)).normalized()


## 长方体支持面里与法线垂直的两条边（单位向量）
func _box_face_axes(box_basis: Basis, normal: Vector3) -> Array[Vector3]:
	var axes: Array[Vector3] = []
	for axis: Vector3 in [box_basis.x, box_basis.y, box_basis.z]:
		var planar := axis - normal * axis.dot(normal)
		if planar.length_squared() > 0.000001:
			axes.append(planar.normalized())
	return axes


## 方块每条面内棱与 targets 里最接近的一条的 |dot| 取最小；1 = 全部平行/垂直
func _worst_edge_alignment(basis: Basis, normal: Vector3, targets: Array[Vector3]) -> float:
	var worst := 1.0
	for axis in [basis.x, -basis.x, basis.y, -basis.y, basis.z, -basis.z]:
		if absf(axis.dot(normal)) < 0.5:
			var best := 0.0
			for target in targets:
				best = maxf(best, absf(axis.dot(target)))
			worst = minf(worst, best)
	return worst


func _assert_orthonormal(basis: Basis, why: String) -> void:
	assert_almost_eq(basis.determinant(), 1.0, EPS,
		"%s：必须是纯旋转（行列式 +1，不能出镜像），实测 %.6f" % [why, basis.determinant()])
	assert_almost_eq(basis.x.length(), 1.0, EPS, "%s：X 轴应是单位向量" % why)
	assert_almost_eq(basis.y.length(), 1.0, EPS, "%s：Y 轴应是单位向量" % why)
	assert_almost_eq(basis.z.length(), 1.0, EPS, "%s：Z 轴应是单位向量" % why)
	assert_almost_eq(basis.x.dot(basis.y), 0.0, EPS, "%s：三轴必须两两垂直" % why)
	assert_almost_eq(basis.x.dot(basis.z), 0.0, EPS, "%s：三轴必须两两垂直" % why)
	assert_almost_eq(basis.y.dot(basis.z), 0.0, EPS, "%s：三轴必须两两垂直" % why)


func test_a_face_that_already_points_at_the_target_is_not_touched() -> void:
	var aligned := Crate.align_face(Basis.IDENTITY, Vector3.RIGHT)
	assert_true(aligned.is_equal_approx(Basis.IDENTITY),
		"方块已经有一个面正对目标时不该转（实测 %s）" % aligned)


func test_the_nearest_face_is_rotated_exactly_onto_the_target() -> void:
	# 目标在 +X 与 +Y 之间 45°：最近的是 +X 面，绕 Z 转 45° 正好贴上
	var direction := Vector3(1, 1, 0).normalized()
	var aligned := Crate.align_face(Basis.IDENTITY, direction)
	assert_almost_eq(aligned.x.dot(direction), 1.0, EPS,
		"+X 面应精确指向目标方向（实测点积 %.6f）" % aligned.x.dot(direction))
	assert_almost_eq(_angle_between(Basis.IDENTITY, aligned), 45.0, 0.01,
		"最小旋转就是两者之间的夹角 45°（实测 %.3f°）")


func test_the_signed_face_is_used_when_the_target_points_down() -> void:
	# 目标朝下时该用 −Y 面：原姿态本来就满足，不该被转成"用 +Y 面翻过去"
	var aligned := Crate.align_face(Basis.IDENTITY, Vector3.DOWN)
	assert_almost_eq(-aligned.y.dot(Vector3.DOWN), 1.0, EPS, "−Y 面应指向下方")
	assert_true(aligned.is_equal_approx(Basis.IDENTITY), "已经贴合的朝向不该被改动")


func test_a_tilted_cube_gets_the_shortest_arc_onto_the_target() -> void:
	# 随便摆一个歪掉的姿态，目标取"接近它的 +Z 面"的方向
	var basis := Basis(Vector3(0.3, 1.0, 0.2).normalized(), deg_to_rad(37.0)) \
		* Basis(Vector3.UP, deg_to_rad(20.0))
	var direction := (basis.z + Vector3(0.0, 0.3, 0.1)).normalized()
	var aligned := Crate.align_face(basis, direction)

	assert_almost_eq(_best_face_dot(aligned, direction), 1.0, EPS,
		"转完必须正好有一个面指向目标（实测 %.6f）" % _best_face_dot(aligned, direction))
	assert_lt(_angle_between(basis, aligned), MAX_ANGLE + 0.01,
		"转角不能超过「最近的面」与目标的夹角上界 %.2f°（实测 %.3f°）" % [
			MAX_ANGLE, _angle_between(basis, aligned)])
	_assert_orthonormal(aligned, "歪姿态对齐后")


func test_align_face_is_orthonormal_for_directions_all_around() -> void:
	# 扫一圈方向：任何方向都必须得到"纯旋转 + 有一个面正对"。这条同时挡住两类错法——
	# 用叉积当旋转轴时的退化（平行时为零向量）、以及顺手用 Basis.looking_at 带来的镜像/翻转。
	var checked := 0
	for phi_deg in range(0, 360, 30):
		for theta_deg in range(-80, 81, 20):
			var phi := deg_to_rad(float(phi_deg))
			var theta := deg_to_rad(float(theta_deg))
			var direction := Vector3(cos(theta) * cos(phi), sin(theta), cos(theta) * sin(phi))
			var basis := Basis(Vector3.FORWARD, deg_to_rad(float(phi_deg % 90))) \
				* Basis(Vector3.RIGHT, deg_to_rad(float(theta_deg % 45)))
			var aligned := Crate.align_face(basis, direction)
			_assert_orthonormal(aligned, "方向 %s" % direction)
			assert_almost_eq(_best_face_dot(aligned, direction), 1.0, EPS,
				"方向 %s：必须有一个面正对它（实测 %.6f）" % [
					direction, _best_face_dot(aligned, direction)])
			checked += 1
	assert_gt(checked, 100, "应该扫过足够多的方向（实测 %d 个）" % checked)


func test_align_face_is_idempotent() -> void:
	# 每渲染帧都会拿"当前姿态"再算一次目标（手持期间与位置动画一起推进），
	# 已经对齐的姿态再对齐一次必须原样返回，否则方块会在手里永远微微地转
	var direction := Vector3(0.4, -1.0, 0.25).normalized()
	var once := Crate.align_face(Basis.IDENTITY, direction)
	var twice := Crate.align_face(once, direction)
	assert_true(twice.is_equal_approx(once),
		"再对齐一次不应改变姿态（实测转角 %.6f°）" % _angle_between(once, twice))


func test_normalizing_the_direction_does_not_matter() -> void:
	# 调用方给的可能是没归一化的向量（眼睛方向、表面法线），结果必须一样
	var direction := Vector3(0.4, -1.0, 0.25)
	var unit := Crate.align_face(Basis.IDENTITY, direction.normalized())
	var raw := Crate.align_face(Basis.IDENTITY, direction)
	assert_true(raw.is_equal_approx(unit), "非单位向量与归一化后应给出同一姿态")


# --- 放置时的面内朝向（v0.2.47）：切面上的一条棱尽量指向摄像头 -------------------

func test_placement_turns_an_edge_toward_the_camera() -> void:
	var normal := Vector3.UP
	var point := Vector3(1.0, 0.0, 2.0)
	var eye := Vector3(3.0, 2.5, 6.0)
	var placed := Crate.align_face_toward(Basis.IDENTITY, normal, point, eye)
	var planar := _planar_camera_dir(point, normal, eye)
	assert_almost_eq(_best_face_dot(placed, normal), 1.0, EPS,
		"贴面这一步不能丢：必须有一个面正对法线（实测 %.6f）" % _best_face_dot(placed, normal))
	assert_almost_eq(_best_in_plane_edge_dot(placed, normal, planar), 1.0, EPS,
		"切面上应有一条棱精确指向摄像头投影方向（实测点积 %.6f）" % _best_in_plane_edge_dot(
			placed, normal, planar))
	_assert_orthonormal(placed, "贴面 + 指向摄像头")


func test_the_chosen_edge_is_the_closest_of_the_four_candidates() -> void:
	# 四个候选（±u、±v）里挑投影方向最接近的那个，等价于绕法线转得最少（≤45°）；
	# 选完还要真的转过去，不能只是"挑了个候选"。
	var normal := Vector3(0.3, 0.8, -0.5).normalized()
	var basis := Basis(Vector3(0.2, 1.0, 0.4).normalized(), deg_to_rad(33.0))
	var point := Vector3(0.4, -0.2, 1.3)
	var eye := Vector3(-2.0, 1.0, 4.0)
	var face := Crate.align_face(basis, normal)
	var placed := Crate.align_face_toward(basis, normal, point, eye)
	var yaw := _angle_between(face, placed)
	assert_lte(yaw, 45.0 + 0.01,
		"面内转角应取四个候选里最小的（≤45°，实测 %.4f°）" % yaw)
	assert_almost_eq(_best_in_plane_edge_dot(placed, normal,
			_planar_camera_dir(point, normal, eye)), 1.0, EPS,
		"转角最小的那个候选必须真的转到投影方向上")
	_assert_orthonormal(placed, "歪姿态 + 摄像头")


func test_camera_on_the_face_normal_keeps_the_face_only_pose() -> void:
	# 摄像头正好在落点的法线方向上：投影为零，面内没有"更该朝哪"的方向，
	# 保留 align_face 的最小旋转（确定性，不能随手转一个角度）
	var normal := Vector3(0.2, 0.9, 0.3).normalized()
	var point := Vector3(1.0, 2.0, 3.0)
	var eye := point + normal * 4.0
	var face := Crate.align_face(Basis.IDENTITY, normal)
	var placed := Crate.align_face_toward(Basis.IDENTITY, normal, point, eye)
	assert_true(placed.is_equal_approx(face),
		"投影为零时应原样保留贴面姿态（实测差 %.6f°）" % _angle_between(face, placed))


func test_degenerate_camera_positions_fall_back_to_the_face_only_pose() -> void:
	var normal := Vector3.UP
	var point := Vector3(0.2, 0.0, -0.1)
	var face := Crate.align_face(Basis.IDENTITY, normal)
	assert_true(Crate.align_face_toward(Basis.IDENTITY, normal, point, point
			).is_equal_approx(face), "摄像头与落点重合时不该产生 NaN 或乱转")
	assert_true(Crate.align_face_toward(Basis.IDENTITY, normal, point, Vector3.INF
			).is_equal_approx(face), "调用方没给摄像头位置时应退化成只贴面")


func test_camera_distance_does_not_change_the_pose() -> void:
	# 用的是"落点 → 摄像头"的**方向**，不是距离：同方向、不同距离必须给出同一姿态
	var point := Vector3(0.3, 0.1, -0.4)
	var normal := Vector3(0.2, 0.9, 0.3).normalized()
	var offset := Vector3(1.0, 0.4, 0.6)
	var near := Crate.align_face_toward(Basis.IDENTITY, normal, point, point + offset)
	var far := Crate.align_face_toward(Basis.IDENTITY, normal, point, point + offset * 12.0)
	assert_true(near.is_equal_approx(far),
		"同方向不同距离应给出同一姿态（实测差 %.6f°）" % _angle_between(near, far))


func test_placement_basis_is_orthonormal_for_normals_and_cameras_all_around() -> void:
	# 扫一圈法线与摄像头方向：任何组合都必须是"纯旋转 + 一个面正对法线 + 一条棱指向投影"。
	# 这条同时挡住投影为零时的 NaN、叉积退化、以及绕错轴导致的镜像/翻转。
	var checked := 0
	for phi_deg in range(0, 360, 45):
		for theta_deg in range(-60, 61, 30):
			var phi := deg_to_rad(float(phi_deg))
			var theta := deg_to_rad(float(theta_deg))
			var normal := Vector3(cos(theta) * cos(phi), sin(theta), cos(theta) * sin(phi))
			var point := Vector3(0.2, 0.1, -0.3)
			var eye := point + normal * 2.0 + Vector3(1.0, 0.5, 0.75)
			var planar := _planar_camera_dir(point, normal, eye)
			if planar.is_zero_approx():
				continue
			var placed := Crate.align_face_toward(Basis.IDENTITY, normal, point, eye)
			_assert_orthonormal(placed, "法线 %s" % normal)
			assert_almost_eq(_best_face_dot(placed, normal), 1.0, EPS,
				"法线 %s：必须有一个面正对它" % normal)
			assert_almost_eq(_best_in_plane_edge_dot(placed, normal, planar), 1.0, 0.001,
				"法线 %s：必须有一条棱指向摄像头投影" % normal)
			checked += 1
	assert_gt(checked, 30, "应该扫过足够多的法线/摄像头组合（实测 %d 个）" % checked)


# --- 长方体支持面（v0.2.48）：棱平行/垂直于长方形的边 -------------------------

func test_box_support_aligns_the_crate_edges_to_the_rectangle() -> void:
	var normal := Vector3.UP
	var box_basis := Basis(Vector3.UP, deg_to_rad(30.0))     # 长方形绕竖轴转 30°
	var placed := Crate.align_face_to_box(Basis.IDENTITY, normal, box_basis)
	var axes := _box_face_axes(box_basis, normal)
	assert_eq(axes.size(), 2, "长方体的面应有两条边")
	assert_almost_eq(_best_face_dot(placed, normal), 1.0, EPS,
		"贴面这一步不能丢：必须有一个面正对法线")
	assert_almost_eq(_worst_edge_alignment(placed, normal, axes), 1.0, EPS,
		"方块的棱必须平行/垂直于长方形的两条边（实测最小对齐 %.6f）" % _worst_edge_alignment(
			placed, normal, axes))
	assert_almost_eq(_angle_between(Crate.align_face(Basis.IDENTITY, normal), placed),
		30.0, 0.01, "对齐到转 30° 的长方形只需绕法线转 30°")
	_assert_orthonormal(placed, "长方体对齐")


func test_box_support_picks_the_smallest_of_the_four_alignments() -> void:
	# 长方形转 50°，方块的棱在 0°/90°：对齐它有 40°（90°→50°）和 50°（0°→50°）两种，
	# 必须挑 40° 那个，才能既是平行/垂直、又转得最少。
	var normal := Vector3.UP
	var box_basis := Basis(Vector3.UP, deg_to_rad(50.0))
	var placed := Crate.align_face_to_box(Basis.IDENTITY, normal, box_basis)
	var axes := _box_face_axes(box_basis, normal)
	assert_almost_eq(_worst_edge_alignment(placed, normal, axes), 1.0, EPS,
		"棱必须对齐长方形")
	var yaw := _angle_between(Crate.align_face(Basis.IDENTITY, normal), placed)
	assert_almost_eq(yaw, 40.0, 0.01,
		"四个对齐组合里应取转角最小的 40°（实测 %.4f°）" % yaw)
	assert_lte(yaw, 45.0 + 0.01, "长方体对齐的转角也不会超过 45°")


func test_box_support_handles_a_tilted_rectangle() -> void:
	# 任意倾斜的长方体：法线取它的一个面轴，另外两个轴就是这个面的两条边
	var box_basis := Basis(Vector3(0.2, 1.0, 0.3).normalized(), deg_to_rad(37.0)) \
		* Basis(Vector3.UP, deg_to_rad(20.0))
	var normal := box_basis.y
	var crate_basis := Basis(Vector3(0.4, -0.2, 1.0).normalized(), deg_to_rad(23.0))
	var placed := Crate.align_face_to_box(crate_basis, normal, box_basis)
	var axes := _box_face_axes(box_basis, normal)
	assert_almost_eq(_best_face_dot(placed, normal), 1.0, EPS,
		"倾斜长方体的面法线也必须对上")
	assert_almost_eq(_worst_edge_alignment(placed, normal, axes), 1.0, 0.001,
		"棱应平行/垂直于倾斜长方体的两条边")
	var yaw := _angle_between(Crate.align_face(crate_basis, normal), placed)
	assert_lte(yaw, 45.0 + 0.01, "转角应取四个候选里最小的（实测 %.4f°）" % yaw)
	_assert_orthonormal(placed, "倾斜长方体对齐")


func test_box_support_with_a_degenerate_basis_falls_back_to_the_face() -> void:
	# 零基 = 不是长方体；这个纯函数本身也应当安全退化成只贴面
	var normal := Vector3.UP
	var face := Crate.align_face(Basis.IDENTITY, normal)
	assert_true(Crate.align_face_to_box(Basis.IDENTITY, normal, Grabbable.NO_SUPPORT).is_equal_approx(face),
		"没有长方体支持时不该产生 NaN 或乱转")


func test_box_basis_of_detects_box_shapes_and_ignores_spheres() -> void:
	var box_body := StaticBody3D.new()
	var box_shape := CollisionShape3D.new()
	box_shape.shape = BoxShape3D.new()
	box_body.add_child(box_shape)
	add_child_autofree(box_body)
	box_body.position = Vector3(1.0, 2.0, 3.0)
	box_body.rotation = Vector3(0.1, 0.2, 0.3)
	var box_basis := Grabbable.box_basis_of(box_body)
	assert_ne(box_basis.determinant(), 0.0, "BoxShape3D 应被识别为长方体")
	assert_almost_eq(box_basis.y.length(), 1.0, EPS)

	var sphere_body := StaticBody3D.new()
	var sphere_shape := CollisionShape3D.new()
	sphere_shape.shape = SphereShape3D.new()
	sphere_body.add_child(sphere_shape)
	add_child_autofree(sphere_body)
	assert_true(Grabbable.box_basis_of(sphere_body).is_equal_approx(Grabbable.NO_SUPPORT),
		"球不是长方体，应返回零基（让方块回退到摄像头规则）")
