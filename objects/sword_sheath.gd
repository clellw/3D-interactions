class_name SwordSheath
extends Node3D

## A scabbard worn on the hip, holding a sword that can be drawn and put back.
##
## - Every frame the sheath is placed on the player's hip, using the HIPS
##   joint of the body tracker (the real body, not the character mesh, so
##   scaling the character doesn't move or distort it).
## - At startup it creates a sword (sword_scene) already sheathed.
## - Drawing: the sheathed sword is a normal pickable body (PickupAbleBody3D),
##   frozen and attached to the sheath. Grab its handle and it's picked up as
##   usual (PickupAbleBody3D.pick_up() knows it comes from a sheath, so once
##   drawn it belongs to the scene, not to the sheath).
## - Re-sheathing: PickupAbleBody3D.let_go() asks every sheath (group
##   "sword_sheaths") through try_insert(). If the sheath is empty and the
##   sword's handle (its GripPoint) is close to the sheath mouth, the sword
##   slides back in instead of dropping.
##
## - Automatic return: the sheath remembers the sword it created. When that
##   sword has been lying still (not held, not moving) for return_delay
##   seconds, it vanishes in a puff of smoke and fire and reappears in the
##   sheath. If it falls out of the world it comes back immediately. Swords
##   that didn't come from this sheath (e.g. spawned with a fist) aren't
##   affected.
##
## The sheath's local frame: +Y = out of the mouth (the handle sticks out
## that way), the scabbard goes down along -Y, X = the blade's width (worn
## front-to-back, flat against the thigh), Z = the blade's thickness.

## Tracker giving the player's hips.
@export var body_tracker : StringName = &"/user/body_tracker"
## Wear the sheath on the left hip (to draw with the right hand, across the
## body) or the right hip.
@export_enum("Left", "Right") var side : int = 0
## Distance from the hips centre to the side (meters).
@export var side_offset : float = 0.17
## Forward (+) / backward (-) offset from the hips (meters).
@export var forward_offset : float = 0.02
## Up (+) / down (-) offset from the hips joint (meters).
@export var height_offset : float = 0.0
## How much the mouth leans forward (degrees), so the handle is easy to reach.
@export var tilt_forward : float = 25.0
## How much the scabbard's tip is pushed away from the leg (degrees); the
## mouth leans towards the belly, like a real scabbard on a belt.
@export var tilt_tip_out : float = 8.0

## Sword created in the sheath at startup (null = start empty).
@export var sword_scene : PackedScene = preload("res://objects/sword.tscn")
## Releasing the sword with its handle closer than this to the sheath mouth
## puts it back in (meters).
@export var resheath_distance : float = 0.25

## Scabbard size (meters): width, length, thickness. Matches the sword blade.
@export var scabbard_size : Vector3 = Vector3(0.16, 0.47, 0.05)

## The sheath's own sword comes back after lying still this long (seconds).
## 0 disables the automatic return.
@export var return_delay : float = 5.0
## Below this speed (m/s) the dropped sword counts as lying still.
@export var rest_speed : float = 0.05
## A sword that falls below this height has left the world: return it now.
@export var lost_height : float = -10.0

var _sword : PickupAbleBody3D = null       # sword currently in the sheath
var _own_sword : PickupAbleBody3D = null   # the sword this sheath created
var _rest_time : float = 0.0
var _placed : bool = false
var _origin : Node3D = null   # XROrigin3D: joint positions are in its space

# Where the sword sits in the sheath (sheath local space): turned upside
# down (blade pointing down into the scabbard), raised so that the guard is
# at the mouth and the handle sticks out.
const SWORD_SLOT := Transform3D(Basis(Vector3.RIGHT, PI), Vector3(0.0, 0.30, 0.0))


func _ready() -> void:
	add_to_group(&"sword_sheaths")
	top_level = true # we place ourselves in world space
	visible = false  # until the body tracking gives us the hips

	var node : Node = get_parent()
	while node and not node is XROrigin3D:
		node = node.get_parent()
	_origin = node
	if not _origin:
		push_warning("SwordSheath: must be placed under the XROrigin3D.")

	_build_scabbard()


func _process(delta : float) -> void:
	_follow_hips()

	# The sword was drawn (picked up = re-parented to a hand): sheath empty.
	if _sword and (not is_instance_valid(_sword) or _sword.get_parent() != self):
		_sword = null

	if not _placed or not sword_scene:
		return

	# Create the starting sword once we know where the hips are (and a new
	# one if ours was ever deleted while the sheath is empty).
	if not is_instance_valid(_own_sword):
		if _sword:
			return # the sheath holds another sword: nothing to do
		var sword := sword_scene.instantiate() as PickupAbleBody3D
		if not sword:
			push_warning("SwordSheath: sword_scene must use PickupAbleBody3D.")
			sword_scene = null
			return
		_own_sword = sword
		add_child(sword)
		_hold(sword)
		return

	_update_return(delta)


## Brings our sword back when it has been lying around for return_delay.
func _update_return(delta : float) -> void:
	if return_delay <= 0.0 or _sword:
		return # in the sheath, or the sheath is taken by another sword
	if _own_sword.is_picked_up() or not _own_sword.is_inside_tree():
		_rest_time = 0.0
		return

	if _own_sword.global_position.y < lost_height:
		_return_own_sword() # fell out of the world
		return

	var still : bool = _own_sword.sleeping \
		or (_own_sword.linear_velocity.length() < rest_speed and _own_sword.angular_velocity.length() < 0.2)
	_rest_time = _rest_time + delta if still else 0.0
	if _rest_time >= return_delay:
		_return_own_sword()


