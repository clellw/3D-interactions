class_name RoomNavigation
extends NavigationRegion3D

## Walkable area of the room for Maurice (and any future character), built
## with Godot's navigation system.
##
## What is walkable:
## - The navigation mesh is baked (computed) when the game starts, from every
##   node in the group "navigation_geometry" and their children: their
##   visible meshes are read, the floor becomes walkable, and walls and
##   furniture become holes in it (with agent_radius of margin).
## - To add a piece of furniture: select it in the scene tree, Node tab >
##   Groups, add it to "navigation_geometry". Nothing else to do: the next
##   bake (at startup) goes around it. Moved furniture during the game? Call
##   rebake(true).
## - The scene is read only once (reading visible meshes is slow: they live
##   on the graphics card). Later bakes, when the user circle moves, reuse
##   that copy and only move the circle, so the game doesn't stutter.
## - Only the inside of the room is baked (filter_baking_aabb of the
##   NavigationMesh), so the huge floor plane doesn't slow the bake down.
##
## The user circle:
## - The UserCircle (where the player stands) is also cut out of the walkable
##   area, enlarged by user_circle_margin. Maurice's paths go around it.
## - Its position and radius are read from the node, so moving or resizing
##   it in the editor is enough. If it moves during the game (it follows the
##   headset, see navigation/follow_headset.gd), the area is baked again
##   automatically once it moved more than rebake_distance (checked every
##   rebake_check_interval).
##
## To see the result while playing: Debug menu > Visible Navigation.

## Emitted every time a bake finishes (the new walkable area is in use).
signal baked

const GEOMETRY_GROUP : StringName = &"navigation_geometry"

## The circle where the player stands, cut out of the walkable area.
@export var user_circle : CSGCylinder3D
## Extra distance kept around the user circle (the agent radius is added on
## top, see the NavigationMesh's agent_radius).
@export var user_circle_margin : float = 0.2
## Number of sides of the polygon that approximates the circle.
@export_range(6, 64) var circle_sides : int = 16
## How often we check if the user circle moved (seconds, 0 = never).
@export var rebake_check_interval : float = 0.5
## The area is baked again when the circle moved (or its radius changed) by
## more than this, in meters. Small head movements don't trigger a bake.
@export var rebake_distance : float = 0.25

var _baking : bool = false
var _rebake_requested : bool = false
var _baked_circle : Vector3 = Vector3(INF, INF, INF)  # x, z, radius used by the last bake
var _check_timer : float = 0.0
var _scene_geometry : NavigationMeshSourceGeometryData3D = null   # scene read once
var _walkable_bounds : AABB = AABB()
var _has_bounds : bool = false


func _ready() -> void:
	add_to_group(&"room_navigation")
	if navigation_mesh == null:
		navigation_mesh = NavigationMesh.new()
	_check_timer = rebake_check_interval
	# Read only the nodes of the group (and their children).
	navigation_mesh.geometry_source_geometry_mode = NavigationMesh.SOURCE_GEOMETRY_GROUPS_WITH_CHILDREN
	navigation_mesh.geometry_source_group_name = GEOMETRY_GROUP
	# Wait for the whole scene to be ready (furniture in place) before baking.
	await get_tree().process_frame
	rebake(true)


func _process(delta : float) -> void:
	if rebake_check_interval <= 0.0 or user_circle == null:
		return
	_check_timer -= delta
	if _check_timer > 0.0:
		return
	_check_timer = rebake_check_interval
	if _current_circle().distance_to(_baked_circle) > rebake_distance:
		rebake()


## Computes the walkable area again (in the background, the game doesn't
## stop). With read_scene = true the scene is read again: use it after moving
## or adding furniture during the game. Otherwise only the circle moves.
func rebake(read_scene : bool = false) -> void:
	if read_scene or _scene_geometry == null:
		# Reading the scene must happen on the main thread.
		_scene_geometry = NavigationMeshSourceGeometryData3D.new()
		NavigationServer3D.parse_source_geometry_data(navigation_mesh, _scene_geometry, get_tree().current_scene)
	if _baking:
		_rebake_requested = true
		return
	_baking = true

	var source := NavigationMeshSourceGeometryData3D.new()
	source.merge(_scene_geometry)
	_add_user_circle(source)
	# The heavy computation runs on another thread.
	NavigationServer3D.bake_from_source_geometry_data_async(navigation_mesh, source, _on_bake_finished)


func _on_bake_finished() -> void:
	# Make sure the region uses the freshly baked mesh.
	NavigationServer3D.region_set_navigation_mesh(get_rid(), navigation_mesh)
	_update_bounds()
	_baking = false
	print("RoomNavigation: walkable area baked (%d polygons)" % navigation_mesh.get_polygon_count())
	baked.emit()
	if _rebake_requested:
		_rebake_requested = false
		rebake()


## True once the walkable area has been baked at least once.
func has_walkable_bounds() -> bool:
	return _has_bounds


## Box around the whole walkable area (in the world), e.g. to know the size
## of the room. The hole around the player doesn't change it.
func get_walkable_bounds() -> AABB:
	return _walkable_bounds


func _update_bounds() -> void:
	var vertices : PackedVector3Array = navigation_mesh.get_vertices()
	if vertices.is_empty():
		return
	var bounds := AABB(vertices[0], Vector3.ZERO)
	for vertex in vertices:
		bounds = bounds.expand(vertex)
	_walkable_bounds = global_transform * bounds
	_has_bounds = true


## Adds the user circle as an obstruction: a polygon on the floor that the
## bake treats like a wall (enlarged by the agent radius).
func _add_user_circle(source : NavigationMeshSourceGeometryData3D) -> void:
	if user_circle == null:
		_baked_circle = Vector3(INF, INF, INF)
		return
	var circle : Vector3 = _current_circle()
	var radius : float = circle.z + user_circle_margin
	var points := PackedVector3Array()
	for i in circle_sides:
		var angle : float = TAU * i / circle_sides
		points.append(Vector3(circle.x + cos(angle) * radius, 0.0, circle.y + sin(angle) * radius))
	# From below the floor to well above any head: blocks the whole column.
	source.add_projected_obstruction(points, -1.0, 4.0, false)
	_baked_circle = circle


## x, z and radius of the user circle, in the world.
func _current_circle() -> Vector3:
	var position_3d : Vector3 = user_circle.global_position
	var radius : float = user_circle.radius * user_circle.global_transform.basis.get_scale().x
	return Vector3(position_3d.x, position_3d.z, radius)
