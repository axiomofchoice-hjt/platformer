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
## 梯子上的攀爬/水平移动速度（m/s，上/下/横移同一个数）。v0.2.79：走速 5.612 的 53.5%，
## 4m 柱爬 1.33s。v0.2.82 起这个速度也用于接触区里的水平移动，并按输入方向**分速度**：
## 朝里分量 = 先水平贴向梯子、贴到最里面后转成向上；横向分量 = 始终水平；朝外分量 = 水平。
## 所以斜着按 W+A 时向上和横移各 3.0/√2 ≈ 2.12 m/s（总量仍是 3.0）。
## v0.2.84 起竖直方向是：空格 = 向上、Shift = 停住、其余（包括不按键）= 自动向下，
## 三种情况都用这个速度；Shift 的优先级低于向上（空格/朝里顶墙）。
@export var climb_speed := 3.0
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

## 投掷雪球（v0.2.69，**v0.2.70 起不再绑键**：右键让给钩索）。雪球自己的速度/重力/命中消失
## 都在 snowball.gd 里，这里只负责"从眼睛前方沿视线扔出去"。功能本身没有删（用户说的是
## "暂时移除"），`throw_snowball()` 仍可直接调用、用例仍钉着它的弹道与命中。
const SNOWBALL_SCENE := preload("res://scenes/snowball.tscn")
## 出手点沿视线向前多远（m）。0.3 是玩家胶囊体半径，水平看时 0.6 保证出生点已经在身体外；
## 低头 90° 时它会落在胶囊体内部，靠雪球的 mask（不含玩家层 4）+ 投掷者豁免处理。
## 顶着墙扔时出生点可能已经在墙里，那一下会按"碰到东西"立刻消失——这是预期行为。
const THROW_ORIGIN_OFFSET := 0.6

## 钩索（v0.2.70）：右键把玩家和**关卡里摆好的固定悬挂点**（`scripts/grapple_anchor.gd`，
## class_name `GrappleAnchor`，组 "grapple_anchors"）连起来。
##
## 锚点不再跟着玩家、也不再凭空算（v0.2.70~v0.2.73 是"按下那一刻在头顶上方 6m 算出来的点"）：
## 用户要求「悬挂点是一个固定点，要求玩家距离它足够近的时候才能右键连接，如果有多个可以连就取
## 玩家视角方向夹角最小的」。于是规则变成两条——① 绳扣到锚点的距离 ≤ GRAPPLE_RANGE 才连得上；
## ② 够得着的锚点里取**视线方向夹角最小**的那个（见 `find_grapple_anchor()`）。
## 绳子本身在 `scripts/grapple_rope.gd`（GrappleRope），这里只管选锚点、绳长和约束。
##
## 绳长 = 锚点到**胸前绳扣**（胶囊体中心前 0.55m，见 GRAPPLE_HARNESS_FORWARD）的距离，
## 按下那一刻现取，之后固定（锚点在头顶正上方 6m 时站着挂是 6.9219m = √(6.9² + 0.55²)）。
## 于是玩家被约束在一个球面上：离锚点超过绳长就被拉回球面、向外的径向速度被删掉
## （切向动量留着 → 摆荡）；比绳长更靠近锚点（跳起来）时什么都不做，绳子会松下来。

## 能连上的最远距离（m）：从**胸前绳扣**（绳子真正挂的地方）到锚点。
##
## 用户要的是"距离它足够近的时候才能右键连接"。14 是照着关卡里那 5 个锚点的位置定的：
## 站在出生点（落地后绳扣在 (-8, 0.9, -0.55)），到 5 个锚点是
## **7.51 / 11.40 / 16.09 / 10.27 / 18.51m**——开局就有 3 个够得着（选择规则马上起作用），
## 另外 2 个要往东/东南走一两米才进范围。这个数是**按关卡量出来的**，改锚点位置就该回来看一眼
## （用例钉了"开局正好 3 个"这条）。
const GRAPPLE_RANGE := 14.0

## 绳子挂在玩家身上的点，从胶囊体中心**往前**挪这么多（m）——像挂在胸前的绳扣上。
##
## 为什么要往前挪：锚点基本都在头顶上方，绳子要是从胶囊体中心拉上去，就笔直穿过相机
## （第一人称的相机正好在身体轴线上、比中心高 0.72m）。实测截图（lavapipe 真渲染）里那
## 不是一根绳子，而是一块糊在正中偏上的深灰八边形：near plane 切在了那段圆柱里面。
## 往外 0.55m = 胶囊半径 0.3m 再远 0.25m，绳子从画面下缘之外开始往上走、近端也不会糊成
## 一条把屏幕劈开的宽带了（低头/抬头都不会有一根圆柱穿过眼睛）。
const GRAPPLE_HARNESS_FORWARD := 0.55

## 挂着绳时输入给的**切向推力**（m/s²）：沿球面切、不沿径向——像脚在球面上蹬。
##
## 为什么不能继续用空中控制那句 `velocity.x = dir.x * move_speed`（v0.2.70 第一版就是那样写的）：
## 那句把水平速度**钉死**成 5.6m/s，所以按住前进时玩家不是"被重力荡下来"，而是在球面上
## **匀速往上滑**——实测 120 帧沿球面爬 5.36m，爬到头（锚点高度）为止，永远不回摆；
## 不按方向键则水平速度每帧被清 0，挂上去就是个不动的挂件。两种情况都荡不起来（v0.2.71 修正）。
##
## 换成推力以后，摆的动力学全部交给重力和绳子的径向约束，输入只负责"蹬一下"给能量：
## 按住前进 = 沿切向持续受一个恒力，等价于把重力场朝输入方向倾斜 atan(a/g) = atan(4/24) = 9.5°，
## 所以从静止蹬起来的样子是：摆到 19°（升 0.38m）、荡回竖直、再摆过去——是振荡，不是匀速爬。
## 切向分量按 `input − normal·(input·normal)` 原样取（不归一化）：贴着球面时它是 cosθ，
## 也就是说摆到水平位置时这个力自然就蹬不动了，不需要另外写一条限制。
##
## 值：v0.2.71 的 16 → v0.2.72 的 8 → **v0.2.73 的 4**（用户两轮反馈「悬挂的时候方向键对速度
## 影响太大了」「再小点」）。实测对比（站着挂上、按住前进 10s，60Hz，`probe_swing_force.gd`）：
##   16 → 摆幅 3.66m（62°）、水平速度峰值 6.09m/s（比走速还快）
##    8 → 摆幅 1.10m（33°）、峰值 3.22m/s（走速的 57%）
##    4 → 摆幅 0.38m（19°）、峰值 2.19m/s（走速的 39%）
## 空中挂着（没有地面"蹬地"那一下）更小：4 只有 0.19m。这条是"方向键有多大劲"的总旋钮。
const GRAPPLE_ACCEL := 4.0

