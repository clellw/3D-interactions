class_name IceBlock
extends Node3D

## A block of ice that traps something, like in many games when a character
## gets frozen. It grows from the bottom up (set_fill), with crystal shards
## sticking out of its sides, and can shatter (shatter()).
##
## Scene (objects/ice_block.tscn):
##   IceBlock (Node3D, this script)   origin = bottom center of the block
##   └── Block (MeshInstance3D)       the main block, scaled to size * fill
## The shards are created by this script.
##
## Used by MannequinElements (Maurice), but works on anything: call
## setup(size, bottom_center) once, then set_fill(0..1).

## Number of crystal shards around the block.
@export_range(0, 40) var shard_count : int = 12
## Color of the ice (alpha = transparency).
@export var ice_color : Color = Color(0.72, 0.9, 1.0, 0.38)

## Size of the full block (meters): width, height, depth.
var size : Vector3 = Vector3(1.0, 2.0, 1.0)
## 0 = no ice, 1 = fully encased.
var fill : float = 0.0

@onready var _block : MeshInstance3D = $Block

var _material : StandardMaterial3D
var _shards : Array[MeshInstance3D] = []
var _shard_heights : PackedFloat32Array = PackedFloat32Array()   # fill needed to show each shard
var _shard_scales : Array[Vector3] = []


func _ready() -> void:
	_material = StandardMaterial3D.new()
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.albedo_color = ice_color
	_material.roughness = 0.05
	_material.metallic = 0.1
	_material.metallic_specular = 0.9
	_material.rim_enabled = true
	_material.rim = 0.6
	_material.rim_tint = 0.3
	_material.emission_enabled = true
	_material.emission = Color(0.3, 0.6, 0.9)
	_material.emission_energy_multiplier = 0.25

	var box := BoxMesh.new()
	box.size = Vector3.ONE
	_block.mesh = box
	_block.material_override = _material
	_block.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	set_fill(0.0)


## Size of the full block and where its bottom center is (in the parent's
## space). Rebuilds the shards.
func setup(new_size : Vector3, bottom_center : Vector3) -> void:
	size = new_size
	position = bottom_center
	_build_shards()
	set_fill(fill)


## Shows the ice up to this part of the block (0..1), from the bottom.
func set_fill(value : float) -> void:
	fill = clampf(value, 0.0, 1.0)
	visible = fill > 0.001
	if not visible:
		return
	var height : float = size.y * fill
	_block.scale = Vector3(size.x, maxf(height, 0.001), size.z)
	_block.position = Vector3(0.0, height * 0.5, 0.0)
	for i in _shards.size():
		var shard := _shards[i]
		# A shard appears once the ice reached its height, and grows in.
		var grow : float = clampf((fill - _shard_heights[i]) / 0.15, 0.0, 1.0)
		shard.visible = grow > 0.0
		shard.scale = _shard_scales[i] * maxf(grow, 0.01)


## Breaks the ice: a burst of shards and frost, then the block is gone.
func shatter() -> void:
	if fill <= 0.0:
		return
	var scene := get_tree().current_scene
	var center := global_transform * Vector3(0.0, size.y * fill * 0.5, 0.0)
	var extents := Vector3(size.x * 0.5, size.y * fill * 0.5, size.z * 0.5)
	var frame := Transform3D(global_basis.orthonormalized(), center)
	# Big chunks falling...
	var chunks := FireFX.burst(scene, frame, 40, 0.9, 0.12, 1.0, 3.0, 180.0,
			Vector3(0.0, -6.0, 0.0), 1.0, FireFX.ice_ramp(), true, extents)
	# ...small glittering bits...
	FireFX.burst(scene, frame, 60, 0.6, 0.04, 1.5, 4.0, 180.0,
			Vector3(0.0, -3.0, 0.0), 2.0, FireFX.ice_ramp(), true, extents)
	# ...and a cloud of cold mist.
	FireFX.burst(scene, frame, 20, 1.5, 0.5, 0.2, 0.6, 180.0,
			Vector3(0.0, -0.2, 0.0), 1.5, FireFX.mist_ramp(), false, extents)
	FireFX.flash(chunks, 3.0, 4.0, 0.5, Color(0.6, 0.85, 1.0))
	set_fill(0.0)


## Crystal shards sticking out of the sides, at random heights.
func _build_shards() -> void:
	for shard in _shards:
		shard.queue_free()
	_shards.clear()
	_shard_heights.clear()
	_shard_scales.clear()

	for i in shard_count:
		var prism := PrismMesh.new()
		prism.size = Vector3(1.0, 1.0, 1.0)
		var shard := MeshInstance3D.new()
		shard.mesh = prism
		shard.material_override = _material
		shard.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(shard)

		# Somewhere on the outline of the block, at a random height.
		var side : int = randi() % 4
		var along : float = randf_range(-0.5, 0.5)
		var outward : Vector3
		var on_side : Vector3
		match side:
			0: outward = Vector3.RIGHT; on_side = Vector3(0.5 * size.x, 0.0, along * size.z)
			1: outward = Vector3.LEFT; on_side = Vector3(-0.5 * size.x, 0.0, along * size.z)
			2: outward = Vector3.BACK; on_side = Vector3(along * size.x, 0.0, 0.5 * size.z)
			_: outward = Vector3.FORWARD; on_side = Vector3(along * size.x, 0.0, -0.5 * size.z)
		var height_fraction : float = randf_range(0.0, 0.95)
		on_side.y = height_fraction * size.y
		shard.position = on_side

		# Pointing outward and a bit up, with a random twist.
		var tilt_axis : Vector3 = outward.cross(Vector3.UP).normalized()
		var shard_basis := Basis(tilt_axis, -randf_range(0.3, 1.1)) * Basis(Vector3.UP, randf_range(0.0, TAU))
		shard.basis = shard_basis
		var length : float = randf_range(0.2, 0.45) * minf(size.y, 2.5) * 0.5
		var thickness : float = length * randf_range(0.4, 0.7)
		_shards.append(shard)
		_shard_heights.append(height_fraction)
		_shard_scales.append(Vector3(thickness, length, thickness))
