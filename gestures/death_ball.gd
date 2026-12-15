class_name DeathBall
extends Node3D

## "Death Ball" spell: raise the index of a hand holding a small fireball, the
## fireball rises above the fingertip and slowly grows into a big one; lower
## the finger to throw it where the finger points.
##
## Must be a direct child of XROrigin3D with an identity transform (hand joint
## positions are in XROrigin3D space; to_global() converts them to world).
##
##   IDLE     --(a hand has a small fireball, is ARMED, AND raises its index
##               for finger_confirm_time)-->                           FINGER
##            the small fireball flies to the fingertip and melts into a
##            BigFireball, which starts at the small fireball's size.
##   FINGER   : the ball hovers above the index tip and grows at
##              finger_grow_speed until finger_max_radius.
##            --(index lowered: pointing about horizontal or down)-->
##              thrown where the finger points           --> COOLDOWN
##            --(finger pose lost for finger_pose_lost_timeout)-->
##              the ball fizzles out                      --> COOLDOWN
##
## "Raised index" pose: index straight and pointing up, middle / ring / pinky
## curled. Finger straightness = base-to-tip distance divided by the finger
## length measured bone by bone (~1 straight, ~0.4 curled).
## The thumb is free (a tucked thumb hides the curled fingers from the
## headset cameras, which makes tracking unreliable).
##
## ARMED: right after a snap the hand is often already in the raised-index
## pose (other fingers curled, index up), which would start the spell by
## accident. So when a new small fireball appears, its hand is NOT armed: it
## becomes armed once it has been out of the raised-index pose for rearm_time
## (index lowered, curled, pointing forward, or hand opened). The spell is
## started by RAISING the index, not by already having it up.
##
## While the ball exists, is_busy() is true: the pickup handlers don't spawn
## the sword and the snap detectors don't create small fireballs, since
## curling the fingers around the raised index would trigger them otherwise.
const DEATH_BALL_PROJECTILE = preload("uid://dsaiflpayvtsp")

signal ball_created(hand : int)
signal ball_thrown(direction : Vector3)

enum State { IDLE, FINGER, COOLDOWN }

## Finger straightness: index above this = extended...
@export var finger_extended : float = 0.85
## ...middle, ring and pinky below this = curled.
@export var finger_curled : float = 0.6
## The index must point up: dot(index direction, up) above this
## (1 = straight up, 0.7 = within ~45 degrees).
@export var finger_up_dot : float = 0.7
## After a new fireball appears, the hand must leave the raised-index pose
## for this long before raising the index can start the spell (seconds).
@export var rearm_time : float = 0.1
## The raised-index pose must be held this long to start the spell (seconds).
@export var finger_confirm_time : float = 0.15
## Gap between the fingertip and the bottom of the ball (meters).
@export var finger_hover_height : float = 0.03
## The ball grows at this speed (meters of radius per second)...
@export var finger_grow_speed : float = 0.03
## ...up to this radius (meters).
@export var finger_max_radius : float = 0.2
## The ball is thrown when the finger is lowered below this: dot(index
## direction, up) (0.2 = pointing about 12 degrees above horizontal or lower).
@export var finger_throw_up_dot : float = 0.2
## Minimum time over the finger before it can be thrown (seconds).
@export var finger_min_hold_time : float = 0.3
## Throw speed (m/s). Slow: heavy and menacing.
@export var finger_throw_speed : float = 3.0
## If the finger pose is lost this long, the ball fizzles out (seconds).
@export var finger_pose_lost_timeout : float = 0.6
## Projectile power at the starting ball size...
@export var finger_min_power : float = 0.5
## ...increasing up to this power at finger_max_radius.
@export var finger_max_power : float = 8.0

var state : State = State.IDLE

var _time : float = 0.0
var _state_since : float = 0.0
var _big : BigFireball = null
var _hand : int = -1                      # hand holding the ball on its index
var _raise_since : Array = [ -1.0, -1.0 ] # when each hand started raising its index
var _known_orb : Array = [ null, null ]    # fireball we last saw on each hand
var _armed : Array = [ false, false ]      # see "ARMED" at the top
var _not_raised_since : Array = [ -1.0, -1.0 ]
var _lost_since : float = -1.0
var _radius : float = 0.0
var _start_radius : float = 0.0


