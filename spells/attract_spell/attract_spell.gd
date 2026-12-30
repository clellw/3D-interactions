class_name AttractSpell
extends Node3D

## Telekinetic attract spell for one hand:
## 1. Curl just your fingertips (knuckles open, not a fist) to cast an aiming ray.
## 2. When the ray hits a RigidBody3D or Mannequin, it sticks to the center of
##    the hit shape (e.g. the sword handle or drawer handle) and saves the
##    initial hand-to-object distance.
## 3. The link acts like a rubber band: moving your hand pulls the object so it
##    keeps that saved distance (or closer), and yanking your hand gives it an
##    extra pull impulse.
## 4. The link breaks if stretched too far (e.g. object is stuck) or if your
##    hand leaves the curled-fingertip pose.
##
## Instance once per hand under XROrigin3D (hand = 0 for Left, hand = 1 for Right).

const ATTRACT_PROJECTILE = preload("uid://cfofgg23ox4wq")

const FINGER_CHAINS := [
	[ XRHandTracker.HAND_JOINT_INDEX_FINGER_METACARPAL, XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL,
	  XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_INTERMEDIATE, XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP ],
	[ XRHandTracker.HAND_JOINT_MIDDLE_FINGER_METACARPAL, XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_PROXIMAL,
	  XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_INTERMEDIATE, XRHandTracker.HAND_JOINT_MIDDLE_FINGER_TIP ],
	[ XRHandTracker.HAND_JOINT_RING_FINGER_METACARPAL, XRHandTracker.HAND_JOINT_RING_FINGER_PHALANX_PROXIMAL,
	  XRHandTracker.HAND_JOINT_RING_FINGER_PHALANX_INTERMEDIATE, XRHandTracker.HAND_JOINT_RING_FINGER_TIP ],
	[ XRHandTracker.HAND_JOINT_PINKY_FINGER_METACARPAL, XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_PROXIMAL,
	  XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_INTERMEDIATE, XRHandTracker.HAND_JOINT_PINKY_FINGER_TIP ],
]

@export_enum("Left", "Right") var hand : int = 0

@export_group("Gesture Detection")
## Minimum dot(metacarpal, proximal) so knuckles stay open (filters out fists, ~0.0-0.45).
@export_range(0.0, 1.0) var min_knuckle_open_dot : float = 0.90
## Maximum dot(proximal, tip) so fingertips are clearly curled (filters out open hands, ~0.75-0.98).
@export_range(-1.0, 1.0) var max_tip_curl_dot : float = 0.15
## Aim along the palm normal (Force pull) or along the fingers (palm-up beckon).
@export_enum("Palm Normal", "Fingers Forward") var aim_mode : int = 0
@export var flip_palm_normal : bool = false

@export_group("Rubber Band Link")
@export var max_range : float = 20.0
## How far (meters) past the initial saved distance the link can stretch before snapping.
@export var max_stretch_distance : float = 1.2
## Brief pause (seconds) after a link snaps before the ray can stick again.
@export var snap_relink_cooldown : float = 0.35
## Spring stiffness pulling the object back when stretched past its saved distance.
@export var spring_stiffness : float = 100.0
## Damping along the link so the object follows hand movement smoothly without bouncing.
@export var spring_damping : float = 8.0
## Maximum acceleration (m/s^2) from the rubber-band spring.
@export var max_spring_accel : float = 100.0
## Hand pull speed (m/s) away from the object that counts as a yank.
@export var yank_speed_threshold : float = 0.5
## Extra impulse strength applied when yanking your hand.
@export var yank_impulse_strength : float = 18.0
## Angular damping while linked so pulling an off-center handle doesn't spin wildly.
@export var link_angular_damping : float = 4.0

@export_group("Mannequin Projectile")
@export var min_dummy_pull_speed : float = 0.05
@export var projectile_cooldown : float = 0.05

@onready var ray_cast : RayCast3D = $RayCast3D
@onready var beam : MeshInstance3D = $Beam
@onready var aim_line : MeshInstance3D = get_node_or_null(^"AimLine")
@onready var hand_light : OmniLight3D = get_node_or_null(^"HandLight")

var _linked_target : Node3D = null  # Currently linked RigidBody3D or Mannequin
var _linked_anchor : Node3D = null  # Hit shape node (center of that part/handle)
var _rest_distance : float = 0.0    # Saved distance when the ray first stuck
var _relink_timer : float = 0.0
var _projectile_timer : float = 0.0
var _has_prev_palm : bool = false
var _prev_palm_pos : Vector3 = Vector3.ZERO


