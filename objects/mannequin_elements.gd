class_name MannequinElements
extends Node3D

## Fire and ice on Maurice: he can be set on fire, or frozen in a block of ice.
##
## Put this node as a child of the Mannequin, with an IceBlock child
## (objects/ice_block.tscn). The Hurtbox's hit_by signal is connected to
## _on_hurtbox_hit_by() (see mannequin.tscn).
##
## Rules:
## - FIRE: a death ball charged to at least ignite_charge (75%) sets him on
##   fire. The charge comes from the ball's power: DeathBall gives
##   finger_min_power for a small ball up to finger_max_power for a full one
##   (the same power that makes him wobble). Other fire attacks don't ignite
##   him. He burns until put out, and panics: he keeps running around, faster.
## - ICE on a burning Maurice puts the fire out (no ice from that hit).
## - ICE otherwise freezes him progressively: each ice hit adds
##   freeze_per_power x the hit's power (frost breath puff: power 0.25 ->
##   0.05, so about 2 s of breath; ice sword wave: power 1 -> 0.2). The ice
##   grows from his feet up and slows him down. Without new frost for
##   melt_delay seconds, partial ice melts away.
## - Fully frozen (100%): trapped in the ice block, he stops walking, wobbling
##   and talking (MannequinAgent checks Mannequin.is_frozen()). He stays
##   frozen until a death ball (any size) hits him: the ice shatters.
##   Other fire attacks melt partial ice a bit, but can't free him.
##
## Signals are there for Maurice's lines later (agent reactions).
##
##   NORMAL --(big death ball)--> BURNING --(ice hit)--> NORMAL
##   NORMAL --(ice hits)--> FREEZING --(100%)--> FROZEN --(death ball)--> NORMAL
##   FREEZING --(no frost for melt_delay, melted)--> NORMAL

signal ignited
signal extinguished
## How frozen he is, 0..1 (every change).
signal freeze_changed(amount : float)
signal frozen
signal thawed

enum State { NORMAL, BURNING, FREEZING, FROZEN }

## The death ball's hitbox scene: used to recognize a death ball hit.
const DEATH_BALL_SCENE : String = "res://gestures/death_ball_projectile.tscn"
# Powers used when no DeathBall node is found (same as DeathBall's defaults).
const DEFAULT_DEATH_BALL_POWER := Vector2(0.5, 8.0)
# A hitbox entering several of his collision shapes counts once.
const SAME_HIT_TIME : float = 0.5

@export_group("Fire")
## Death ball charge needed to set him on fire (0 = smallest ball, 1 = full).
@export_range(0.0, 1.0) var ignite_charge : float = 0.75
## Walking speed multiplier while burning (panic).
@export var panic_speed_scale : float = 1.8

@export_group("Ice")
## Ice added per ice hit, multiplied by the hit's power.
@export var freeze_per_power : float = 0.2
## Partial ice starts melting when no frost came for this long (seconds).
@export var melt_delay : float = 2.0
## Time for partial ice to melt completely (seconds, from 100%).
@export var melt_time : float = 3.0
## How much he slows down just before being fully frozen (0..1).
@export_range(0.0, 1.0) var max_slowdown : float = 0.8
## Ice removed by a small fire attack on partial ice (fire shot, fire wave).
@export var fire_melt_per_hit : float = 0.25
## How much bigger than Maurice the ice block is.
@export var ice_block_margin : float = 0.15

var state : State = State.NORMAL
var freeze_amount : float = 0.0

@onready var _mannequin : Mannequin = get_parent() as Mannequin
@onready var _ice_block : IceBlock = $IceBlock

var _time : float = 0.0
var _last_frost_time : float = -100.0
var _recent_hits : Dictionary = {}            # hitbox instance id -> time
var _body_bounds : AABB                        # Maurice, in our space (world size)
var _meshes : Array[GeometryInstance3D] = []   # Maurice's meshes (frost overlay)
var _frost_overlay : StandardMaterial3D
var _noise := FastNoiseLite.new()

