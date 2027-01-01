class_name AttractSpell
extends Node3D

## Telekinetic attract spell for one hand:
## 1. Curl just your fingertips (knuckles open, not a fist) to cast an aiming ray.
## 2. When the ray hits a RigidBody3D or Mannequin, it links to the hit shape.
## 3. Pull your hand back:
##    - Free RigidBody3D (sword, key, etc.): smoothly tweens its grip/handle
##      directly into your hand with a slight upward arc so it is easy to grab.
##    - DrawerObject: slides physically along its rail via rubber-band + yank.
##    - Mannequin: fires attract projectiles so it tilts toward you.
## 4. Leaving the pose drops an unpulled link (or hovers a pulled object briefly
##    so you have time to close your fist and catch it).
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
## Minimum dot(metacarpal, proximal) so knuckles stay open (filters out fists).
@export_range(0.0, 1.0) var min_knuckle_open_dot : float = 0.90
## Maximum dot(proximal, tip) so fingertips are clearly curled (filters out open hands).
@export_range(-1.0, 1.0) var max_tip_curl_dot : float = 0.15
## Aim along the palm normal (Force pull) or along the fingers (palm-up beckon).
@export_enum("Palm Normal", "Fingers Forward") var aim_mode : int = 0
@export var flip_palm_normal : bool = false

@export_group("Object Pull Tween")
@export var max_range : float = 20.0
## Hand pull speed (m/s) away from the object that triggers flying it to your hand.
@export var pull_speed_threshold : float = 0.35
## Pulling your hand back this far (m) past the saved link distance also triggers the pull.
@export var pull_stretch_threshold : float = 0.15
## Average flight speed (m/s) used to compute tween duration from distance.
@export var pull_fly_speed : float = 3.5
## Flight duration bounds (seconds).
@export var min_pull_duration : float = 0.3
@export var max_pull_duration : float = 0.9
## Upward arc as a fraction of distance (helps clear drawers/tables), clamped to pull_max_arc.
@export var pull_arc_ratio : float = 0.12
@export var pull_max_arc : float = 0.45
## Extra time (seconds) the object hovers at your palm after leaving the pose so you can catch it.
@export var catch_hover_duration : float = 0.8

@export_group("Drawer & Mannequin")
## How far (m) past the saved link distance a drawer/mannequin link can stretch before snapping.
@export var max_stretch_distance : float = 1.2
@export var snap_relink_cooldown : float = 0.35
@export var spring_stiffness : float = 100.0
@export var spring_damping : float = 8.0
@export var max_spring_accel : float = 100.0
@export var yank_speed_threshold : float = 0.5
@export var yank_impulse_strength : float = 18.0
@export var min_dummy_pull_speed : float = 0.05
@export var projectile_cooldown : float = 0.05

@onready var ray_cast : RayCast3D = $RayCast3D
@onready var beam : MeshInstance3D = $Beam
@onready var aim_line : MeshInstance3D = get_node_or_null(^"AimLine")
@onready var hand_light : OmniLight3D = get_node_or_null(^"HandLight")

# Link state (while aiming/holding a target before pulling a free object).
var _target : Node3D = null
var _anchor_local : Vector3 = Vector3.ZERO
var _rest_distance : float = 0.0
var _relink_timer : float = 0.0
var _projectile_timer : float = 0.0
var _has_prev_palm : bool = false
var _prev_palm_pos : Vector3 = Vector3.ZERO

# Active tween-to-hand state (free RigidBody3D only).
var _pulling_body : RigidBody3D = null
var _pull_tween : Tween = null
var _pull_t : float = 0.0
var _pull_start_pos : Vector3 = Vector3.ZERO
var _pull_anchor_local : Vector3 = Vector3.ZERO
var _pull_arc_height : float = 0.0
var _hover_timer : float = 0.0
var _last_palm_pos : Vector3 = Vector3.ZERO
var _saved_freeze_mode : RigidBody3D.FreezeMode = RigidBody3D.FREEZE_MODE_STATIC


func _exit_tree() -> void:
	_finish_pull(true)