## 方向键能"蹬"到的**能量上限**（J/kg，机械能 = ½v² + g·h，h = 高于球面最低点的高度），
## **从挂上那一刻的机械能算起**（见 `_swing_energy_base`）。超过它，方向键就**再也不起作用**，
## 摆只剩下自己已有的动量。
##
## 为什么按能量限而不是按速度限：只限速度的话，蹬在"摆到最高点、速度接近 0"的那一段照样能加
## 能量——实测把上限写成 `velocity.length() < 10` 时，来回按依然泵到 **9.34m / 110°**
## （速度 19.4m/s、绕着锚点转圈）。按能量限才真的是"最多蹬到这么高"。
##
## 50 J/kg 等价于最低点 10 m/s，即振幅 **2.08m**：比"按住不放"能到的 1.10m 高一截（来回按着泵
## 有意义），但到顶就停，不会再长。带着更快速度从外面荡进来的（跑、跳下来、被道具撞飞）不受这条
## 限制，它只管"方向键能加多少"。
##
## **v0.2.74 改成"从挂上那一刻算起"**：锚点从"永远在头顶正上方"变成关卡里摆的固定点之后，
## 玩家常常站在球的**侧面**挂上——从出生点连 ④ 时离球面最低点已经 3.67m（**88 J/kg**），
## 按绝对上限 50 算，方向键一挂上就是"额度用尽"：实测按住前进 240 帧**一动不动**
## （人还站在地上、速度 0.0000）。改成相对额度后，那个姿势下按键照样有 2.08m 的爬升额度，
## 而"按住方向键不能绕着锚点转圈"这条不受影响（绕一圈要 g·L ≈ 246 J/kg）。
## **已知代价**：额度按每次挂上重算，所以"荡到高处松手、立刻再挂"可以一次攒 50 J/kg
## 往上抬（要连着做四五次才够绕锚点一圈）；这是相对额度的固有代价，记在这里而不是假装没有。
const GRAPPLE_MAX_ENERGY := 50.0

## 绳子绷紧时给玩家的阻尼（1/s），和拴球 `TetherBall.ROPE_BALL_DAMP` **同一个数**：
## 吊在绳子上的东西该有一样的"摆几下会自己慢下来"。
const GRAPPLE_DAMP := 0.05

## 松手之后、落地之前，方向键改成**加速度**（m/s²），而不是"直接赋值水平速度"。
##
## `release_grapple()` 的注释一直写着"摆到最低点松手就把动量带出去"，可 v0.2.70 第一版的
## 空中控制是每帧 `velocity.x/z = 输入 × move_speed`：松手那一帧速度还在，下一帧就被抹平
## （不按方向键直接归 0，按着也只剩 5.6）——摆了一整圈，松手什么也带不走。
## 这段"动量保护"只在**从绳子上松手之后**生效，落地就清掉（见 _air_momentum），
## 所以普通跳跃的手感一位不变。40 是"0.14s 就能补到 5.6m/s"的量级：能转向，但不会把
## 摆出来的速度瞬移掉。
const GRAPPLE_AIR_ACCEL := 40.0

## --- 梯子（v0.2.79；v0.2.80 接触式；v0.2.81 触发区 = 显示范围；v0.2.82 攀爬中可水平移动；
## v0.2.83 被柱面挡住也算最里面；v0.2.84 空格向上 / Shift 停住 / 其余自动向下；
## v0.2.85 到顶不再强制移到某个位置）---
##
## 攀爬中的竖直规则（用户 2026-11-03 改成这一套：「**方向键向梯子走如果碰到障碍就向上爬
## （和原来逻辑相同），空格键往上爬，shift 键高度不动（优先级比向上爬低），其他情况都自动
## 向下爬，方向键可以脱离梯子范围，这样就会往下掉。原来的跳跃逻辑删了**」）：
##   · **向上**：按住空格；或者朝梯子里走、且已经贴到最里面（朝里分量转成向上，按分量）。
##     "贴到最里面"既看局部 z ≤ 胶囊半径，也看**朝里走被挡住**（物理接触余量会让人停在
##     离柱面 5~16mm 处，见 CLIMB_INWARD_EPSILON）。
##   · **高度不动**：按住 Shift，且这一帧不是在向上——**Shift 的优先级低于向上**。
##   · **自动向下**：其余所有情况（包括松开所有键）都以 climb_speed 往下滑。
##   水平分量照 v0.2.82：横向/朝外按 3.0 m/s，朝里在没贴到最里面时也是水平（先贴过去）。
##   **不再把人夹在接触区里**（v0.2.84 删掉 `_clamp_climb_to_contact()`）：方向键可以把人
##   带出触发区，一出去就脱手、交给重力往下掉。这就是"离开梯子"的方式。
##   Shift 只管"停住"：向下是默认行为，不用按键。
##
## **到顶**（v0.2.85，用户：「**到梯子顶部不要强制移动到某个位置**」）：删掉 v0.2.79 起那套
## 0.25s 平滑"翻越"——它会把玩家从实际接触位置插值到 `mantle_point()`（平台顶正中）这个
## **固定点**，横向也被一起带过去。现在到顶只是"纵向到顶为止"：竖直速度 0、不再上升，
## **朝里那部分输入改成水平**（玩家自己走出最后 0.3m，走上平台顶面），横向位置原样保留。
## 胶囊中心越过平台边缘 `CLIMB_TOP_STEP` 之后就算站上平台，`_leave_ladder()` 交给普通物理；
## **不锁输入**（v0.2.86：按住 W 就继续往前走，不再有"上来以后走不动"的出口锁）。
## 空格在顶上是"停住"（没有方向可走）；松开所有键仍然是自动下滑。
##
## 空格的旧"跳离"逻辑删掉了（用户：「原来的跳跃逻辑删了」）：在梯子上按住空格就是往上爬，
## 竖直速度是 `climb_speed`（3.0），不是起跳初速（7.6）。空格只在**没挂在梯子上**时才是跳跃。
##
## 吸附不看"脸朝哪"，只看**移动方向**：在梯子的触发区里朝梯面走就吸附（地面、空中都能接）；
## 在触发区里按 Shift、且脚高于梯底，也会吸附（用来从平台顶重新抓住梯子）。
##
## 为什么"朝梯子"用世界空间移动方向点乘梯面法线，而不是"按 W 就算上"：
## 玩家可以背对梯子、侧对梯子，甚至边看别处边往上爬；按键名和"往上"没有固定关系，
## 只有"人实际往哪走"是稳定的。点乘 > CLIMB_TOWARD_DOT 就吸附；吸附后的竖直分量见上。
const CLIMB_TOWARD_DOT := 0.01
## 脚离梯底/梯顶的余量（m）：在这个余量以内就按"到顶/到底"处理，避免浮点抖动
const CLIMB_EDGE_MARGIN := 0.05
## 吸附时要求玩家中心至少越过柱顶边缘这么多（从胶囊半径里扣，m）：否则胶囊还压在柱顶/
## 柱身里就会吸附，玩家会卡在柱顶边上下不去。
const CLIMB_INNER_TOLERANCE := 0.02
## 判定"已经贴到最里面"的额外容差（m）：柱面/地面会把玩家中心顶在 0.3000 附近，
## 加这点余量后不会因为浮点抖动在"水平贴进去"和"转成向上"之间来回切。
const CLIMB_INNER_EPSILON := 0.005
## "朝里走却一步都没能再靠近"的判据（m）：小于这个位移就算没动。
## 物理引擎的接触余量（胶囊 shape margin 0.04）会让胶囊停在离柱面 5~16mm 的地方
## （实机实测：从 2m 外直着走过来停在局部 z=0.3164，从 0.4m 处起步停在 0.3065），
## 光看"局部 z ≤ 半径 + 5mm"判不到，玩家会一直贴着梯子走、永远不上升
## （用户实测「一直直着走向梯子，没有上去」）。所以"最里面"按**贴近是否被挡住**判，
## 不再依赖一个固定的距离。
const CLIMB_INWARD_EPSILON := 0.0001
## "脚已经在梯底"的判据（m）：比它低就不再施加向下的速度（顶着地面走没有意义），
## 也不能把"从地面走进梯子"的那一帧误判成"滑到底了"（那样一吸附就会脱离、永远爬不上去）。
const CLIMB_BOTTOM_EPSILON := 0.001
## 到顶后"走进平台"多远算站稳（m）：胶囊中心越过平台边缘这么多就脱离梯子，交给普通物理。
## **不是**把人拉到固定落点（用户 v0.2.85：「到梯子顶部不要强制移动到某个位置」）——
## 位置由玩家自己的方向键走出来，横向（沿梯宽）一位都不动；0.05m 只是"胶囊中心确实在
## 平台顶面之内"的最小余量（再小就可能只压着边缘的棱）。
const CLIMB_TOP_STEP := 0.05

