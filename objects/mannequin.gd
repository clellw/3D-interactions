extends Node3D

## How strongly each unit of knockback pushes the mannequin.
@export var torque_per_power: float = 0.5
## Spring stiffness (higher = faster, snappier wobble).
@export var stiffness: float = 40.0
## How quickly the wobble settles (lower = sways longer).
@export var damping: float = 4.0
## Maximum tilt angle in degrees so massive hits don't flip it upside down.
@export var max_angle_degrees: float = 60.0
## Allow twisting around the Y axis when hit off-center (e.g. on the shoulder).
@export var allow_twist: bool = true

var _base_rotation: Vector3
var _tilt: Vector3 = Vector3.ZERO
var _angular_velocity: Vector3 = Vector3.ZERO


func _ready() -> void:
	_base_rotation = rotation


func _physics_process(delta: float) -> void:
	# Hooke's law: acceleration = -stiffness * displacement - damping * velocity
	var spring_accel := -stiffness * _tilt - damping * _angular_velocity
	_angular_velocity += spring_accel * delta
	_tilt += _angular_velocity * delta

	# Clamp tilt so it never flips past the max angle
	var max_rad := deg_to_rad(max_angle_degrees)
	_tilt.x = clamp(_tilt.x, -max_rad, max_rad)
	_tilt.z = clamp(_tilt.z, -max_rad, max_rad)

	rotation = _base_rotation + _tilt


func _on_hurtbox_hit(damage: float, direction: Vector3, power: float, position_hit: Vector3) -> void:
	# Note: offset must be (hit - pivot), not (pivot - hit)
	knockback(power, direction, position_hit)



func knockback(power: float, direction: Vector3, world_hit_position: Vector3) -> void:
	# Convert hit offset and direction into this node's local space
	var local_offset := to_local(world_hit_position)
	var local_dir := (global_basis.inverse() * direction).normalized()

	# Torque = r × F. Higher hits create a larger lever arm and stronger tilt.
	var torque := local_offset.cross(local_dir) * power * torque_per_power

	if not allow_twist:
		torque.y = 0.0

	_angular_velocity += torque
