
extends Node3D

## A flickering lightning bolt between two points, made of thin cylinders.
##
## Optimized: the cylinders (and their mesh and material) are created once.
## Every update_rate seconds the bolt gets a new random zigzag, and the
## existing cylinders are just moved. Nothing runs while the bolt is hidden.
## (Before, every update deleted and re-created all the cylinders with a new
## mesh and material, many times per second and even while hidden: a big
## cause of lag.)

@export var start_point := Vector3.ZERO
@export var end_point := Vector3(0, 0, -2)
@export var segments := 7
@export var jitter := 0.09
@export var thickness := 0.003
@export var update_rate := 0.04

@export var material_color: Color

var timer := 0.0
var arc_root: Node3D

var _pieces: Array[MeshInstance3D] = []
var _offsets: Array[Vector3] = []   # random zigzag of each point (local space)


func _ready():
	randomize()

	arc_root = Node3D.new()
	add_child(arc_root)

	# One mesh and one material shared by all the pieces of the bolt.
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = thickness
	cylinder.bottom_radius = thickness
	cylinder.height = 1.0           # scaled to each piece's length
	cylinder.radial_segments = 5
	cylinder.rings = 1

	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = material_color
	material.emission_enabled = true
	material.emission = Color(0.102, 0.31, 1.0, 1.0)
	material.emission_energy_multiplier = 5.0

	for i in range(segments):
		var mesh_instance := MeshInstance3D.new()
		mesh_instance.mesh = cylinder
		mesh_instance.material_override = material
		mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		arc_root.add_child(mesh_instance)
		_pieces.append(mesh_instance)

	_offsets.resize(segments + 1)
	generate_arc()


func _process(delta):
	if not is_visible_in_tree():
		return
	timer += delta

	if timer >= update_rate:
		timer = 0.0
		generate_arc()


## New random zigzag, then place the pieces.
func generate_arc():
	for i in range(segments + 1):
		if i > 0 and i < segments:
			_offsets[i] = Vector3(
				randf_range(-jitter, jitter),
				randf_range(-jitter, jitter),
				randf_range(-jitter, jitter)
			)
		else:
			_offsets[i] = Vector3.ZERO
	_place_pieces()


func _place_pieces():
	for i in range(segments):
		var a: Vector3 = start_point.lerp(end_point, float(i) / segments) + _offsets[i]
		var b: Vector3 = start_point.lerp(end_point, float(i + 1) / segments) + _offsets[i + 1]
		var piece := _pieces[i]
		var direction := b - a
		var length := direction.length()
		piece.visible = length >= 0.001
		if not piece.visible:
			continue
		# Cylinder along Y, stretched to the piece's length.
		var rotation_to := Basis(Quaternion(Vector3.UP, direction / length))
		piece.transform = Transform3D(Basis(rotation_to.x, rotation_to.y * length, rotation_to.z), (a + b) / 2.0)


func set_endpoints(global_a: Vector3, global_b: Vector3):
	# Conversion des positions globales en positions locales
	start_point = to_local(global_a)
	end_point = to_local(global_b)

	# Called every frame while active: only move the pieces (cheap), the
	# zigzag itself changes every update_rate seconds in _process().
	if is_visible_in_tree():
		_place_pieces()