## --- 游泳与池边（v0.2.93 游泳；v0.2.94 爬出改为玩家自己按；v0.2.95 只许方向键上岸）----
##
## 用户要求「做游泳和爬出泳池动作」，随后又要求「爬出去不要吸附，和梯子逻辑一样在边缘
## 可以按方向键向边缘走或空格往上浮」，最后明确「改成只能方向键上岸，空格无法浮出水面」。
## 所以这里**没有**0.7s 自动翻越、没有固定落点，也**不直接写位置**：游泳和出水全部由
## velocity + `move_and_slide()` 产生，玩家自己按出来。
##
## 水本身就是 `Water`（无碰撞的视觉水面 + 池子范围）。只要玩家的**胶囊中心**在水面以下、
## 且在池子内沿的 XZ 范围里（`Water.contains_xz` + `surface_y`），就接管移动——
##   ① 水平：WASD 照旧相对视角，速度 `SWIM_SPEED`，用 `SWIM_ACCEL` 加速/减速（水里不是"一帧
##      到位"的硬赋值，松手会滑一小段）；
##   ② 竖直：空格 = 上浮、Shift = 下潜，速度 `SWIM_VERTICAL_SPEED`；**什么都不按时靠浮力**
##      回到 `SWIM_FLOAT_DEPTH`（脚底在水面下 1.35m，眼睛 1.62m → 水面以上 0.27m），
##      所以掉进池子会自己浮到水面上，不会像 v0.2.92 那样站到池底；
##   ③ 水面是"天花板"（脚底最多到浮力平衡位置）。**只有贴着池边、朝池壁按方向键**才能把
##      天花板抬到水面以上 `EDGE_RISE_ABOVE_SURFACE`（梯子逻辑：朝里的分量转成向上），
##      再用方向键朝池沿走，走出池子的 XZ 范围后交给普通重力落到池沿上。**空格永远只能
##      浮到平衡位置，不能把身体提出水面**（v0.2.95）。
##
## 池沿 0.25m、水面 0.22m ⇒ 脚底要抬到 0.30m 才高过池沿 5cm。`EDGE_RISE_ABOVE_SURFACE`
## 取 0.08，镜头在脚上方 1.62m，所以提出水面时镜头在水面上约 1.7m——这是"撑上池沿"的
## 姿势，不是站在水里。**没有吸附**：从抬身到走过去，水平位置只有在按方向键时才变。
##
## **浮力平衡位置取 1.35m**：眼睛在脚上方 1.62m，浮到这里时眼睛高出水面 0.27m——
## 能看见水面、又几乎贴着水，浪不会拍到镜头；再深一点（1.42m）镜头只剩 0.2m，
## 池面 0.025m 的波峰会在画面下沿抖。
const SWIM_SPEED := 3.2
const SWIM_VERTICAL_SPEED := 2.2
const SWIM_ACCEL := 14.0
## 脚底低于水面多少米时是浮力平衡位置（见上：眼睛高出水面 0.27m）
const SWIM_FLOAT_DEPTH := 1.35
## 浮力把脚底拉向平衡位置的"弹簧"增益（1/s）：离平衡位置 1m 时给 2m/s 的目标速度，
## 再由 SWIM_ACCEL 限加速度。数值小 → 从池底浮上来要好几秒，大 → 像电梯。
const SWIM_RISE_GAIN := 2.0
## 判定"人在池子里"用胶囊中心：中心低于水面（= 胸口入水）就进入游泳。
## 不用脚底：从池沿走下去时脚先入水，人还会再走/掉一段，脚底判定会让玩家在岸上就"游"起来。
## 池边判定：胶囊中心离最近池壁 ≤ 这个距离时，**方向键**允许把脚底抬到水面以上
## （池壁会把胶囊挡在 0.30m，所以实际能"提出水面"的区间是 0.30~0.85m）。
## 它只影响**竖直上限**，不把玩家往池边吸、也不改水平位置；空格不用这个上限。
const EDGE_CLIMB_REACH := 0.85
## 池边朝池壁按方向键时脚底最多抬到水面以上多少米：0.22 + 0.08 = 0.30m，比 0.25m 的池沿高 5cm。
const EDGE_RISE_ABOVE_SURFACE := 0.08
## "已经贴到池壁"的额外余量（m）：池壁把胶囊挡在 0.30m，加 5cm 后 0.35m 以内都算贴住。
## 只有贴住以后才把"朝池边"的方向输入转成向上（梯子逻辑）；离 0.4m 外按 W 只是游过去。
const EDGE_CONTACT_MARGIN := 0.05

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
## 正挂着的钩索（null = 没挂）。同一时间只有一根。
var _rope: GrappleRope = null
## 当前钩索的锚点与绳长（没挂时清零）。用例/调试读它俩，判定与约束只看 `_rope`。
var _rope_anchor := Vector3.ZERO
var _rope_length := 0.0
## 挂上那一刻的机械能（J/kg）：方向键的额度从这里算起（`_swing_energy_base + GRAPPLE_MAX_ENERGY`）。
## 为什么不是从球面最低点算起：锚点现在是关卡里摆的固定点，常常斜在玩家上方——见
## `GRAPPLE_MAX_ENERGY` 的长注释。挂上时现取一次，`release_grapple()` 清零。
var _swing_energy_base := 0.0
## 松手之后还在空中的那一段：为 true 时方向键只**加速**、不覆盖水平速度（见 GRAPPLE_AIR_ACCEL）。
## 由 `release_grapple()` 在空中的时候置位，落地清掉。
var _air_momentum := false
## 正挂着的梯子（null = 没挂）。同一时间只有一架。
var _ladder: Ladder = null
## 在攀爬状态（挂着梯子）。方向键/Shift 的处理见 _process_climb()。
var _climbing := false
## 正在游泳的水面（null = 不在水里）。进入后由 `_process_swim()` 接管移动。
var _water: Water = null
## 在游泳状态（`_water != null`）。和 `_climbing` 一样是互斥的接管状态。
var _swimming := false
## 攀爬中"朝里走但被挡住"的状态（见 `_process_climb()`）：物理接触余量让胶囊停在离
## 柱面几毫米的地方，局部 z 到不了几何上的"最里面"。置位后视同贴到最里面，朝里分量
## 转成向上；往外走开或重新吸附时清零。
var _climb_blocked_inward := false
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

## 只释放玩家（热重载/换关卡）时，别把一根指向已释放玩家的绳子留在场景里。
## 整关一起释放时绳子本来就会被一起清掉，这里加的是"只走玩家"的那条路径。
func _exit_tree() -> void:
	if _rope != null and is_instance_valid(_rope) and _rope.is_inside_tree():
		_rope.queue_free()
	_rope = null

func _unhandled_input(event: InputEvent) -> void:
	# 死了以后**仍然**可以转视角（v0.2.62）：失败画面上还能四处看看，只是不能移动/抓放
	if event is InputEventMouseMotion:
		apply_mouse_look(event.relative)
	elif event.is_action_pressed("grapple"):
		# 只认"按下"这一沿（is_action_pressed）：松开的事件不会进这里。
		# 按下 = 挂上（或已经挂着时松开），与松开右键无关。
		toggle_grapple()

