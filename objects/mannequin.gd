class_name Mannequin
extends Node3D

## Emitted when the mannequin reaches the end of its path.
signal move_finished

@export_group("Movement")
## Walking speed in meters per second.
@export var move_speed: float = 0.8
## How fast the mannequin turns toward its walking direction.
@export var turn_speed: float = 4.0
## Half size of the walkable area (X, Z), centered on the world origin.
@export var room_half_size: Vector2 = Vector2(4.0, 4.0)
## Radius of the mannequin body on the floor, in meters (world scale).
@export var body_radius: float = 0.5
## Extra clearance kept around the user circle, in meters.
@export var safety_margin: float = 0.2
## Extra yaw offset (degrees) if the model does not face +Z.
@export var forward_yaw_offset_degrees: float = 0.0

@export_group("References")
## The cylinder the mannequin must never enter.
@export var user_circle: CSGCylinder3D
## The headset camera, expected to stay inside the user circle.
@export var xr_camera: XRCamera3D

# Detour circle is slightly larger than the forbidden circle, so paths never touch it.
const DETOUR_FACTOR: float = 1.05
# Angular step (radians, about 20 degrees) used to approximate arcs around the circle.
const ARC_STEP: float = 0.35

var _time: float = 0.0
var _path: Array[Vector2] = []
var _headset_was_outside: bool = false
var _headset_check_timer: float = 0.0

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
	if user_circle == null:
		push_error("Mannequin: user_circle is not set, movement is disabled.")
	if xr_camera == null:
		push_error("Mannequin: xr_camera is not set, headset check is disabled.")


func _physics_process(delta: float) -> void:
	_check_headset(delta)
	_follow_path(delta)
  # Hooke's law: acceleration = -stiffness * displacement - damping * velocity
	var spring_accel := -stiffness * _tilt - damping * _angular_velocity
	_angular_velocity += spring_accel * delta
	_tilt += _angular_velocity * delta

	# Clamp tilt so it never flips past the max angle
	var max_rad := deg_to_rad(max_angle_degrees)
	_tilt.x = clamp(_tilt.x, -max_rad, max_rad)
	_tilt.z = clamp(_tilt.z, -max_rad, max_rad)

	rotation = _base_rotation + _tilt


## Returns true while the mannequin is walking.
func is_moving() -> bool:
	return not _path.is_empty()


## Requests a walk to (x, z) in world coordinates. The target is corrected
## when it is outside the room or inside the forbidden circle.
func walk_to(x: float, z: float) -> void:
	if user_circle == null:
		push_error("Mannequin: cannot walk without user_circle.")
		return
	var start := Vector2(global_position.x, global_position.z)
	var target := _sanitize_target(Vector2(x, z))
	_path = _build_path(start, target)


func _follow_path(delta: float) -> void:
	if _path.is_empty():
		return
	var position_2d := Vector2(global_position.x, global_position.z)
	var to_waypoint := _path[0] - position_2d
	var step := move_speed * delta
	if to_waypoint.length() <= step:
		global_position = Vector3(_path[0].x, global_position.y, _path[0].y)
		_path.remove_at(0)
		if _path.is_empty():
			move_finished.emit()
		return
	var direction := to_waypoint.normalized()
	global_position += Vector3(direction.x, 0.0, direction.y) * step
	_face_direction(direction, delta)


func _face_direction(direction: Vector2, delta: float) -> void:
	var target_yaw := atan2(direction.x, direction.y) + deg_to_rad(forward_yaw_offset_degrees)
	rotation.y = lerp_angle(rotation.y, target_yaw, clampf(turn_speed * delta, 0.0, 1.0))


func _circle_center() -> Vector2:
	return Vector2(user_circle.global_position.x, user_circle.global_position.z)


func _circle_radius() -> float:
	return user_circle.radius * user_circle.global_transform.basis.get_scale().x


func _forbidden_radius() -> float:
	return _circle_radius() + body_radius + safety_margin


func _sanitize_target(target: Vector2) -> Vector2:
	target.x = clampf(target.x, -room_half_size.x, room_half_size.x)
	target.y = clampf(target.y, -room_half_size.y, room_half_size.y)
	var center := _circle_center()
	var min_distance := _forbidden_radius() * DETOUR_FACTOR
	var offset := target - center
	if offset.length() < min_distance:
		if offset.length() < 0.001:
			offset = Vector2(0.0, -1.0)
		target = center + offset.normalized() * min_distance
	return target


func _build_path(start: Vector2, target: Vector2) -> Array[Vector2]:
	var center := _circle_center()
	var radius := _forbidden_radius()
	var detour_radius := radius * DETOUR_FACTOR
	var path: Array[Vector2] = []

	# If we start inside the detour circle, step out of it first.
	var from := start
	if from.distance_to(center) < detour_radius:
		var out_direction := from - center
		if out_direction.length() < 0.001:
			out_direction = Vector2(0.0, -1.0)
		from = center + out_direction.normalized() * detour_radius
		path.append(from)

	# Straight line is fine when it keeps enough distance from the circle.
	if _distance_point_segment(center, from, target) >= radius:
		path.append(target)
		return path

	# Otherwise walk tangent to the detour circle, around the shortest side.
	var from_offset := from - center
	var target_offset := target - center
	var from_angle := from_offset.angle()
	var target_angle := target_offset.angle()
	var from_tangent := acos(minf(detour_radius / from_offset.length(), 1.0))
	var target_tangent := acos(minf(detour_radius / target_offset.length(), 1.0))

	var ccw_delta := fposmod((target_angle - target_tangent) - (from_angle + from_tangent), TAU)
	var cw_delta := -fposmod((from_angle - from_tangent) - (target_angle + target_tangent), TAU)

	var start_angle: float
	var delta_angle: float
	if ccw_delta <= -cw_delta:
		start_angle = from_angle + from_tangent
		delta_angle = ccw_delta
	else:
		start_angle = from_angle - from_tangent
		delta_angle = cw_delta

	var steps := maxi(1, ceili(absf(delta_angle) / ARC_STEP))
	for i in range(steps + 1):
		var angle := start_angle + delta_angle * float(i) / float(steps)
		path.append(center + Vector2.from_angle(angle) * detour_radius)
	path.append(target)
	return path


func _distance_point_segment(point: Vector2, a: Vector2, b: Vector2) -> float:
	var closest := Geometry2D.get_closest_point_to_segment(point, a, b)
	return point.distance_to(closest)


# Reports an error (once per exit) when the headset leaves the user circle.
func _check_headset(delta: float) -> void:
	if user_circle == null or xr_camera == null:
		return
	_headset_check_timer -= delta
	if _headset_check_timer > 0.0:
		return
	_headset_check_timer = 0.5
	var headset := Vector2(xr_camera.global_position.x, xr_camera.global_position.z)
	var outside := headset.distance_to(_circle_center()) > _circle_radius()
	if outside and not _headset_was_outside:
		push_error("Mannequin: the headset is outside of the UserCircle.")
	_headset_was_outside = outside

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