var _flames : CPUParticles3D
var _embers : CPUParticles3D
var _smoke : CPUParticles3D
var _fire_light : OmniLight3D


func _ready() -> void:
	if _mannequin == null:
		push_error("MannequinElements: the parent must be the Mannequin.")
		return
	# Our own space is Maurice's position and facing, without his scale (x0.25)
	# or his wobble: the effects and the ice block are sized in meters.
	top_level = true
	_follow_mannequin()
	_noise.seed = randi()
	_noise.frequency = 1.0

	_measure_body()
	var ice_size := _body_bounds.size + Vector3.ONE * ice_block_margin * 2.0
	ice_size.y = _body_bounds.size.y + ice_block_margin
	var bottom := Vector3(_body_bounds.get_center().x, _body_bounds.position.y, _body_bounds.get_center().z)
	_ice_block.setup(ice_size, bottom)

	_frost_overlay = StandardMaterial3D.new()
	_frost_overlay.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_frost_overlay.albedo_color = Color(0.8, 0.93, 1.0, 0.0)
	_frost_overlay.roughness = 0.15
	_frost_overlay.emission_enabled = true
	_frost_overlay.emission = Color(0.35, 0.6, 0.85)
	_frost_overlay.emission_energy_multiplier = 0.2

	_build_fire()
	_update_visuals()


func _process(delta : float) -> void:
	if _mannequin == null:
		return
	_time += delta
	_follow_mannequin()

	match state:
		State.FREEZING:
			if _time - _last_frost_time > melt_delay:
				_set_freeze(freeze_amount - delta / melt_time)
		State.BURNING:
			# Panic: never stand still while burning.
			if not _mannequin.is_moving():
				var area : Rect2 = _mannequin.get_wander_area()
				_mannequin.walk_to(randf_range(area.position.x, area.end.x), randf_range(area.position.y, area.end.y))
			var flicker : float = 1.0 + 0.3 * _noise.get_noise_1d(_time * 10.0)
			_fire_light.light_energy = 2.0 * flicker


func is_burning() -> bool:
	return state == State.BURNING


func is_frozen() -> bool:
	return state == State.FROZEN


# ---- Hits -------------------------------------------------------------------

## Connected to the Mannequin's Hurtbox.hit_by signal (in mannequin.tscn).
func _on_hurtbox_hit_by(hitbox : Hitbox, _position_hit : Vector3) -> void:
	if not _is_new_hit(hitbox):
		return
	match hitbox.damage_type:
		Globals.ELEMENTS.FIRE:
			_on_fire_hit(hitbox)
		Globals.ELEMENTS.ICE:
			_on_ice_hit(hitbox)


func _on_fire_hit(hitbox : Hitbox) -> void:
	var is_death_ball : bool = hitbox.scene_file_path == DEATH_BALL_SCENE
	if state == State.FROZEN or state == State.FREEZING:
		if is_death_ball:
			thaw(true)
		elif state == State.FREEZING:
			# Small fire melts partial ice a bit, but can't free him from the block.
			_set_freeze(freeze_amount - fire_melt_per_hit)
		return
	if state == State.NORMAL and is_death_ball and _death_ball_charge(hitbox.power) >= ignite_charge:
		ignite()


func _on_ice_hit(hitbox : Hitbox) -> void:
	if state == State.BURNING:
		extinguish()
		return
	if state == State.FROZEN:
		return
	_last_frost_time = _time
	_set_freeze(freeze_amount + freeze_per_power * hitbox.power)


## A hitbox (e.g. a frost puff) touching several of his collision shapes at
## once only counts once.
func _is_new_hit(hitbox : Hitbox) -> bool:
	var id : int = hitbox.get_instance_id()
	for old_id in _recent_hits.keys():
		if _time - _recent_hits[old_id] > SAME_HIT_TIME:
			_recent_hits.erase(old_id)
	if _recent_hits.has(id):
		return false
	_recent_hits[id] = _time
	return true


