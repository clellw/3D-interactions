extends Node3D
## Pilier de roche qui jaillit du sol. Godot 4.x — tout est généré par code.
##
## 1) Au départ, une marque lumineuse au sol indique l'emplacement.
## 2) Quand `launch` passe à true, la marque s'emballe (windup), puis le pilier jaillit.
## 3) Après `lifetime` secondes, le pilier s'enfonce et la marque revient (relançable).
##
## Depuis un autre script :   $RockPillar.launch = true

signal erupted
signal retracted

@export var launch := false:
	set(value):
		launch = value
		if value and is_node_ready():
			_start()

@export_group("Pilier")
@export var pillar_height := 5.0
@export var pillar_radius := 0.9
@export var segment_count := 6
@export var windup_time := 0.8       # délai entre le lancement et la sortie du pilier
@export var rise_time := 0.35        # durée de la sortie (très rapide)
@export var lifetime := 4.0          # temps passé dehors ; 0 = reste en permanence
@export var sink_time := 1.2         # durée de la rentrée dans le sol
@export var seed_value := 0          # 0 = aléatoire à chaque lancement du jeu
@export var rock_color := Color(0.36, 0.32, 0.29)

@export_group("Marque au sol")
@export var marker_radius := 1.8
@export var marker_color := Color(1.0, 0.45, 0.1)

@export_group("Effets")
@export var camera_shake := 0.12     # amplitude du tremblement de caméra (0 = aucun)
@export var debug_key := true        # Espace / Entrée pour tester le sort

enum State { IDLE, WINDUP, RISING, UP, SINKING }

const ROCK_SHADER := """
shader_type spatial;
render_mode cull_back;

uniform vec3 base_color : source_color = vec3(0.36, 0.32, 0.29);
uniform float displace = 0.35;
uniform float seed = 0.0;
varying vec3 lp;

float hash(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.x + p.y) * p.z);
}

float vnoise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(mix(hash(i), hash(i + vec3(1,0,0)), f.x),
			mix(hash(i + vec3(0,1,0)), hash(i + vec3(1,1,0)), f.x), f.y),
		mix(mix(hash(i + vec3(0,0,1)), hash(i + vec3(1,0,1)), f.x),
			mix(hash(i + vec3(0,1,1)), hash(i + vec3(1,1,1)), f.x), f.y),
		f.z);
}

void vertex() {
	vec3 d = normalize(VERTEX + vec3(0.0001));
	float n = vnoise(VERTEX * 3.0 + seed) - 0.5;
	VERTEX += d * n * displace;
	lp = VERTEX + seed;
}

void fragment() {
	float n = vnoise(lp * 5.0);
	float n2 = vnoise(lp * 14.0);
	ALBEDO = base_color * (0.55 + 0.7 * n) * (0.85 + 0.3 * n2);
	ROUGHNESS = 0.95;
	// Normale « à facettes » pour un rendu de roche taillée
	NORMAL = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
}
"""

const MARKER_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never;