func _physics_process(delta : float) -> void:
	_projectile_timer = maxf(0.0, _projectile_timer - delta)
	_relink_timer = maxf(0.0, _relink_timer - delta)

	var tracker_name : StringName = &"/user/hand_tracker/left" if hand == 0 else &"/user/hand_tracker/right"
	var hand_tracker : XRHandTracker = XRServer.get_tracker(tracker_name)

	# Keep driving an active pull-to-hand tween even if the user relaxes or closes their fist.
	if _pulling_body != null:
		_update_pull_tween(hand_tracker, delta)
		return

	if not hand_tracker or not hand_tracker.has_tracking_data or _is_hand_busy():
		_clear()
		return

	var joints : Dictionary = _read_joints_world(hand_tracker)
	if joints.is_empty() or not _is_tip_curl_pose(joints):
		_clear()
		return

	var palm_pos : Vector3 = joints[XRHandTracker.HAND_JOINT_PALM]
	var hand_vel : Vector3 = (palm_pos - _prev_palm_pos) / delta if (_has_prev_palm and delta > 0.0001) else Vector3.ZERO
	_prev_palm_pos = palm_pos
	_has_prev_palm = true

	if hand_light:
		hand_light.visible = true
		hand_light.global_position = palm_pos

	if not _is_target_valid():
		_unlink()

	var aim_dir : Vector3 = _get_aim_direction(joints)
	var aim_end : Vector3 = palm_pos + aim_dir * max_range

	# Cast aiming ray to lock onto a target when not linked yet.
	if _target == null:
		ray_cast.global_position = palm_pos
		ray_cast.target_position = aim_dir * max_range
		ray_cast.force_raycast_update()
		if ray_cast.is_colliding():
			aim_end = ray_cast.get_collision_point()
			if _relink_timer <= 0.0:
				_try_link(ray_cast.get_collider(), ray_cast.get_collider_shape(), palm_pos)

	# Process the active link.
	if _target != null:
		var anchor_pos : Vector3 = _target.to_global(_anchor_local)
		var to_hand : Vector3 = palm_pos - anchor_pos
		var dist : float = to_hand.length()
		var stretch : float = dist - _rest_distance
		var pull_dir : Vector3 = to_hand / maxf(dist, 0.001)
		var hand_pull_speed : float = hand_vel.dot(pull_dir)

		# Free RigidBody3D: trigger the tween-to-hand when pulled back.
		if _target is RigidBody3D and not (_target is DrawerObject):
			if hand_pull_speed > pull_speed_threshold or stretch > pull_stretch_threshold:
				_start_pull_tween(_target as RigidBody3D, palm_pos)
				return
			if aim_line:
				aim_line.visible = false
			_update_line(beam, palm_pos, anchor_pos)
			return

		# Drawer and Mannequin: rubber-band link (snaps if stretched too far).
		if stretch > max_stretch_distance:
			_unlink()
			_relink_timer = snap_relink_cooldown
		else:
			if _target is DrawerObject:
				_pull_drawer(_target as DrawerObject, pull_dir, stretch, hand_vel, delta)
			elif _target is Mannequin and hand_pull_speed > min_dummy_pull_speed and _projectile_timer <= 0.0:
				_fire_attract_projectile(palm_pos, -pull_dir)
				_projectile_timer = projectile_cooldown

			if aim_line:
				aim_line.visible = false
			_update_line(beam, palm_pos, anchor_pos)
			return

	beam.visible = false
	if aim_line:
		_update_line(aim_line, palm_pos, aim_end)


# ---- Link management ---------------------------------------------------------

func _try_link(collider : Object, shape_index : int, palm_pos : Vector3) -> void:
	var target : Node3D = null
	var hit_area : AttractArea3D = collider as AttractArea3D

	# Resolve AttractArea3D helpers to their linked body so big aim zones grab the item.
	if hit_area:
		target = hit_area.get_target_body()
	elif collider is RigidBody3D or collider is Mannequin:
		target = collider as Node3D

	if target == null:
		return

	if target is RigidBody3D:
		if _is_blocked_by_freeze(target) or (target is PickupAbleBody3D and target.is_picked_up()):
			return
		if target is DrawerObject:
			var anchor_source : CollisionObject3D = hit_area if hit_area else (target as CollisionObject3D)
			_anchor_local = target.to_local(_get_hit_shape_node(anchor_source, shape_index).global_position)
		else:
			_anchor_local = _get_grab_anchor_local(target, -1 if hit_area else shape_index)
	else:
		_anchor_local = _get_hit_shape_local(target as CollisionObject3D, shape_index)

	_target = target
	_rest_distance = palm_pos.distance_to(_target.to_global(_anchor_local))