## 0 for the smallest death ball, 1 for a full one, from its power.
func _death_ball_charge(power : float) -> float:
	var powers := DEFAULT_DEATH_BALL_POWER
	var death_ball := get_tree().get_first_node_in_group(&"death_balls")
	if death_ball and "finger_min_power" in death_ball:
		powers = Vector2(death_ball.finger_min_power, death_ball.finger_max_power)
	return clampf(inverse_lerp(powers.x, powers.y, power), 0.0, 1.0)


# ---- Fire -------------------------------------------------------------------

func ignite() -> void:
	if state == State.BURNING:
		return
	state = State.BURNING
	_mannequin.speed_scale = panic_speed_scale
	var frame := Transform3D(global_basis, global_transform * _body_bounds.get_center())
	var extents := _body_bounds.size * 0.5
	var blast := FireFX.burst(get_tree().current_scene, frame, 80, 0.7, 0.3, 0.5, 1.5, 180.0,
			Vector3(0.0, 2.0, 0.0), 2.0, FireFX.flame_ramp(), true, extents)
	FireFX.flash(blast, 4.0, 5.0, 0.6)
	print("Maurice is on fire!")
	_update_visuals()
	ignited.emit()


func extinguish() -> void:
	if state != State.BURNING:
		return
	state = State.NORMAL
	_mannequin.speed_scale = 1.0
	# Puff of steam.
	var frame := Transform3D(global_basis, global_transform * _body_bounds.get_center())
	FireFX.burst(get_tree().current_scene, frame, 30, 1.8, 0.5, 0.2, 0.6, 60.0,
			Vector3(0.0, 0.6, 0.0), 1.0, FireFX.smoke_ramp(), false, _body_bounds.size * 0.4)
	print("Maurice's fire is out")
	_update_visuals()
	extinguished.emit()


func _build_fire() -> void:
	var center := _body_bounds.get_center()
	var extents := _body_bounds.size * Vector3(0.35, 0.45, 0.35)

	# Flames all over the body. World space: they trail behind when he runs.
	_flames = CPUParticles3D.new()
	_flames.amount = 90
	_flames.lifetime = 0.6
	_flames.local_coords = false
	_flames.mesh = FireFX.particle_mesh(0.3)
	_flames.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_flames.emission_box_extents = extents
	_flames.direction = Vector3.UP
	_flames.spread = 25.0
	_flames.initial_velocity_min = 0.1
	_flames.initial_velocity_max = 0.4
	_flames.gravity = Vector3(0.0, 1.5, 0.0)
	_flames.scale_amount_curve = FireFX.curve([ Vector2(0.0, 0.5), Vector2(0.25, 1.0), Vector2(1.0, 0.1) ])
	_flames.color_ramp = FireFX.flame_ramp()
	_flames.emitting = false
	add_child(_flames)
	_flames.position = center

	_embers = CPUParticles3D.new()
	_embers.amount = 30
	_embers.lifetime = 1.2
	_embers.local_coords = false
	_embers.mesh = FireFX.particle_mesh(0.03)
	_embers.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_embers.emission_box_extents = extents
	_embers.direction = Vector3.UP
	_embers.spread = 60.0
	_embers.initial_velocity_min = 0.3
	_embers.initial_velocity_max = 1.0
	_embers.gravity = Vector3(0.0, 0.8, 0.0)
	_embers.color_ramp = FireFX.ember_ramp()
	_embers.emitting = false
	add_child(_embers)
	_embers.position = center

	_smoke = CPUParticles3D.new()
	_smoke.amount = 20
	_smoke.lifetime = 2.0
	_smoke.local_coords = false
	_smoke.mesh = FireFX.particle_mesh(0.5, false)
	_smoke.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_smoke.emission_box_extents = extents * Vector3(1.0, 0.3, 1.0)
	_smoke.direction = Vector3.UP
	_smoke.spread = 20.0
	_smoke.initial_velocity_min = 0.2
	_smoke.initial_velocity_max = 0.5
	_smoke.gravity = Vector3(0.0, 0.4, 0.0)
	_smoke.scale_amount_curve = FireFX.curve([ Vector2(0.0, 0.5), Vector2(1.0, 1.6) ])
	_smoke.color_ramp = FireFX.smoke_ramp()
	_smoke.emitting = false
	add_child(_smoke)
	_smoke.position = center + Vector3(0.0, _body_bounds.size.y * 0.45, 0.0)

	_fire_light = OmniLight3D.new()
	_fire_light.light_color = Color(1.0, 0.55, 0.2)
	_fire_light.omni_range = 5.0
	_fire_light.light_energy = 0.0
	_fire_light.visible = false
	add_child(_fire_light)
	_fire_light.position = center


