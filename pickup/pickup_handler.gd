@tool
class_name PickupHandler3D
extends Area3D

# This area3D class detects all physics bodies based on
# PickupAbleBody3D within range and handles the logic
# for selecting the closest one and allowing pickup
# of that object.

signal sword_taken(body: PickupAbleBody3D)
signal sword_dropped(body: PickupAbleBody3D)

# Detect range specifies within what radius we detect
# objects we can pick up.
@export var detect_range : float = 0.3:
	set(value):
		detect_range = value
		if is_inside_tree():
			_update_detect_range()
			_update_closest_body()

# Pickup Action specifies the action in the OpenXR
# action map that triggers our pickup function.
@export var pickup_action : String = "pickup"

# When hand tracking is active, position this handler directly at the hand's
# palm/grip centre computed from XRHandTracker joints. This makes left and
# right hand detection identical regardless of OpenXR palm_pose axis quirks.
# Falls back to the node's scene position when using controllers.
@export var follow_hand_tracking_palm : bool = true

# A finger counts as curled when its straightness is below this value.
# Straightness = (distance from finger base to tip) / (finger length measured
# bone by bone): ~1.0 for a straight finger, ~0.4 for a fully curled one.
# Set to ~0.65 so gripping a handle in the palm counts without needing a
# fully clenched fist, while staying distinct from tip-curl (~0.70-0.85).
@export_range(0.3, 1.0) var grab_curl_threshold : float = 0.65

# Release by opening the hand (hand tracking): while holding, we remember how
# closed the hand got (lowest average finger straightness). As soon as the
# fingers open by more than this amount compared to that, we let go, without
# waiting for the headset's "pickup" value to drop, which can lag behind.
# Relative, so holding a box with a loosely closed hand doesn't drop it.
@export_range(0.05, 0.6) var release_open_delta : float = 0.2

# Hand tracking often loses the hand during fast moves (e.g. a sword swing:
# the cameras can't see the fingers anymore). The headset then reports the
# grip as released, which used to drop (throw) the held object. While the
# hand is lost we keep holding it, frozen where the hand was last seen, for
# at most this long (seconds). Only if the hand was tracked during the hold
# (with controllers nothing changes).
@export var tracking_lost_grace : float = 2.0
# A release must last this long to count (seconds). Filters the glitchy
# frames just before the hand is lost, where the grip already reads released.
@export var release_confirm_time : float = 0.06

var closest_body : PickupAbleBody3D
var picked_up_body: PickupAbleBody3D
var was_pickup_pressed : bool = false
# Most closed the hand has been while holding the current object.
var _held_min_straightness : float = 1.0
var _held_min_for : PickupAbleBody3D = null
# Original local position from the scene, used as fallback without hand tracking.
var _fallback_local_position : Vector3
# Tracking loss while holding (see tracking_lost_grace).
var _hold_state_for : PickupAbleBody3D = null
var _held_with_hand_tracking : bool = false
var _tracking_lost_for : float = 0.0
var _release_for : float = 0.0
var _keeping_hand_visible : bool = false
var _saved_show_when_tracked : bool = true

const FINGER_CHAINS := [
	[ XRHandTracker.HAND_JOINT_INDEX_FINGER_METACARPAL, XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL,
	  XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_INTERMEDIATE, XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_DISTAL,
	  XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP ],
	[ XRHandTracker.HAND_JOINT_MIDDLE_FINGER_METACARPAL, XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_PROXIMAL,
	  XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_INTERMEDIATE, XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_DISTAL,
	  XRHandTracker.HAND_JOINT_MIDDLE_FINGER_TIP ],
	[ XRHandTracker.HAND_JOINT_RING_FINGER_METACARPAL, XRHandTracker.HAND_JOINT_RING_FINGER_PHALANX_PROXIMAL,
	  XRHandTracker.HAND_JOINT_RING_FINGER_PHALANX_INTERMEDIATE, XRHandTracker.HAND_JOINT_RING_FINGER_PHALANX_DISTAL,
	  XRHandTracker.HAND_JOINT_RING_FINGER_TIP ],
	[ XRHandTracker.HAND_JOINT_PINKY_FINGER_METACARPAL, XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_PROXIMAL,
	  XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_INTERMEDIATE, XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_DISTAL,
	  XRHandTracker.HAND_JOINT_PINKY_FINGER_TIP ],
]

# Update our detection range.
func _update_detect_range() -> void:
	var shape : SphereShape3D = $CollisionShape3D.shape
	if shape:
		shape.radius = detect_range