func _is_blocked_by_freeze(body : RigidBody3D) -> bool:
	if not body.freeze:
		return false
	# Allow pulling objects explicitly meant to start suspended in place.
	return not (body is PickupAbleBody3D and body.start_frozen_for_pull)


# Returns the exact CollisionShape3D node that the ray hit (centered on that
# part, such as HandleShape on the sword or handle_col on the drawer).
func _get_hit_shape_node(body : CollisionObject3D, shape_index : int) -> Node3D:
	if shape_index >= 0:
		var owner_id : int = body.shape_find_owner(shape_index)
		if owner_id != -1:
			var shape_node := body.shape_owner_get_owner(owner_id) as Node3D
			if shape_node:
				return shape_node
	return body


func _is_target_valid() -> bool:
	if not is_instance_valid(_target):
		return false
	if _target is RigidBody3D:
		if _is_blocked_by_freeze(_target):
			return false
		if _target is PickupAbleBody3D and _target.is_picked_up():
			return false
	return true


func _unlink() -> void:
	_target = null
	_anchor_local = Vector3.ZERO
	_rest_distance = 0.0


func _clear() -> void:
	_unlink()
	_has_prev_palm = false
	beam.visible = false
	if aim_line:
		aim_line.visible = false
	if hand_light:
		hand_light.visible = false


# ---- Object pull-to-hand tween -----------------------------------------------

func _start_pull_tween(body : RigidBody3D, palm_pos : Vector3) -> void:
	_pull_anchor_local = _anchor_local
	_pull_start_pos = body.to_global(_pull_anchor_local)
	_last_palm_pos = palm_pos
	_hover_timer = 0.0
	_unlink()

	if body is PickupAbleBody3D and body.tween:
		body.tween.kill()
		body.tween = null

	_saved_freeze_mode = body.freeze_mode
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	body.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	body.freeze = true
	_pulling_body = body

	var start_dist : float = _pull_start_pos.distance_to(palm_pos)
	_pull_arc_height = clampf(start_dist * pull_arc_ratio, 0.0, pull_max_arc)
	var duration : float = clampf(start_dist / maxf(pull_fly_speed, 0.1), min_pull_duration, max_pull_duration)

	if _pull_tween:
		_pull_tween.kill()
	_pull_t = 0.0
	_pull_tween = create_tween()
	_pull_tween.set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	_pull_tween.set_trans(Tween.TRANS_CUBIC)
	_pull_tween.set_ease(Tween.EASE_IN_OUT)
	_pull_tween.tween_property(self, ^"_pull_t", 1.0, duration)

	if aim_line:
		aim_line.visible = false
	_update_line(beam, palm_pos, _pull_start_pos)


func _update_pull_tween(hand_tracker : XRHandTracker, delta : float) -> void:
	if not is_instance_valid(_pulling_body):
		_finish_pull(false)
		return
	if _pulling_body is PickupAbleBody3D and _pulling_body.is_picked_up():
		_finish_pull(false)
		return
	if _is_hand_busy():
		_finish_pull(true)
		return

	# Read the live palm position directly from the hand tracker.
	var joints : Dictionary = _read_joints_world(hand_tracker) if (hand_tracker and hand_tracker.has_tracking_data) else {}
	var palm_pos : Vector3 = joints[XRHandTracker.HAND_JOINT_PALM] if not joints.is_empty() else _last_palm_pos
	_last_palm_pos = palm_pos

	if aim_line:
		aim_line.visible = false
	if hand_light:
		hand_light.visible = true
		hand_light.global_position = palm_pos

	var anchor_offset : Vector3 = _pulling_body.global_basis * _pull_anchor_local
	var desired_anchor : Vector3 = palm_pos

	if _pull_t < 1.0:
		# Smoothly glide along a slight upward arc to the live palm position.
		desired_anchor = _pull_start_pos.lerp(palm_pos, _pull_t) + Vector3.UP * sin(_pull_t * PI) * _pull_arc_height
		_pulling_body.global_position = desired_anchor - anchor_offset
		_update_line(beam, palm_pos, desired_anchor)
	else:
		# Arrived: hover gently at the palm so the user can close their fist.
		beam.visible = false
		_pulling_body.global_position = _pulling_body.global_position.lerp(palm_pos - anchor_offset, clampf(20.0 * delta, 0.0, 1.0))

	# Allow catching mid-flight or while hovering if the user is already gripping.
	var handler : PickupHandler3D = _get_pickup_handler()
	if handler and _pulling_body is PickupAbleBody3D:
		var catch_dist : float = handler.detect_range + 0.05
		if (_pull_t >= 1.0 or desired_anchor.distance_to(palm_pos) <= catch_dist) and handler.grab_if_gripping(_pulling_body):
			_finish_pull(false)
			return

	# Wait until the tween ends and the user relaxes, then give a brief catch window.
	if _pull_t >= 1.0 and (joints.is_empty() or not _is_tip_curl_pose(joints)):
		_hover_timer += delta
		if _hover_timer >= catch_hover_duration:
			_finish_pull(true)
			_relink_timer = snap_relink_cooldown