func _physics_process(delta: float) -> void:
	if _update_crush():
		return

	# 梯子状态优先（v0.2.79）：攀爬时没有重力、没有普通输入，也不走 jump 那条分支。
	# 空格在 _process_climb() 里单独处理（v0.2.84 起是"往上爬"，不是跳离）。
	if _ladder != null:
		_process_climb()
		_finish_physics_frame()
		return
	# 吸附判定放在重力**之前**：吸上的那一帧就不该再吃一次重力（否则人会先掉 g·dt² 再爬）。
	if _try_attach_ladder():
		_process_climb()
		_finish_physics_frame()
		return
	# 游泳（v0.2.93）：在梯子之后判定——池内北壁有 `PoolLadder`，贴上去按空格仍然先爬梯子，
	# 泳池其他三面要贴住池壁朝池壁按方向键才能抬出水面。游泳时没有重力，竖直由浮力/空格/Shift 接管。
	if _swimming:
		_process_swim(delta)
		_finish_physics_frame()
		return
	# 入水判定同样放在重力之前：胸口沉到水面的那一帧就交给游泳，不再多吃一次重力。
	if _try_enter_water():
		_process_swim(delta)
		_finish_physics_frame()
		return

	# 每帧都施加重力。若写成 if not is_on_floor()，反弹帧之后那一帧 is_on_floor() 仍为真，
	# 会漏掉一次重力，每次弹跳白赚 g*dt，把 95% 的损失补回来，收敛成永不停止的恒定弹跳。
	velocity.y -= gravity * delta
	# 速度上限（见 max_fall_speed）：只削"被卡住时累积出来的"下坠速度，正常跌落到不了这个值
	velocity.y = maxf(velocity.y, -max_fall_speed)

	var dir := movement_direction()
	# 输入怎么变成速度，分三种情况（v0.2.71）：
	#   ① 绳子绷着 → 沿球面的**切向推力**（GRAPPLE_ACCEL）。水平速度不再被输入覆盖，
	#      否则摆的动力学被"匀速滑行"顶掉，玩家会一路匀速爬到锚点高度（v0.2.70 的实测行为）。
	#   ② 刚从绳子上松手、还在空中 → 方向键只加速不覆盖（GRAPPLE_AIR_ACCEL），把动量带出去。
	#   ③ 其余（地面、普通跳跃、没挂绳子）→ 原来的"直接赋值"，一位没改。
	if not _push_grapple(dir, delta):
		if _air_momentum:
			_push_air(dir, delta)
		else:
			velocity.x = dir.x * move_speed
			velocity.z = dir.y * move_speed
	# 落地就把动量保护交还给普通空中控制：踩到地面的那一帧起，输入又回到"直接赋值"
	if _air_momentum and is_on_floor():
		_air_momentum = false

	# 空格**只在按下的那一沿**起跳（v0.2.78，用户要求「按住空格连续跳的机制删了，改成按下的
	# 时候跳」）：按住不放不会落地连跳，要再跳就再按一下。`is_action_just_pressed()` 一帧里只
	# 真一次，所以下面两条分支拿的是同一个"按下"，不会叠加。
	#
	# 同一个"按下"有两种去向：
	#   ① 挂着钩索 → 松绳 + 跳一次（v0.2.77，空中也跳）。竖直速度**直接设成**和地面跳一样的
	#      初速（不是叠加、也不是取较大值），所以跳多高不取决于按下去的时机；先松绳再给速度，
	#      `release_grapple()` 会为这次飞行打开动量保护，摆出来的切向速度跟着一起飞出去。
	#   ② 站在地上 → 普通跳跃（和 v0.2.29 起完全一样的那一跳：初速按物理步长补偿）。
	# 站在地上又挂着绳子时走 ①（松绳跳），不会先按悬挂跳再叠一次地面跳。
	if Input.is_action_just_pressed("jump"):
		if _rope != null:
			release_grapple()
			velocity.y = jump_speed(delta)
		elif is_on_floor():
			velocity.y = jump_speed(delta)

	# move_and_slide 会把撞到表面的速度分量削掉，所以先用入射速度算好反弹
	var impact_velocity := velocity
	move_and_slide()
	_apply_bounce(impact_velocity)
	# 绳子约束紧跟位移：这一帧走完就被拉回球面，下一帧的 move_and_slide 从球面上出发
	_enforce_grapple()
	_finish_physics_frame()


## 每个物理帧尾部的公共动作：抓/放、可抓取提示、手动插值的两个快照。
## 普通移动和攀爬两条路径共用，保证"抓/放"和相机插值不会因为走了梯子分支就停一帧。
func _finish_physics_frame() -> void:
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
	# 死了就别再挂在天上/梯子上：失败画面里应该看得见自己掉下去/停住，绳子留着也没有意义
	_leave_ladder()
	_leave_water()
	release_grapple()
	_air_momentum = false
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


## --- 钩索（v0.2.70）------------------------------------------------------------
##
## 绳子挂在**玩家身上的什么地方**（世界坐标）：胶囊体中心再往前 GRAPPLE_HARNESS_FORWARD。
## 中心取自碰撞形状节点的 global_position（而不是自己写一个 "origin + 0.9"）：胶囊要是挪了、
## 换了形状，这一处自动跟着走。挂在这里也是约束起作用的地方——被拉回球面时，挂点跟着玩家平移。
func rope_pivot() -> Vector3:
	return global_transform * (_capsule_node.position
			+ Vector3(0.0, 0.0, -GRAPPLE_HARNESS_FORWARD))


## 当前能连上的锚点里"**视线方向夹角最小**"的那一个（一个都够不着时是 null）。
##
## 规则（用户定的）：① 绳扣到锚点的距离 ≤ `GRAPPLE_RANGE`；② 几个都够得着时取视线夹角最小的。
## 用 `dot` 比大小而不是真的算 `acos`：夹角的余弦越大 = 夹角越小，少一次三角函数。
## 夹角几乎一样（余弦差 ≤ 1e-4，约 0.8°）时取**更近**的那个：两个锚点一前一后叠在画面的
## 同一个方向上时，选择不该在它们之间抖。
##
## 视线 = 第一人称相机的 -Z（相机每渲染帧跟着鼠标转，这里读到的是当前视角）；
## 距离 = 胸前绳扣到锚点——绳子就从那里出去，"够不够得着"按它算才不会"看着能钩、按了没反应"。
##
## 不打射线、也不要求锚点必须在画面里：被柱子/门板挡住照样连得上（和 v0.2.70 的"凭空锚点"
## 一样不看几何）；全都偏在身后时连的是最接近视线的那一个，没有"必须朝前"的下限。
func find_grapple_anchor() -> GrappleAnchor:
	if not is_inside_tree():
		return null
	var pivot := rope_pivot()
	var eye := _camera.global_position
	var view := -_camera.global_transform.basis.z
	var best: GrappleAnchor = null
	var best_dot := -INF
	var best_distance := INF
	for node in get_tree().get_nodes_in_group(GrappleAnchor.GROUP):
		var anchor := node as GrappleAnchor
		if anchor == null or not anchor.is_inside_tree():
			continue
		var to_anchor := anchor.global_position - pivot
		var distance := to_anchor.length()
		if distance <= 0.0001 or distance > GRAPPLE_RANGE:
			continue
		var dot := view.dot((anchor.global_position - eye).normalized())
		if dot > best_dot + 0.0001 or (absf(dot - best_dot) <= 0.0001 and distance < best_distance):
			best = anchor
			best_dot = dot
			best_distance = distance
	return best


