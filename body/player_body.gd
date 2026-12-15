class_name PlayerBody
extends XRNode3D

## Shows the player's body as a rigged character, driven by Meta body tracking.
##
## Scene setup (done in main.tscn):
##   XROrigin3D
##   └── PlayerBody (this script, XRNode3D tracking "/user/body_tracker")
##       └── Knight (the imported character)
##
## The XRNode3D places the whole character where the tracked body is. At
## startup this script finds the character's Skeleton3D and adds an
## XRBodyModifier3D to it: that node rotates the bones every frame to follow
## the tracked joints.
##
## REQUIREMENTS
## - Project Settings > XR > OpenXR > Extensions > Meta > Body Tracking: on.
## - The character must be RETARGETED to Godot's Humanoid profile, because
##   XRBodyModifier3D finds bones by their humanoid names ("Hips",
##   "LeftUpperArm", ...): in the model's Advanced Import Settings, select the
##   Skeleton3D, create a BoneMap with SkeletonProfileHumanoid, and keep
##   "Rename Bones" enabled. A warning is printed if this wasn't done.
##
## FIRST PERSON
## The camera is inside the character, so the head (and anything that would
## block the view or duplicate what you already see) is hidden. The KayKit
## characters are "chibi": big head, short limbs. To make the body line up
## with yours anyway, bones are only ROTATED (they keep the character's own
## lengths) and the character is scaled so its shoulders are at the height
## of your tracked shoulders.

## Meshes hidden in first person (names of nodes inside the character).
@export var hidden_meshes : PackedStringArray = [
	"Knight_Head", "Knight_Helmet", "Knight_Cape",
	"1H_Sword", "2H_Sword", "1H_Sword_Offhand",
	"Badge_Shield", "Rectangle_Shield", "Round_Shield", "Spike_Shield",
]
## Make the parts of the body very close to your eyes invisible (the chunky
## collar and shoulder plates of a chibi character would otherwise fill the
## view when you look down). Uses the materials' built-in distance fade:
## invisible below near_fade_start, fading in up to near_fade_end, fully
## visible beyond (hips, belt, sheath, legs). The "dither" mode discards
## pixels instead of using real transparency, which stays cheap on Quest.
@export var fade_near_camera : bool = true
## Closer than this to the camera (meters): invisible.
@export var near_fade_start : float = 0.35
## Further than this (meters): fully visible.
@export var near_fade_end : float = 0.55
## Shrink the character's Head bone to nothing: everything attached to the
## head (face, helmet, hair...) disappears, whatever the meshes are called.
## This is what keeps the giant chibi head and helmet out of your eyes.
@export var hide_head_bone : bool = true
## Also hide the character's arms. The hand-tracked hands are already shown
## (and all the gestures use them), and the character's mitten hands won't
## line up exactly with them, so by default only the body and legs are shown.
@export var hide_arms : bool = true
@export var arm_meshes : PackedStringArray = [ "Knight_ArmLeft", "Knight_ArmRight" ]

## Scale the character at runtime so its shoulders match the player's.
@export var auto_scale : bool = true
## Scale used when auto_scale is off.
@export var manual_scale : float = 1.3
## Makes the character thinner (or wider) without changing its height:
## multiplies its width (left-right) and depth (front-back). The KayKit
## characters are very stocky; thinner leaves room for a sheath on the hip.
## Note: uneven scaling slightly distorts limbs that bend a lot.
@export_range(0.3, 1.5) var body_width : float = 0.75
@export_range(0.3, 1.5) var body_depth : float = 0.8

## Which body parts follow the tracking. Hands are off: the character has no
## finger bones and the hand-tracked hands are shown separately.
@export_flags("Upper body", "Lower body", "Hands") var body_update : int = 3
## "Rotation only" keeps the character's own bone lengths (good for stylised
## characters). "Full" also moves the bones to the tracked positions, which
## stretches a chibi character but follows crouching more faithfully.
@export_enum("Full", "Rotation only") var bone_update : int = 1
## Turn the character around if it faces backwards in your headset.
@export var face_flip : bool = false

var _model : Node3D
var _skeleton : Skeleton3D
var _scaled : bool = false