func _finish_pull(unfreeze : bool) -> void:
	if _pull_tween:
		_pull_tween.kill()
		_pull_tween = null

	if is_instance_valid(_pulling_body):
		_pulling_body.freeze_mode = _saved_freeze_mode
		var picked_up : bool = _pulling_body is PickupAbleBody3D and _pulling_body.is_picked_up()
		if unfreeze and not picked_up:
			_pulling_body.linear_velocity = Vector3.ZERO
			_pulling_body.angular_velocity = Vector3.ZERO
			_pulling_body.freeze = false
			_pulling_body.sleeping = false

	_pulling_body = null
	_pull_t = 0.0
	_hover_timer = 0.0
	_has_prev_palm = false
	beam.visible = false
	if aim_line:
		aim_line.visible = false
	if hand_light:
		hand_light.visible = false


# ---- Drawer & mannequin helpers ----------------------------------------------

func _pull_drawer(drawer : DrawerObject, pull_dir : Vector3, stretch : float, hand_vel : Vector3, delta : float) -> void:
	var dv_mag : float = 0.0

	if stretch > 0.0:
		var rel_speed : float = (hand_vel - drawer.linear_velocity).dot(pull_dir)
		dv_mag += clampf(stretch * spring_stiffness + rel_speed * spring_damping, 0.0, max_spring_accel) * delta

	var hand_pull_speed : float = hand_vel.dot(pull_dir)
	if hand_pull_speed > yank_speed_threshold:
		dv_mag += (hand_pull_speed - yank_speed_threshold) * yank_impulse_strength * delta

	if dv_mag <= 0.0:
		return

	drawer.sleeping = false
	var axis : Vector3 = (drawer.global_basis * drawer.slide_axis_local).normalized()
	drawer.apply_central_impulse(axis * pull_dir.dot(axis) * dv_mag * drawer.mass)


func _fire_attract_projectile(spawn_pos : Vector3, dir : Vector3) -> void:
	var proj := ATTRACT_PROJECTILE.instantiate() as BasicProjectile
	if not proj:
		return
	proj.direction = dir
	get_tree().current_scene.add_child(proj)
	proj.global_position = spawn_pos


# ---- Anchor, visuals, hand pose & helpers ------------------------------------

func _get_grab_anchor_local(body : RigidBody3D, shape_index : int) -> Vector3:
	var grip := body.get_node_or_null(^"GripPoint") as Node3D
	if grip:
		return body.to_local(grip.global_position)
	if body is PickupAbleBody3D and not body._grabbable_shape_nodes.is_empty():
		return body.to_local(body._grabbable_shape_nodes[0].global_position)
	return _get_hit_shape_local(body, shape_index)


func _get_hit_shape_local(body : CollisionObject3D, shape_index : int) -> Vector3:
	if shape_index < 0:
		return Vector3.ZERO
	var owner_id : int = body.shape_find_owner(shape_index)
	if owner_id != -1:
		var shape_node := body.shape_owner_get_owner(owner_id) as Node3D
		if shape_node:
			return body.to_local(shape_node.global_position)
	return Vector3.ZERO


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


func _get_pickup_handler() -> PickupHandler3D:
	for handler in get_tree().get_nodes_in_group(&"pickup_handlers"):
		if handler.get_hand_index() == hand:
			return handler as PickupHandler3D
	return null


func _is_hand_busy() -> bool:
	var handler : PickupHandler3D = _get_pickup_handler()
	if handler and handler.picked_up_body != null:
		return true
	for detector in get_tree().get_nodes_in_group(&"finger_snap_detectors"):
		if detector.hand == hand and detector.has_active_orb():
			return true
	for spell in get_tree().get_nodes_in_group(&"death_balls"):
		if spell.is_busy():
			return true
	return false
