class_name SwordFrost
extends Node3D

## Lets the frost breath imbue a sword with ice (the ice twin of SwordFire).
##
## Put this node as a child of the sword (identity transform), next to the
## SwordFire node: it reuses SwordFire's blade geometry (blade_start/end,
## width, thickness, segment_count), so the blade is described only once.
##
## How it works:
## - The sword has a Hurtbox (game/Hurtbox.gd) around the blade. Its hit_by
##   signal is connected to _on_hurtbox_hit_by(). Every ICE hitbox that touches
##   it (the frost breath projectiles, Globals.ELEMENTS.ICE) is a puff of frost.
## - A frost projectile flies in a straight line (hitbox.direction). Each part
##   of the blade close to that line (frost_radius) gets colder
##   (frost_per_hit). So, like the fireball, you have to blow the frost ALONG
##   the blade: the ice crust grows where the breath passes.
## - A part reaching cold 1 freezes (small pop of ice). When every part is
##   frozen, the sword is FROZEN (imbued with ice): burst of ice shards, the
##   blade stays covered in ice, with sparkles and cold mist falling from it.
## - Stop blowing before the whole blade is frozen (hold_time) and the
##   partial ice melts away (THAWING).
## - Only one element on the blade: frost blown on a burning sword puts the
##   fire out (SwordFire.extinguish()), and a fireball held on a frozen blade
##   melts the ice (SwordFire calls thaw()).
## - SwordStrike calls thaw(true) when the ice leaves the blade as a sword
##   wave: the crust shatters.
##
##   IDLE --(frost hits a part)--> FROSTING --(all parts frozen)--> FROZEN
##   FROSTING --(no frost for hold_time)--> THAWING --(melted)--> IDLE
##   FROZEN --(thaw(): fireball / sword wave)--> THAWING --> IDLE

signal frozen
signal thawed

enum State { IDLE, FROSTING, FROZEN, THAWING }

## The sword's SwordFire: gives the blade geometry, and its fire is put out
## by the frost.
@export var sword_fire : SwordFire
## Parts of the blade closer than this to the frost's path get colder (meters).
@export var frost_radius : float = 0.12
## Cold added to a part by one frost projectile (1 = frozen). The frost breath
## shoots 10 projectiles per second, so 0.34 = about 0.3 s on each part.
@export var frost_per_hit : float = 0.34
## Partial ice starts melting when no frost came for this long (seconds).
@export var hold_time : float = 1.5
## Time for the ice to melt away.
@export var thaw_time : float = 1.0

var state : State = State.IDLE

var _cold := PackedFloat32Array()
var _segment_frozen : Array[bool] = []
var _crusts : Array[MeshInstance3D] = []
var _crust_jitter : Array[Vector3] = []
var _crust_basis : Array[Basis] = []    # each crust's unscaled rotation
var _sparkles : CPUParticles3D
var _mist : CPUParticles3D
var _light : OmniLight3D
var _time : float = 0.0
var _last_frost_time : float = 0.0
var _boost : float = 1.0           # freeze "pop" (animated by a tween)
var _segment_count : int = 0