func _physics_process(delta : float) -> void:
	_projectile_timer = maxf(0.0, _projectile_timer - delta)
	_relink_timer = maxf(0.0, _relink_timer - delta)

	var tracker_name : StringName = &"/user/hand_tracker/left" if hand == 0 else &"/user/hand_tracker/right"
	var hand_tracker : XRHandTracker = XRServer.get_tracker(tracker_name)
	if not hand_tracker or not hand_tracker.has_tracking_data or _is_hand_busy():
		_clear()
		return

	var joints : Dictionary = _read_joints_world(hand_tracker)
	if joints.is_empty() or not _is_tip_curl_pose(joints):
		_clear()
		return

	# Track palm position and hand velocity.
	var palm_pos : Vector3 = joints[XRHandTracker.HAND_JOINT_PALM]
	var hand_vel : Vector3 = Vector3.ZERO
	if _has_prev_palm and delta > 0.0001:
		hand_vel = (palm_pos - _prev_palm_pos) / delta
	_prev_palm_pos = palm_pos
	_has_prev_palm = true

	if hand_light:
		hand_light.visible = true
		hand_light.global_position = palm_pos

	# Drop the link if the target was freed, frozen, or grabbed directly by a hand.
	if not _is_link_valid():
		_unlink()

	var aim_dir : Vector3 = _get_aim_direction(joints)
	var aim_end : Vector3 = palm_pos + aim_dir * max_range

	# When nothing is linked yet, cast the ray to find a target to stick to.
	if _linked_target == null:
		ray_cast.global_position = palm_pos
		ray_cast.target_position = aim_dir * max_range
		ray_cast.force_raycast_update()

		if ray_cast.is_colliding():
			aim_end = ray_cast.get_collision_point()
			if _relink_timer <= 0.0:
				_try_stick_to_collider(ray_cast.get_collider(), ray_cast.get_collider_shape(), palm_pos)

	# Process the active rubber-band link (may snap if stretched too far).
	if _linked_target != null:
		var anchor_pos : Vector3 = _linked_anchor.global_position
		var to_hand : Vector3 = palm_pos - anchor_pos
		var current_dist : float = to_hand.length()
		var stretch : float = current_dist - _rest_distance

		if stretch > max_stretch_distance:
			# Stretched too far (e.g. object is stuck): snap the rubber band!
			_unlink()
			_relink_timer = snap_relink_cooldown
		else:
			var pull_dir : Vector3 = to_hand / maxf(current_dist, 0.001)
			if _linked_target is RigidBody3D:
				_pull_linked_body(_linked_target, anchor_pos, pull_dir, stretch, hand_vel, delta)
			elif _linked_target is Mannequin:
				if hand_vel.dot(pull_dir) > min_dummy_pull_speed and _projectile_timer <= 0.0:
					_fire_attract_projectile(palm_pos, -pull_dir)
					_projectile_timer = projectile_cooldown

			if aim_line:
				aim_line.visible = false
			_update_line(beam, palm_pos, anchor_pos)
			return

	# Not linked: show the thin aiming line instead of the thick beam.
	beam.visible = false
	if aim_line:
		_update_line(aim_line, palm_pos, aim_end)


# ---- Link management ---------------------------------------------------------

func _try_stick_to_collider(collider : Object, shape_index : int, palm_pos : Vector3) -> void:
	var target : Node3D = null
	if collider is AttractArea3D:
		target = (collider as AttractArea3D).get_target_body()
	elif collider is RigidBody3D or collider is Mannequin:
		target = collider as Node3D

	if target == null:
		return
	if target is RigidBody3D:
		if target.freeze or (target is PickupAbleBody3D and target.is_picked_up()):
			return

	_linked_target = target
	_linked_anchor = _get_hit_shape_node(collider as CollisionObject3D, shape_index)
	_rest_distance = palm_pos.distance_to(_linked_anchor.global_position)


# Returns the exact CollisionShape3D node that the ray hit (centered on that
# part, such as HandleShape on the sword or handle_col on the drawer).
func _get_hit_shape_node(body : CollisionObject3D, shape_index : int) -> Node3D:
	var owner_id : int = body.shape_find_owner(shape_index)
	if owner_id != -1:
		var shape_node := body.shape_owner_get_owner(owner_id) as Node3D
		if shape_node:
			return shape_node
	return body


func _is_link_valid() -> bool:
	if not is_instance_valid(_linked_target) or not is_instance_valid(_linked_anchor):
		return false
	if _linked_target is RigidBody3D:
		if _linked_target.freeze:
			return false
		if _linked_target is PickupAbleBody3D and _linked_target.is_picked_up():
			return false
	return true


func _unlink() -> void:
	_linked_target = null
	_linked_anchor = null
	_rest_distance = 0.0


func _clear() -> void:
	_unlink()
	_has_prev_palm = false
	beam.visible = false
	if aim_line:
		aim_line.visible = false
	if hand_light:
		hand_light.visible = false


# ---- Rubber-band & yank physics ----------------------------------------------

