class_name DrawerObject
extends PickupAbleBody3D

@onready var spot_light_3d: SpotLight3D = $SpotLight3D

## Local axis along which the drawer slides.
@export var slide_axis_local : Vector3 = Vector3.RIGHT
## Proportional gain converting handle-to-hand error (m) into drawer velocity (m/s).
@export var pull_gain : float = 20.0
## Maximum linear speed (m/s) applied to the drawer while pulling.
@export var max_pull_speed : float = 3.0

var _grab_offset_along_axis : float = 0.0
var _is_locked : bool = false

const SWORD = preload("uid://ctqmny8e5bdjh")


func _ready() -> void:
	super()
	# Keep the drawer locked for as long as its Lock child exists.
	var lock := get_node_or_null("Lock") as Area3D
	if lock:
		_is_locked = true
		freeze = true
		lock.tree_exited.connect(_on_lock_removed)


func _on_lock_removed() -> void:
	_is_locked = false
	if not is_inside_tree():
		return
	freeze = false
	sleeping = false


func can_grab_shape(shape_node : Node) -> bool:
	if _is_locked:
		return false
	return super(shape_node)


func _physics_process(_delta : float) -> void:
	if _is_locked or not picked_up_by:
		return

	var axis : Vector3 = _get_slide_axis_world()
	var handle_pos : Vector3 = _get_handle_position()
	var desired_along_axis : float = picked_up_by.global_position.dot(axis) + _grab_offset_along_axis
	var current_along_axis : float = handle_pos.dot(axis)
	var error : float = desired_along_axis - current_along_axis

	var target_speed : float = clampf(error * pull_gain, -max_pull_speed, max_pull_speed)
	var current_vel : Vector3 = linear_velocity
	var perp_vel : Vector3 = current_vel - axis * current_vel.dot(axis)

	sleeping = false
	linear_velocity = perp_vel + axis * target_speed


func _get_slide_axis_world() -> Vector3:
	return (global_basis * slide_axis_local).normalized()


func _get_handle_position() -> Vector3:
	if not _grabbable_shape_nodes.is_empty():
		return _grabbable_shape_nodes[0].global_position
	return global_position


# Unlike free objects, the drawer stays in place under its parent and is pulled
# physically along its slide axis rather than reparented and frozen to the hand.
func pick_up(pick_up_by) -> void:
	if _is_locked:
		return
	if picked_up_by:
		if picked_up_by == pick_up_by:
			return
		let_go()

	picked_up_by = pick_up_by
	sleeping = false
	var axis : Vector3 = _get_slide_axis_world()
	_grab_offset_along_axis = (_get_handle_position() - picked_up_by.global_position).dot(axis)
	_update_highlight()


func let_go() -> void:
	if not picked_up_by:
		return

	picked_up_by = null
	_update_highlight()


func turn_lights_on(on:bool) -> void:
	spot_light_3d.visible = on
