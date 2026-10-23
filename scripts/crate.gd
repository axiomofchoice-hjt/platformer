class_name Crate
extends Grabbable

## 边长 1m 的正方体道具（`scenes/crate.tscn`）：可掉落、可抓取；玩家对道具不施加任何力
## （推/顶/踩都不动，v0.2.55），只能靠抓/放/放置移动它。
##
## 手持位**和球完全一样**（同一个 `player_controller.hold_offset`），所以与球（ball.gd）的差别
## 只剩"有朝向"带来的两件事，各是一条规则：
##   ⓪ **拿在手里时整体缩到 0.51×**（`HOLD_SCALE` / `Grabbable.hold_scale`）：用户要求
##      「边长是球直径的 0.85 倍」（0.85 × 0.6m = 0.51m）。这段缩放和"飞进手里/转正"是同一帧
##      同一个进度比例，放下/放置时立即还原成 1m。
##   ① **抓在手里时正对屏幕**（`held_basis_local()`）：相机坐标系里的姿态**固定 = 单位阵**，
##      玩家看到的是一个正对自己的正方形面、棱与屏幕的上下左右平行；转的过程与"飞进手里"
##      是同一帧同一个进度比例（player_controller._follow_held），所以两个动画同时开始、同时结束
##      （用户要求"一边飞到手里一边转，时间一致"）。
##   ② **放下时贴住切面**（`placement_basis()`）：射线打到斜面/墙上时，把最接近表面法线的那个面
##      转正贴上去——这个面的**面心落在射线的交点**上、面和切面相切（位置 = 交点 + 法线 ×
##      半边长 + 余量），方块整体在表面外侧。面法线由**表面**定；绕法线剩下的那一个自由度：
##      落点所在物体是长方体（BoxShape3D，v0.2.48）时，把棱对齐到它的两条面内边，即
##      **平行/垂直**于这个长方形（`align_face_to_box()`）；否则（球等非长方体）保持 v0.2.47 的
##      "一条棱尽量指向摄像头投影"（`align_face_toward()`）。
##
## ② 的"谁最接近就选谁"不需要"这是地面/这是墙"的分别：地面法线朝上、墙法线朝侧面、斜面法线朝
## 斜上，都是同一句"把最接近它的那个面转正"。夹角永远 < 55°（六个面里最近的一个轴点积 ≥ 1/√3），
## 所以最小旋转是良定义的、不会出现 180° 那种"往哪边转都一样"的不确定情形。
##
## 边长 1m 的两个后果都有实测数字：
##   - **能当台阶**：玩家跳高 1.27m > 1m，跳上去就能踩；碰撞层与球相同（Layer 2，
##     玩家的 platform_floor_layers 不含它），所以站在上面不会被"移动平台"甩出去。
##   - **踩上去什么都不发生**（v0.2.55 起零作用力，v0.2.57 起连"冻结"也删了）：站着、走、
##     连跳、从高处砸下来都量不出位移（0.0000m）和转角（0.000°）——玩家是运动学体、站稳时
##     速度为零也不穿透，求解器没有可施加的冲量，所以不需要把它的物理关掉。
##   - **比球更容易卡住玩家**：它的碰撞形状是方的，棱角顶住胶囊体时 move_and_slide 会直接
##     取消位移；玩家推不动它，只能抓/放/放置。

## **手持位：和球是同一个点**（`player_controller.hold_offset`，相机坐标系 (0.50, −0.38, −0.80)）。
## 用户要求「拿在手里的方块中心和拿在手里的球一样」，所以本质只有一个手持位定义：v0.2.45 起
## `Grabbable` 的那个覆盖口没人用了，v0.2.56 直接删掉——"和球一样"从此是**构造上成立**的。
## 用例里另有一条**实测两个中心重合**（同一个场景里先拿球、再拿方块，比较相机坐标系里的中心；
## 顺序反过来会被"方块 release 时顶开玩家 0.30m"干扰，见 test/scene/test_crate.gd 里那条用例的注释）。
## 历史（v0.2.39~v0.2.44）：方块曾有自己的手持位 (0.95,−0.44,−1.80)，理由是"边长 1m 放在球的
## 0.8m 处角半径 32°、会糊满屏幕"；之后用户依次要求"拿着的时候方块低一点""离摄像头近一点"
## "再近"，一路把三个分量同乘系数调到 (0.41,−0.30,−0.85)；v0.2.45 用户直接给了终点：和球同心。