func _ready() -> void:
	# Lets the pickup handlers and snap detectors ask is_busy().
	add_to_group(&"death_balls")


## True while a death ball is held on a finger.
func is_busy() -> bool:
	return state == State.FINGER


func _process(delta : float) -> void:
	_time += delta

	match state:
		State.IDLE:
			_check_start()
		State.FINGER:
			_update_finger(_read_hand(_hand), delta)
		State.COOLDOWN:
			if _time - _state_since > 0.5:
				_set_state(State.IDLE)


func _set_state(new_state : State) -> void:
	state = new_state
	_state_since = _time


# ---- Start: small fireball + raised index -----------------------------------

func _check_start() -> void:
	for hand in 2:
		var orb : HandOrb = _get_orb(hand)

		# A new fireball on this hand: not armed until the index is lowered.
		if orb != _known_orb[hand]:
			_known_orb[hand] = orb
			_armed[hand] = false
			_not_raised_since[hand] = -1.0
			_raise_since[hand] = -1.0
		if not orb:
			continue

		var data = _read_hand(hand)
		if data == null:
			continue # not visible this frame: keep the current state

		var raised : bool = _is_index_extended(data) \
			and data.index_direction.dot(Vector3.UP) > finger_up_dot

		if not raised:
			_raise_since[hand] = -1.0
			# Out of the pose long enough: raising the index will now count.
			if _not_raised_since[hand] < 0.0:
				_not_raised_since[hand] = _time
			elif _time - _not_raised_since[hand] >= rearm_time:
				_armed[hand] = true
			continue

		_not_raised_since[hand] = -1.0
		if not _armed[hand]:
			continue # index was already up when the fireball appeared

		if _raise_since[hand] < 0.0:
			_raise_since[hand] = _time
		elif _time - _raise_since[hand] >= finger_confirm_time:
			_start(hand, orb, data)
			return


func _start(hand : int, orb : HandOrb, data : Dictionary) -> void:
	_hand = hand
	_radius = orb.radius
	_start_radius = orb.radius
	_lost_since = -1.0
	_raise_since = [ -1.0, -1.0 ]

	var hover : Vector3 = _hover_point(data)
	# The small fireball flies to the fingertip and melts into the big one,
	# which appears there with its little "pop" (see BigFireball._ready()).
	orb.merge_into(hover)
	_big = BigFireball.new()
	get_tree().current_scene.add_child(_big)
	_big.global_position = hover
	_big.hold(hover, _radius)

	print("Death ball started on the ", "left" if hand == 0 else "right", " hand")
	_set_state(State.FINGER)
	ball_created.emit(hand)


# ---- Holding on the finger, growing, throwing -------------------------------

func _update_finger(hand_data, delta : float) -> void:
	if not is_instance_valid(_big) or not _big.is_held():
		_big = null
		_set_state(State.COOLDOWN)
		return

	# Pose lost (hand not tracked, or index not extended any more): wait a
	# moment in case it's a tracking glitch, then the ball fizzles out.
	if hand_data == null or not _is_index_extended(hand_data):
		if _lost_since < 0.0:
			_lost_since = _time
		elif _time - _lost_since > finger_pose_lost_timeout:
			_big.fizzle()
			_big = null
			_set_state(State.COOLDOWN)
		return
	_lost_since = -1.0

	# Hover above the fingertip, growing slowly up to the maximum.
	_radius = min(_radius + finger_grow_speed * delta, max(finger_max_radius, _radius))
	_big.hold(_hover_point(hand_data), _radius)

	# Finger lowered: throw the ball where the finger points.
	if _time - _state_since > finger_min_hold_time \
			and hand_data.index_direction.dot(Vector3.UP) < finger_throw_up_dot:
		var ball : BigFireball = _big
		ball.launch(hand_data.index_direction, finger_throw_speed)
		
		_set_state(State.COOLDOWN)
		ball_thrown.emit(hand_data.index_direction)
		
		var deathball_proj_instance: BasicProjectile = DEATH_BALL_PROJECTILE.instantiate()
		deathball_proj_instance.direction = hand_data.index_direction
		deathball_proj_instance.speed = 0.0 # Let BigFireball handle movement
		var growth_t : float = clamp((ball.radius - _start_radius) / max(finger_max_radius - _start_radius, 0.0001), 0.0, 1.0)
		deathball_proj_instance.power = lerp(finger_min_power, finger_max_power, growth_t)
		# Slightly smaller than the visual ball so it doesn't trigger before looking like a hit.
		var proj_scale : float = max((ball.radius * 0.85) / BigFireball.BASE_RADIUS, 0.001)
		deathball_proj_instance.scale = Vector3.ONE * proj_scale
		deathball_proj_instance.area_entered.connect(func(area : Area3D) -> void:
			if area is Hurtbox and is_instance_valid(ball):
				ball.explode()
		)
		deathball_proj_instance.body_entered.connect(func(_body : Node3D) -> void:
			if is_instance_valid(ball):
				ball.explode()
		)
		ball.add_child(deathball_proj_instance)
		deathball_proj_instance.position = Vector3.ZERO
		
		_big = null


