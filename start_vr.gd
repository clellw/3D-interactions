extends Node3D

signal session_started
signal focus_lost
signal focus_gained
signal pose_recentered

## Set the highest refresh rate we wish to enable.
## We'll find the closest matching one.
@export var maximum_refresh_rate: int = 90

@export_group("Recenter")
## Recenter the player when the game starts and when they recenter the
## headset (hold the Meta button): the player is placed where the XROrigin3D
## was put in the editor, facing its forward (-Z), wherever they really stand
## in their room. Without it, "forward" is whatever the headset last
## recentered on, so the player can start offset or facing backward.
@export var recenter_on_start: bool = true
## The player's XROrigin3D and its XRCamera3D.
@export var xr_origin: XROrigin3D
@export var xr_camera: XRCamera3D

var xr_interface: OpenXRInterface
var xr_is_focused: bool = false

# Where the player must be: the XROrigin3D as placed in the editor.
var _spawn_transform: Transform3D
# Waiting for the headset to be tracked before recentering.
var _recenter_pending: bool = false


## Get our OpenXR Interface.
func get_xr_interface() -> OpenXRInterface:
	return xr_interface


# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	xr_interface = XRServer.find_interface("OpenXR")
	if xr_interface and xr_interface.is_initialized():
		print("OpenXR instantiated successfully.")
		var vp: Viewport = get_viewport()

		# Enable XR on our viewport.
		vp.use_xr = true

		# Make sure V-Sync is off, as V-Sync is handled by OpenXR.
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)

		# Enable variable rate shading.
		if RenderingServer.get_rendering_device():
			vp.vrs_mode = Viewport.VRS_XR
		elif int(ProjectSettings.get_setting("xr/openxr/foveation_level")) == 0:
			push_warning("OpenXR: Recommend setting Foveation level to High in Project Settings")

		# Connect the OpenXR events.
		xr_interface.session_begun.connect(_on_openxr_session_begun)
		xr_interface.session_visible.connect(_on_openxr_visible_state)
		xr_interface.session_focussed.connect(_on_openxr_focused_state)
		xr_interface.session_stopping.connect(_on_openxr_stopping)
		xr_interface.pose_recentered.connect(_on_openxr_pose_recentered)

		if xr_origin:
			_spawn_transform = xr_origin.global_transform
		_recenter_pending = recenter_on_start
	else:
		# We couldn't start OpenXR.
		print("OpenXR not instantiated!")
		get_tree().quit()


func _process(_delta: float) -> void:
	# Recenter as soon as the headset is tracked (its pose is garbage before).
	if _recenter_pending and _is_head_tracked():
		_recenter_pending = false
		recenter_player()


## Moves the XROrigin3D so the headset ends up above the spawn point (the
## XROrigin3D's place in the editor), looking toward its forward. Only the
## horizontal position and the facing direction change: the height stays the
## real one, and looking up or down isn't touched.
##
## The XROrigin3D node itself is moved (not XRServer.center_on_hmd()): the
## gesture scripts compute hand joints as xr_origin.global_transform *
## joint, which stays correct this way.
func recenter_player() -> void:
	if xr_origin == null or xr_camera == null:
		push_warning("StartVR: set xr_origin and xr_camera to recenter the player.")
		return
	var head: Transform3D = xr_camera.global_transform

	# Turn: the headset's facing (on the floor) must become the spawn's facing.
	var head_yaw: float = _yaw_of(-head.basis.z)
	var spawn_yaw: float = _yaw_of(-_spawn_transform.basis.z)
	var pivot := Vector3(head.origin.x, 0.0, head.origin.z)
	var turn := Transform3D(Basis(Vector3.UP, spawn_yaw - head_yaw), Vector3.ZERO)
	var origin_transform: Transform3D = Transform3D(Basis(), pivot) * turn * Transform3D(Basis(), -pivot) * xr_origin.global_transform

	# Move: the headset must be above the spawn point.
	var new_head: Vector3 = (origin_transform * xr_camera.transform).origin
	origin_transform.origin += Vector3(_spawn_transform.origin.x - new_head.x, 0.0, _spawn_transform.origin.z - new_head.z)
	xr_origin.global_transform = origin_transform
	print("StartVR: player recentered")


# Angle around Y of a direction (0 = facing -Z).
func _yaw_of(direction: Vector3) -> float:
	return atan2(-direction.x, -direction.z)


func _is_head_tracked() -> bool:
	var head_tracker := XRServer.get_tracker(&"head") as XRPositionalTracker
	if head_tracker == null:
		return false
	var pose := head_tracker.get_pose(&"default")
	return pose != null and pose.has_tracking_data


# Handle OpenXR session ready.
func _on_openxr_session_begun() -> void:
	# Get the reported refresh rate.
	var current_refresh_rate := xr_interface.get_display_refresh_rate()
	if current_refresh_rate > 0:
		print("OpenXR: Refresh rate reported as ", str(current_refresh_rate))
	else:
		print("OpenXR: No refresh rate given by XR runtime")

	# See if we have a better refresh rate available.
	var new_rate := current_refresh_rate
	var available_rates: Array = xr_interface.get_available_display_refresh_rates()
	if available_rates.is_empty():
		print("OpenXR: Target does not support refresh rate extension")
	elif available_rates.size() == 1:
		# Only one available, so use it.
		new_rate = available_rates[0]
	else:
		for rate in available_rates:
			if rate > new_rate and rate <= maximum_refresh_rate:
				new_rate = rate

	# Did we find a better rate?
	if current_refresh_rate != new_rate:
		print("OpenXR: Setting refresh rate to ", str(new_rate))
		xr_interface.set_display_refresh_rate(new_rate)
		current_refresh_rate = new_rate

	# Now match our physics rate. This is currently needed to avoid jittering,
	# due to physics interpolation not being used.
	Engine.physics_ticks_per_second = roundi(current_refresh_rate)

	session_started.emit()


# Handle OpenXR visible state.
func _on_openxr_visible_state() -> void:
	# We always pass this state at startup,
	# but the second time we get this, it means our player took off their headset.
	if xr_is_focused:
		print("OpenXR lost focus")

		xr_is_focused = false

		# Pause our game.
		process_mode = Node.PROCESS_MODE_DISABLED

		focus_lost.emit()


# Handle OpenXR focused state.
func _on_openxr_focused_state() -> void:
	print("OpenXR gained focus")
	xr_is_focused = true

	# Unpause our game.
	process_mode = Node.PROCESS_MODE_INHERIT

	focus_gained.emit()


# Handle OpenXR stopping state.
func _on_openxr_stopping() -> void:
	# Our session is being stopped.
	print("OpenXR is stopping")


# Handle OpenXR pose recentered signal.
func _on_openxr_pose_recentered() -> void:
	# The headset moved its own center: place the player back on the spawn
	# (next frame, once the new head pose is in).
	if recenter_on_start:
		_recenter_pending = true
	pose_recentered.emit()