func _ready() -> void:
	add_to_group(&"sword_frosts")
	_segment_count = sword_fire.segment_count
	_cold.resize(_segment_count)
	_cold.fill(0.0)
	_segment_frozen.resize(_segment_count)
	_segment_frozen.fill(false)

	var blade_length : float = sword_fire.get_blade_length()
	var segment_length : float = blade_length / _segment_count

	# The ice crust: one translucent block per part of the blade, a bit bigger
	# than the blade, that thickens with the cold. Slightly random sizes and
	# tilts so it looks like chunks of ice rather than a clean box.
	var crust_material := StandardMaterial3D.new()
	crust_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	crust_material.albedo_color = Color(0.75, 0.92, 1.0, 0.45)
	crust_material.metallic = 0.2
	crust_material.roughness = 0.05
	crust_material.emission_enabled = true
	crust_material.emission = Color(0.25, 0.55, 0.85)
	crust_material.emission_energy_multiplier = 0.4

	for i in _segment_count:
		var box := BoxMesh.new()
		box.size = Vector3(sword_fire.blade_width * 1.1, segment_length * 1.15, sword_fire.blade_thickness * 2.2)
		box.material = crust_material
		var crust := MeshInstance3D.new()
		crust.mesh = box
		crust.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		crust.visible = false
		add_child(crust)
		var frame : Transform3D = sword_fire.get_blade_frame((i + 0.5) / _segment_count)
		frame.basis = frame.basis * Basis(Vector3.UP, randf_range(-0.15, 0.15)) * Basis(Vector3.FORWARD, randf_range(-0.08, 0.08))
		crust.transform = frame
		_crusts.append(crust)
		_crust_jitter.append(Vector3(randf_range(0.9, 1.15), 1.0, randf_range(0.85, 1.25)))
		_crust_basis.append(frame.basis)

	var blade_box := Vector3(sword_fire.blade_width * 0.5, blade_length * 0.5, sword_fire.blade_thickness * 0.5)

	# Little glints stuck to the ice (local coords: they move with the sword).
	_sparkles = CPUParticles3D.new()
	_sparkles.amount = 14
	_sparkles.lifetime = 0.6
	_sparkles.local_coords = true
	_sparkles.mesh = FireFX.particle_mesh(0.012)
	_sparkles.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_sparkles.emission_box_extents = blade_box * 1.1
	_sparkles.gravity = Vector3.ZERO
	_sparkles.initial_velocity_min = 0.0
	_sparkles.initial_velocity_max = 0.01
	_sparkles.scale_amount_curve = FireFX.curve([ Vector2(0.0, 0.0), Vector2(0.5, 1.0), Vector2(1.0, 0.0) ])
	_sparkles.color_ramp = FireFX.ice_ramp()
	_sparkles.emitting = false
	add_child(_sparkles)
	_sparkles.transform = sword_fire.get_blade_frame(0.5)

	# Cold mist falling from the frozen blade (world space: it trails behind
	# when you move the sword, and cold air sinks).
	_mist = CPUParticles3D.new()
	_mist.amount = 12
	_mist.lifetime = 1.4
	_mist.local_coords = false
	_mist.mesh = FireFX.particle_mesh(0.07, false)
	_mist.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_mist.emission_box_extents = blade_box
	_mist.direction = Vector3.DOWN
	_mist.spread = 40.0
	_mist.initial_velocity_min = 0.01
	_mist.initial_velocity_max = 0.04
	_mist.gravity = Vector3(0.0, -0.12, 0.0)
	_mist.scale_amount_curve = FireFX.curve([ Vector2(0.0, 0.5), Vector2(1.0, 1.5) ])
	_mist.color_ramp = FireFX.mist_ramp()
	_mist.emitting = false
	add_child(_mist)
	_mist.transform = sword_fire.get_blade_frame(0.5)

	_light = OmniLight3D.new()
	_light.light_color = Color(0.5, 0.8, 1.0)
	_light.omni_range = 0.7
	_light.light_energy = 0.0
	add_child(_light)
	_light.position = sword_fire.get_blade_frame(0.5).origin


func _process(delta : float) -> void:
	_time += delta

	match state:
		State.FROSTING:
			if _time - _last_frost_time > hold_time:
				thaw()
		State.THAWING:
			var still_cold : bool = false
			for i in _segment_count:
				_cold[i] = max(_cold[i] - delta / thaw_time, 0.0)
				if _cold[i] > 0.0:
					still_cold = true
			if not still_cold:
				state = State.IDLE
				thawed.emit()

	_update_visuals()


func is_frozen() -> bool:
	return state == State.FROZEN


## Melts the ice (fireball on the blade), or with shatter = true breaks it at
## once into flying shards (the ice left the blade as a sword wave).
func thaw(shatter : bool = false) -> void:
	if state == State.IDLE:
		return
	_segment_frozen.fill(false)
	if shatter:
		var blade_box := Vector3(sword_fire.blade_width * 0.5, sword_fire.get_blade_length() * 0.5, sword_fire.blade_thickness)
		FireFX.burst(get_tree().current_scene, global_transform * sword_fire.get_blade_frame(0.5),
				30, 0.5, 0.025, 0.3, 1.0, 180.0, Vector3(0.0, -2.0, 0.0), 1.5, FireFX.ice_ramp(), true, blade_box)
		_cold.fill(0.0)
		state = State.IDLE
		thawed.emit()
	elif state != State.THAWING:
		state = State.THAWING


# ---- Imbuing ----------------------------------------------------------------