func _hover_point(hand_data : Dictionary) -> Vector3:
	return hand_data.index_tip + Vector3.UP * (_radius + finger_hover_height)


## Index straight, the three other fingers curled (thumb is free).
func _is_index_extended(hand_data : Dictionary) -> bool:
	var s : Array = hand_data.straightness
	return s[0] > finger_extended and s[1] < finger_curled \
		and s[2] < finger_curled and s[3] < finger_curled


# ---- Helpers ----------------------------------------------------------------

## The small fireball currently on a hand (0 = left, 1 = right), or null.
func _get_orb(hand : int) -> HandOrb:
	for detector in get_tree().get_nodes_in_group(&"finger_snap_detectors"):
		if detector.hand == hand:
			return detector.get_orb()
	return null


const FINGER_CHAINS := [
	[ XRHandTracker.HAND_JOINT_INDEX_FINGER_METACARPAL, XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL,
	  XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_INTERMEDIATE, XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_DISTAL,
	  XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP ],
	[ XRHandTracker.HAND_JOINT_MIDDLE_FINGER_METACARPAL, XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_PROXIMAL,
	  XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_INTERMEDIATE, XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_DISTAL,
	  XRHandTracker.HAND_JOINT_MIDDLE_FINGER_TIP ],
	[ XRHandTracker.HAND_JOINT_RING_FINGER_METACARPAL, XRHandTracker.HAND_JOINT_RING_FINGER_PHALANX_PROXIMAL,
	  XRHandTracker.HAND_JOINT_RING_FINGER_PHALANX_INTERMEDIATE, XRHandTracker.HAND_JOINT_RING_FINGER_PHALANX_DISTAL,
	  XRHandTracker.HAND_JOINT_RING_FINGER_TIP ],
	[ XRHandTracker.HAND_JOINT_PINKY_FINGER_METACARPAL, XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_PROXIMAL,
	  XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_INTERMEDIATE, XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_DISTAL,
	  XRHandTracker.HAND_JOINT_PINKY_FINGER_TIP ],
]


## What we need about a hand, in world space, or null if that hand isn't
## tracked this frame (or a needed joint isn't visible):
##   index_tip       : tip of the index finger
##   index_direction : where the index points (knuckle -> tip)
##   straightness    : [index, middle, ring, pinky], ~1 straight, ~0.4 curled
func _read_hand(hand : int):
	if hand < 0:
		return null
	var tracker_name : StringName = &"/user/hand_tracker/left" if hand == 0 else &"/user/hand_tracker/right"
	var hand_tracker : XRHandTracker = XRServer.get_tracker(tracker_name)
	if not hand_tracker or not hand_tracker.has_tracking_data:
		return null

	var needed : Array = []
	for chain in FINGER_CHAINS:
		needed.append_array(chain)
	var p := {}
	for joint in needed:
		if not (hand_tracker.get_hand_joint_flags(joint) & XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID):
			return null
		p[joint] = to_global(hand_tracker.get_hand_joint_transform(joint).origin)

	var straightness : Array = []
	for chain in FINGER_CHAINS:
		var length : float = 0.0
		for i in range(1, chain.size()):
			length += p[chain[i - 1]].distance_to(p[chain[i]])
		straightness.append(p[chain[0]].distance_to(p[chain[-1]]) / max(length, 0.0001))

	var index_knuckle : Vector3 = p[XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL]
	var index_tip : Vector3 = p[XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP]
	return {
		"index_tip": index_tip,
		"index_direction": (index_tip - index_knuckle).normalized(),
		"straightness": straightness,
	}