func _pull_linked_body(body : RigidBody3D, anchor_pos : Vector3, pull_dir : Vector3, stretch : float, hand_vel : Vector3, delta : float) -> void:
	var dv_mag : float = 0.0

	# 1. Rubber-band tension: only pulls when stretched past _rest_distance
	#    (when closer than _rest_distance, the band is slack).
	if stretch > 0.0:
		var rel_speed : float = (hand_vel - body.linear_velocity).dot(pull_dir)
		var accel : float = clampf(stretch * spring_stiffness + rel_speed * spring_damping, 0.0, max_spring_accel)
		dv_mag += accel * delta

	# 2. Yank impulse: a sharp tug of the hand gives an extra inward kick.
	var hand_pull_speed : float = hand_vel.dot(pull_dir)
	if hand_pull_speed > yank_speed_threshold:
		dv_mag += (hand_pull_speed - yank_speed_threshold) * yank_impulse_strength * delta

	if dv_mag <= 0.0:
		return

	body.sleeping = false

	# Drawer slides strictly along its rail axis.
	if body is DrawerObject:
		var axis : Vector3 = (body.global_basis * body.slide_axis_local).normalized()
		body.apply_central_impulse(axis * pull_dir.dot(axis) * dv_mag * body.mass)
		return

	# Free RigidBody3D: pull at the stuck shape's center (e.g. sword handle)
	# and gently damp spin so it swings smoothly handle-first towards the hand.
	var world_offset : Vector3 = anchor_pos - body.global_position
	body.apply_impulse(pull_dir * dv_mag * body.mass, world_offset)
	body.angular_velocity = body.angular_velocity.lerp(Vector3.ZERO, clampf(link_angular_damping * delta, 0.0, 1.0))


func _fire_attract_projectile(spawn_pos : Vector3, dir : Vector3) -> void:
	var proj := ATTRACT_PROJECTILE.instantiate() as BasicProjectile
	if not proj:
		return
	proj.direction = dir
	get_tree().current_scene.add_child(proj)
	proj.global_position = spawn_pos


# ---- Visuals, hand pose & aiming ---------------------------------------------

func _update_line(line : MeshInstance3D, from_pos : Vector3, to_pos : Vector3) -> void:
	var diff : Vector3 = to_pos - from_pos
	var dist : float = diff.length()
	if dist < 0.01:
		line.visible = false
		return
	line.visible = true
	line.global_position = (from_pos + to_pos) * 0.5
	line.quaternion = Quaternion(Vector3.UP, diff / dist)
	line.scale = Vector3(1.0, dist, 1.0)


func _read_joints_world(hand_tracker : XRHandTracker) -> Dictionary:
	var origin : Node = self
	while origin and not origin is XROrigin3D:
		origin = origin.get_parent()
	var origin_xform : Transform3D = (origin as Node3D).global_transform if origin else Transform3D.IDENTITY

	var needed : Array[int] = [ XRHandTracker.HAND_JOINT_WRIST, XRHandTracker.HAND_JOINT_PALM ]
	for chain in FINGER_CHAINS:
		needed.append_array(chain)

	var result : Dictionary = {}
	for joint in needed:
		if not (hand_tracker.get_hand_joint_flags(joint) & XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID):
			return {}
		result[joint] = origin_xform * hand_tracker.get_hand_joint_transform(joint).origin
	return result


func _is_tip_curl_pose(joints : Dictionary) -> bool:
	var matching_fingers : int = 0
	for chain in FINGER_CHAINS:
		var v_meta : Vector3 = (joints[chain[1]] - joints[chain[0]]).normalized()
		var v_prox : Vector3 = (joints[chain[2]] - joints[chain[1]]).normalized()
		var v_tip : Vector3 = (joints[chain[3]] - joints[chain[2]]).normalized()
		if v_meta.dot(v_prox) >= min_knuckle_open_dot and v_prox.dot(v_tip) <= max_tip_curl_dot:
			matching_fingers += 1
	return matching_fingers >= 4


func _get_aim_direction(joints : Dictionary) -> Vector3:
	var forward : Vector3 = (joints[XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_PROXIMAL] \
		- joints[XRHandTracker.HAND_JOINT_WRIST]).normalized()
	if aim_mode == 1:
		return forward
	var side : Vector3 = (joints[XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL] \
		- joints[XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_PROXIMAL]).normalized()
	var normal : Vector3 = forward.cross(side).normalized()
	if hand == 1:
		normal = -normal
	if flip_palm_normal:
		normal = -normal
	return normal


func _is_hand_busy() -> bool:
	for handler in get_tree().get_nodes_in_group(&"pickup_handlers"):
		if handler.get_hand_index() == hand and handler.picked_up_body != null:
			return true
	for detector in get_tree().get_nodes_in_group(&"finger_snap_detectors"):
		if detector.hand == hand and detector.has_active_orb():
			return true
	for spell in get_tree().get_nodes_in_group(&"death_balls"):
		if spell.is_busy():
			return true
	return false