## 挂上钩索：连到 `find_grapple_anchor()` 选出来的固定锚点，绳长 = 锚点到**胸前绳扣**的距离。
## 成功返回 true；死了、已经挂着一根、不在树里、或者 GRAPPLE_RANGE 以内一个锚点都没有时
## 返回 false（右键什么都不做，不会凭空造出一个锚点）。
##
## 绳长是"按下那一刻的距离"，不是某个常数：同一个锚点，站在地上挂、从高空坠落时挂、
## 荡到半空中再挂，绳子都是刚好绷直的，不会一挂上就被拽一下。
func try_grapple() -> bool:
	if not is_inside_tree() or _dead or _rope != null:
		return false
	# 游泳时不挂钩索：游泳状态不处理绳子约束，挂上会变成"绳子在、约束不在"。
	# 想从水里出来请贴住池壁朝池壁按方向键，或沿池内北壁的 PoolLadder 爬上去。
	if _swimming:
		return false
	var anchor := find_grapple_anchor()
	if anchor == null:
		return false
	var parent := get_parent()
	if parent == null:
		return false
	# 右键钩索成功找到锚点时才离开梯子（v0.2.79）；找不到锚点就继续挂在梯子上，
	# 不会出现"按一下右键、梯子松了、绳子也没挂上"的自由落体。
	if _ladder != null:
		_leave_ladder()
	var rope := GrappleRope.new()
	rope.name = "GrappleRope"
	parent.add_child(rope)
	# 挂点用胸前绳扣在**玩家局部空间**的偏移：绳子每帧拿玩家（插值后）的变换按它算端点，
	# 玩家转身、被道具推着走时绳子自动跟着，不用另外每帧喂位置。
	# 锚点取节点的 global_position（不是局部坐标）：锚点是世界里的固定点，玩家怎么动都不变。
	rope.begin(anchor.global_position, self, _capsule_node.position
			+ Vector3(0.0, 0.0, -GRAPPLE_HARNESS_FORWARD))
	_rope = rope
	_rope_anchor = anchor.global_position
	_rope_length = rope.rope_length
	# 方向键的额度从这里算起（挂上那一刻的机械能）：斜着挂在球的侧面时人本来就"很高"，
	# 按绝对上限算会让方向键一挂上就失效（见 GRAPPLE_MAX_ENERGY）。
	_swing_energy_base = _swing_energy()
	return true


## 松开钩索：绳子节点销毁，玩家的速度**一点不动**——摆到最低点松手就把动量带出去。
## 真的是"带出去"（v0.2.71 起）：下一帧空中的输入不再覆盖水平速度，见 `_air_momentum`。
func release_grapple() -> void:
	if _rope != null and is_instance_valid(_rope):
		_rope.queue_free()
	_rope = null
	_rope_anchor = Vector3.ZERO
	_rope_length = 0.0
	_swing_energy_base = 0.0
	# 空中松手 → 为这次飞行打开动量保护；站在地上松手则什么都不需要变（下一帧照常走地面控制）
	_air_momentum = is_inside_tree() and not is_on_floor()


## 右键：没挂就挂上，挂着就松开。只由 `_unhandled_input` 里的**按下**那一沿调用。
func toggle_grapple() -> void:
	if _rope == null:
		try_grapple()
	else:
		release_grapple()


func is_grappling() -> bool:
	return _rope != null


## 当前锚点（没挂时是零向量）
func grapple_anchor() -> Vector3:
	return _rope_anchor


## 当前绳长（没挂时是 0）
func grapple_length() -> float:
	return _rope_length


## 当前那根绳子的节点（用例读形状/端点用；没挂时是 null）
func grapple_rope() -> GrappleRope:
	return _rope


## --- 梯子（v0.2.79；v0.2.80 接触式；v0.2.81 触发区 = 显示范围；v0.2.82 攀爬中可水平移动；
## v0.2.83 被柱面挡住也算最里面；v0.2.84 空格向上 / Shift 停住 / 其余自动向下；
## v0.2.85 到顶不再强制移到某个位置）---
##
## 玩家侧的规则与取舍写在 `CLIMB_TOWARD_DOT` 那一节的注释里；这里只列"怎么判"：
##   ① `find_ladder()` 用玩家自己的胶囊做一次 `intersect_shape`（mask = Ladder.LAYER 8，
##      只查 Area），拿到此刻重叠的梯子触发区；
##   ② `_try_attach_ladder()`：在触发区里、且移动方向点乘"朝梯面" > CLIMB_TOWARD_DOT 就吸附；
##      或者按 Shift 且脚高于梯底也吸附（从平台顶重新抓住梯子）；
##   ③ `_process_climb()`：把移动方向换到梯子的局部坐标系，横向/朝外给水平速度；
##      **朝里分量**在未贴到最里面时也是水平（优先贴过去），贴到（或被挡住）后转成向上
##      （按分量，不是全速）；**空格**也是向上（全速）；**Shift** 只是让竖直速度为 0；
##      其余情况竖直向下（自动下滑）。`move_and_slide()` 之后**不再夹紧水平位置**：
##      走出触发区就脱手（`find_ladder()` 变 null）、下一帧交给重力；
##      滑到底（脚到梯底）就离开；**到顶**（脚到梯顶）纵向停住，朝里输入变成水平，
##      玩家自己走上平台，胶囊中心越过平台边缘 CLIMB_TOP_STEP 后离开梯子——
##      **没有**自动翻越、没有固定落点（v0.2.85）；
##   ④ 右键钩索成功挂上时先离开梯子；死亡也会离开。

## 玩家胶囊此刻重叠的梯子（没有就是 null）。触发区是 Area（层 8），所以查询只开 areas、
## mask 只含 8；`_capsule_node.global_position` 是胶囊中心（脚上方 0.9m）。
func find_ladder() -> Ladder:
	if not is_inside_tree():
		return null
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _capsule
	query.transform = Transform3D(Basis(), _capsule_node.global_position)
	query.collision_mask = Ladder.LAYER
	query.collide_with_areas = true
	query.collide_with_bodies = false
	query.exclude = [get_rid()]
	var best: Ladder = null
	var best_distance := INF
	for hit in get_world_3d().direct_space_state.intersect_shape(query, 8):
		var area := hit.get("collider") as Area3D
		if area == null:
			continue
		var ladder := area.get_parent() as Ladder
		if ladder == null:
			continue
		var distance := ladder.global_position.distance_squared_to(_capsule_node.global_position)
		if distance < best_distance:
			best_distance = distance
			best = ladder
	return best


## 正挂着的梯子（没挂着时 null）。`is_climbing()` 表示此刻在攀爬。
func current_ladder() -> Ladder:
	return _ladder


func is_climbing() -> bool:
	return _climbing


## "人物实际移动方向"朝梯面的程度：+1 = 正对梯面走，0 = 垂直走，-1 = 正远离。
## 用世界空间的水平移动方向（W/A/S/D 相对视角）点乘 `-outward`，所以背对梯子按 S、
## 侧着按 A/D 只要实际朝梯子走，都会是正数。梯子倾斜到水平投影为零时返回 -1（不吸附）。
func _toward_ladder(ladder: Ladder) -> float:
	var outward := ladder.outward()
	var toward := Vector2(-outward.x, -outward.z)
	if toward.length_squared() < 0.000001:
		return -1.0
	return movement_direction().dot(toward.normalized())


