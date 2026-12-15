class_name TorchRoom
extends Node

## Lights the whole room once every torch is lit.
##
## Finds every Torch in the scene (group "torches") and listens to them.
## Each torch already lights its own wall; when the LAST one is lit, this
## fades in a warm ambient light over the whole room (through the
## WorldEnvironment) plus any extra lights listed in `lights_when_all_lit`,
## and emits all_torches_lit (hook a sound, a message, a door... on it).

signal all_torches_lit
signal torch_count_changed(lit_count : int, total : int)

## The scene's WorldEnvironment (its ambient light is faded in).
@export var world_environment : WorldEnvironment
## Ambient light of the whole room once all torches are lit.
@export var ambient_color : Color = Color(1.0, 0.72, 0.45)
@export var ambient_energy : float = 0.6
## Other lights to switch on when all torches are lit (optional). They are
## switched off at start and fade in to the energy set in the editor.
@export var lights_when_all_lit : Array[Light3D] = []
## Duration of the fade-in, in seconds.
@export var fade_time : float = 3.0

var _torches : Array = []
var _done : bool = false
var _room_lights_energy : Dictionary = {}
var _fade : float = 0.0


func _ready() -> void:
	for room_light in lights_when_all_lit:
		if room_light:
			_room_lights_energy[room_light] = room_light.light_energy
			room_light.light_energy = 0.0
			room_light.visible = false
	set_process(false)
	# The torches register themselves in their own _ready(): wait one frame.
	_connect_torches.call_deferred()


func _connect_torches() -> void:
	_torches = get_tree().get_nodes_in_group(&"torches")
	for torch in _torches:
		torch.lit_changed.connect(_on_torch_lit_changed)
	print("TorchRoom: %d torch(es) in the room" % _torches.size())
	_on_torch_lit_changed(false)


func _on_torch_lit_changed(_is_lit : bool) -> void:
	var lit_count : int = 0
	for torch in _torches:
		if is_instance_valid(torch) and torch.lit:
			lit_count += 1
	torch_count_changed.emit(lit_count, _torches.size())
	if lit_count > 0:
		print("TorchRoom: %d / %d torches lit" % [ lit_count, _torches.size() ])

	if not _done and not _torches.is_empty() and lit_count == _torches.size():
		_done = true
		_light_up_room()


func _light_up_room() -> void:
	print("TorchRoom: all torches lit, the room lights up!")
	if world_environment and world_environment.environment:
		var environment : Environment = world_environment.environment
		environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		environment.ambient_light_color = ambient_color
		environment.ambient_light_energy = 0.0
	for room_light in _room_lights_energy:
		room_light.visible = true
	set_process(true)
	all_torches_lit.emit()


func _process(delta : float) -> void:
	_fade = move_toward(_fade, 1.0, delta / max(fade_time, 0.01))
	# Ease in-out, so the light swells smoothly.
	var t : float = smoothstep(0.0, 1.0, _fade)
	if world_environment and world_environment.environment:
		world_environment.environment.ambient_light_energy = ambient_energy * t
	for room_light in _room_lights_energy:
		room_light.light_energy = _room_lights_energy[room_light] * t
	if _fade >= 1.0:
		set_process(false)
