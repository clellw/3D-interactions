class_name SwordStrike
extends Node3D

## Sword strike: swinging an imbued sword shoots a wave of its element
## (SwordWave), like Link's sword beam in Zelda.
##
## Put this node as a child of the sword (identity transform), next to the
## SwordFire and SwordFrost nodes. Only fire and ice can be on the blade:
## - fire: SwordFire.is_on_fire() (fireball held along the blade, then crushed)
## - ice:  SwordFrost.is_frozen() (frost breath blown along the blade)
##
## How it works:
## - While the sword is held, we follow the blade's tip in the world and
##   compute its speed over a short window (velocity_window), keeping only
##   the part of the motion across the blade (a stab along the blade isn't
##   a swing).
## - A swing starts when that speed goes above swing_start_speed. During the
##   swing we remember the moment of peak speed: the blade's direction and
##   the direction of motion at that moment.
## - The swing ends when the sword stops (speed below swing_release_ratio of
##   the peak, or max_swing_time). If the tip travelled at least
##   min_swing_length, it was a real swing: we shoot a SwordWave from where
##   the blade's tip stopped.
## - Direction: where the blade points at the end of a swing is unreliable
##   (a vertical swing ends pointing at the floor, and hand tracking often
##   loses the hand during fast swings). So the wave flies where you LOOK,
##   kept inside the swing's plane (the plane swept by the blade at its
##   fastest): a vertical swing sends it straight ahead, a horizontal one
##   ahead and level, a diagonal one ahead along the diagonal. Its arc lies
##   in that plane too (horizontal swing -> horizontal arc, vertical ->
##   vertical). Horizontal swing -> horizontal arc, vertical swing
##   -> vertical arc, diagonal -> diagonal.
## - One wave uses the element up: the fire goes out (SwordFire.extinguish()),
##   the ice shatters (SwordFrost.thaw(true)). Imbue the sword again for the
##   next wave.
## - Bonus, while imbued the sword's own Hitbox carries the element
##   (damage_type), so touching a torch with the burning blade lights it.

signal struck(element : Globals.ELEMENTS)

const SWORD_WAVE : PackedScene = preload("res://gestures/sword_wave.tscn")

@export var sword_fire : SwordFire
@export var sword_frost : SwordFrost
## The sword's Hitbox (game/Hitbox.gd): gets the element while imbued.
@export var hitbox : Hitbox

@export_group("Swing detection")
## Speed of the blade's tip (m/s, across the blade) that starts a swing.
@export var swing_start_speed : float = 3.0
## The swing ends (the sword "stops") when the speed drops below this part
## of its peak. Lower = waits for a fuller stop.
@export_range(0.05, 0.95) var swing_release_ratio : float = 0.25
## Minimum distance travelled by the tip during the swing (meters).
@export var min_swing_length : float = 0.3
## A swing longer than this ends by itself (seconds).
@export var max_swing_time : float = 0.6
## Speed is measured over this time window (smooths the hand tracking).
@export var velocity_window : float = 0.04
## Time after a strike before another swing can start (seconds).
@export var cooldown : float = 0.4

@export_group("Wave")
@export var wave_speed : float = 9.0
@export var wave_damage : float = 2.0
@export var wave_power : float = 1.0
## The wave appears this far beyond the blade's tip (meters).
@export var spawn_ahead : float = 0.15

var _samples : Array = []           # [ [time, tip, blade direction], ... ] (world space)
var _swinging : bool = false
var _swing_time : float = 0.0
var _swing_length : float = 0.0
var _peak_speed : float = 0.0
var _peak_blade : Vector3
var _peak_motion : Vector3
var _cooldown_left : float = 0.0

func _ready() -> void:
	add_to_group(&"sword_strikes")