## 拿在手里的整体缩放（见 Grabbable.hold_scale）。**只影响拿在手里的样子**：放下/放置立即还原成
## 1.0，落点位姿、落点查询与落点预览一律按原始的 1m 算（预览画的就是放下后的真实大小）。
##
## 用户要求「边长是球直径的 0.85 倍」：球的直径 = 2 × 0.3m = 0.6m ⇒ 0.85 × 0.6 = **0.51m**，
## 所以 1m 的方块乘 0.51。这条关系由用例钉住（手持边长 == 0.85 × 场景里球的直径），以后改了球的
## 半径而这里忘了跟就会红。注：方块的半对角线 0.442m 仍比球的半径 0.30m 大 47%，
## "贴着墙走时棱角戳进墙里"的那点余量就是这么来的。
const HOLD_SCALE := 0.51


func _ready() -> void:
	# 手持缩放是"这一种道具"的属性（各个方块一样），写在代码里而不是场景里，改的时候理由就在旁边；
	# 手持位不在这里——它只有玩家那一个定义，就是球的手持点（见上面"手持位"一段）
	hold_scale = HOLD_SCALE
	super()


## 把"最接近 direction 的那个面"用**最小旋转**转正之后的姿态（其余朝向尽量保持原样）。
## 放置时贴住切面用它（见文件头 ②）。
static func align_face(basis: Basis, direction: Vector3) -> Basis:
	var target := direction.normalized()
	# 六个面法线里挑世界方向最接近 target 的那个（最近的一个轴与 target 的点积 ≥ 1/√3 > 0，
	# 所以最短弧的转角 < 55°，不存在 180° 的退化情形）
	var best := basis.x.normalized()
	for axis in [basis.x, -basis.x, basis.y, -basis.y, basis.z, -basis.z]:
		if axis.dot(target) > best.dot(target):
			best = axis.normalized()
	var axis_of_rotation := best.cross(target)
	if axis_of_rotation.is_zero_approx():
		return basis           # 这个面已经正对 target，不用转
	# 世界空间的旋转左乘到姿态上：把局部轴 best 转到 target（右手法则，转角取 [0, π]）
	return Basis(Quaternion(axis_of_rotation.normalized(),
		acos(clampf(best.dot(target), -1.0, 1.0)))) * basis


## 放置的完整朝向：先把面贴到切面，再决定面内朝向（v0.2.48）：
##   - support_basis 非零（落点所在物体是长方体）→ 棱平行/垂直于它的两条面内边；
##   - 否则 → 一条棱尽量指向摄像头（v0.2.47）。
## support_basis 由 Grabbable.box_basis_of() 给；`Grabbable.NO_SUPPORT`（零基）= 不是长方体。
func placement_basis(point: Vector3, normal: Vector3, eye_position: Vector3,
		support_basis: Basis) -> Basis:
	var n := normal.normalized()
	if support_basis.determinant() != 0.0:
		return align_face_to_box(global_transform.basis, n, support_basis)
	return align_face_toward(global_transform.basis, n, point, eye_position)


## 贴面后切面内的两条棱方向（u, v）。face 有一个轴正好是法线，另外两个就是这两条；
## 先找哪个轴是法线，剩下的两个才参与面内朝向的比较。
static func _in_plane_axes(face: Basis, normal: Vector3) -> Array[Vector3]:
	var axes: Array[Vector3] = [face.x, face.y, face.z]
	var normal_axis := 0
	for i in 3:
		if absf(axes[i].dot(normal)) > absf(axes[normal_axis].dot(normal)):
			normal_axis = i
	return [axes[(normal_axis + 1) % 3], axes[(normal_axis + 2) % 3]]


## 贴面之后绕法线转一次：在两条棱的 ± 方向里挑一个，转到 targets 里与它最接近的方向上，
## 取转角最小的组合（≤45°）。`align_face_toward()` 与 `align_face_to_box()` 只负责准备 targets，
## "怎么转"的规则只有这一份——两条规则以前各写了一遍挑轴/算角，改一处很容易忘另一处。
static func _rotate_in_plane(face: Basis, normal: Vector3, targets: Array[Vector3]) -> Basis:
	var n := normal.normalized()
	var axes := _in_plane_axes(face, n)
	var best_angle := INF
	for axis in axes:
		for target in targets:
			var angle := atan2(n.dot(axis.cross(target)), axis.dot(target))
			if absf(angle) < absf(best_angle):
				best_angle = angle
	if not is_finite(best_angle):
		return face
	return Basis(n, best_angle) * face