func _ready() -> void:
	show_when_tracked = true

	for child in get_children():
		if child is Node3D:
			_model = child
			break
	if not _model:
		push_warning("PlayerBody: add the character model as a child of this node.")
		return

	var skeletons : Array[Node] = _model.find_children("*", "Skeleton3D", true, false)
	if skeletons.is_empty():
		push_warning("PlayerBody: no Skeleton3D found in the character.")
		return
	_skeleton = skeletons[0]

	if _skeleton.find_bone("Hips") == -1:
		push_warning("PlayerBody: the character's skeleton isn't retargeted to the Humanoid profile "
			+ "(no 'Hips' bone), so body tracking can't drive it. See the comment at the top of player_body.gd.")

	# The node that applies the body tracking to the skeleton.
	var modifier := XRBodyModifier3D.new()
	modifier.name = "XRBodyModifier3D"
	modifier.body_tracker = tracker
	modifier.body_update = body_update
	modifier.bone_update = bone_update
	_skeleton.add_child(modifier)

	var to_hide : PackedStringArray = hidden_meshes.duplicate()
	if hide_arms:
		to_hide.append_array(arm_meshes)
	var hidden : PackedStringArray = []
	var not_found : PackedStringArray = []
	for mesh_name in to_hide:
		var node : Node = _model.find_child(mesh_name, true, false)
		if node is Node3D:
			node.visible = false
			hidden.append(mesh_name)
		else:
			not_found.append(mesh_name)

	var head_bone : int = _skeleton.find_bone("Head")
	if hide_head_bone and head_bone != -1:
		# Scale only: the body tracking only sets rotations (and positions),
		# so this stays applied. Bone attachments (the helmet) follow it.
		_skeleton.set_bone_pose_scale(head_bone, Vector3.ONE * 0.001)

	print("PlayerBody: hid ", hidden, "; head bone shrunk: ", hide_head_bone and head_bone != -1)

	if fade_near_camera:
		_apply_near_fade()
	if not not_found.is_empty():
		push_warning("PlayerBody: meshes to hide not found: %s" % [ not_found ])

	if face_flip:
		_model.rotate_y(PI)
	if not auto_scale:
		_apply_scale(manual_scale)


func _process(_delta : float) -> void:
	if _scaled or not auto_scale or not _skeleton:
		return

	var body_tracker := XRServer.get_tracker(tracker) as XRBodyTracker
	if not body_tracker or not body_tracker.has_tracking_data:
		return

	# Player's shoulder height above the floor, from the tracked joints.
	for joint in [ XRBodyTracker.JOINT_ROOT, XRBodyTracker.JOINT_LEFT_UPPER_ARM ]:
		if not (body_tracker.get_joint_flags(joint) & XRBodyTracker.JOINT_FLAG_POSITION_VALID):
			return
	var player_shoulder : float = body_tracker.get_joint_transform(XRBodyTracker.JOINT_LEFT_UPPER_ARM).origin.y \
		- body_tracker.get_joint_transform(XRBodyTracker.JOINT_ROOT).origin.y
	if player_shoulder < 0.5:
		return # not plausible yet (tracking still starting): try again next frame

	# Character's shoulder height at scale 1, from its rest pose.
	var bone : int = _skeleton.find_bone("LeftUpperArm")
	if bone == -1:
		_scaled = true
		push_warning("PlayerBody: no 'LeftUpperArm' bone, can't size the character to the player. "
			+ "Map the upper arm bones in the character's BoneMap (import settings).")
		_apply_scale(manual_scale)
		return
	_model.scale = Vector3.ONE
	var rest_in_model : Transform3D = _model.global_transform.affine_inverse() \
		* _skeleton.global_transform * _skeleton.get_bone_global_rest(bone)
	var model_shoulder : float = rest_in_model.origin.y
	if model_shoulder < 0.01:
		_scaled = true
		return

	_apply_scale(player_shoulder / model_shoulder)
	_scaled = true
	print("PlayerBody: shoulders at %.2f m, character scaled x%.2f" % [ player_shoulder, player_shoulder / model_shoulder ])


## Gives every material of the character a distance fade near the camera.
## Materials are duplicated first, so the imported asset isn't modified.
func _apply_near_fade() -> void:
	var count : int = 0
	var faded_copies := {} # original material -> faded copy (shared, fewer materials)
	for node in _model.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if not mesh_instance.mesh:
			continue
		for surface in mesh_instance.mesh.get_surface_count():
			var material := mesh_instance.get_active_material(surface) as BaseMaterial3D
			if not material:
				continue # e.g. a ShaderMaterial: would need the fade in the shader itself
			if not faded_copies.has(material):
				var faded := material.duplicate() as BaseMaterial3D
				faded.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_DITHER
				# min = fully invisible, max = fully visible.
				faded.distance_fade_min_distance = near_fade_start
				faded.distance_fade_max_distance = near_fade_end
				faded_copies[material] = faded
			mesh_instance.set_surface_override_material(surface, faded_copies[material])
			count += 1
	print("PlayerBody: near-camera fade applied to %d surfaces (invisible < %.2f m, visible > %.2f m)" % [ count, near_fade_start, near_fade_end ])


## Uniform size factor, then thinner / shallower (model's X = left-right,
## Z = front-back, Y = height).
func _apply_scale(size : float) -> void:
	_model.scale = Vector3(size * body_width, size, size * body_depth)