func _return_own_sword() -> void:
	_rest_time = 0.0
	var sword : PickupAbleBody3D = _own_sword
	var scene : Node = get_tree().current_scene

	# Where it was: it vanishes in a puff of smoke and a few flames.
	var there := Transform3D(Basis(), sword.global_position)
	FireFX.burst(scene, there, 20, 1.2, 0.12, 0.05, 0.25, 70.0, Vector3(0.0, 0.3, 0.0), 0.5, FireFX.smoke_ramp(), false)
	FireFX.burst(scene, there, 25, 0.5, 0.05, 0.2, 0.6, 180.0, Vector3(0.0, 0.8, 0.0), 3.0, FireFX.flame_ramp())

	# Back into the sheath.
	sword.linear_velocity = Vector3.ZERO
	sword.angular_velocity = Vector3.ZERO
	sword.get_parent().remove_child(sword)
	add_child(sword)
	_hold(sword)

	# At the hip: a small burst of flames from the mouth and a flash (the
	# flash is attached to the burst, so it's deleted with it).
	var mouth := FireFX.burst(scene, global_transform, 20, 0.4, 0.05, 0.1, 0.4, 60.0,
		Vector3(0.0, 0.8, 0.0), 2.0, FireFX.flame_ramp())
	FireFX.flash(mouth, 1.5, 0.8, 0.3)
	print("Sword returned to its sheath")


## Called by PickupAbleBody3D.let_go() with the body's world transform at
## release. Returns true if the body was taken back into the sheath (then it
## must not be thrown).
func try_insert(body : PickupAbleBody3D, from : Transform3D) -> bool:
	if _sword or not _placed:
		return false
	var grip : Node3D = body.get_node_or_null(^"GripPoint")
	var handle : Vector3 = from * (grip.transform.origin if grip else Vector3.ZERO)
	if handle.distance_to(global_position) > resheath_distance:
		return false

	if body.get_parent():
		body.get_parent().remove_child(body)
	add_child(body)
	body.global_transform = from
	_hold(body, true)
	print("Sword sheathed")
	return true


## Makes `body` the sheathed sword: frozen, in its slot.
func _hold(body : PickupAbleBody3D, slide_in : bool = false) -> void:
	_sword = body
	body.freeze = true
	if slide_in:
		# Slide in smoothly from where it was released.
		body.create_tween().tween_property(body, ^"transform", SWORD_SLOT, 0.15) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	else:
		body.transform = SWORD_SLOT


func _follow_hips() -> void:
	if not _origin:
		return
	var tracker := XRServer.get_tracker(body_tracker) as XRBodyTracker
	if not tracker or not tracker.has_tracking_data:
		return # keep the last position
	var hips_joint : int = XRBodyTracker.JOINT_HIPS
	if not (tracker.get_joint_flags(hips_joint) & XRBodyTracker.JOINT_FLAG_POSITION_VALID):
		return

	var hips : Transform3D = _origin.global_transform * tracker.get_joint_transform(hips_joint)

	# Body frame from the hips, keeping only the direction the body faces
	# (no lean): +Z forward, +Y up, +X the body's left (humanoid convention).
	var forward : Vector3 = hips.basis.z
	forward.y = 0.0
	if forward.length() < 0.01:
		return
	forward = forward.normalized()
	var left : Vector3 = Vector3.UP.cross(forward)
	var outward : Vector3 = left if side == 0 else -left

	var position_on_hip : Vector3 = hips.origin + outward * side_offset \
		+ forward * forward_offset + Vector3.UP * height_offset

	# Sheath frame: X = forward (the blade's width runs front-to-back, its
	# flat against the thigh), Y = up (out of the mouth), Z = X cross Y.
	var across : Vector3 = forward.cross(Vector3.UP).normalized()
	var sheath_basis := Basis(forward, Vector3.UP, across)
	# Lean the mouth forward: rotating around `across` moves Y towards forward.
	sheath_basis = sheath_basis.rotated(across, -deg_to_rad(tilt_forward))
	# Push the tip away from the leg (the mouth leans towards the belly):
	# rotating around `forward` moves Y away from the outward side.
	var tip_out_sign : float = 1.0 if side == 0 else -1.0
	sheath_basis = sheath_basis.rotated(forward, tip_out_sign * deg_to_rad(tilt_tip_out))

	global_transform = Transform3D(sheath_basis, position_on_hip)
	visible = true
	_placed = true


## Simple low-poly scabbard built in code: a leather body, a metal mouth band
## (throat) and a metal tip (chape).
func _build_scabbard() -> void:
	var leather := StandardMaterial3D.new()
	leather.albedo_color = Color(0.32, 0.18, 0.09)
	leather.roughness = 0.85
	var metal := StandardMaterial3D.new()
	metal.albedo_color = Color(0.62, 0.56, 0.45)
	metal.metallic = 0.8
	metal.roughness = 0.4

	var length : float = scabbard_size.y
	_add_box("Scabbard", Vector3(scabbard_size.x, length, scabbard_size.z), Vector3(0.0, -length * 0.5, 0.0), leather)
	_add_box("Throat", Vector3(scabbard_size.x + 0.012, 0.04, scabbard_size.z + 0.012), Vector3(0.0, -0.02, 0.0), metal)
	_add_box("Chape", Vector3(scabbard_size.x * 0.8, 0.05, scabbard_size.z + 0.006), Vector3(0.0, -length + 0.02, 0.0), metal)


func _add_box(box_name : String, size : Vector3, pos : Vector3, material : Material) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = material
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = box_name
	mesh_instance.mesh = mesh
	mesh_instance.position = pos
	add_child(mesh_instance)
