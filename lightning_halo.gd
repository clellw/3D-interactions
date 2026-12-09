extends Node3D
## Halo horizontal composé d'éclairs : il grandit, puis s'estompe.
## Godot 4.x — tout est généré par code (rubans orientés vers la caméra, additifs).

@export_group("Animation")
@export var duration := 3.0              # durée d'une expansion (s)
@export var pause_between := 0.8         # pause avant de relancer (s)
@export var loop := false
@export var start_radius := 0.3
@export var end_radius := 10.0

@export_group("Éclairs")
@export var bolt_count := 40             # nombre d'arcs formant l'anneau
@export var segments_per_bolt := 10
@export var jitter := 0.35               # amplitude du zigzag (relative au rayon)
@export var vertical_jitter := 0.6       # dispersion verticale (halo légèrement épais)
@export var thickness := 0.07
@export var branch_chance := 0.3
@export var flicker_rate := 28.0         # régénération des éclairs / seconde

@export_group("Look")
@export var color := Color(0.45, 0.7, 1.0)
@export var core_color := Color(1.0, 1.0, 1.0)
@export var intensity := 3.0             # >1 pour déclencher le glow HDR

var _mesh := ImmediateMesh.new()
var _material := StandardMaterial3D.new()
var _light := OmniLight3D.new()
var _time := 3.0
var _flicker_acc := 0.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()

	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_material.vertex_color_use_as_albedo = true
	_material.no_depth_test = false

	var mi := MeshInstance3D.new()
	mi.mesh = _mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 100.0
	add_child(mi)

	_light.light_color = color
	_light.omni_range = end_radius * 1.5
	_light.light_energy = 0.0
	add_child(_light)

	_rebuild(0.0)


func _process(delta: float) -> void:
	_time += delta
	var total := duration + pause_between
	if _time >= total:
		if loop:
			_time = fposmod(_time, total)
		else:
			_time = total

	var p: float = clamp(_time / duration, 0.0, 1.0)
	var radius_t := 1.0 - pow(1.0 - p, 2.0)               # démarre vite, ralentit
	var radius: float = lerp(start_radius, end_radius, radius_t)
	var fade_in := smoothstep(0.0, 0.06, p)
	var fade_out := 1.0 - smoothstep(0.55, 1.0, p)
	var alpha := fade_in * fade_out

	_light.light_energy = alpha * 2.0
	_light.position.y = 0.5

	_flicker_acc += delta
	if _flicker_acc >= 1.0 / flicker_rate:
		_flicker_acc = 0.0
		_rebuild_with(radius, alpha, p)


func _rebuild(p: float) -> void:
	_rebuild_with(start_radius, 0.0, p)


func _rebuild_with(radius: float, alpha: float, p: float) -> void:
	_mesh.clear_surfaces()
	if alpha <= 0.001:
		return

	var cam := get_viewport().get_camera_3d()
	var cam_pos := Vector3(0, 10, 10)
	if cam:
		cam_pos = to_local(cam.global_position)

	# L'épaisseur grandit un peu avec le rayon, pour rester lisible de loin.
	var w := thickness * (1.0 + radius * 0.15)
	var jit := jitter * (0.4 + radius * 0.12)
	var vjit := vertical_jitter * (0.3 + radius * 0.05)

	_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES, _material)

	for i in bolt_count:
		var a0 := TAU * float(i) / bolt_count
		var a1 := TAU * float(i + 1) / bolt_count

		var pts: Array[Vector3] = []
		for s in range(segments_per_bolt + 1):
			var u := float(s) / segments_per_bolt
			var ang: float = lerp(a0, a1, u)
			var dir := Vector3(cos(ang), 0.0, sin(ang))
			var env := sin(u * PI)       # 0 aux extrémités : les arcs se raccordent
			var off := dir * _rng.randf_range(-1.0, 1.0) * jit * env
			off.y = _rng.randf_range(-1.0, 1.0) * vjit * env
			pts.append(dir * radius + off)

		# Corps de l'éclair : halo coloré large + cœur blanc fin.
		for s in range(pts.size() - 1):
			_add_ribbon(pts[s], pts[s + 1], w * 2.2, w * 2.2,
				Color(color.r * intensity * 0.5, color.g * intensity * 0.5, color.b * intensity * 0.5, alpha * 0.5), cam_pos)
			_add_ribbon(pts[s], pts[s + 1], w * 0.7, w * 0.7,
				Color(core_color.r * intensity, core_color.g * intensity, core_color.b * intensity, alpha), cam_pos)

		# Ramifications : petits éclairs qui partent vers l'extérieur.
		if _rng.randf() < branch_chance:
			var start_idx := _rng.randi_range(2, pts.size() - 3)
			var pos := pts[start_idx]
			var outward := Vector3(pos.x, 0.0, pos.z).normalized()
			var branch_dir := (outward + Vector3(_rng.randf_range(-0.6, 0.6),
				_rng.randf_range(-0.5, 0.5), _rng.randf_range(-0.6, 0.6))).normalized()
			var blen := radius * 0.12 + 0.3
			var steps := 4
			for k in steps:
				var nxt := pos + branch_dir * (blen / steps) + Vector3(
					_rng.randf_range(-1, 1), _rng.randf_range(-1, 1), _rng.randf_range(-1, 1)) * jit * 0.25
				var f0 := 1.0 - float(k) / steps
				var f1 := 1.0 - float(k + 1) / steps
				_add_ribbon(pos, nxt, w * 0.6 * f0, w * 0.6 * f1,
					Color(color.r * intensity, color.g * intensity, color.b * intensity, alpha * f0), cam_pos)
				pos = nxt

	_mesh.surface_end()


func _add_ribbon(a: Vector3, b: Vector3, wa: float, wb: float, col: Color, cam_pos: Vector3) -> void:
	var d := b - a
	var view := cam_pos - (a + b) * 0.5
	var side := d.cross(view)
	if side.length_squared() < 0.000001:
		return
	side = side.normalized() * 0.5

	var a1 := a + side * wa
	var a2 := a - side * wa
	var b1 := b + side * wb
	var b2 := b - side * wb

	for v in [a1, a2, b1, a2, b2, b1]:
		_mesh.surface_set_color(col)
		_mesh.surface_add_vertex(v)
