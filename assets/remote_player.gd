extends Node3D

func set_interpolated(pos: Vector3, yaw: float) -> void:
	global_position = pos
	rotation.y = yaw
