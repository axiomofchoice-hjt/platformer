class_name Crate
extends Grabbable

## 边长 1m 的正方体道具（`scenes/crate.tscn`）：可推动、可掉落、可抓取。
##
## 和球（ball.gd）的差别只有"有朝向"带来的两件事，各是一条规则：
##   ① **抓在手里时正对屏幕**（`held_basis_local()`）：相机坐标系里的姿态**固定 = 单位阵**，
##      玩家看到的是一个正对自己的正方形面、棱与屏幕的上下左右平行；转的过程与"飞进手里"
##      是同一帧同一个进度比例（player_controller._follow_held），所以两个动画同时开始、同时结束
##      （用户要求"一边飞到手里一边转，时间一致"）。
##   ② **放下时贴住切面**（`aligned_basis()`）：射线打到斜面/墙上时，把最接近表面法线的那个面
##      转正贴上去——这个面的**面心落在射线的交点**上、面和切面相切（位置 = 交点 + 法线 ×
##      半边长 + 余量），方块整体在表面外侧。朝向由**表面**定（切面法线），面内剩下那一个自由度
##      由**物体自己的朝向**定，不额外引入"世界水平"的约束（那会让方块在斜面上突然转一下）。
##
## ② 的"谁最接近就选谁"不需要"这是地面/这是墙"的分别：地面法线朝上、墙法线朝侧面、斜面法线朝
## 斜上，都是同一句"把最接近它的那个面转正"。夹角永远 < 55°（六个面里最近的一个轴点积 ≥ 1/√3），
## 所以最小旋转是良定义的、不会出现 180° 那种"往哪边转都一样"的不确定情形。
##
## 边长 1m 的三个后果都有实测数字：
##   - **手持位要更远**（HOLD_OFFSET）：同样放在球那个 0.8m 处，方块角半径 32° vs 垂直半视野
##     37.5°，糊满屏幕。
##   - **能当台阶**：玩家跳高 1.27m > 1m，推动到脚下就能踩上去；碰撞层与球相同（Layer 2，
##     玩家的 platform_floor_layers 不含它），所以站在上面push 不会被"移动平台"甩出去。
##   - **比球更容易卡住玩家**：它的碰撞形状是方的，棱角顶住胶囊体时 move_and_slide 会直接
##     取消位移；推动（player_controller._push_rigid_bodies）仍然是唯一的交互手段。

## 方块自己的手持位（相机坐标系，见 Grabbable.hold_offset 的说明）。取值依据是"在画面里和球
## 占的比例相当，同时整块基本看得见、又在右下角"。
## 8 个角投影的实测（16:9；手持姿态 = 正对屏幕，见 held_basis_local）：
##   当前 (0.82, −0.60, −1.70) → 横向 55.3%~90.3% 屏宽、纵向 52.9%~109.6% 屏高、中心 (67.6%, 73.0%)
##   占 **56.7%** 屏高（球的实测是 59.2%）、下沿越出底边 **9.6%**（球是 15.6%）、右边离屏边还有 10%。
## 竖直位置的**旋钮刻度**（其余不变，探针 build/.tmp-check/probe_crate_hold_screen.gd）：
##   y 每减 0.02 → 整个方块下移约 0.8% 屏高、下沿多切约 1.1% 屏高。几档读数：
##   −0.48 → 切 3.2%（v0.2.40）；−0.54 → 6.4%；**−0.60（当前）→ 9.6%**；−0.66 → 12.9%；
##   −0.72 → 16.2%（和球一样低，球是 15.6%）。
## v0.2.41 按用户"拿着的时候方块低一点"由 −0.48 调到 −0.60（下移 4.6% 屏高、多切 6.4%）。
## 横向 x / 距离 z 的刻度（另一批候选）：(0.95,−0.44,−1.65) → 56.6% 屏高但右边缘到 96%
## （真机窗口比 16:9 窄，危险）；(0.82,−0.48,−1.80) → 50.1%/完全不切但右边空 9%。
const HOLD_OFFSET := Vector3(0.82, -0.60, -1.70)


func _ready() -> void:
	# 手持位是"这一种道具"的属性（各个方块一样），写在代码里而不是场景里，改的时候理由就在旁边
	hold_offset = HOLD_OFFSET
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


## 贴住切面（见文件头 ②）
func aligned_basis(direction: Vector3) -> Basis:
	return align_face(global_transform.basis, direction)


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