# Update our closest body by querying overlapping shapes directly from the
# physics space (avoids any signal desync after reparenting/unfreezing bodies).
func _update_closest_body() -> void:
	# Do not do this when we're in the editor.
	if Engine.is_editor_hint():
		return

	# Do not check this if we've picked something up.
	if picked_up_body:
		if closest_body:
			closest_body.remove_is_closest(self)
			closest_body = null

		return

	var col_shape : CollisionShape3D = $CollisionShape3D
	if not col_shape or not col_shape.shape:
		return

	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = col_shape.shape
	query.transform = col_shape.global_transform
	query.collision_mask = collision_mask
	query.collide_with_bodies = true
	query.collide_with_areas = false

	var hits : Array[Dictionary] = get_world_3d().direct_space_state.intersect_shape(query, 32)

	# Find the body that is currently the closest among grabbable shapes.
	var new_closest_body : PickupAbleBody3D
	var closest_distance : float = 1000000.0

	for hit in hits:
		var body := hit.get("collider") as PickupAbleBody3D
		if not body or body.is_picked_up():
			continue

		var shape_index : int = hit.get("shape", -1)
		var owner_id : int = body.shape_find_owner(shape_index)
		var shape_node := body.shape_owner_get_owner(owner_id) as Node3D
		if not body.can_grab_shape(shape_node):
			continue

		var grab_pos : Vector3 = body.global_position
		if not body.grabbable_shapes.is_empty() and shape_node:
			grab_pos = shape_node.global_position

		var distance_squared : float = (grab_pos - global_position).length_squared()
		if distance_squared < closest_distance:
			new_closest_body = body
			closest_distance = distance_squared

	# Unchanged? Just exit
	if closest_body == new_closest_body:
		return

	# We had a closest body
	if closest_body:
		closest_body.remove_is_closest(self)

	closest_body = new_closest_body
	if closest_body:
		closest_body.add_is_closest(self)


# Get our controller that we are a child of
func _get_parent_controller() -> XRController3D:
	var parent : Node = get_parent()
	while parent:
		if parent is XRController3D:
			return parent

		parent = parent.get_parent()

	return null


# Get the active XRHandTracker for our hand, or null if hand tracking is unavailable.
func _get_hand_tracker() -> XRHandTracker:
	var controller : XRController3D = _get_parent_controller()
	if not controller:
		return null

	var tracker_name : StringName
	if controller.tracker == &"left_hand":
		tracker_name = &"/user/hand_tracker/left"
	elif controller.tracker == &"right_hand":
		tracker_name = &"/user/hand_tracker/right"
	else:
		return null

	var hand_tracker : XRHandTracker = XRServer.get_tracker(tracker_name)
	if not hand_tracker or not hand_tracker.has_tracking_data:
		return null
	return hand_tracker


# World position at the centre of the hand's grip (midpoint between the palm
# and the 4 intermediate finger joints), or null without hand tracking.
# Identical and symmetric on both left and right hands across all headsets.
func _get_hand_palm_position() -> Variant:
	var controller : XRController3D = _get_parent_controller()
	if not controller:
		return null
	var origin := controller.get_parent() as Node3D
	if not origin:
		return null

	var hand_tracker : XRHandTracker = _get_hand_tracker()
	if not hand_tracker:
		return null

	var palm_joint := XRHandTracker.HAND_JOINT_PALM
	if not (hand_tracker.get_hand_joint_flags(palm_joint) & XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID):
		return null

	var palm_pos : Vector3 = origin.global_transform * hand_tracker.get_hand_joint_transform(palm_joint).origin
	var finger_joints := [
		XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_INTERMEDIATE,
		XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_INTERMEDIATE,
		XRHandTracker.HAND_JOINT_RING_FINGER_PHALANX_INTERMEDIATE,
		XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_INTERMEDIATE,
	]
	var fingers_sum := Vector3.ZERO
	for joint in finger_joints:
		if not (hand_tracker.get_hand_joint_flags(joint) & XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID):
			return palm_pos
		fingers_sum += origin.global_transform * hand_tracker.get_hand_joint_transform(joint).origin

	return (palm_pos + fingers_sum / 4.0) * 0.5


func _update_hand_tracking_position() -> void:
	if not follow_hand_tracking_palm:
		return
	var palm_pos : Variant = _get_hand_palm_position()
	if palm_pos != null:
		global_position = palm_pos
	else:
		position = _fallback_local_position


# Straightness of the index, middle, ring and pinky fingers of our hand,
# from the hand tracking joints. Straightness = (distance from finger base to
# tip) / (finger length measured bone by bone): ~1.0 straight, ~0.4 curled.
# Returns null if there is no hand tracking data (e.g. holding controllers),
# and an empty array if some joints aren't visible this frame.
func _finger_straightness():
	var hand_tracker : XRHandTracker = _get_hand_tracker()
	if not hand_tracker:
		return null

	var result : Array[float] = []
	for chain in FINGER_CHAINS:
		var path_length : float = 0.0
		var previous : Vector3
		for i in chain.size():
			var joint : XRHandTracker.HandJoint = chain[i]
			if not (hand_tracker.get_hand_joint_flags(joint) & XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID):
				return []
			var joint_pos : Vector3 = hand_tracker.get_hand_joint_transform(joint).origin
			if i > 0:
				path_length += previous.distance_to(joint_pos)
			previous = joint_pos

		var base : Vector3 = hand_tracker.get_hand_joint_transform(chain[0]).origin
		result.append(base.distance_to(previous) / max(path_length, 0.0001))
	return result