## 这一帧要不要吸附到梯子上。返回 true 表示已经进入攀爬状态（调用方本帧不要再走普通移动）。
## 吸附**不看视角**：只看移动方向/Shift，所以倒着退进梯子、横着平移进梯子都能上。
func _try_attach_ladder() -> bool:
	if _dead or _ladder != null or _rope != null:
		return false
	var ladder := find_ladder()
	if ladder == null:
		return false
	# 玩家中心必须至少在梯面外 (胶囊半径 - 2cm)：否则他的胶囊还压在柱顶/柱身里。
	# 从柱顶往下迈时，触发区（现在就是梯子的显示包围盒，梯面外 0~0.1m）会让胶囊在中心
	# 还在平台上方时就碰到梯子——探针实测中心只到梯面外 0.16m 就吸附、结果卡在柱顶边上
	# 下不去（60 帧后 feet 仍是 3.95316）。所以吸附前先要求人真的站到梯子这一侧。
	var local := ladder.global_transform.affine_inverse() * global_position
	if local.z < _capsule.radius - CLIMB_INNER_TOLERANCE:
		return false
	var feet := global_position.y
	var bottom := ladder.bottom_y()
	var top := ladder.top_y()
	# Shift：从梯子上方（平台顶/空中）重新抓住梯子（抓住后是"停住"，不是向下）。
	# 站在梯底按 Shift 不吸附（抓住也没有意义），但**不能直接返回 false**：那样会把
	# 同时按着的 W / 空格也一起吞掉（W+Shift 在梯底就永远爬不上去）。
	if Input.is_action_pressed("climb_hold") and feet > bottom + CLIMB_EDGE_MARGIN:
		_attach_ladder(ladder)
		return true
	# 空格：贴着梯子按空格 = 抓住并往上爬（v0.2.84 起空格在梯子上是"向上"，不再跳离）。
	if Input.is_action_pressed("jump") and feet < top - CLIMB_EDGE_MARGIN:
		_attach_ladder(ladder)
		return true
	# 方向键：只有"实际往梯子走"才吸附；脚已经在梯顶时不再吸附。
	if _toward_ladder(ladder) > CLIMB_TOWARD_DOT and feet < top - CLIMB_EDGE_MARGIN:
		_attach_ladder(ladder)
		return true
	return false


## 吸附：记下梯子、清掉速度与滑翔动量。**不改位置、不瞬移**（v0.2.80 用户要求
## 「不要瞬移，不要固定在一个水平位置才能爬，只要接触到梯子就可以」）：玩家停在
## 自己走进触发区时的位置，之后在接触区里按输入水平移动/攀爬（v0.2.82），而不是被锁在吸附点。
func _attach_ladder(ladder: Ladder) -> void:
	_ladder = ladder
	_climbing = true
	_air_momentum = false
	_climb_blocked_inward = false
	# 从水里贴到池内爬梯时先退出游泳状态，之后由梯子规则接管（v0.2.93）。
	_leave_water()
	velocity = Vector3.ZERO


## 攀爬一帧（规则见 `CLIMB_TOWARD_DOT` 那一节的注释）：
##   · 竖直：空格 = 向上（全速）；朝里走且贴到最里面/被柱面挡住 = 向上（按朝里分量）；
##     否则按住 Shift = 竖直 0（停住）；再否则 = 向下（自动下滑，3.0 m/s）。
##   · 水平：横向/朝外按 climb_speed，朝里在没贴到最里面时也先贴过去；**不夹紧**，
##     走出触发区就脱手（下一帧起交给重力）。
##   · 脚到梯底：从上面滑下来的那一帧离开梯子、站回地面；在梯底（脚已在地面高度）
##     不施加向下速度，所以从地面走进梯子不会被误判成"滑到底了"。
##   · 到顶（v0.2.85）：纵向停住，朝里那部分输入改成水平——玩家自己走上平台顶面；
##     胶囊中心越过平台边缘 CLIMB_TOP_STEP 后离开梯子，之后照常普通移动（v0.2.86 删掉
##     出口锁：按住 W 就继续往前走）。**不再有自动翻越**，也没有任何固定落点。
func _process_climb() -> void:
	if _ladder == null or not is_instance_valid(_ladder):
		_leave_ladder()
		return

	var shift := Input.is_action_pressed("climb_hold")
	var dir := movement_direction()
	var local_dir := _ladder.global_transform.basis.inverse() * Vector3(dir.x, 0.0, dir.y)
	var inward := maxf(-local_dir.z, 0.0)
	var local := _ladder.global_transform.affine_inverse() * global_position
	var bottom := _ladder.bottom_y()
	var top := _ladder.top_y()
	# 柱面在胶囊半径处（本关 0.3m），但物理引擎的接触余量会让胶囊停在离柱面 5~16mm
	# 的地方（实机实测 0.3065~0.3164），所以还要看"上一帧是不是贴住走不动了"：
	# 被挡住也算"最里面"，否则玩家会一直贴着梯子走、永远不上升（v0.2.83 修）。
	var at_inner := local.z <= _capsule.radius + CLIMB_INNER_EPSILON or _climb_blocked_inward
	# 从地面走进梯子时脚就在梯底，这一帧不算"滑到底"（下一帧才可能开始上升）。
	var started_above_bottom := global_position.y > bottom + CLIMB_BOTTOM_EPSILON
	var space_up := Input.is_action_pressed("jump")
	var blocked_up := inward > 0.0 and at_inner
	# 已经到顶（脚够到梯顶）：纵向到头了。此时**朝里输入不再是"向上"而是水平**——
	# 玩家自己走上平台顶面（v0.2.85，用户：「到梯子顶部不要强制移动到某个位置」）。
	var at_top := global_position.y >= top - CLIMB_BOTTOM_EPSILON
	var top_out := at_top and (space_up or inward > 0.0)

	# 水平分量：横向 + 朝外/朝里都先按原分量给。贴到最里面时把朝里那一段删掉，
	# 转成竖直速度（等价于"被梯面挡住的速度分量变成向上"）。
	var horizontal := Vector3(local_dir.x, 0.0, local_dir.z) * climb_speed
	var vertical := 0.0
	if top_out:
		# 顶上没有可上升的空间：竖直 0（既不上升，也不自动下滑），朝里那一段保持水平。
		vertical = 0.0
	elif space_up or blocked_up:
		# 空格给全速向上；朝里顶墙时只把朝里那一段转成向上（按分量，不是全速）。
		vertical = climb_speed if space_up else inward * climb_speed
		horizontal.z = maxf(horizontal.z, 0.0)
	elif shift:
		# Shift 只管"高度不动"，优先级低于向上。
		vertical = 0.0
	else:
		# 其他情况（包括松开所有键）都自动向下爬。
		vertical = -climb_speed
	if vertical < 0.0 and not started_above_bottom:
		vertical = 0.0

	var world_horizontal := _ladder.global_transform.basis * horizontal
	velocity = Vector3(world_horizontal.x, vertical, world_horizontal.z)
	move_and_slide()

	# 走出梯子的范围（横向/朝外）就脱手：这就是"方向键可以脱离梯子范围，这样就会往下掉"。
	if find_ladder() != _ladder:
		_leave_ladder()
		return

	# 这一帧朝里走、却一步都没能再靠近柱面 → 已经被挡住，算"到最里面"。
	# 不把同一帧的速度用两次：这一帧的水平位移已经尽力了，下一帧起才转成向上。
	var after_local := _ladder.global_transform.affine_inverse() * global_position
	if inward > 0.0:
		_climb_blocked_inward = after_local.z >= local.z - CLIMB_INWARD_EPSILON
	elif after_local.z > local.z + CLIMB_INWARD_EPSILON:
		# 往外走开了就不再算"贴到最里面"；横向移动（z 不变）不影响这个状态。
		_climb_blocked_inward = false

	# 滑到底：从上面下来的那一帧脚碰到梯底平台 → 离开梯子、站回地面。
	if global_position.y <= bottom + CLIMB_BOTTOM_EPSILON:
		global_position.y = bottom
		if started_above_bottom:
			_leave_ladder()
			return
	# 到顶：夹在顶端。**不把人往平台里挪**（没有翻越/瞬移），全靠玩家自己的方向键。
	if global_position.y >= top - CLIMB_BOTTOM_EPSILON:
		global_position.y = top
		# 胶囊中心已经站进平台顶面（越过边缘 CLIMB_TOP_STEP）→ 离开梯子，交给普通物理。
		# **不锁输入**（v0.2.86）：玩家按住 W 上来就继续往前走，想停就松手。
		if after_local.z <= -CLIMB_TOP_STEP:
			_leave_ladder()
			return
	global_position.y = clampf(global_position.y, bottom, top)


