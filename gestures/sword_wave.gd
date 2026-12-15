class_name SwordWave
extends BasicProjectile

## Arc-shaped wave of fire or ice shot by a sword swing, like Link's sword
## beam in Zelda. Shot by SwordStrike, the element comes from the blade.
##
## It's a BasicProjectile (so a Hitbox): it flies straight along `direction`
## at `speed`, disappears after `lifetime`, and everything with a Hurtbox
## reacts to it like to the other attacks, with its element in damage_type
## (FIRE lights the torches, the mannequin takes the hit...).
## free_on_contact is false: the wave goes through what it hits, but it
## breaks on solid bodies (walls, floor...) with a burst of its element.
##
## Scene (gestures/sword_wave.tscn):
##   SwordWave (Area3D, this script)
##   ├── CollisionShape3D  box around the arc
##   ├── Crescent          MeshInstance3D, its mesh is built here
##   ├── Trail             CPUParticles3D, flames or frost emitted along the arc
##   └── Light             OmniLight3D, lights the walls as it flies by
##
## Local space: the wave flies along -Z. The arc lies in the XZ plane: it
## spans X and its middle bulges forward (-Z), like a crescent.
## SwordStrike orients it: X = the swing direction (horizontal swing ->
## horizontal arc, vertical swing -> vertical arc), -Z = where the blade points.
##
## The element must be set (damage_type) before adding the wave to the tree.

@export_group("Arc shape")
## Radius of the arc's circle (meters).
@export var arc_radius : float = 0.5
## Half of the arc's opening angle (degrees). 45 -> about 0.7 m from tip to tip.
@export_range(10.0, 85.0) var arc_half_angle : float = 45.0
## Thickness of the crescent in its middle (it tapers to 0 at the tips).
@export var arc_width : float = 0.12
## Height of the glowing band along the front edge, so the wave is still
## visible when you look at it edge-on (from behind, when you shoot it).
@export var band_height : float = 0.08
@export var arc_segments : int = 24

@export_group("Animation")
## Time for the wave to grow to its full size after being shot.
@export var grow_time : float = 0.15
## The wave fades out during the last fade_time seconds of its lifetime.
@export var fade_time : float = 0.25
## Bodies touched during this time after the shot are ignored (the sword, the
## hand...). The sword itself (`source`) is always ignored.
@export var spawn_grace : float = 0.1

## The sword that shot this wave.
var source : Node = null

var _age : float = 0.0
var _dying : bool = false
var _material : StandardMaterial3D
var _light_energy : float = 1.5
var _noise := FastNoiseLite.new()

@onready var _crescent : MeshInstance3D = $Crescent
@onready var _trail : CPUParticles3D = $Trail
@onready var _light : OmniLight3D = $Light


func _ready() -> void:
	super()   # BasicProjectile: lifetime timer
	_noise.seed = randi()
	_noise.frequency = 1.0
	body_entered.connect(_on_body_entered)

	var is_ice : bool = damage_type == Globals.ELEMENTS.ICE
	var core : Color = Color(0.55, 0.85, 1.0) if is_ice else Color(1.0, 0.6, 0.2)

	_material = StandardMaterial3D.new()
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_material.vertex_color_use_as_albedo = true
	_crescent.mesh = _build_crescent(core)
	_crescent.material_override = _material
	_crescent.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_crescent.scale = Vector3.ONE * 0.4

	# Trail: particles born on the front edge of the arc, left behind in the
	# world as the wave flies (local_coords = false in the scene).
	_trail.emission_shape = CPUParticles3D.EMISSION_SHAPE_POINTS
	_trail.emission_points = _arc_points(arc_radius - arc_width * 0.3, 16)
	if is_ice:
		_trail.mesh = FireFX.particle_mesh(0.04)
		_trail.color_ramp = FireFX.ice_ramp()
		_trail.gravity = Vector3(0.0, -0.6, 0.0)
	else:
		_trail.mesh = FireFX.particle_mesh(0.07)
		_trail.color_ramp = FireFX.flame_ramp()
		_trail.gravity = Vector3(0.0, 0.8, 0.0)
	_trail.scale_amount_curve = FireFX.curve([ Vector2(0.0, 0.6), Vector2(0.25, 1.0), Vector2(1.0, 0.1) ])
	# Started once SwordStrike has put the wave in place (end of this frame),
	# otherwise the first particles would appear at the world origin.
	_trail.set_deferred("emitting", true)

	_light.light_color = Color(0.5, 0.8, 1.0) if is_ice else Color(1.0, 0.5, 0.15)
	_light_energy = _light.light_energy


func _physics_process(delta : float) -> void:
	if not _dying:
		super(delta)   # BasicProjectile: move along direction


func _process(delta : float) -> void:
	_age += delta
	if _dying:
		return

	# Grows quickly to full size, then fades out at the end of its life.
	var grow : float = clampf(_age / grow_time, 0.0, 1.0)
	_crescent.scale = Vector3.ONE * lerpf(0.4, 1.0, 1.0 - pow(1.0 - grow, 3.0))
	var fade : float = clampf((lifetime - _age) / fade_time, 0.0, 1.0)
	_material.albedo_color.a = fade
	var flicker : float = 1.0 + 0.25 * _noise.get_noise_1d(_age * 12.0)
	_light.light_energy = _light_energy * fade * flicker
	if fade < 1.0:
		_trail.emitting = false


