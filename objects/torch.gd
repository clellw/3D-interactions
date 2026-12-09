class_name Torch
extends StaticBody3D

## A wall torch that can be lit with fire (a fireball shot or a death ball).
##
## Scene (objects/torch.tscn):
##   Torch (StaticBody3D, this script)   solid: the fireballs burst on it
##   ├── Model            the torch model (wall bracket at Z = 0, sticks out along -Z)
##   ├── CollisionShape3D
##   ├── Hurtbox          game/Hurtbox.gd, same system as the mannequin: the
##   │   └── ...          attacks' hitboxes (fire shot, death ball, frost...)
##   │                    are detected here
##   └── FlamePoint       Marker3D where the flame burns (move it in the editor
##                        if the flame isn't exactly on top of the torch)
##
## Lighting it:
## - The Hurtbox's hit_by signal is connected to _on_hurtbox_hit_by(). If the
##   hitbox's element (damage_type) is FIRE (Globals.ELEMENTS.FIRE: the fire
##   gun projectile and the death ball projectile), the torch ignites. Other
##   elements (ice, thunder) do nothing.
## - ignite() can also be called directly (e.g. from a burning sword later).
## - When lit: a burst of fire, then a flame with sparks, a flickering warm
##   light at the flame that lights up the wall around it, and the
##   `extra_lights` (lights placed in the room, e.g. a spot over this wall)
##   fade in. Those extra lights stay off until the torch is lit.
## - TorchRoom (objects/torch_room.gd) listens to every torch and lights the
##   whole room when they are all lit.
##
## All sizes are in the torch's own space: scaling a torch instance (your
## wall torches are x4) scales the flame and the light with it.

signal lit_changed(is_lit : bool)

## Lit from the start.
@export var start_lit : bool = false
## Lights of the room that belong to this torch: off until it's lit, then
## they fade in to the energy they have in the editor.
@export var extra_lights : Array[Light3D] = []

@export_group("Light")
## Warm light at the flame.
@export var light_color : Color = Color(1.0, 0.58, 0.25)
@export var light_energy : float = 1.2
## Range of the flame's light in meters (in the world, not scaled).
@export var light_range : float = 6.0
## Time for the light to reach full strength after lighting.
@export var fade_in_time : float = 1.5

@export_group("Flame")
## Flame size at scale 1 (multiplied by the torch's scale).
@export var flame_size : float = 0.07
@export var flame_amount : int = 40

var lit : bool = false

@onready var _flame_point : Marker3D = $FlamePoint

var _light : OmniLight3D
var _flames : CPUParticles3D
var _embers : CPUParticles3D
var _intensity : float = 0.0        # 0 = out, 1 = fully lit (tweened)
var _extra_energy : Dictionary = {} # Light3D -> energy set in the editor
var _noise := FastNoiseLite.new()
var _time : float = 0.0
var _scale : float = 1.0            # torch's world scale, for the effects


func _ready() -> void:
	add_to_group(&"torches")
	_noise.frequency = 1.0
	_noise.seed = randi()
	_scale = global_transform.basis.get_scale().x

	_light = OmniLight3D.new()
	_light.light_color = light_color
	_light.omni_range = light_range
	_light.light_energy = 0.0
	_light.visible = false
	_flame_point.add_child(_light)

	# Flames rise from the top of the torch. Emitted in world space, so they
	# trail a little if the torch moves, and always go up.
	var size : float = flame_size * _scale
	_flames = FireFX.flame_emitter(flame_amount, 0.5, size, size * 0.35)
	_flames.gravity = Vector3(0.0, 0.6 * _scale, 0.0)
	_flames.initial_velocity_min = 0.03 * _scale
	_flames.initial_velocity_max = 0.1 * _scale
	_flames.emitting = false
	_flame_point.add_child(_flames)

	_embers = CPUParticles3D.new()
	_embers.amount = 8
	_embers.lifetime = 1.2
	_embers.local_coords = false
	_embers.mesh = FireFX.particle_mesh(size * 0.12)
	_embers.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	_embers.emission_sphere_radius = size * 0.3
	_embers.direction = Vector3.UP
	_embers.spread = 35.0
	_embers.initial_velocity_min = 0.1 * _scale
	_embers.initial_velocity_max = 0.25 * _scale
	_embers.gravity = Vector3(0.0, 0.2 * _scale, 0.0)
	_embers.color_ramp = FireFX.ember_ramp()
	_embers.emitting = false
	_flame_point.add_child(_embers)

	# The room lights linked to this torch start switched off.
	for extra in extra_lights:
		if extra:
			_extra_energy[extra] = extra.light_energy
			extra.light_energy = 0.0
			extra.visible = false

	if start_lit:
		ignite(true)


## Something hit the torch's Hurtbox (see game/Hurtbox.gd): fire lights it.
func _on_hurtbox_hit_by(hitbox : Hitbox, _position_hit : Vector3) -> void:
	if hitbox.damage_type == Globals.ELEMENTS.FIRE:
		ignite()


## Lights the torch. `instant` skips the burst and the fade-in.
func ignite(instant : bool = false) -> void:
	if lit:
		return
	lit = true

	for extra in _extra_energy:
		extra.visible = true

	if instant:
		_intensity = 1.0
	else:
		# "Whoosh": a burst of fire at the flame, then the light grows.
		var size : float = flame_size * _scale
		var burst := FireFX.burst(get_tree().current_scene, _flame_point.global_transform, 30, 0.5, size * 1.5,
			0.2 * _scale, 0.6 * _scale, 180.0, Vector3(0.0, 0.8 * _scale, 0.0), 3.0, FireFX.flame_ramp())
		FireFX.flash(burst, 2.5, light_range * 0.6, 0.4)
		create_tween().tween_property(self, ^"_intensity", 1.0, fade_in_time) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

	print("Torch lit: ", name)
	lit_changed.emit(true)


## Puts the torch out (not used by the game yet, handy for resetting).
func extinguish() -> void:
	if not lit:
		return
	lit = false
	create_tween().tween_property(self, ^"_intensity", 0.0, 0.5)
	lit_changed.emit(false)


func _process(delta : float) -> void:
	_time += delta
	var burning : bool = _intensity > 0.01

	# Flicker: smooth random values between -1 and 1.
	var flicker : float = _noise.get_noise_1d(_time * 8.0)

	_light.visible = burning
	_light.light_energy = light_energy * _intensity * (1.0 + 0.25 * flicker)

	_flames.emitting = _intensity > 0.05
	_embers.emitting = _intensity > 0.5
	_flames.scale_amount_min = 0.7 * _intensity
	_flames.scale_amount_max = 1.2 * _intensity

	for extra in _extra_energy:
		extra.light_energy = _extra_energy[extra] * _intensity * (1.0 + 0.08 * flicker)
		extra.visible = burning
