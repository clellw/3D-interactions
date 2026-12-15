class_name FingerPoke
extends Node3D

## Sends the index fingertip position of one hand to the MenuPanel.
##
## IMPORTANT: like FingerSnapDetector, this node must be a direct child of
## XROrigin3D with an identity transform (joint positions are in XROrigin3D
## space). With hand tracking we use the index tip joint; with controllers we
## use a point in front of the controller.

@export_enum("Left", "Right") var hand : int = 0
@export var panel : MenuPanel
## Controller used when there is no hand tracking data.
@export var fallback_controller : XRController3D
## Fingertip position relative to the controller (controller space).
@export var controller_tip_offset : Vector3 = Vector3(0.0, 0.0, -0.08)
## Small sphere drawn at the tip, helps to aim.
@export var show_tip_marker : bool = true

var _marker : MeshInstance3D = null


func _ready() -> void:
	if show_tip_marker:
		_create_marker()


func _process(_delta : float) -> void:
	if not is_instance_valid(panel):
		return

	var tip = _get_tip_world_position()
	if tip == null:
		panel.clear_pointer(hand)
		if _marker:
			_marker.visible = false
		return

	panel.set_pointer(hand, tip)
	if _marker:
		_marker.visible = true
		_marker.global_position = tip


# Returns the tip position in world space, or null if it isn't available.
func _get_tip_world_position():
	var tracker_name : StringName = &"/user/hand_tracker/left" if hand == 0 \
		else &"/user/hand_tracker/right"
	var hand_tracker : XRHandTracker = XRServer.get_tracker(tracker_name)

	if hand_tracker and hand_tracker.has_tracking_data:
		var joint : XRHandTracker.HandJoint = XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP
		var flags : int = hand_tracker.get_hand_joint_flags(joint)
		if flags & XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID:
			return to_global(hand_tracker.get_hand_joint_transform(joint).origin)
		return null

	if fallback_controller and fallback_controller.get_has_tracking_data():
		return fallback_controller.global_transform * controller_tip_offset

	return null


func _create_marker() -> void:
	var mesh := SphereMesh.new()
	mesh.radius = 0.008
	mesh.height = 0.016

	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color(1.0, 0.85, 0.2)
	mesh.material = material

	_marker = MeshInstance3D.new()
	_marker.mesh = mesh
	_marker.top_level = true
	_marker.visible = false
	add_child(_marker)