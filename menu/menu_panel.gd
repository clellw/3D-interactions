class_name MenuPanel
extends Node3D

## Floating 3D panel showing a 2D menu (SubViewport on a quad).
## FingerPoke nodes give it fingertip positions (world space); the panel turns
## them into mouse events for the SubViewport.
##
## The panel faces +Z (QuadMesh default): rotate it so +Z points to the player.
## Keep its scale at 1, positions are converted with the node transform.

signal play_pressed

## Size of the quad in meters. Keep the same ratio as the SubViewport size.
@export var screen_size : Vector2 = Vector2(1.2, 0.75)
## Finger closer than this to the surface (meters) = hovering the button.
@export var hover_depth : float = 0.10
## Finger closer than this = pressed. Must be < release_depth (hysteresis).
@export var press_depth : float = 0.01
## Finger further than this = released.
@export var release_depth : float = 0.03
## A finger more than this behind the surface is ignored (no press from behind).
@export var back_margin : float = 0.05

@onready var _viewport : SubViewport = $SubViewport
@onready var _screen : MeshInstance3D = $Screen
@onready var _ui : Control = $SubViewport/MenuUI

var _pointers : Dictionary = {}  # hand index -> world position (Vector3)
var _pressed : bool = false
var _hovering : bool = false
var _active_hand : int = -1
var _last_pixel : Vector2 = Vector2.ZERO


func _ready() -> void:
	(_screen.mesh as QuadMesh).size = screen_size

	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_texture = _viewport.get_texture()
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_screen.material_override = material

	_ui.play_pressed.connect(func() -> void: play_pressed.emit())


## Called every frame by FingerPoke with the fingertip world position.
func set_pointer(hand : int, world_pos : Vector3) -> void:
	_pointers[hand] = world_pos


## Called by FingerPoke when the fingertip is not tracked.
func clear_pointer(hand : int) -> void:
	_pointers.erase(hand)


func _process(_delta : float) -> void:
	# A pressing finger that disappeared (tracking lost): release.
	if _pressed and not _pointers.has(_active_hand):
		_send_button(_last_pixel, false)
		_pressed = false
		_active_hand = -1

	var hand : int = _pick_hand()
	if hand == -1:
		if _hovering:
			_hovering = false
			_send_motion(Vector2(-1.0, -1.0))  # clears the hover on the buttons
		return

	var local : Vector3 = global_transform.affine_inverse() * _pointers[hand]
	var pixel : Vector2 = _to_pixel(local)
	_hovering = true
	_send_motion(pixel)

	if not _pressed and local.z < press_depth:
		_pressed = true
		_active_hand = hand
		_send_button(pixel, true)
	elif _pressed and local.z > release_depth:
		_pressed = false
		_active_hand = -1
		_send_button(pixel, false)


# Picks the finger that drives the mouse: the one already pressing, otherwise
# the closest one to the surface inside the hover range.
func _pick_hand() -> int:
	if _pressed and _pointers.has(_active_hand):
		return _active_hand

	var best_hand : int = -1
	var best_depth : float = INF
	for hand in _pointers:
		var local : Vector3 = global_transform.affine_inverse() * _pointers[hand]
		if not _is_inside(local):
			continue
		if local.z < -back_margin or local.z > hover_depth:
			continue
		if local.z < best_depth:
			best_depth = local.z
			best_hand = hand
	return best_hand


func _is_inside(local : Vector3) -> bool:
	return absf(local.x) <= screen_size.x * 0.5 and absf(local.y) <= screen_size.y * 0.5


func _to_pixel(local : Vector3) -> Vector2:
	var uv := Vector2(local.x / screen_size.x + 0.5, 0.5 - local.y / screen_size.y)
	return uv * Vector2(_viewport.size)


func _send_motion(pixel : Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = pixel
	event.global_position = pixel
	event.relative = pixel - _last_pixel
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if _pressed else 0
	_viewport.push_input(event)
	_last_pixel = pixel


func _send_button(pixel : Vector2, pressed : bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = pixel
	event.global_position = pixel
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	_viewport.push_input(event)