# True if all 4 fingers are curled below threshold.
func _all_fingers_curled(straightness : Array, threshold : float) -> bool:
	for value in straightness:
		if value > threshold:
			return false
	return true


# True when the fingers have clearly opened since the object was grabbed
# (see release_open_delta). Always false without hand tracking.
func _hand_opened_while_holding(straightness) -> bool:
	if _held_min_for != picked_up_body:
		# New object: start tracking from scratch.
		_held_min_for = picked_up_body
		_held_min_straightness = 1.0

	if straightness == null or straightness.is_empty():
		return false

	var average : float = (straightness[0] + straightness[1] + straightness[2] + straightness[3]) / 4.0
	_held_min_straightness = min(_held_min_straightness, average)
	return average - _held_min_straightness > release_open_delta


# 0 = left hand, 1 = right hand, -1 = unknown (from our parent controller).
func get_hand_index() -> int:
	var controller : XRController3D = _get_parent_controller()
	if not controller:
		return -1
	if controller.tracker == &"left_hand":
		return 0
	if controller.tracker == &"right_hand":
		return 1
	return -1


# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	_fallback_local_position = position
	if not Engine.is_editor_hint():
		# Lets the finger snap detectors find us.
		add_to_group(&"pickup_handlers")
	_update_detect_range()
	_update_closest_body()


func _process(_delta : float) -> void:
	if Engine.is_editor_hint():
		return
	_update_hand_tracking_position()


# Called every physics frame
func _physics_process(delta : float) -> void:
	if Engine.is_editor_hint():
		return
	_update_hand_tracking_position()

	# As we move our hands we need to check if the closest body
	# has changed.
	_update_closest_body()

	var straightness = _finger_straightness()

	# Determine whether the user is currently gripping.
	# With hand tracking, rely directly on finger curl (with small hysteresis)
	# so gripping a handle works without fully clenching and releasing isn't
	# delayed by OpenXR's lagging pickup float.
	# Without hand tracking (controllers), use the OpenXR pickup action.
	var pickup_pressed : bool = false
	if straightness != null:
		if straightness.is_empty():
			# Temporary joint occlusion: keep previous state.
			pickup_pressed = was_pickup_pressed
		else:
			var curl_limit : float = (grab_curl_threshold + 0.05) if picked_up_body else grab_curl_threshold
			pickup_pressed = _all_fingers_curled(straightness, curl_limit)
	else:
		var controller : XRController3D = _get_parent_controller()
		if controller:
			# While OpenXR can return this as a boolean, there is a lot of
			# difference in handling thresholds between platforms.
			# So we implement our own logic here.
			var pickup_value : float = controller.get_float(pickup_action)
			var threshold : float = 0.25 if was_pickup_pressed else 0.35
			pickup_pressed = pickup_value > threshold

	# Do we need to let go? Either the grip was released, or
	# (with hand tracking) we saw the fingers open relative to the tightest grip.
	if picked_up_body:
		var hand_opened : bool = _hand_opened_while_holding(straightness)
		if not pickup_pressed or hand_opened:
			_release_for += delta
		else:
			_release_for = 0.0
		if _release_for >= release_confirm_time or _tracking_lost_for >= tracking_lost_grace:
			if hand_opened and pickup_pressed:
				print("Released by opening the hand")
			var dropped := picked_up_body
			picked_up_body.let_go()
			picked_up_body = null
			# Reset held straightness tracking so re-grabbing the same object
			# with the same hand starts fresh.
			_held_min_for = null
			_held_min_straightness = 1.0
			if _is_sword(dropped):
				sword_dropped.emit(dropped)

	# Do we need to pick something up?
	if not picked_up_body and pickup_pressed and not was_pickup_pressed:
		if closest_body:
			picked_up_body = closest_body
			_held_min_for = picked_up_body
			_held_min_straightness = 1.0
			picked_up_body.pick_up(self)
			if _is_sword(picked_up_body):
				sword_taken.emit(picked_up_body)

	# Remember our state for the next frame
	was_pickup_pressed = pickup_pressed


# Lets AttractSpell hand a pulled object to this handler when the user is
# already gripping as it arrives (the normal pickup path is edge-triggered).
func grab_if_gripping(body : PickupAbleBody3D) -> bool:
	if picked_up_body or not was_pickup_pressed or not is_instance_valid(body) or body.is_picked_up():
		return false
	picked_up_body = body
	_held_min_for = body
	_held_min_straightness = 1.0
	body.pick_up(self)
	if _is_sword(body):
		sword_taken.emit(body)
	return true


## Clears references to a held body before it is deleted externally (e.g. consumed by a lock).
func clear_held_body(body : PickupAbleBody3D) -> void:
	if picked_up_body != body:
		return
	if body.closest_areas.has(self):
		body.remove_is_closest(self)
	if closest_body == body:
		closest_body = null
	body.picked_up_by = null
	picked_up_body = null
	_held_min_for = null
	_held_min_straightness = 1.0
	_release_for = 0.0
	_tracking_lost_for = 0.0


func _is_sword(body: PickupAbleBody3D) -> bool:
	return body != null and body.get_node_or_null("SwordFire") != null
