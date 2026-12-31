extends Node3D

@export var xr_camera:XRCamera3D

@export_enum("Left", "Right") var hand : int = 1

@onready var mic_player: AudioStreamPlayer = $AudioStreamPlayer
@onready var mic_bus_idx: int = AudioServer.get_bus_index("Mic")
@export_group("Blow Detection")
@export var blow_threshold_db: float = -40.0
@export var min_blow_ratio: float = 0.65
@export var blow_confirm_time: float = 0.15

@export_group("")
@export var particle_forward_local: Vector3 = Vector3(0.0, 0.0, -1.0)

@export_group("OK Gesture")
@export var tip_touch_ratio: float = 0.22
@export var min_index_curl_deg: float = 60.0
@export var min_thumb_curl_deg: float = 40.0

@onready var frost_breath: Node3D = $FrostBreath
var spectrum: AudioEffectSpectrumAnalyzerInstance
var _blow_hold_time: float = 0.0
@onready var blow_magic_circle: Node3D = $BlowMagicCircle
@onready var _circle_base_scale: Vector3 = blow_magic_circle.scale

signal spell_activated(activated:bool)

func _ready() -> void:
	add_to_group(&"blow_magics")
	get_tree().on_request_permissions_result.connect(_on_permission_result)

	if mic_bus_idx == -1:
		push_warning("The 'Mic' audio bus does not exist")

	# Wait for OpenXR session focus so Horizon OS doesn't swallow the popup
	var xr_interface := XRServer.find_interface("OpenXR")
	if xr_interface and xr_interface.is_initialized():
		xr_interface.session_begun.connect(_on_xr_session_begun)
	else:
		request_mic_access()
	spectrum = _find_spectrum_analyzer()
	if not spectrum:
		push_warning("No AudioEffectSpectrumAnalyzer found on the 'Mic' audio bus")

func _on_xr_session_begun() -> void:
	await get_tree().create_timer(1.0).timeout
	request_mic_access()


func request_mic_access() -> void:
	if OS.get_name() == "Android":
		var granted := OS.request_permission("android.permission.RECORD_AUDIO")
		print("RECORD_AUDIO already granted: ", granted)
		if granted:
			_start_microphone()
	else:
		_start_microphone()


func _on_permission_result(permission: String, granted: bool) -> void:
	print("Permission callback -> ", permission, " : ", granted)
	if permission == "android.permission.RECORD_AUDIO":
		if granted:
			_start_microphone()
		else:
			push_warning("Microphone permission denied by user in headset.")


func _start_microphone() -> void:
	# A paused player reports playing == false. Calling play() again would
	# create a second microphone playback, and freeing the first one stops
	# the system microphone capture (the new one then only gets silence).
	if mic_player.stream is AudioStreamMicrophone and not mic_player.playing and not mic_player.stream_paused:
		mic_player.play()



func _physics_process(delta: float) -> void:
	if mic_player and not mic_player.playing:
		if OS.get_name() != "Android" or OS.get_granted_permissions().has("android.permission.RECORD_AUDIO"):
			_start_microphone()

	var peak_db := -80.0
	if mic_bus_idx >= 0:
		peak_db = AudioServer.get_bus_peak_volume_left_db(mic_bus_idx, 0)

	# The ice spell stays locked until the fire challenges are done.
	var unlocked := PowerProgression.is_unlocked_in(get_tree(), Globals.ELEMENTS.ICE)
	var detected := unlocked and is_ok_gesture(hand)


	if detected:
		var circle_transform := get_ok_circle_transform(hand)
		blow_magic_circle.visible = true
		blow_magic_circle.global_transform = Transform3D(
			circle_transform.basis * Basis.from_scale(_circle_base_scale),
			circle_transform.origin
		)
		frost_breath.global_position = circle_transform.origin
		if xr_camera:
			frost_breath.global_rotation = xr_camera.global_rotation
			
		spell_activated.emit(_update_blow_state(delta, peak_db))
	else:
		_blow_hold_time = 0.0
		blow_magic_circle.visible = false
		spell_activated.emit(false)


func _find_spectrum_analyzer() -> AudioEffectSpectrumAnalyzerInstance:
	if mic_bus_idx < 0:
		return null
	for i in AudioServer.get_bus_effect_count(mic_bus_idx):
		if AudioServer.get_bus_effect(mic_bus_idx, i) is AudioEffectSpectrumAnalyzer:
			return AudioServer.get_bus_effect_instance(mic_bus_idx, i)
	return null


func _update_blow_state(delta: float, peak_db: float) -> bool:
	var raw_blowing := peak_db >= blow_threshold_db
	if raw_blowing and spectrum:
		var low := spectrum.get_magnitude_for_frequency_range(
			20.0, 95.0, AudioEffectSpectrumAnalyzerInstance.MAGNITUDE_AVERAGE
		).length()
		var voice := spectrum.get_magnitude_for_frequency_range(
			250.0, 2000.0, AudioEffectSpectrumAnalyzerInstance.MAGNITUDE_AVERAGE
		).length()
		var high := spectrum.get_magnitude_for_frequency_range(
			2800.0, 7000.0, AudioEffectSpectrumAnalyzerInstance.MAGNITUDE_AVERAGE
		).length()
		var ratio := (low + high) / maxf(voice, 0.00001)
		raw_blowing = ratio >= min_blow_ratio

	if raw_blowing:
		_blow_hold_time = minf(_blow_hold_time + delta, blow_confirm_time)
	else:
		_blow_hold_time = 0.0

	return _blow_hold_time >= blow_confirm_time


