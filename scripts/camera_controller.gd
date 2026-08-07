extends Camera3D

@export var player: Node3D
@export var offset := Vector3(0, 2.0, 9.0)
@export var smoothing := 5.0

func _physics_process(delta: float) -> void:
	if player == null:
		return
	var target := player.global_position + offset
	global_position = global_position.lerp(target, minf(1.0, smoothing * delta))