## 纯函数版（见 `placement_basis()`）：先 `align_face()` 把最近的面转到 normal 上，
## 再绕 normal 转一次，使**切面内**的一条棱指向"落点 → 摄像头"的投影方向。
##
## 为什么只能"尽量"：摄像头一般不在切面里（比如站在地板上方），所以"落点 → 摄像头"
## 有一个垂直于切面的分量，任何切面内的棱都消不掉它；能对齐的是投影方向，剩下的
## 夹角就是摄像头与切面的几何关系，不是这里能选的。
##
## 四个候选（±u、±v，u/v 是贴面后剩下的两条棱方向）里挑投影方向最接近的那个，
## 再转它到投影方向上。挑最近的那个等价于"绕法线转得最少"，所以转角 ≤45°
## （四个候选每隔 90° 一个，最近的一个必在半格内）；这也让方块不会在镜头前
## 毫无必要地翻半圈。
static func align_face_toward(basis: Basis, normal: Vector3, point: Vector3,
		eye_position: Vector3) -> Basis:
	var n := normal.normalized()
	var face := align_face(basis, n)
	# 摄像头就在落点上（或调用方没给位置）：没有"朝哪"可言，保留原来的最小旋转
	if not eye_position.is_finite():
		return face
	var to_eye := eye_position - point
	var planar := to_eye - n * to_eye.dot(n)
	if planar.length_squared() < 0.000001:
		return face
	var targets: Array[Vector3] = [planar.normalized()]
	return _rotate_in_plane(face, n, targets)


## 纯函数版（v0.2.48）：贴面后把棱对齐到长方体支持面的两条边。
## support_basis 是长方体碰撞形状的世界姿态；这个面的法线已经由 normal 给出，
## 所以只取与 normal 垂直的两条轴 a/b 当长方形的边。方块贴面后的两条棱是 u/v，
## 在 (u→±a/±b, v→±a/±b) 的组合里挑转角最小的那个——结果就是棱与长方形的边
## 平行/垂直，而且转角 ≤45°（两组正交方向之间必有一对夹角 ≤45°）。
static func align_face_to_box(basis: Basis, normal: Vector3, support_basis: Basis) -> Basis:
	var n := normal.normalized()
	var face := align_face(basis, n)

	# 先找支持面里与法线最平行的那个轴（它就是面的法线轴），另外两个才是矩形的边。
	# 不能简单地"取前两个投影"：法线稍微偏离轴时，法线轴自己也会留下一点投影，
	# 会把真正的边挤掉。
	var box_axes: Array[Vector3] = [support_basis.x, support_basis.y, support_basis.z]
	var normal_index := 0
	for i in 3:
		if absf(box_axes[i].dot(n)) > absf(box_axes[normal_index].dot(n)):
			normal_index = i
	var a := Vector3.ZERO
	var b := Vector3.ZERO
	for i in 3:
		if i == normal_index:
			continue
		var planar := box_axes[i] - n * box_axes[i].dot(n)
		if planar.length_squared() < 0.000001:
			continue
		planar = planar.normalized()
		if a.is_zero_approx():
			a = planar
		elif b.is_zero_approx():
			b = planar
	if a.is_zero_approx() or b.is_zero_approx():
		return face
	# 投影误差可能让 a/b 差一点点不正交；用 b 去掉 a 的分量，退化就放弃
	var b_ortho := b - a * b.dot(a)
	if b_ortho.length_squared() < 0.5:
		return face
	b = b_ortho.normalized()

	var targets: Array[Vector3] = [a, -a, b, -b]
	return _rotate_in_plane(face, n, targets)


## **抓在手里时正对屏幕**：相机坐标系里的姿态固定 = 单位阵（相机系 +Z 朝屏幕里，所以方块的
## 某个面正对玩家、棱与屏幕的上下左右平行）。因为是在**相机坐标系**里定的，转视角时它跟着视角
## 一起转 → 在画面里纹丝不动，而且**任何抓取姿势都长一个样**。
##
## 为什么不是"把面转向眼睛所在的那个点"（v0.2.39 的第一版，实机被用户否掉"拿在手里的方向不对"）：
## 方块悬在画面右下角、眼睛在它的**左上**方，面朝"点"等于让方块朝左上倾斜——实测手持位
## (0.95, −0.44, −1.80) 下"方块→眼睛"方向是 (−0.454, 0.210, 0.861)，于是方块在屏幕上
## **滚转 12.4°**（实机 F12 截图量到的方格上沿斜率约 11°），看着就是个歪着的方块。
## 更糟的是滚多少还取决于**抓它时你站在哪、朝哪看、方块当时是躺着还是歪着**——同一个方块、
## 同一个手持位，每次拿起来的样子都不一样。面朝"视线的方向"则是确定的：永远正对屏幕。
func held_basis_local(_camera_basis: Basis) -> Basis:
	return Basis()


## 落点预览画成**线框方块**：位置和朝向就是放下后的位姿（球那边的线框球看不出朝向，
## 方块必须能看出会以哪个面、转到什么角度落下去）。尺寸从自己的碰撞形状读，只此一处来源。
func show_preview(preview: PlacementPreview, pose: Transform3D) -> void:
	var size := Vector3.ONE
	if _shape is BoxShape3D:
		size = (_shape as BoxShape3D).size
	preview.show_box(pose, size)