## Breaks on solid things: walls, floor, the mannequin's body...
func _on_body_entered(body : Node3D) -> void:
	if _dying or _age < spawn_grace:
		return
	if source and (body == source or source.is_ancestor_of(body)):
		return
	_dissipate()


func _dissipate() -> void:
	_dying = true
	_trail.emitting = false
	var ramp : Gradient = FireFX.ice_ramp() if damage_type == Globals.ELEMENTS.ICE else FireFX.flame_ramp()
	var gravity := Vector3(0.0, -2.0, 0.0) if damage_type == Globals.ELEMENTS.ICE else Vector3(0.0, 1.0, 0.0)
	var arc_box := Vector3(arc_radius * sin(deg_to_rad(arc_half_angle)), 0.05, 0.05)
	var splash := FireFX.burst(get_tree().current_scene, Transform3D(global_basis, global_position),
			50, 0.5, 0.06, 0.4, 1.4, 180.0, gravity, 3.0, ramp, true, arc_box)
	FireFX.flash(splash, 2.5, 2.5, 0.4, _light.light_color)
	# Quick fade, still a hitbox meanwhile (a torch right on the wall still
	# gets hit), then gone.
	var tween := create_tween()
	tween.set_parallel()
	tween.tween_property(_material, "albedo_color:a", 0.0, 0.12)
	tween.tween_property(_light, "light_energy", 0.0, 0.12)
	tween.chain().tween_callback(queue_free)


# ---- Crescent mesh ----------------------------------------------------------

## Point of the arc's circle at an angle (radians, 0 = middle) and a distance
## from the circle's centre. The centre is placed so the arc's middle is at
## z = -sagitta / 2 and its tips at z = +sagitta / 2 (the wave's origin is in
## the middle of its shape).
func _arc_point(angle : float, distance : float) -> Vector3:
	var half : float = deg_to_rad(arc_half_angle)
	var sagitta : float = arc_radius * (1.0 - cos(half))
	var centre_z : float = arc_radius - sagitta * 0.5
	return Vector3(distance * sin(angle), 0.0, centre_z - distance * cos(angle))


func _arc_points(distance : float, count : int) -> PackedVector3Array:
	var half : float = deg_to_rad(arc_half_angle)
	var points := PackedVector3Array()
	for i in count:
		points.append(_arc_point(lerpf(-half * 0.9, half * 0.9, float(i) / (count - 1)), distance))
	return points


## Crescent: a flat ribbon (bright on its front edge, fading toward the back)
## plus a thin vertical band along the front edge. Vertex colours carry the
## glow; the material is additive.
func _build_crescent(core : Color) -> ArrayMesh:
	var half : float = deg_to_rad(arc_half_angle)
	var hot : Color = core.lerp(Color.WHITE, 0.6)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	for i in arc_segments:
		var a0 : float = lerpf(-half, half, float(i) / arc_segments)
		var a1 : float = lerpf(-half, half, float(i + 1) / arc_segments)
		var f0 : float = _taper(a0 / half)
		var f1 : float = _taper(a1 / half)

		# Flat ribbon (XZ plane): front edge -> back edge.
		var front0 := _arc_point(a0, arc_radius)
		var front1 := _arc_point(a1, arc_radius)
		var back0 := _arc_point(a0, arc_radius - arc_width * f0)
		var back1 := _arc_point(a1, arc_radius - arc_width * f1)
		var c_front0 := Color(hot, f0)
		var c_front1 := Color(hot, f1)
		var c_back := Color(core, 0.0)
		_quad(st, front0, front1, back1, back0, c_front0, c_front1, c_back, c_back)

		# Vertical band on the front edge: transparent top and bottom, bright
		# in the middle.
		var up0 := Vector3.UP * band_height * 0.5 * f0
		var up1 := Vector3.UP * band_height * 0.5 * f1
		var c_mid0 := Color(core, 0.8 * f0)
		var c_mid1 := Color(core, 0.8 * f1)
		var c_edge := Color(core, 0.0)
		_quad(st, front0 + up0, front1 + up1, front1, front0, c_edge, c_edge, c_mid1, c_mid0)
		_quad(st, front0, front1, front1 - up1, front0 - up0, c_mid0, c_mid1, c_edge, c_edge)

	return st.commit()


## 1 in the middle of the arc, 0 at the tips.
func _taper(t : float) -> float:
	return pow(maxf(1.0 - t * t, 0.0), 0.6)


func _quad(st : SurfaceTool, a : Vector3, b : Vector3, c : Vector3, d : Vector3,
		ca : Color, cb : Color, cc : Color, cd : Color) -> void:
	for v in [ [a, ca], [b, cb], [c, cc], [a, ca], [c, cc], [d, cd] ]:
		st.set_color(v[1])
		st.add_vertex(v[0])
