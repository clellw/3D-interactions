extends Node3D

signal both_hands_raised

@export_group("XR")
@export var headset: XRCamera3D
@export var hand_left: XRController3D
@export var hand_right: XRController3D

@export_group("Paume vers le haut")
@export var palm_axis_local := Vector3(0.0, -1.0, 0.0)
@export_range(5.0, 90.0) var palm_up_angle_enter := 35.0
@export_range(5.0, 120.0) var palm_up_angle_exit := 50.0
@export var palm_hold_time := 0.1
## Si true, une montée n'est comptée que lorsque la paume est tournée vers le haut.
@export var force_grip_pose := true

@export_group("Montée des mains")
@export var rise_window := 0.8
@export var min_rise := 0.30
@export var min_rise_speed := 0.6
@export var max_horizontal_ratio := 0.8
@export var raise_cooldown := 0.6
@export var both_hands_sync := 0.4
@export var require_palm_up_for_raise := false

class HandState:
	var node: XRController3D
	var palm_up := false
	var change_timer := 0.0
	var samples: Array[Vector4] = []
	var cooldown_until := 0.0
	var last_raise := -INF

var _left := HandState.new()
var _right := HandState.new()
var _time := 0.0
var _both_palms_up := false


@onready var rock_pillar: Node3D = $RockPillar

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	_left.node = hand_left
	_right.node = hand_right
	
	if force_grip_pose:
		for h in [hand_left, hand_right]:
			if h:
				h.pose = &"grip"


# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	if(!rock_pillar.visible):
		if(headset.position.y < 1 and !_left.palm_up and !_right.palm_up and _left.node.position.y < 0.2 and _right.node.position.y < 0.2):
			rock_pillar.visible = true
	elif(headset.position.y >= 1):
		rock_pillar.visible = false

		
	var yaw: float = headset.global_rotation.y
	position.x = headset.position.x + 2.5*sin(yaw + PI)
	position.z = headset.position.z + 2.5*cos(yaw + PI)
	
	_time += delta
	for s in [_left, _right]:
		if s.node == null:
			continue
		if not s.node.get_has_tracking_data():
			_lose_tracking(s)
			continue
		_update_palm(s, delta)
		_update_rise(s)


func is_palm_up(hand: XRController3D) -> bool:
	if hand == hand_left:
		return _left.palm_up
	if hand == hand_right:
		return _right.palm_up
	return false


func are_both_palms_up() -> bool:
	return _both_palms_up


func get_palm_angle(hand: XRController3D) -> float:
	if hand == null:
		return 180.0
	var palm_dir := (hand.global_transform.basis * palm_axis_local).normalized()
	return rad_to_deg(acos(clampf(palm_dir.dot(Vector3.UP), -1.0, 1.0)))


# ───────────────────────────── Paume vers le haut ─────────────────────────────

func _update_palm(s: HandState, delta: float) -> void:
	var angle := get_palm_angle(s.node)

	var wanted: bool
	if s.palm_up:
		wanted = angle < palm_up_angle_exit
	else:
		wanted = angle <= palm_up_angle_enter

	if wanted == s.palm_up:
		s.change_timer = 0.0
		return

	s.change_timer += delta
	if s.change_timer >= palm_hold_time:
		s.change_timer = 0.0
		s.palm_up = wanted


func _lose_tracking(s: HandState) -> void:
	s.samples.clear()
	s.change_timer = 0.0
	if s.palm_up:
		s.palm_up = false


# ───────────────────────────── Montée des mains ─────────────────────────────


func _update_rise(s: HandState) -> void:
	var head_y := headset.position.y if headset else 0.0
	var p := s.node.position
	s.samples.append(Vector4(_time, p.y - head_y, p.x, p.z))

	while s.samples.size() > 1 and _time - s.samples[0].x > rise_window:
		s.samples.remove_at(0)

	if _time < s.cooldown_until:
		return
	if require_palm_up_for_raise and not s.palm_up:
		return

	# Point le plus bas de la fenêtre
	var low := s.samples[0]
	for smp in s.samples:
		if smp.y < low.y:
			low = smp
	var cur: Vector4 = s.samples[s.samples.size() - 1]

	var rise := cur.y - low.y
	var dt := cur.x - low.x
	if rise < min_rise or dt < 0.05:
		return
	if rise / dt < min_rise_speed:
		return
	var horizontal := Vector2(cur.z - low.z, cur.w - low.w).length()
	if horizontal > rise * max_horizontal_ratio:
		return

	_on_hand_raised(s)


func _on_hand_raised(s: HandState) -> void:
	s.samples.clear()
	s.cooldown_until = _time + raise_cooldown
	s.last_raise = _time

	var other := _right if s == _left else _left
	if _time - other.last_raise <= both_hands_sync:
		s.last_raise = -INF
		other.last_raise = -INF
		if(s.palm_up and other.palm_up):
			both_hands_raised.emit()
