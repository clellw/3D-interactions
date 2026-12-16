extends Node3D

@export var xr_camera:XRCamera3D

@export_enum("Left", "Right") var hand : int = 1

@onready var mic_player: AudioStreamPlayer = $AudioStreamPlayer
@onready var mic_bus_idx: int = AudioServer.get_bus_index("Mic")
@export var blow_threshold_db: float = -40.0 # Blowing is usually much louder than talking
@export var particle_forward_local: Vector3 = Vector3(0.0, 0.0, -1.0)

@export_group("OK Gesture")
@export var tip_touch_ratio: float = 0.22
@export var min_index_curl_deg: float = 60.0
@export var min_thumb_curl_deg: float = 40.0

@onready var frost_breath: Node3D = $FrostBreath
var spectrum: AudioEffectSpectrumAnalyzerInstance
@onready var blow_magic_circle: Node3D = $BlowMagicCircle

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
	#spectrum = AudioServer.get_bus_effect_instance(mic_bus_idx, 0)

	# Uncomment to calibrate values in your Output log:
	# print("Low: %.4f | Voice: %.4f | Ratio: %.2f | Blowing: %s" % [low_rumble, voice_band, ratio, is_blowing])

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
		var blow_origin := get_ok_circle_midpoint(hand)
		blow_magic_circle.visible = true
		blow_magic_circle.global_position = blow_origin + Vector3(-0.02,0.025,0.025)
		blow_magic_circle.global_rotation = xr_camera.global_rotation
		frost_breath.global_position = blow_origin
		frost_breath.global_rotation = xr_camera.global_rotation
			
		if peak_db >= blow_threshold_db:
			spell_activated.emit(true)
		else:
			spell_activated.emit(false)
	else:
		blow_magic_circle.visible = false
		spell_activated.emit(false)


func get_ok_circle_midpoint(hand_index: int) -> Vector3:
	var tracker_path := &"/user/hand_tracker/left" \
		if hand_index == 0 else &"/user/hand_tracker/right"
	var tracker: XRHandTracker = XRServer.get_tracker(tracker_path)

	if not tracker:
		return Vector3.ZERO

	var thumb_tip := tracker.get_hand_joint_transform(
		XRHandTracker.HAND_JOINT_THUMB_TIP
	).origin
	var index_metacarpal := tracker.get_hand_joint_transform(
		XRHandTracker.HAND_JOINT_INDEX_FINGER_METACARPAL
	).origin

	return thumb_tip.lerp(index_metacarpal, 0.5)


func get_ok_circle_normal(hand_index: int, circle_center: Vector3) -> Vector3:
	var tracker_path := &"/user/hand_tracker/left" \
		if hand_index == 0 else &"/user/hand_tracker/right"
	var tracker: XRHandTracker = XRServer.get_tracker(tracker_path)

	if not tracker or not tracker.has_tracking_data:
		return Vector3.ZERO

	var thumb_tip := tracker.get_hand_joint_transform(
		XRHandTracker.HAND_JOINT_THUMB_TIP
	).origin
	var index_tip := tracker.get_hand_joint_transform(
		XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP
	).origin
	var index_metacarpal := tracker.get_hand_joint_transform(
		XRHandTracker.HAND_JOINT_INDEX_FINGER_METACARPAL
	).origin

	# The three points describe the plane of the OK opening.
	var thumb_edge := thumb_tip - circle_center
	var index_edge := index_tip - circle_center
	var knuckle_edge := index_metacarpal - circle_center
	var normal := thumb_edge.cross(index_edge)
	if normal.length_squared() < 0.000001:
		normal = thumb_edge.cross(knuckle_edge)
	if normal == Vector3.ZERO:
		return Vector3.ZERO

	var camera := get_viewport().get_camera_3d()
	if camera:
		var toward_camera := camera.global_position - circle_center
		if toward_camera.dot(normal) < 0.0:
			normal = -normal

	return normal.normalized()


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


func _joint_origin(tracker: XRHandTracker, joint: XRHandTracker.HandJoint) -> Vector3:
	return tracker.get_hand_joint_transform(joint).origin


func is_ok_gesture(hand_index: int) -> bool:
	var tracker_path := &"/user/hand_tracker/left" \
		if hand_index == 0 else &"/user/hand_tracker/right"

	var tracker: XRHandTracker = XRServer.get_tracker(tracker_path)
	if not tracker or not tracker.has_tracking_data:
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


	