## 离开梯子：攀爬状态全部清掉，速度归零。走出触发区、滑到底、走上平台顶、
## 挂上钩索、死亡都会走这里；空格不再是"跳离"（v0.2.84），所以没有别的分支会在
## 调用之后补竖直初速。
func _leave_ladder() -> void:
	_ladder = null
	_climbing = false
	_climb_blocked_inward = false
	velocity = Vector3.ZERO


## --- 游泳与池边（v0.2.93 游泳；v0.2.94 爬出改为玩家自己按；v0.2.95 只许方向键）----
##
## 规则与常量选取见文件上方 `SWIM_SPEED` 那一节。这里只列"怎么判"：
##   ① `find_water()`：胶囊**中心**在某个 Water 的 XZ 内沿范围内、且低于它的水面；
##   ② `_try_enter_water()`：不在梯子/死亡状态时进入游泳（保留入水速度，所以从高处
##      跳进池子会先冲下去，再由浮力拉回水面）；
##   ③ `_process_swim()`：水平 WASD 3.2m/s、空格上浮、Shift 下潜、什么都不按浮回
##      `SWIM_FLOAT_DEPTH`；池子中央的上浮上限就是浮力平衡位置；
##   ④ **池边**（中心距最近池壁 ≤ `EDGE_CLIMB_REACH`）：**只有**贴住池壁、朝池壁按
##      方向键才把上限抬到水面以上 `EDGE_RISE_ABOVE_SURFACE`（脚底 0.30m，高过 0.25m
##      池沿 5cm）；**空格永远只能浮到平衡位置**。走出池子的 XZ 范围后交给普通重力落到
##      池沿上。**没有 0.7s 动作、没有固定落点、没有把玩家往池边吸**——方向键只改自己的
##      水平速度和（贴壁时）竖直速度，位置全由 move_and_slide 产生；
##   ⑤ 池内北壁的 `PoolLadder` 优先级更高（`_try_attach_ladder()` 在游泳之前），
##      所以同一处按空格仍然是"爬梯子"。

## 玩家胶囊中心此刻所在的水（不在任何水池里时 null）。多个水池重叠时取水面最高的那个
## （人只可能在最上面的水里），深度相同则取节点顺序靠前的。
func find_water() -> Water:
	if not is_inside_tree():
		return null
	var center := _capsule_node.global_position
	var best: Water = null
	var best_surface := -INF
	for node in get_tree().get_nodes_in_group(Water.GROUP):
		var water := node as Water
		if water == null or not water.is_inside_tree():
			continue
		if not water.contains_xz(center):
			continue
		var surface := water.surface_y()
		if center.y >= surface:
			continue
		if surface > best_surface:
			best_surface = surface
			best = water
	return best


## 此刻正在游泳（在水里、且没有被梯子接管）
func is_swimming() -> bool:
	return _swimming


## 正在其中游泳的水面（不在水里时 null）
func current_water() -> Water:
	return _water


## 入水：接管移动，但**不重置速度**（从高处跳进来时保留俯冲动量，再由浮力拉回水面）。
## 手里拿着的道具不受影响；挂着钩索的话先松绳（游泳状态不处理绳子约束）。
func _enter_water(water: Water) -> void:
	if _rope != null:
		release_grapple()
	_water = water
	_swimming = true
	_air_momentum = false
	_climb_blocked_inward = false


func _leave_water() -> void:
	_swimming = false
	_water = null


## 这一帧要不要进入游泳。返回 true 表示已经接管（调用方本帧不要再走普通移动）。
func _try_enter_water() -> bool:
	if _dead or _swimming or _ladder != null:
		return false
	var water := find_water()
	if water == null:
		return false
	_enter_water(water)
	return true


## 游泳一帧。竖直目标速度分四种：Shift 下潜、贴壁朝池边按方向键（按分量转成向上，和梯子
## 一致）、空格上浮、其余浮力拉回平衡位置。上浮能到哪由 `ceiling` 决定：池子中央和空格 =
## 浮力平衡位置（脚底水面下 1.35m），只有池边朝池壁按方向键才抬到水面以上 0.08m
## （脚底 0.30m，刚好高过池沿）。水平永远是"向输入速度靠拢"，不会因为贴边而多出任何位移；
## 走出池子的 XZ 范围后 `_leave_water()`，交给普通物理。
func _process_swim(delta: float) -> void:
	if _water == null or not is_instance_valid(_water):
		_leave_water()
		return
	var center := _capsule_node.global_position
	var edge := _water.nearest_edge(global_position)
	var edge_distance := float(edge.get("distance", INF))
	var at_edge := edge_distance <= EDGE_CLIMB_REACH
	var surface := _water.surface_y()
	# 池子中央：胶囊中心一旦高于水面就离开游泳（正常重力）。池边例外：提出水面时
	# 中心当然会高过水面，但只要还在池子的 XZ 里、还在边缘附近，就继续由这里控制。
	if not _water.contains_xz(center):
		_leave_water()
		return
	if center.y >= surface and not at_edge:
		_leave_water()
		return

	var dir := movement_direction()
	var wish := Vector3(dir.x, 0.0, dir.y) * SWIM_SPEED
	velocity.x = move_toward(velocity.x, wish.x, SWIM_ACCEL * delta)
	velocity.z = move_toward(velocity.z, wish.z, SWIM_ACCEL * delta)

	var feet := global_position.y
	var float_feet := surface - SWIM_FLOAT_DEPTH
	var ceiling := float_feet
	if at_edge:
		ceiling = surface + EDGE_RISE_ABOVE_SURFACE
	# 和梯子一样：已经贴住池壁、还朝池壁按方向键 → 把朝里的分量转成向上。
	# 只在贴住后（≤ 胶囊半径 + 5cm）生效，离得远时按 W 只是游到墙边，不会隔空上升。
	var toward_edge := 0.0
	if at_edge and edge_distance <= _capsule.radius + EDGE_CONTACT_MARGIN:
		var outward: Vector3 = edge["outward"]
		var flat_out := Vector3(outward.x, 0.0, outward.z).normalized()
		toward_edge = maxf(Vector3(dir.x, 0.0, dir.y).dot(flat_out), 0.0)
	# 只有"贴住池壁 + 朝池壁按方向键"允许把身体抬出水面（梯子逻辑）。
	# 空格只负责上浮，最多到浮力平衡位置：用户 v0.2.95「只能方向键上岸，空格无法浮出水面」。
	var climbing_edge := toward_edge > 0.01 and feet < ceiling
	var target_vertical := 0.0
	if Input.is_action_pressed("climb_hold"):
		target_vertical = -SWIM_VERTICAL_SPEED
	elif climbing_edge:
		target_vertical = toward_edge * SWIM_VERTICAL_SPEED
	elif Input.is_action_pressed("jump") and feet <= float_feet:
		target_vertical = SWIM_VERTICAL_SPEED
	else:
		# 浮力：离平衡位置越远，目标速度越大（再由 SWIM_ACCEL 限加速度）。
		# 已经在平衡位置以上时括号为负 → 往下沉回水面；松开方向键后也一样。
		target_vertical = clampf((float_feet - feet) * SWIM_RISE_GAIN,
			-SWIM_VERTICAL_SPEED, SWIM_VERTICAL_SPEED)
	velocity.y = move_toward(velocity.y, target_vertical, SWIM_ACCEL * delta)

	move_and_slide()

	# 上浮上限：只削"向上"，不削向下。
	#   ① 方向键爬边时用抬高后的 ceiling（水面以上 0.08m）；
	#   ② 其余情况（空格/浮力）从水下浮到浮力平衡位置就停住，空格不能把身体提出水面。
	# 只在**这一帧起点还在平衡位置以下**时夹，已经靠方向键抬到水面以上的部分不会因为
	# 松手/按住空格被瞬间拉回（那会变成一次下坠瞬移）。位置只夹竖直，水平一位不动。
	var upward_limit := ceiling if climbing_edge else float_feet
	var clamp_upward := climbing_edge or feet <= float_feet
	if clamp_upward and global_position.y > upward_limit and velocity.y > 0.0:
		global_position.y = upward_limit
		velocity.y = 0.0

	if not _water.contains_xz(_capsule_node.global_position):
		_leave_water()