const OK_GESTURE_JOINTS := [
	XRHandTracker.HAND_JOINT_WRIST,
	XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_PROXIMAL,
	XRHandTracker.HAND_JOINT_THUMB_METACARPAL,
	XRHandTracker.HAND_JOINT_THUMB_PHALANX_PROXIMAL,
	XRHandTracker.HAND_JOINT_THUMB_PHALANX_DISTAL,
	XRHandTracker.HAND_JOINT_THUMB_TIP,
	XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL,
	XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_INTERMEDIATE,
	XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_DISTAL,
	XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP,
]


func _get_hand_tracker(hand_index: int) -> XRHandTracker:
	var tracker_path := &"/user/hand_tracker/left" \
		if hand_index == 0 else &"/user/hand_tracker/right"
	var tracker: XRHandTracker = XRServer.get_tracker(tracker_path)
	if not tracker or not tracker.has_tracking_data:
		return null
	return tracker


func _get_xr_origin_transform() -> Transform3D:
	var node: Node = xr_camera if xr_camera else self
	while node:
		if node is XROrigin3D:
			return (node as XROrigin3D).global_transform
		node = node.get_parent()
	return Transform3D.IDENTITY


func _joint_origin(tracker: XRHandTracker, joint: XRHandTracker.HandJoint) -> Vector3:
	return tracker.get_hand_joint_transform(joint).origin


func get_ok_circle_transform(hand_index: int) -> Transform3D:
	var tracker := _get_hand_tracker(hand_index)
	if not tracker:
		return Transform3D.IDENTITY

	var origin_xform := _get_xr_origin_transform()
	var thumb_prox := origin_xform * _joint_origin(tracker, XRHandTracker.HAND_JOINT_THUMB_PHALANX_PROXIMAL)
	var thumb_dist := origin_xform * _joint_origin(tracker, XRHandTracker.HAND_JOINT_THUMB_PHALANX_DISTAL)
	var thumb_tip := origin_xform * _joint_origin(tracker, XRHandTracker.HAND_JOINT_THUMB_TIP)
	var index_prox := origin_xform * _joint_origin(tracker, XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL)
	var index_inter := origin_xform * _joint_origin(tracker, XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_INTERMEDIATE)
	var index_tip := origin_xform * _joint_origin(tracker, XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP)

	# Four cardinal points around the finger loop: touching tips (front),
	# base knuckles (back), index middle joint (top), and thumb middle joint (bottom).
	var front := (thumb_tip + index_tip) * 0.5
	var back := (index_prox + thumb_prox) * 0.5
	var top := index_inter
	var bottom := thumb_dist

	var center := (front + back + top + bottom) * 0.25

	# Compute the plane of the finger circle from its two crossing diameters.
	var across := front - back
	var up := top - bottom
	var normal := across.cross(up)
	if hand_index == 1:
		normal = -normal
	if normal.length_squared() < 0.000001:
		return Transform3D(Basis.IDENTITY, center)

	var z_axis := normal.normalized()
	var y_axis := up.normalized()
	var x_axis := y_axis.cross(z_axis)

	return Transform3D(Basis(x_axis, y_axis, z_axis), center)


func is_ok_gesture(hand_index: int) -> bool:
	var tracker := _get_hand_tracker(hand_index)
	if not tracker:
		return false

	for joint in OK_GESTURE_JOINTS:
		if not (tracker.get_hand_joint_flags(joint) & XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID):
			return false

	var wrist := _joint_origin(tracker, XRHandTracker.HAND_JOINT_WRIST)
	var middle_knuckle := _joint_origin(tracker, XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_PROXIMAL)

	var thumb_meta := _joint_origin(tracker, XRHandTracker.HAND_JOINT_THUMB_METACARPAL)
	var thumb_prox := _joint_origin(tracker, XRHandTracker.HAND_JOINT_THUMB_PHALANX_PROXIMAL)
	var thumb_dist := _joint_origin(tracker, XRHandTracker.HAND_JOINT_THUMB_PHALANX_DISTAL)
	var thumb_tip := _joint_origin(tracker, XRHandTracker.HAND_JOINT_THUMB_TIP)

	var index_prox := _joint_origin(tracker, XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL)
	var index_inter := _joint_origin(tracker, XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_INTERMEDIATE)
	var index_dist := _joint_origin(tracker, XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_DISTAL)
	var index_tip := _joint_origin(tracker, XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP)

	# 1. Tips must be touching (scaled by palm length so it adapts to hand size).
	var palm_length := wrist.distance_to(middle_knuckle)
	if thumb_tip.distance_to(index_tip) > palm_length * tip_touch_ratio:
		return false

	# 2. Thumb and index must both be at least half curled to form a circle.
	var index_curl_deg := rad_to_deg((index_inter - index_prox).angle_to(index_tip - index_dist))
	var thumb_curl_deg := rad_to_deg((thumb_prox - thumb_meta).angle_to(thumb_tip - thumb_dist))

	return index_curl_deg >= min_index_curl_deg and thumb_curl_deg >= min_thumb_curl_deg


	
