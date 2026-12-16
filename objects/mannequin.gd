class_name Mannequin
extends Node3D

## Emitted when the mannequin reaches the end of its path.
signal move_finished

@export_group("Movement")
## Walking speed in meters per second.
@export var move_speed: float = 0.8
## How fast the mannequin turns toward its walking direction.
@export var turn_speed: float = 4.0
## Part of the room Maurice wanders in, centered on the middle of the room,
## in % of the room's width and depth (100 = the whole walkable area, 50 = a
## zone half as wide and half as deep). The room size comes from the
## walkable area baked by RoomNavigation, so it follows the room if it changes.
@export_range(5.0, 100.0, 1.0, "suffix:%") var wander_area_percent: float = 50.0
## Radius of the mannequin body on the floor, in meters (world scale).
@export var body_radius: float = 0.5
## Extra clearance kept around the user circle, in meters.
@export var safety_margin: float = 0.2
## Extra yaw offset (degrees) if the model does not face +Z.
@export var forward_yaw_offset_degrees: float = 0.0

@export_group("References")
## The cylinder the mannequin must never enter.
@export var user_circle: CSGCylinder3D
## The headset camera (not used anymore: the UserCircle follows the headset).
@export var xr_camera: XRCamera3D
## The room's walkable area. Optional: if empty, the first RoomNavigation of
## the scene is used.
@export var room_navigation: RoomNavigation

# Targets are pushed slightly further than the forbidden circle.
const DETOUR_FACTOR: float = 1.05
# Wander zone used until the walkable area is baked (half size, meters).
const FALLBACK_HALF_SIZE := Vector2(4.0, 4.0)
# A path point counts as reached closer than this (meters, on the floor).
const WAYPOINT_REACHED: float = 0.05

# Paths come from Godot's navigation (RoomNavigation in main.tscn): it knows
# the walls, the furniture of the "navigation_geometry" group and the user
# circle. We ask it for the whole path, then walk it point by point on the
# floor (X and Z only, the height of the navigation mesh is ignored).

var _time: float = 0.0
var _path: PackedVector3Array = PackedVector3Array()
var _target: Vector3 = Vector3.ZERO
var _map_iteration: int = 0          # walkable area version the path was made for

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

## Walking speed multiplier, set by MannequinElements (faster when burning,
## slower while freezing).
var speed_scale: float = 1.0
# Frozen in ice (MannequinElements): no walking, no wobbling, no talking.
var _frozen: bool = false

func _ready() -> void:
	_base_rotation = rotation
	if user_circle == null:
		push_error("Mannequin: user_circle is not set, movement is disabled.")


func _physics_process(delta: float) -> void:
	_follow_path(delta)
	# Frozen in ice: stuck in his current pose.
	if _frozen:
		return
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


## True while he's trapped in ice (see MannequinElements).
func is_frozen() -> bool:
	return _frozen


## Called by MannequinElements: frozen stops him right away.
func set_frozen(value: bool) -> void:
	_frozen = value
	if _frozen:
		stop_walking()
		_angular_velocity = Vector3.ZERO


## Requests a walk to (x, z) in world coordinates. The target is corrected
## when it is outside the room or inside the forbidden circle.
## The navigation finds the way around walls, furniture and the user circle;
## a target inside an obstacle is replaced by the closest reachable point.
func walk_to(x: float, z: float) -> void:
	if user_circle == null:
		push_error("Mannequin: cannot walk without user_circle.")
		return
	if _frozen:
		return
	var target := _sanitize_target(Vector2(x, z))
	_target = Vector3(target.x, global_position.y, target.y)
	_compute_path()


## Stops walking right away.
func stop_walking() -> void:
	if _path.is_empty():
		return
	_path.clear()
	move_finished.emit()


## Asks the navigation for a path from here to _target. Empty if there is no
## walkable area yet (it's baked a moment after the start).
func _compute_path() -> void:
	var map: RID = get_world_3d().get_navigation_map()
	_map_iteration = NavigationServer3D.map_get_iteration_id(map)
	if _map_iteration == 0:
		_path.clear()
		return
	_path = NavigationServer3D.map_get_path(map, global_position, _target, true)
	# The first point is where we already are (projected on the walkable area).
	if not _path.is_empty() and _flat_distance(_path[0]) < 0.3:
		_path.remove_at(0)


func _follow_path(delta: float) -> void:
	if _path.is_empty() or _frozen:
		return
	# The walkable area changed (the player moved, furniture...): new path.
	var map: RID = get_world_3d().get_navigation_map()
	if NavigationServer3D.map_get_iteration_id(map) != _map_iteration:
		_compute_path()
		if _path.is_empty():
			move_finished.emit()
			return

	var next: Vector3 = _path[0]
	var to_next := Vector2(next.x - global_position.x, next.z - global_position.z)
	var distance := to_next.length()
	var step := move_speed * speed_scale * delta
	if distance <= maxf(step, WAYPOINT_REACHED):
		global_position = Vector3(next.x, global_position.y, next.z)
		_path.remove_at(0)
		if _path.is_empty():
			move_finished.emit()
		return
	var direction := to_next / distance
	global_position += Vector3(direction.x, 0.0, direction.y) * step
	_face_direction(direction, delta)


func _flat_distance(point: Vector3) -> float:
	return Vector2(point.x - global_position.x, point.z - global_position.z).length()


func _face_direction(direction: Vector2, delta: float) -> void:
	var target_yaw := atan2(direction.x, direction.y) + deg_to_rad(forward_yaw_offset_degrees)
	rotation.y = lerp_angle(rotation.y, target_yaw, clampf(turn_speed * delta, 0.0, 1.0))


func _circle_center() -> Vector2:
	return Vector2(user_circle.global_position.x, user_circle.global_position.z)


func _circle_radius() -> float:
	return user_circle.radius * user_circle.global_transform.basis.get_scale().x


func _forbidden_radius() -> float:
	return _circle_radius() + body_radius + safety_margin


## Zone Maurice wanders in, on the floor (x, z): wander_area_percent of the
## room, around its center.
func get_wander_area() -> Rect2:
	var room := Rect2(-FALLBACK_HALF_SIZE, FALLBACK_HALF_SIZE * 2.0)
	if room_navigation == null:
		room_navigation = get_tree().get_first_node_in_group(&"room_navigation") as RoomNavigation
	if room_navigation != null and room_navigation.has_walkable_bounds():
		var bounds: AABB = room_navigation.get_walkable_bounds()
		room = Rect2(bounds.position.x, bounds.position.z, bounds.size.x, bounds.size.z)
	else:
		return room
	var size := room.size * (wander_area_percent / 100.0)
	return Rect2(room.get_center() - size * 0.5, size)


func _sanitize_target(target: Vector2) -> Vector2:
	var area := get_wander_area()
	target.x = clampf(target.x, area.position.x, area.end.x)
	target.y = clampf(target.y, area.position.y, area.end.y)
	var center := _circle_center()
	var min_distance := _forbidden_radius() * DETOUR_FACTOR
	var offset := target - center
	if offset.length() < min_distance:
		if offset.length() < 0.001:
			offset = Vector2(0.0, -1.0)
		target = center + offset.normalized() * min_distance
	return target


## element (Globals.ELEMENTS) is not used here: fire and ice are handled by
## MannequinElements (through the Hurtbox's hit_by signal).
func _on_hurtbox_hit(damage: float, direction: Vector3, power: float, position_hit: Vector3, element: Globals.ELEMENTS) -> void:
	# Frozen in ice: hits don't make him wobble.
	if _frozen:
		return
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
