class_name Ball
extends Grabbable

## 可抓取的球：`scenes/ball.tscn`（半径 0.3m 的红色 SphereMesh + SphereShape3D）。
##
## 脚本本身只剩"我是个球"这一点：球的形状与材质全部在场景里（外观 = 红色 + 0.15 自发光，
## 物理材质 = 摩擦 0.8 / 恢复系数 0），可抓取、重力对齐玩家、接触阻尼、速度上限、
## 放置位姿这些公共行为都在 Grabbable 里。球是**各向同性**的，所以它不用覆盖任何东西：
## 朝向无意义（placement_basis 原样返回）、支撑半径恒为半径（球心离面一个半径 = 球面与切面相切）、
## 落点预览仍是线框球。对照：方块（crate.gd）是有朝向的，覆盖了那两处。
##
## 关掉可抓取就是"另一种球"（`grabbable = false`，见 Grabbable 那个变量）：
## scenes/tether_ball.tscn 里的球用它，被绳子拴着、不能被拿。