func _physics_process(delta : float) -> void:
	var element : Globals.ELEMENTS = get_element()
	if hitbox and hitbox.damage_type != element:
		hitbox.damage_type = element

	_cooldown_left = max(_cooldown_left - delta, 0.0)

	var sword : Node = get_parent()
	if element == Globals.ELEMENTS.NONE or not sword.is_picked_up():
		_samples.clear()
		_swinging = false
		return

	# Blade in the world.
	var base : Vector3 = sword_fire.global_transform * sword_fire.blade_start
	var tip : Vector3 = sword_fire.global_transform * sword_fire.blade_end
	var blade_direction : Vector3 = (tip - base).normalized()

	var now : float = Time.get_ticks_usec() / 1000000.0
	_samples.append([ now, tip, blade_direction ])
	while _samples.size() > 2 and now - _samples[1][0] >= velocity_window:
		_samples.pop_front()
	var oldest : Array = _samples[0]
	var dt : float = now - oldest[0]
	if dt < velocity_window * 0.5:
		return

	# Tip velocity, without the part along the blade.
	var velocity : Vector3 = (tip - oldest[1]) / dt
	var motion : Vector3 = velocity - blade_direction * velocity.dot(blade_direction)
	var speed : float = motion.length()

	if not _swinging:
		if speed > swing_start_speed and _cooldown_left <= 0.0:
			_swinging = true
			_swing_time = 0.0
			_swing_length = 0.0
			_peak_speed = 0.0
		else:
			return

	_swing_time += delta
	_swing_length += speed * delta
	if speed > _peak_speed:
		_peak_speed = speed
		_peak_blade = blade_direction
		_peak_motion = motion

	if speed < _peak_speed * swing_release_ratio or _swing_time > max_swing_time:
		_swinging = false
		if _swing_length >= min_swing_length:
			_strike(element, tip, blade_direction)


## Where the player looks (headset forward), or the blade if no camera.
func _look_direction() -> Vector3:
	var camera : Camera3D = get_viewport().get_camera_3d()
	if camera:
		return -camera.global_basis.z
	return sword_fire.global_basis * (sword_fire.blade_end - sword_fire.blade_start).normalized()


## FIRE, ICE or NONE: what's on the blade right now.
func get_element() -> Globals.ELEMENTS:
	if sword_fire and sword_fire.is_on_fire():
		return Globals.ELEMENTS.FIRE
	if sword_frost and sword_frost.is_frozen():
		return Globals.ELEMENTS.ICE
	return Globals.ELEMENTS.NONE


## Shoots from where the sword stopped (tip, blade_direction: right now).
func _strike(element : Globals.ELEMENTS, tip : Vector3, blade_direction : Vector3) -> void:
	_cooldown_left = cooldown

	# Swing plane: swept by the blade at the fastest moment of the swing.
	var plane_normal : Vector3 = _peak_blade.cross(_peak_motion.normalized())
	if plane_normal.length() < 0.1:
		plane_normal = blade_direction.cross(Vector3.UP)
	plane_normal = plane_normal.normalized()

	# Wave direction (-Z): where the player looks, flattened into the swing
	# plane. If the plane faces the player (a "wheel" swing in front of you),
	# looking ahead says nothing: use the blade at the peak instead.
	var look : Vector3 = _look_direction()
	var forward : Vector3 = look - plane_normal * look.dot(plane_normal)
	if forward.length() < 0.3:
		forward = _peak_blade - plane_normal * _peak_blade.dot(plane_normal)
	forward = forward.normalized()

	# The arc spans the swing plane, across the direction of flight (X).
	var z : Vector3 = -forward
	var x : Vector3 = forward.cross(plane_normal).normalized()
	var y : Vector3 = z.cross(x)

	var wave : SwordWave = SWORD_WAVE.instantiate()
	wave.damage_type = element
	wave.direction = forward
	wave.speed = wave_speed
	wave.damage = wave_damage
	wave.power = wave_power
	wave.source = get_parent()
	get_tree().current_scene.add_child(wave)
	wave.global_transform = Transform3D(Basis(x, y, z), tip + forward * spawn_ahead)

	# One wave uses the element up.
	if element == Globals.ELEMENTS.FIRE:
		sword_fire.extinguish()
	else:
		sword_frost.thaw(true)
	if hitbox:
		hitbox.damage_type = Globals.ELEMENTS.NONE

	print("Sword strike! ", Globals.ELEMENTS.keys()[element])
	struck.emit(element)