uniform vec4 color : source_color = vec4(1.0, 0.45, 0.1, 1.0);
uniform float intensity = 1.0;
uniform float pulse_speed = 2.0;
uniform float spin_speed = 0.3;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float a = atan(p.y, p.x) + TIME * spin_speed;
	float pulse = 0.65 + 0.35 * sin(TIME * pulse_speed);

	float ring_outer = smoothstep(0.035, 0.0, abs(r - 0.93));
	float ring_dashed = smoothstep(0.025, 0.0, abs(r - 0.74))
		* step(0.5, fract(a * 12.0 / 6.28318));
	float rays = smoothstep(0.05, 0.0, abs(sin(a * 3.0)))
		* smoothstep(0.7, 0.2, r) * step(0.12, r);
	float fill = smoothstep(0.75, 0.0, r) * 0.22;

	float total = (ring_outer + ring_dashed * 0.8 + rays * 0.7 + fill) * pulse;
	total *= step(r, 1.0);
	ALBEDO = color.rgb * total * intensity;
}
"""

var _state := State.IDLE
var _rng := RandomNumberGenerator.new()

var _pillar: Node3D
var _marker: MeshInstance3D
var _marker_mat: ShaderMaterial
var _light: OmniLight3D
var _debris: CPUParticles3D
var _dust: CPUParticles3D
var _rubble: Array[MeshInstance3D] = []
var _rubble_scale: Array[Vector3] = []
var _rock_shader: Shader
var _shake := 0.0


func _ready() -> void:
	if seed_value == 0:
		_rng.randomize()
	else:
		_rng.seed = seed_value

	_rock_shader = Shader.new()
	_rock_shader.code = ROCK_SHADER

	_build_marker()
	_build_pillar()
	_build_rubble()
	_build_particles()

	_light = OmniLight3D.new()
	_light.light_color = marker_color
	_light.omni_range = 8.0
	_light.position = Vector3(0, 1.2, 0)
	_light.light_energy = 0.6
	add_child(_light)

	if launch:
		_start()


func _unhandled_input(event: InputEvent) -> void:
	if debug_key and event.is_action_pressed("ui_accept"):
		launch = true


func _process(delta: float) -> void:
	if _shake > 0.0:
		var cam := get_viewport().get_camera_3d()
		_shake = move_toward(_shake, 0.0, delta * maxf(camera_shake, 0.01) * 2.5)
		if cam:
			if _shake > 0.0:
				cam.h_offset = _rng.randf_range(-1.0, 1.0) * _shake
				cam.v_offset = _rng.randf_range(-1.0, 1.0) * _shake
			else:
				cam.h_offset = 0.0
				cam.v_offset = 0.0
		


# ───────────────────────────── Séquence ─────────────────────────────

func _start() -> void:
	if _state != State.IDLE:
		launch = false
		return
	launch = false   # la valeur est « consommée » : on peut la remettre à true plus tard

	# 1) Windup : la marque s'emballe
	_state = State.WINDUP
	var tw := create_tween()
	tw.tween_method(_set_warning, 0.0, 1.0, windup_time)
	await tw.finished

	# 2) Éruption
	_state = State.RISING
	_set_marker(8.0, 20.0, 3.0)
	_light.light_energy = 8.0

	var depth := pillar_height * 1.3
	_pillar.position.y = -depth
	_pillar.visible = true
	for i in _rubble.size():
		_rubble[i].visible = true
		_rubble[i].scale = Vector3.ONE * 0.001
		var pop := create_tween()
		pop.tween_property(_rubble[i], "scale", _rubble_scale[i], 0.3) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

	_debris.restart()
	_dust.restart()
	_shake = camera_shake

	var rise := create_tween().set_parallel(true)
	rise.tween_property(_pillar, "position:y", 0.0, rise_time) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	rise.tween_method(_fade_marker, 1.0, 0.0, 1.0)
	rise.tween_property(_light, "light_energy", 0.0, 0.9)
	await rise.finished

	_state = State.UP
	erupted.emit()

	# 3) Rentrée (optionnelle)
	if lifetime <= 0.0:
		return
	await get_tree().create_timer(lifetime).timeout

	_state = State.SINKING
	var sink := create_tween()
	sink.tween_property(_pillar, "position:y", -depth, sink_time) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	await sink.finished

	_pillar.visible = false
	for r in _rubble:
		r.visible = false
	_set_marker(1.0, 2.0, 0.3)
	_light.light_energy = 0.6
	_state = State.IDLE
	retracted.emit()


# ───────────────────────────── Marque ─────────────────────────────

func _build_marker() -> void:
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE * marker_radius * 2.4

	var shader := Shader.new()
	shader.code = MARKER_SHADER
	_marker_mat = ShaderMaterial.new()
	_marker_mat.shader = shader
	_marker_mat.set_shader_parameter("color", marker_color)

	_marker = MeshInstance3D.new()
	_marker.mesh = plane
	_marker.material_override = _marker_mat
	_marker.position.y = 0.03
	_marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_marker)
	_set_marker(1.0, 2.0, 0.3)


func _set_marker(intensity: float, pulse: float, spin: float) -> void:
	_marker_mat.set_shader_parameter("intensity", intensity)
	_marker_mat.set_shader_parameter("pulse_speed", pulse)
	_marker_mat.set_shader_parameter("spin_speed", spin)


func _set_warning(t: float) -> void:
	_set_marker(lerpf(1.0, 3.0, t), lerpf(2.0, 20.0, t), lerpf(0.3, 3.0, t))
	_light.light_energy = lerpf(0.6, 2.5, t)


func _fade_marker(t: float) -> void:
	# t : 1 → 0 ; l'intensité retombe à 0 après le flash
	_marker_mat.set_shader_parameter("intensity", 8.0 * t * t)


# ───────────────────────────── Pilier ─────────────────────────────

func _rock_material(seed_offset: float, tint: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = _rock_shader
	m.set_shader_parameter("base_color", Vector3(rock_color.r, rock_color.g, rock_color.b) * tint)
	m.set_shader_parameter("seed", seed_offset)
	return m


func _build_pillar() -> void:
	_pillar = Node3D.new()
	_pillar.visible = false
	add_child(_pillar)

	var h := pillar_height / segment_count
	for i in segment_count:
		var t := float(i) / maxf(segment_count - 1, 1)
		var r := lerpf(pillar_radius, pillar_radius * 0.55, t)
		var is_top := i == segment_count - 1

		var cyl := CylinderMesh.new()
		cyl.bottom_radius = r
		cyl.top_radius = r * (0.15 if is_top else 0.85)
		cyl.height = h * (1.9 if is_top else 1.35)
		cyl.radial_segments = 7
		cyl.rings = 3

		var seg := MeshInstance3D.new()
		seg.mesh = cyl
		seg.material_override = _rock_material(_rng.randf_range(0.0, 50.0), _rng.randf_range(0.85, 1.15))
		seg.position = Vector3(
			_rng.randf_range(-0.12, 0.12) * pillar_radius,
			i * h + cyl.height * 0.5 - h * 0.15,
			_rng.randf_range(-0.12, 0.12) * pillar_radius)
		seg.rotation = Vector3(
			_rng.randf_range(-0.1, 0.1),
			_rng.randf_range(0.0, TAU),
			_rng.randf_range(-0.1, 0.1))
		_pillar.add_child(seg)


func _build_rubble() -> void:
	for i in 7:
		var sphere := SphereMesh.new()
		sphere.radius = 0.28
		sphere.height = 0.45
		sphere.radial_segments = 6
		sphere.rings = 4

		var rock := MeshInstance3D.new()
		rock.mesh = sphere
		rock.material_override = _rock_material(_rng.randf_range(0.0, 50.0), _rng.randf_range(0.8, 1.1))
		var ang := TAU * float(i) / 7.0 + _rng.randf_range(-0.3, 0.3)
		var dist := pillar_radius * _rng.randf_range(1.2, 1.9)
		rock.position = Vector3(cos(ang) * dist, 0.05, sin(ang) * dist)
		rock.rotation.y = _rng.randf_range(0.0, TAU)
		var s := _rng.randf_range(0.6, 1.5)
		var rest := Vector3(s, s * _rng.randf_range(0.6, 1.0), s)
		rock.visible = false
		add_child(rock)
		_rubble.append(rock)
		_rubble_scale.append(rest)


# ───────────────────────────── Particules ─────────────────────────────

func _build_particles() -> void:
	# Éclats de roche
	var box := BoxMesh.new()
	box.size = Vector3.ONE * 0.18
	var debris_mat := StandardMaterial3D.new()
	debris_mat.albedo_color = rock_color
	debris_mat.roughness = 1.0
	box.material = debris_mat

	_debris = CPUParticles3D.new()
	_debris.mesh = box
	_debris.emitting = false
	_debris.one_shot = true
	_debris.amount = 40
	_debris.lifetime = 1.4
	_debris.explosiveness = 1.0
	_debris.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	_debris.emission_sphere_radius = pillar_radius * 0.8
	_debris.direction = Vector3.UP
	_debris.spread = 35.0
	_debris.initial_velocity_min = 4.0
	_debris.initial_velocity_max = 9.0
	_debris.gravity = Vector3(0, -18, 0)
	_debris.angular_velocity_min = 100.0
	_debris.angular_velocity_max = 400.0
	_debris.scale_amount_min = 0.5
	_debris.scale_amount_max = 1.6
	_debris.position.y = 0.1
	add_child(_debris)

	# Nuage de poussière
	var puff := SphereMesh.new()
	puff.radius = 0.5
	puff.height = 1.0
	puff.radial_segments = 8
	puff.rings = 4
	var dust_mat := StandardMaterial3D.new()
	dust_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dust_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dust_mat.vertex_color_use_as_albedo = true
	puff.material = dust_mat

	var grad := Gradient.new()
	grad.set_color(0, Color(0.55, 0.5, 0.45, 0.55))
	grad.set_color(1, Color(0.55, 0.5, 0.45, 0.0))
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 0.4))
	curve.add_point(Vector2(1.0, 1.8))

	_dust = CPUParticles3D.new()
	_dust.mesh = puff
	_dust.emitting = false
	_dust.one_shot = true
	_dust.amount = 18
	_dust.lifetime = 1.6
	_dust.explosiveness = 0.9
	_dust.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	_dust.emission_sphere_radius = pillar_radius * 1.2
	_dust.direction = Vector3.UP
	_dust.spread = 80.0
	_dust.initial_velocity_min = 1.0
	_dust.initial_velocity_max = 3.0
	_dust.gravity = Vector3(0, 0.3, 0)
	_dust.color_ramp = grad
	_dust.scale_amount_curve = curve
	_dust.position.y = 0.2
	add_child(_dust)


func _on_pillar_demo_both_hands_raised() -> void:
	if(visible):
		launch = true;