## 挂着绳子时把这一帧的输入当**力**加到速度上：绷着是沿球面的切向推力（见 GRAPPLE_ACCEL），
## 松着（跳起来/被道具顶得比绳长更近）是同样力度的空中推进。返回 true = 输入已经被这里处理掉，
## 调用方不要再直接赋值水平速度；返回 false 只有一种情况：**根本没挂着绳子**。
##
## 切向 = `input − normal·(input·normal)`：既有推力作用在球面上，又不会把绳子顶松。
## 分量原样取（不归一化），所以摆到与锚点齐平时这个力自然消失——那是绳子已经拉不住的姿势。
##
## "绷着"的判据带 **5mm** 容差：一帧走的是球面的**弦**，会短暂地比绳长短一点点
## （弦高 ≈ (v·dt)²/8L，12m/s、60Hz 时只有 0.7mm），不能当成"绳子松了"。
func _push_grapple(dir: Vector2, delta: float) -> bool:
	if _rope == null or not is_instance_valid(_rope):
		return false
	var offset := rope_pivot() - _rope_anchor
	var radius := offset.length()
	# "绷着"的判据带 5mm 容差（见上）。绳子松着也**仍然算挂着手**：这一支只是不给"球面切向"，
	# 但绝不能退回"直接赋值水平速度"——那一句会在绳子瞬间松/紧的帧里把水平速度按成走速
	# 5.612（或 0），实测正是"方向键对速度影响太大"的来源：低推力下摆到最低点附近时绳子会短暂
	# 松一点点，于是每摆一次就被那一帧偷偷塞进 5.6m/s，摆幅从 0.33m 莫名长到 1.20m。
	var taut := radius > 0.001 and radius >= _rope_length - 0.005
	var wish := Vector3(dir.x, 0.0, dir.y)
	if taut and dir == Vector2.ZERO:
		# 不蹬 = 被动吊在绳子上：按 GRAPPLE_DAMP 慢慢消掉摆动（和拴球同一个阻尼）。
		# 蹬着的时候**不额外削**：摆幅只受积分本身的损耗影响（实测 a=8 时峰值 1.10 → 1.09 → 1.08，
		# 基本稳），比再叠一层阻尼慢得多，见 CHANGELOG v0.2.71。
		velocity *= maxf(1.0 - GRAPPLE_DAMP * delta, 0.0)
	if taut and dir != Vector2.ZERO and _swing_energy() < _swing_energy_base + GRAPPLE_MAX_ENERGY:
		var normal := offset / radius
		velocity += (wish - normal * wish.dot(normal)) * GRAPPLE_ACCEL * delta
	elif not taut and dir != Vector2.ZERO and _swing_energy() < _swing_energy_base + GRAPPLE_MAX_ENERGY:
		# 绳子松着（跳起来/被道具顶到离锚点更近）：没有球面可蹬，按同一个力度当"空中推进"，
		# 加速度小、永远不会一帧就把速度按成某个值
		velocity += wish * GRAPPLE_ACCEL * delta
	return true


## 当前摆荡的机械能（J/kg）：½v² + g·h，h 是从球面最低点算起的高度。
## 方向键使不上劲的判据是 `机械能 ≥ 挂上那一刻的机械能 + GRAPPLE_MAX_ENERGY`
## （`_swing_energy_base`，见 GRAPPLE_MAX_ENERGY 的长注释）。
func _swing_energy() -> float:
	if _rope == null:
		return 0.0
	var bottom := _rope_anchor.y - _rope_length
	return 0.5 * velocity.length_squared() + gravity * maxf(rope_pivot().y - bottom, 0.0)


## 松手之后还在空中时：方向键只**补速度**，不覆盖已有的水平速度（见 GRAPPLE_AIR_ACCEL）。
## 不按方向键就什么都不做——空中没有水平阻力，摆出来的速度原样带着飞。
func _push_air(dir: Vector2, delta: float) -> void:
	if dir == Vector2.ZERO:
		return
	var wish := Vector3(dir.x, 0.0, dir.y).normalized()
	var along := velocity.dot(wish)
	# 只补到 move_speed 为止：已经比走速快的动量原样留着（这正是"甩出去"的那一段）
	if along >= move_speed:
		return
	velocity += wish * minf(GRAPPLE_AIR_ACCEL * delta, move_speed - along)


## 绳子的硬约束：每物理帧、`move_and_slide()` 之后跑。玩家离锚点超过绳长时把他拉回球面，
## 并只把**向外**的径向速度投掉（切向原样留着 → 摆荡，松手带走的也是切向那一段）。
##
## 只投"向外"这一半就是"绳子只能拉、不能推"：向内（朝锚点）的速度留着，玩家才能比绳长更近
## ——跳起来、被道具顶上去时绳子松下来垂成一圈（GrappleRope 画的就是这个）。反过来，向外
## 的速度必须删掉：不删的话每一帧都会把绳子"拽长"一截。
##
## 离锚点比绳长近时这里**什么都不做**（distance <= rope_length 直接返回）。
##
## 位移用"球面上的目标点 − 当前挂点"整段加在 global_position 上：挂点是玩家的子节点坐标，
## 玩家平移多少它就平移多少，所以这里不会因为胶囊体有偏移而少走/多走。
##
## 这里**不改速度的大小**，只投径向：摆的阻尼在 `_push_grapple` 里（要看有没有在蹬）。
func _enforce_grapple() -> void:
	if _rope == null:
		return
	if not is_instance_valid(_rope):
		_rope = null
		_rope_length = 0.0
		return
	var pivot := rope_pivot()
	var offset := pivot - _rope_anchor
	var distance := offset.length()
	if distance <= _rope_length:
		return
	var direction := offset / distance
	var target := _rope_anchor + direction * _rope_length
	var correction := target - pivot
	# 站在地上、而修正要把人往**下**按的时候什么都不做：绳子不能把人按进地板。
	# 不这样写的话约束和地面每帧互推（约束往下拉 2.2cm、地面再顶回来），实测在低推力下
	# 会把水平速度"泵"起来：GRAPPLE_ACCEL=6 时按住前进，第 6 秒从 1.5m/s 突然飙到 5.5m/s、
	# 摆幅从 0.65m 莫名长到 1.59m。站在地上时它本来就是地面在托着，这一支跳过不影响别的。
	if is_on_floor() and correction.y < 0.0:
		return
	global_position += correction
	var outward := velocity.dot(direction)
	if outward > 0.0:
		velocity -= direction * outward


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