# ---- Ice --------------------------------------------------------------------

## Breaks him free. shatter = true: the ice explodes (death ball).
func thaw(shatter : bool = false) -> void:
	if freeze_amount <= 0.0 and state != State.FROZEN:
		return
	var was_frozen : bool = state == State.FROZEN
	if shatter:
		_ice_block.shatter()
	freeze_amount = 0.0
	state = State.NORMAL
	_mannequin.set_frozen(false)
	_mannequin.speed_scale = 1.0
	_update_visuals()
	freeze_changed.emit(freeze_amount)
	if was_frozen:
		print("Maurice is free!")
		thawed.emit()


func _set_freeze(amount : float) -> void:
	freeze_amount = clampf(amount, 0.0, 1.0)
	if freeze_amount >= 1.0:
		_freeze_completely()
	elif freeze_amount > 0.0:
		state = State.FREEZING
		_mannequin.speed_scale = 1.0 - max_slowdown * freeze_amount
	else:
		state = State.NORMAL
		_mannequin.speed_scale = 1.0
	_update_visuals()
	freeze_changed.emit(freeze_amount)


func _freeze_completely() -> void:
	if state == State.FROZEN:
		return
	state = State.FROZEN
	freeze_amount = 1.0
	_mannequin.set_frozen(true)
	var frame := Transform3D(global_basis, global_transform * _body_bounds.get_center())
	var extents := _body_bounds.size * 0.5
	var crack := FireFX.burst(get_tree().current_scene, frame, 50, 0.6, 0.05, 0.6, 1.8, 180.0,
			Vector3(0.0, -2.0, 0.0), 2.0, FireFX.ice_ramp(), true, extents)
	FireFX.flash(crack, 3.0, 4.0, 0.5, Color(0.6, 0.85, 1.0))
	print("Maurice is frozen solid!")
	frozen.emit()


# ---- Visuals ----------------------------------------------------------------

func _update_visuals() -> void:
	var burning : bool = state == State.BURNING
	_flames.emitting = burning
	_embers.emitting = burning
	_smoke.emitting = burning
	_fire_light.visible = burning

	_ice_block.set_fill(freeze_amount)
	# Frost on his wood, stronger as the ice rises.
	_frost_overlay.albedo_color.a = 0.6 * freeze_amount
	for mesh in _meshes:
		mesh.material_overlay = _frost_overlay if freeze_amount > 0.0 else null


func _follow_mannequin() -> void:
	global_transform = Transform3D(Basis(Vector3.UP, _mannequin.global_rotation.y), _mannequin.global_position)


## Finds Maurice's meshes and the box around them, in our space (meters,
## facing like him), to size the ice block and the flames.
func _measure_body() -> void:
	var world_to_ours : Transform3D = global_transform.affine_inverse()
	var bounds := AABB()
	var first : bool = true
	for node in _mannequin.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.mesh == null or is_ancestor_of(mesh_instance):
			continue
		var mesh_bounds : AABB = world_to_ours * mesh_instance.global_transform * mesh_instance.get_aabb()
		if mesh_bounds.size == Vector3.ZERO:
			continue
		_meshes.append(mesh_instance)
		bounds = mesh_bounds if first else bounds.merge(mesh_bounds)
		first = false
	if first:
		bounds = AABB(Vector3(-0.4, 0.0, -0.4), Vector3(0.8, 2.0, 0.8))
	_body_bounds = bounds
