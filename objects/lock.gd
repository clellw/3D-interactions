class_name Lock
extends Area3D

## Degrees the key must be turned around the lock's axis to unlock.
@export var unlock_angle_degrees : float = 90.0

@onready var _collision_shape : CollisionShape3D = $CollisionShape3D

var _key_in_lock : PickupAbleBody3D = null
var _start_dir : Vector3 = Vector3.ZERO
var _tracked_axis_is_z : bool = false
var _unlocked : bool = false


func _physics_process(_delta : float) -> void:
	if _unlocked:
		return

	_update_key_in_lock()
	if not is_instance_valid(_key_in_lock):
		return

	# Only measure rotation while the player is actively holding the key
	# (and after the initial snap-to-hand tween has finished).
	if not _key_in_lock.is_picked_up() or (_key_in_lock.tween and _key_in_lock.tween.is_running()):
		_start_dir = Vector3.ZERO
		return

	# The lock's local Y axis points straight out of the keyhole.
	var lock_axis : Vector3 = global_basis.y.normalized()

	# Record the starting orientation once the held key is in the lock.
	if _start_dir == Vector3.ZERO:
		var y_len : float = _project_onto_plane(_key_in_lock.global_basis.y, lock_axis).length_squared()
		var z_len : float = _project_onto_plane(_key_in_lock.global_basis.z, lock_axis).length_squared()
		# Pick the axis most perpendicular to the keyhole once so it never flips mid-turn.
		_tracked_axis_is_z = z_len > y_len
		_start_dir = _get_tracked_dir(_key_in_lock, lock_axis)
		return

	var current_dir : Vector3 = _get_tracked_dir(_key_in_lock, lock_axis)
	if current_dir == Vector3.ZERO:
		return

	var turned_degrees : float = rad_to_deg(_start_dir.angle_to(current_dir))
	if turned_degrees >= unlock_angle_degrees:
		_unlock()


# Query overlaps directly instead of relying on body_entered, because Jolt Physics
# ignores Area3D signals for frozen static RigidBody3D objects (held keys).
func _update_key_in_lock() -> void:
	if not _collision_shape or not _collision_shape.shape:
		return

	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _collision_shape.shape
	query.transform = _collision_shape.global_transform
	query.collision_mask = collision_mask
	query.collide_with_bodies = true
	query.collide_with_areas = false

	var found_key : PickupAbleBody3D = null
	for hit in get_world_3d().direct_space_state.intersect_shape(query, 16):
		var body := hit.get("collider") as PickupAbleBody3D
		if body and body.is_in_group(&"keys"):
			found_key = body
			break

	if found_key != _key_in_lock:
		_key_in_lock = found_key
		_start_dir = Vector3.ZERO


func _project_onto_plane(vec : Vector3, normal : Vector3) -> Vector3:
	return vec - normal * vec.dot(normal)


func _get_tracked_dir(key : Node3D, lock_axis : Vector3) -> Vector3:
	var raw_axis : Vector3 = key.global_basis.z if _tracked_axis_is_z else key.global_basis.y
	var projected : Vector3 = _project_onto_plane(raw_axis, lock_axis)
	if projected.length_squared() < 0.01:
		return Vector3.ZERO
	return projected.normalized()


func _unlock() -> void:
	_unlocked = true
	var key := _key_in_lock
	_key_in_lock = null

	# Cleanly release the key from the hand before deleting it.
	if is_instance_valid(key):
		var handler := key.picked_up_by as PickupHandler3D
		if handler:
			handler.clear_held_body(key)
		key.queue_free()

	# Removing the lock triggers DrawerObject to unlock itself.
	queue_free()
