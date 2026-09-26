class_name Ball
extends RigidBody3D

## 可被玩家抓取的物体标记。玩家按住左键时用视线射线查找这个组里的刚体。
const GROUP := "grabbable"


func _ready() -> void:
	add_to_group(GROUP)
