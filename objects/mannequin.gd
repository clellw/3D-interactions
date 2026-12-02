extends Node3D

## Maximum tilt angle on each side, in degrees.
@export var max_angle_degrees: float = 5.0
## Wobble speed (higher = faster).
@export var speed: float = 2.0

var _time: float = 0.0


# Physics frame is used because the child CharacterBody3D moves with us.
func _physics_process(delta: float) -> void:
	_time += delta
	# Smooth left/right oscillation around the Z axis.
	rotation.z = deg_to_rad(max_angle_degrees) * sin(_time * speed)