## Connected to the sword's Hurtbox.hit_by signal (in sword.tscn).
func _on_hurtbox_hit_by(hitbox : Hitbox, _position_hit : Vector3) -> void:
	if hitbox.damage_type != Globals.ELEMENTS.ICE:
		return
	# Our own sword's hitbox, or the wave this sword just shot: not frost.
	var sword : Node = get_parent()
	if sword.is_ancestor_of(hitbox):
		return
	if hitbox is SwordWave and hitbox.source == sword:
		return

	# Frost on a burning blade puts the fire out (puff of steam) instead.
	if sword_fire.state != SwordFire.State.IDLE and sword_fire.state != SwordFire.State.COOLING:
		sword_fire.extinguish()
		FireFX.burst(get_tree().current_scene, global_transform * sword_fire.get_blade_frame(0.5),
				20, 1.0, 0.08, 0.1, 0.3, 60.0, Vector3(0.0, 0.4, 0.0), 1.0, FireFX.smoke_ramp(), false)
		return

	if state == State.FROZEN:
		return

	# Which parts of the blade are close to the projectile's straight path.
	var origin : Vector3 = hitbox.global_position
	var path : Vector3 = hitbox.direction.normalized()
	var frosted : bool = false
	for i in _segment_count:
		var centre : Vector3 = global_transform * sword_fire.get_blade_frame((i + 0.5) / _segment_count).origin
		var to_centre : Vector3 = centre - origin
		var distance : float = (to_centre - path * to_centre.dot(path)).length() if path != Vector3.ZERO else to_centre.length()
		if distance < frost_radius:
			frosted = true
			_cold[i] = min(_cold[i] + frost_per_hit, 1.0)
			if _cold[i] >= 1.0 and not _segment_frozen[i]:
				_segment_frozen[i] = true
				_segment_pop(i)

	if not frosted:
		return
	_last_frost_time = _time
	state = State.FROSTING
	if not _segment_frozen.has(false):
		_freeze()


## Whole blade frozen: burst of ice shards, flash, the crust pops bigger then
## settles.
func _freeze() -> void:
	state = State.FROZEN
	_cold.fill(1.0)

	var tween := create_tween()
	tween.tween_property(self, "_boost", 1.35, 0.12).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(self, "_boost", 1.0, 0.5).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)

	var frame : Transform3D = global_transform * sword_fire.get_blade_frame(0.5)
	var blade_box := Vector3(sword_fire.blade_width * 0.5, sword_fire.get_blade_length() * 0.5, sword_fire.blade_thickness * 0.5)
	var shards := FireFX.burst(get_tree().current_scene, frame, 50, 0.6, 0.03, 0.4, 1.2, 180.0,
			Vector3(0.0, -1.5, 0.0), 2.5, FireFX.ice_ramp(), true, blade_box)
	FireFX.flash(shards, 2.0, 1.2, 0.4, Color(0.5, 0.8, 1.0))
	FireFX.burst(get_tree().current_scene, frame, 16, 1.2, 0.1, 0.05, 0.2, 180.0,
			Vector3(0.0, -0.1, 0.0), 1.0, FireFX.mist_ramp(), false, blade_box)

	print("Sword frozen!")
	frozen.emit()


func _update_visuals() -> void:
	var total_cold : float = 0.0
	for i in _segment_count:
		var cold : float = _cold[i]
		total_cold += cold
		_crusts[i].visible = cold > 0.02
		if _crusts[i].visible:
			# Thin frost first, full crust when frozen.
			var thickness : float = (0.35 + 0.65 * cold) * _boost
			var jitter : Vector3 = _crust_jitter[i]
			var b : Basis = _crust_basis[i]
			_crusts[i].transform.basis = Basis(b.x * thickness * jitter.x, b.y, b.z * thickness * jitter.z)

	var average_cold : float = total_cold / _segment_count
	_sparkles.emitting = average_cold > 0.1
	_mist.emitting = state == State.FROZEN
	_light.light_energy = 0.5 * _boost if state == State.FROZEN else 0.2 * average_cold


## Small pop of ice when one part of the blade freezes.
func _segment_pop(i : int) -> void:
	var frame : Transform3D = global_transform * sword_fire.get_blade_frame((i + 0.5) / _segment_count)
	var box := Vector3(sword_fire.blade_width * 0.5, sword_fire.get_blade_length() / _segment_count * 0.5, sword_fire.blade_thickness * 0.5)
	FireFX.burst(get_tree().current_scene, frame, 8, 0.3, 0.02, 0.1, 0.3, 180.0,
			Vector3(0.0, -0.8, 0.0), 2.0, FireFX.ice_ramp(), true, box)
