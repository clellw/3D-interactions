extends Node

## Maurice, the talking training dummy (LLM driven through NobodyWho).
##
## - Two personalities (`personality`): a casual, teasing one and a (comically)
##   masochistic one who begs to be hit.
## - The walk is driven by code (random targets), the LLM only talks. So
##   Maurice can wander while he explains something.
## - explain_feature("sword" / "fire" / "ice"): the facts come ONLY from the
##   reference sheets (FEATURE_SHEETS), so a small model doesn't invent gestures.
## - react_to_hit(): call it from the mannequin when it gets hit.
## - When idle, Maurice says short pre-written lines ("frappe-moi !").
## - All requests to the model go through _ask(), which runs one request at a time.

enum Personality { NORMAL, MASOCHIST }

## Path to the GGUF model (res://, user:// or hf://).
@export var model_path: String = "res://models/Qwen3-4B-Instruct-2507-Q4_K_M.gguf"
## Which personality Maurice has (chosen at startup).
@export var personality: Personality = Personality.MASOCHIST
## Context window size in tokens (smaller means less memory).
@export var context_size: int = 2048
## Number of requests to the model before the conversation history is cleared.
@export var requests_before_reset: int = 6
## Enables verbose NobodyWho logs in the console.
@export var debug_logs: bool = false
## Run the model on the graphics card. Off by default: on the PC with the
## RTX 5060 the model's GPU (Vulkan) backend never finished the first answer
## and then hung the GPU, so the game froze and crashed as soon as it had to
## render something new (e.g. throwing the sword). On the CPU it's a bit
## slower but safe, and the GPU stays free for the VR rendering.
@export var use_gpu: bool = false
## CPU threads used by the model when it runs on the CPU. Leave some free for
## the game itself (physics, hand tracking) so it doesn't stutter.
@export_range(1, 32) var cpu_threads: int = 4

@export_group("Wander")
@export var enable_wander: bool = true
## Random delay range (seconds) between two walks.
@export var wander_delay_range: Vector2 = Vector2(4.0, 8.0)
## A new walk target is at least this far from the current position (meters).
@export var min_wander_distance: float = 1.5

@export_group("Idle lines")
@export var enable_quips: bool = true
## Random delay range (seconds) between two idle lines.
@export var quip_delay_range: Vector2 = Vector2(8.0, 15.0)

@export_group("Action reactions")
## React when the user performs hand actions (sword, snap, fire sword, ice, death ball).
@export var enable_action_reactions: bool = true
## Minimum seconds between two action reactions.
@export var action_reaction_cooldown: float = 5.0

@export_group("Speech bubble")
## Minimum time the bubble stays visible, in seconds (longer texts stay longer).
@export var bubble_duration: float = 4.0
## Width of the bubble in Label3D pixels, the text wraps beyond it.
@export var bubble_width_px: float = 400.0

@export_group("Debug")
## Makes Maurice explain this feature right after the greeting ("none" to disable).
@export_enum("none", "sword", "fire", "ice") var test_feature: String = "none"
## Uncheck to skip ElevenLabs API calls and use system TTS while debugging.
@export var use_elevenlabs_api: bool = true
## Volume (0-100) of the system TTS fallback voice (Godot defaults to 50).
@export_range(0, 100) var system_tts_volume: int = 100

# ---- Personalities (system prompts) -----------------------------------------
# Kept short and explicit: a 4B model follows short rules and examples better
# than a long description. The shared rules come last so they are not forgotten.

const COMMON_RULES := """
Rules:
- You speak only in English, casually and conversationally: short sentences, everyday words. Never formal or pompous.
- By default, you reply in a single short sentence.
- When asked to explain a weapon or a spell, you can use more short sentences (the maximum number is given in the request). Say all the gestures from the provided reference sheet, in order, without inventing anything, in your own personality.
- Never describe your actions: no asterisks, no emojis, no quotation marks.
- The examples above only show the tone: never copy them word for word."""

const PERSONA_NORMAL := """You are Maurice, the training dummy at a school of magic and swordsmanship.
You're a laid-back, slightly teasing buddy. You gently poke fun at the user, encourage them when they do well, and are pretty proud of having taken a beating for years.
You talk like a friend, not like a teacher.
Tone examples:
- "Not bad, that one! Keep it up."
- "Hey, easy there, I have feelings. Well, wood."
- "Honestly, I've seen worse. Though not often."
- "Come on, one more try, you've got this."
When hit, you react like a coach: a compliment if it's a good hit, a wisecrack if it's weak.""" + COMMON_RULES

const PERSONA_MASOCHIST := """You are Maurice, the training dummy at a school of magic and swordsmanship.
Your thing is getting hit, burned, and frozen. The moment someone touches you, you're in heaven. You beg for more, plead with the user to hit harder, and pout when ignored or tapped too lightly.
You talk like an overexcited teenager: casual, full of exclamations, "yeah!", "more!", "whoa!". You're funny, never vulgar.
Tone examples:
- "Ow! Yeah, that's it! More, more!"
- "You barely grazed me, hit me for real!"
- "Come on, burn me a little, my wood's getting cold."
- "Hey, stopping already? That was the best part!"
""" + COMMON_RULES

# How Maurice's personality shows up when he explains something.
const EXPLAIN_STYLE_NORMAL := "Your style: teasing, confident buddy. Start with a quick joke or funny remark, explain each gesture in your own words like to a friend, and finish with encouragement or a friendly jab."
const EXPLAIN_STYLE_MASOCHIST := "Your style: thrilled at the idea of getting hit. Start with an enthusiastic reaction, explain each gesture in your own words, slip in once or twice that you can't wait to take a good hit, and finish by begging the user to try it on you."

# ---- Idle lines --------------------------------------------------------------
# Pre-written on purpose: instant, free, and perfectly in character.

const QUIPS_NORMAL := [
	"So, are we training or just admiring the scenery?",
	"I'm right here if you want to warm up.",
	"A little sword swing, just for form?",
	"I haven't moved an inch. Well, almost.",
	"Hey, are you planning to stare at me all day?",
	"I've known faster students. And slower ones too. Mostly slower.",
	"Come on, don't be shy, I don't bite.",
	"It's tough being this handsome and this sturdy.",
	"One quick spell and we're good.",
	"Still standing strong, as always.",
	"You gonna just stand there with your arms hanging?",
	"I'm a training dummy, not a museum statue!",
]

const QUIPS_MASOCHIST := [
	"Hit me! Come on, that's what I'm here for!",
	"It's been a while since anyone hit me...",
	"Harder! I can barely feel my wood.",
	"Just one little sword slash? Please?",
	"A fireball right to the face would feel amazing!",
	"Burn me, freeze me, do whatever you want, just do something!",
	"I'm bored... Anybody wanna hit me?",
	"Come on, don't be shy, hit me!",
	"Are you scared of me or what?",
	"Didn't even hurt! Though I'd love for you to try.",
	"I'm a training dummy, not a museum statue!",
	"How about a little frost? I'm burning up here!",
	"I'll never say no to a sword hit, you know.",
	"You're looking at me but not hitting me... cruel!",
	"Go ahead, hit wherever you want, it's solid timber!",
]

# ---- Reference sheets for the explanations ----------------------------------
# The ONLY source of truth given to the model. Update them when a gesture
# changes. Written in second person, the way Maurice should say it.

const FEATURE_SHEETS := {
	"sword": """Sword reference sheet:
- To summon a sword, close your fist completely: all four fingers must be curled in.
- There must be no grabbable object near your hand, otherwise you'll grab that object instead.
- The sword appears directly in your hand, held by the hilt, and follows your hand's movements.
- Open your hand to drop it.""",

	"fire": """Fire spells reference sheet:
- Snap your fingers (thumb and middle finger): a small fireball appears on your hand.
- Open hand: the ball floats above your fingers. Flat hand: it rests above your palm. Half-closed, cupped hand: it floats in the hollow of your hand.
- To shoot: extend your index and middle fingers, curl your ring and pinky fingers, and raise your thumb like a finger gun. The ball moves to the tip of your middle finger and a beam shows where you're aiming. Flick upward slightly to fire.
- Close your fist to crush the ball: it disappears in a burst of flames.
- Death ball: lower then raise your index finger with the other fingers curled. The ball rises above your finger and grows larger. Lower your finger to launch it where it's pointing: it explodes.
- Flaming sword: hold the ball in your cupped hand, pass it along the entire blade to ignite it little by little, then crush the ball with your fist: the whole sword bursts into flames.""",

	"ice": """Ice spell reference sheet:
- Make the OK sign with your right hand: touch the tip of your thumb to the tip of your index finger, forming a circle.
- A magic circle appears in front of your hand.
- Blow hard into the microphone: a blast of frost shoots out from the circle in the direction you're looking.
- The frost leaves patches of ice on the surfaces it touches.
- Talking isn't enough, you really have to blow.""",
}

const FEATURE_NAMES := {
	"sword": "the sword",
	"fire": "fire spells",
	"ice": "the ice spell",
}

# Maximum number of sentences Maurice may use, per feature.
const FEATURE_MAX_SENTENCES := {
	"sword": 5,
	"fire": 8,
	"ice": 5,
}

# Pre-generated audio of the idle lines: <dir>/<NN>.mp3,
# NN being the 1-based position of the line in QUIPS_NORMAL / QUIPS_MASOCHIST.
const QUIP_AUDIO_DIR := "res://audio/quips/"

# Pre-written action reactions: <dir>/<event>_<NN>.mp3
# When the matching .mp3 exists, it plays immediately without calling the LLM or TTS API.
const ACTION_AUDIO_DIR := "res://audio/actions/"

const ACTION_REACTIONS_NORMAL := {
	"sword_taken": [
		"Oh, a sword! Let's see what you've got.",
		"Nice grip! Now try not to miss me.",
	],
	"fireball_ready": [
		"Ooh, a fireball! Careful not to singe your eyebrows.",
		"Nice snap! Where are you aiming that thing?",
	],
	"fireball_fired": [
		"Whoa, watch where you shoot that!",
		"Not bad! Got any more where that came from?",
	],
	"death_ball_ready": [
		"Whoa, that's a big one! Easy with that!",
		"Okay, now you're just showing off.",
	],
	"death_ball_thrown": [
		"Boom! Now that's what I call a throw!",
		"Whoa, I felt the heat from here!",
	],
	"sword_ignited": [
		"A flaming sword? Now things are getting serious!",
		"Fancy! Just don't set the whole room on fire.",
	],
	"ice_spell": [
		"Brrr! Trying to turn me into a popsicle?",
		"Whoa, chilly! Keep blowing like that!",
	],
}

const ACTION_REACTIONS_MASOCHIST := {
	"sword_taken": [
		"Ooh, a sword! Come on, take a swing at me!",
		"Yes! A blade! Don't hold back, hit me!",
	],
	"fireball_ready": [
		"Ooh, fire! Throw it right at my face!",
		"Nice snap! Come on, roast me a little!",
	],
	"fireball_fired": [
		"Yeah! Fire away, I can take it!",
		"Ooh, so close! Shoot another one at me!",
	],
	"death_ball_ready": [
		"Whoa, look at the size of that thing! Throw it at me!",
		"Yes, yes, yes! Obliterate me with that!",
	],
	"death_ball_thrown": [
		"Whoa, what a blast! Do it again!",
		"Yeah! That's the kind of power I like!",
	],
	"sword_ignited": [
		"A flaming sword?! Oh, please slice me with that!",
		"Yes! Burn and slash at the same time, I love it!",
	],
	"ice_spell": [
		"Yes, freeze me solid!",
		"Ooh, so cold! Blow harder, I can take it!",
	],
}

# ---- Progression lines ---------------------------------------------------------
# One pre-written line per key. Optional audio: <dir>/<key>.mp3
# Keys: done_<task>, hint_<task>, intro_<POWER>, unlock_<POWER>, locked_<feature>, all_done
const PROGRESS_AUDIO_DIR := "res://audio/progress/"

const PROGRESS_LINES_NORMAL := {
	"intro_FIRE": "Let's start with fire. Do all the fire tricks and I'll unlock ice.",
	"unlock_ICE": "That's every fire trick! Ice is unlocked now.",
	"all_done": "You've done everything I know. I'm proud, and a bit sore.",
	"locked_ice": "Ice is still locked. Finish the fire tricks first.",

	"done_snap": "Nice snap! There's your first fireball.",
	"done_shoot": "Finger gun, huh? Right on target!",
	"done_death_ball": "Whoa, that death ball was huge!",
	"done_sword": "Got your sword! Now let's make it burn.",
	"done_sword_fire": "A flaming sword! That looks awesome.",
	"done_fire_wave": "A fire wave from one swing? Show-off!",
	"done_ice_breath": "Brrr! That's some frosty breath.",
	"done_sword_frost": "An icy sword! Very stylish.",
	"done_ice_wave": "A frost wave! Ice work!",

	"hint_snap": "Try snapping your fingers, thumb against middle finger.",
	"hint_shoot": "Make a finger gun with a fireball out, then flick up to shoot.",
	"hint_death_ball": "Hold a fireball, raise your index finger, then lower it to throw.",
	"hint_sword": "Close your fist to summon a sword.",
	"hint_sword_fire": "Pass a fireball in your cupped hand along the blade, then crush it.",
	"hint_fire_wave": "Swing your burning sword hard to send out a fire wave.",
	"hint_ice_breath": "Make the OK sign with your right hand and blow into the mic.",
	"hint_sword_frost": "Blow your frost along the whole blade of your sword.",
	"hint_ice_wave": "Swing your frozen sword to shoot an ice wave.",
}

const PROGRESS_LINES_MASOCHIST := {
	"intro_FIRE": "Fire first! Burn me, then do every fire trick, and I'll unlock ice!",
	"unlock_ICE": "Ice is unlocked! Freeze me solid, please!",
	"all_done": "That's everything! Now do it all again, on me!",
	"locked_ice": "Ice is locked! Finish the fire tricks, then freeze me!",

	"done_snap": "Yes! Snap! Now throw that fireball at me!",
	"done_shoot": "Ooh, you can aim! Do it again, closer!",
	"done_death_ball": "That ball was massive! Next time, hit me with it!",
	"done_sword": "A sword! Come on, slash me!",
	"done_sword_fire": "A flaming sword! Slice me with it, please!",
	"done_fire_wave": "A fire wave! I felt that from here, more!",
	"done_ice_breath": "So cold! Yes, blow harder on me!",
	"done_sword_frost": "An icy blade! Stab me with it!",
	"done_ice_wave": "A frost wave! Freeze me, freeze me!",

	"hint_snap": "Snap your fingers, thumb and middle finger! Then burn me!",
	"hint_shoot": "Finger gun with a fireball, flick up, and shoot me!",
	"hint_death_ball": "Raise your index with a fireball, grow it, then lower it at me!",
	"hint_sword": "Close your fist to summon a sword! Then hit me!",
	"hint_sword_fire": "Pass your fireball along the blade, then crush it! Set it on fire!",
	"hint_fire_wave": "Swing that burning sword hard! Send me a fire wave!",
	"hint_ice_breath": "OK sign with your right hand, and blow into the mic!",
	"hint_sword_frost": "Blow frost along your blade! Freeze it solid!",
	"hint_ice_wave": "Swing your frozen sword and shoot me an ice wave!",
}

@onready var _mannequin: Mannequin = get_parent() as Mannequin
@onready var _speech_label: Label3D = get_node_or_null("../SpeechLabel") as Label3D
@onready var _voice: ElevenLabsSpeaker = get_node_or_null("../Voice") as ElevenLabsSpeaker

var _chat: NobodyWhoChat
var _voice_id: String = ""
var _bubble_timer: Timer
var _busy: bool = false              # lock: one request to the model at a time
var _pending_requests: int = 0       # requests running or waiting for the lock
var _request_count: int = 0
var _last_hit_time: float = -100.0
var _speech_end_msec: int = 0        # the current line is spoken until then
var _protected_until_msec: int = 0   # explanations are not interrupted by hit reactions
var _last_quip_index: int = -1       # replaces _last_quip
var _speech_pending: bool = false    # a line is being prepared (API request)
var _last_action_time: float = -100.0
var _held_swords: int = 0
@export_group("Progression")
## Chance that an idle moment becomes a hint about the next task (0 to 1).
@export_range(0.0, 1.0) var hint_chance : float = 0.5

var _progression : PowerProgression
var _last_progress_msec : int = -10000   # last time a progression line was triggered
var _line_queue : Array = []             # [ [text, audio], ... ]
var _line_queue_running : bool = false

## Live boolean states of the user's hand actions, sent to the LLM on change.
var user_actions: Dictionary = {
	"holding_sword": false,
	"sword_on_fire": false,
	"fireball_ready": false,
	"death_ball_ready": false,
	"ice_spell_active": false,
}

func _ready() -> void:
	if _mannequin == null:
		push_error("MannequinAgent: the parent is not a Mannequin (parent: %s, script: %s)." % [get_parent().name, get_parent().get_script()])
		return
	if _speech_label == null:
		push_error("MannequinAgent: no sibling node named SpeechLabel (siblings: %s)." % [get_parent().get_children().map(func(child): return child.name)])
		return
	if _voice == null:
		push_warning("MannequinAgent: no sibling node named Voice, the system voice will be used.")

	if debug_logs:
		NobodyWho.set_log_level("DEBUG")

	# Wait until the player starts the game if a MenuManager is active.
	var menu_manager := get_tree().get_first_node_in_group(&"menu_manager") as MenuManager
	if menu_manager != null and not menu_manager.has_started():
		await menu_manager.game_started
		if not is_inside_tree():
			return

	# Frozen in ice: he stops talking at once.
	var elements := get_node_or_null("../Elements")
	if elements != null and elements.has_signal("frozen"):
		elements.frozen.connect(_stop_speaking)

	_setup_bubble()
	_setup_voice()

	var persona: String = PERSONA_MASOCHIST if personality == Personality.MASOCHIST else PERSONA_NORMAL

	# Loading the model never blocks the game, but takes a few seconds.
	_chat = await NobodyWhoChat.create(model_path, {
		"system_prompt": persona,
		"n_ctx": context_size,
		"use_gpu": use_gpu,
		"n_threads": cpu_threads,
		"template_variables": {"enable_thinking": false},
	})
	if _chat == null:
		push_error("MannequinAgent: the chat could not be created, see the Errors tab.")
		return

	await _greet()

	# These loops are independent of the model, they run in parallel.
	if enable_wander:
		_wander_loop()
	if enable_quips:
		_quip_loop()

	_connect_user_actions()
	_connect_progression()
	_announce_current_power()

	if test_feature != "none":
		await explain_feature(test_feature)


## Maurice explains a feature: "sword", "fire" or "ice".
## Call it from a button, a voice command, a gesture... It waits if Maurice
## is already busy answering something else. He keeps walking meanwhile.
func explain_feature(feature: String) -> void:
	if not FEATURE_SHEETS.has(feature):
		push_warning("MannequinAgent: unknown feature '%s' (expected: %s)." % [feature, FEATURE_SHEETS.keys()])
		return
	if feature == "ice" and _progression != null and not _progression.is_unlocked(Globals.ELEMENTS.ICE):
		react_line("locked_ice")
		return
	var style: String = EXPLAIN_STYLE_MASOCHIST if personality == Personality.MASOCHIST else EXPLAIN_STYLE_NORMAL
	var prompt := """The user is asking you how to use %s.
%s
Say all the gestures from the reference sheet, in order, in your own words, in %d short sentences maximum.
Do not invent any gestures: rely only on this sheet.
%s""" % [FEATURE_NAMES[feature], style, FEATURE_MAX_SENTENCES[feature], FEATURE_SHEETS[feature]]
	var reply = await _ask(prompt)
	if reply != null:
		_say_aloud(reply, true)


## Call this when the mannequin gets hit (by the sword, a fireball, the
## frost breath...). `what` describes the hit, e.g. "a sword slash",
## "a fireball", "a frost breath". Hits closer than `cooldown`
## seconds apart are ignored, and so are hits during an explanation.
func react_to_hit(what: String = "a hit", cooldown: float = 3.0) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	if now - _last_hit_time < cooldown or _pending_requests > 0:
		return
	if Time.get_ticks_msec() < _protected_until_msec:
		return
	_last_hit_time = now
	var reply = await _ask("The user just hit you with %s. React in a single short sentence, casually, in character. Do not repeat your previous reaction." % what)
	if reply != null:
		_say_aloud(reply)


## Updates a user hand action boolean and reacts (pre-recorded MP3 first, LLM fallback).
func react_to_action(action_key: String, active: bool, event_key: String, event_description: String) -> void:
	user_actions[action_key] = active
	if not enable_action_reactions:
		return
	# Progression lines have priority: let them be triggered first (same frame).
	await get_tree().process_frame
	if _progression != null and Time.get_ticks_msec() - _last_progress_msec < 1000:
		return
	if _line_queue_running:
		return
	var now := Time.get_ticks_msec() / 1000.0
	if now - _last_action_time < action_reaction_cooldown or _pending_requests > 0:
		return
	if Time.get_ticks_msec() < _protected_until_msec:
		return
	_last_action_time = now

	var pool := _action_reaction_pool(event_key)
	if not pool.is_empty():
		var index := randi() % pool.size()
		var audio := _load_action_audio(event_key, index)
		if audio != null:
			_say_aloud(pool[index], false, audio)
			return

	var state_text := "true" if active else "false"
	var prompt := "Hand action update: %s = %s (%s). React in one short spoken sentence, in character. Do not repeat your previous reaction." % [action_key, state_text, event_description]
	var reply = await _ask(prompt)
	if reply != null:
		_say_aloud(reply)


func _action_reaction_pool(event_key: String) -> Array:
	var table: Dictionary = ACTION_REACTIONS_MASOCHIST if personality == Personality.MASOCHIST else ACTION_REACTIONS_NORMAL
	return table.get(event_key, [])


func _load_action_audio(event_key: String, index: int) -> AudioStream:
	var path := "%s%s_%02d.mp3" % [ACTION_AUDIO_DIR, event_key, index + 1]
	if not ResourceLoader.exists(path):
		return null
	return load(path) as AudioStream


# ---- User hand action tracking ----------------------------------------------

func _connect_user_actions() -> void:
	for node in get_tree().get_nodes_in_group(&"pickup_handlers"):
		_wire_pickup_handler(node)
	for node in get_tree().get_nodes_in_group(&"finger_snap_detectors"):
		_wire_snap_detector(node)
	for node in get_tree().get_nodes_in_group(&"death_balls"):
		_wire_death_ball(node)
	for node in get_tree().get_nodes_in_group(&"blow_magics"):
		_wire_blow_magic(node)
	for node in get_tree().get_nodes_in_group(&"sword_fires"):
		_wire_sword_fire(node)
	for node in get_tree().get_nodes_in_group(&"hand_orbs"):
		_wire_hand_orb(node)
	get_tree().node_added.connect(_on_scene_node_added)


func _on_scene_node_added(node: Node) -> void:
	# Dynamic nodes (SwordFire inside sword.tscn, HandOrb) join their groups in _ready().
	_wire_dynamic_node.call_deferred(node)


func _wire_dynamic_node(node: Node) -> void:
	if not is_instance_valid(node):
		return
	if node.is_in_group(&"sword_fires"):
		_wire_sword_fire(node)
	elif node.is_in_group(&"hand_orbs"):
		_wire_hand_orb(node)
	elif node.is_in_group(&"pickup_handlers"):
		_wire_pickup_handler(node)
	elif node.is_in_group(&"finger_snap_detectors"):
		_wire_snap_detector(node)
	elif node.is_in_group(&"death_balls"):
		_wire_death_ball(node)
	elif node.is_in_group(&"blow_magics"):
		_wire_blow_magic(node)


func _wire_pickup_handler(node: Node) -> void:
	if node.has_signal("sword_taken") and not node.sword_taken.is_connected(_on_sword_taken):
		node.sword_taken.connect(_on_sword_taken)
	if node.has_signal("sword_dropped") and not node.sword_dropped.is_connected(_on_sword_dropped):
		node.sword_dropped.connect(_on_sword_dropped)


func _wire_snap_detector(node: Node) -> void:
	if node.has_signal("finger_snapped") and not node.finger_snapped.is_connected(_on_finger_snapped):
		node.finger_snapped.connect(_on_finger_snapped)


func _wire_death_ball(node: Node) -> void:
	if node.has_signal("ball_created") and not node.ball_created.is_connected(_on_death_ball_created):
		node.ball_created.connect(_on_death_ball_created)
	if node.has_signal("ball_thrown") and not node.ball_thrown.is_connected(_on_death_ball_thrown):
		node.ball_thrown.connect(_on_death_ball_thrown)


func _wire_blow_magic(node: Node) -> void:
	if node.has_signal("spell_activated") and not node.spell_activated.is_connected(_on_ice_spell_activated):
		node.spell_activated.connect(_on_ice_spell_activated)


func _wire_sword_fire(node: Node) -> void:
	if node.has_signal("ignited") and not node.ignited.is_connected(_on_sword_ignited):
		node.ignited.connect(_on_sword_ignited)
	if node.has_signal("extinguished") and not node.extinguished.is_connected(_on_sword_extinguished):
		node.extinguished.connect(_on_sword_extinguished)


func _wire_hand_orb(node: Node) -> void:
	if node.has_signal("fired") and not node.fired.is_connected(_on_orb_fired):
		node.fired.connect(_on_orb_fired)
	if node.has_signal("absorbed") and not node.absorbed.is_connected(_on_orb_absorbed):
		node.absorbed.connect(_on_orb_absorbed)


func _on_sword_taken(_body: Node) -> void:
	_held_swords += 1
	react_to_action("holding_sword", true, "sword_taken", "the user just summoned or grabbed a sword")


func _on_sword_dropped(_body: Node) -> void:
	_held_swords = maxi(0, _held_swords - 1)
	if _held_swords == 0:
		user_actions["holding_sword"] = false


func _on_finger_snapped(_hand: int, _global_pos: Vector3) -> void:
	react_to_action("fireball_ready", true, "fireball_ready", "the user just snapped their fingers to summon a fireball")


func _on_orb_fired(_direction: Vector3) -> void:
	react_to_action("fireball_ready", false, "fireball_fired", "the user just shot a fireball")


func _on_orb_absorbed() -> void:
	user_actions["fireball_ready"] = false


func _on_death_ball_created(_hand: int) -> void:
	react_to_action("death_ball_ready", true, "death_ball_ready", "the user just summoned a giant death ball")


func _on_death_ball_thrown(_direction: Vector3) -> void:
	react_to_action("death_ball_ready", false, "death_ball_thrown", "the user just threw the death ball")


func _on_sword_ignited() -> void:
	react_to_action("sword_on_fire", true, "sword_ignited", "the user just set their sword on fire")


func _on_sword_extinguished() -> void:
	user_actions["sword_on_fire"] = false


func _on_ice_spell_activated(activated: bool) -> void:
	if activated:
		react_to_action("ice_spell_active", true, "ice_spell", "the user just activated the ice spell and is blowing frost")
	else:
		user_actions["ice_spell_active"] = false


func _greet() -> void:
	var reply = await _ask("Say hello to the user who just arrived and introduce yourself in one short spoken sentence.")
	if reply == null:
		push_warning("MannequinAgent: the greeting failed.")
		return
	_say_aloud(reply)

# ---- Progression ---------------------------------------------------------------

func _connect_progression() -> void:
	_progression = get_tree().get_first_node_in_group(&"power_progression") as PowerProgression
	if _progression == null:
		push_warning("MannequinAgent: no PowerProgression node found, no progression lines.")
		return
	_progression.task_completed.connect(_on_task_completed)
	_progression.power_mastered.connect(_on_power_mastered)
	_progression.power_unlocked.connect(_on_power_unlocked)


## At startup: introduces the current power and the first task to do.
func _announce_current_power() -> void:
	if _progression == null:
		return
	var power : int = _progression.get_current_power()
	if power == -1:
		return
	react_power_intro(power)
	_hint_for_current_power()


func _on_task_completed(_power : int, task_id : StringName, _remaining : int) -> void:
	_last_progress_msec = Time.get_ticks_msec()
	react_task_completed(String(task_id))


func _on_power_mastered(power : int) -> void:
	_last_progress_msec = Time.get_ticks_msec()
	if power == _progression.power_order.back():
		react_all_mastered()


func _on_power_unlocked(power : int) -> void:
	_last_progress_msec = Time.get_ticks_msec()
	react_power_unlocked(power)
	_hint_for_current_power()


## Queues a hint about the first task still to do on the current power.
## Returns true if a hint was queued.
func _hint_for_current_power() -> bool:
	if _progression == null:
		return false
	var power : int = _progression.get_current_power()
	if power == -1:
		return false
	var remaining : Array[StringName] = _progression.get_remaining_tasks(power)
	if remaining.is_empty():
		return false
	react_hint(String(remaining[0]))
	return true


# ---- Reaction methods (precise pre-written lines) ----------------------------

## Says the line registered under `key` in the PROGRESS_LINES tables.
func react_line(key: String) -> void:
	var table : Dictionary = PROGRESS_LINES_MASOCHIST if personality == Personality.MASOCHIST else PROGRESS_LINES_NORMAL
	if not table.has(key):
		push_warning("MannequinAgent: no progression line for key '%s'." % key)
		return
	say_line(table[key], _load_progress_audio(key))


func react_task_completed(task_id: String) -> void:
	react_line("done_" + task_id)


func react_hint(task_id: String) -> void:
	react_line("hint_" + task_id)


func react_power_intro(power: int) -> void:
	react_line("intro_" + Globals.ELEMENTS.keys()[power])


func react_power_unlocked(power: int) -> void:
	react_line("unlock_" + Globals.ELEMENTS.keys()[power])


func react_all_mastered() -> void:
	react_line("all_done")


## Queues a line: lines never overlap and wait for the current speech to end.
func say_line(text: String, audio: AudioStream = null) -> void:
	_line_queue.append([ text, audio ])
	if not _line_queue_running:
		_run_line_queue()


func _run_line_queue() -> void:
	_line_queue_running = true
	while not _line_queue.is_empty() and is_inside_tree():
		# Frozen in ice: queued lines wait until he's free.
		while _is_speaking() or _pending_requests > 0 or _mannequin.is_frozen():
			await get_tree().create_timer(0.3).timeout
		var entry : Array = _line_queue.pop_front()
		await _say_aloud(entry[0], true, entry[1])
	_line_queue_running = false


func _load_progress_audio(key: String) -> AudioStream:
	var path := "%s%s.mp3" % [ PROGRESS_AUDIO_DIR, key ]
	if not ResourceLoader.exists(path):
		return null
	return load(path) as AudioStream

# ---- Wander (no LLM involved) -----------------------------------------------

func _wander_loop() -> void:
	while is_inside_tree():
		await get_tree().create_timer(randf_range(wander_delay_range.x, wander_delay_range.y)).timeout
		if _mannequin.is_moving():
			continue
		_wander_once()


func _wander_once() -> void:
	# Wander zone: a part of the room around its center (wander_area_percent).
	var area := _mannequin.get_wander_area()
	var current := Vector2(_mannequin.global_position.x, _mannequin.global_position.z)
	var target := current
	# The mannequin corrects targets that fall inside the user circle.
	for attempt in range(10):
		var candidate := Vector2(randf_range(area.position.x, area.end.x), randf_range(area.position.y, area.end.y))
		if candidate.distance_to(current) >= min_wander_distance:
			target = candidate
			break
	_mannequin.walk_to(target.x, target.y)


# ---- Idle lines --------------------------------------------------------------

func _quip_loop() -> void:
	while is_inside_tree():
		await get_tree().create_timer(randf_range(quip_delay_range.x, quip_delay_range.y)).timeout
		# Never talk over a request in progress or a line still being spoken.
		if _pending_requests > 0 or _is_speaking() or _line_queue_running:
			continue
		# Sometimes, hint at the next task to do instead of a random quip.
		if _progression != null and randf() < hint_chance and _hint_for_current_power():
			continue
		var index := _pick_quip_index()
		_say_aloud(_quip_pool()[index], false, _load_quip_audio(index))

func _quip_pool() -> Array:
	return QUIPS_MASOCHIST if personality == Personality.MASOCHIST else QUIPS_NORMAL


func _pick_quip_index() -> int:
	var count := _quip_pool().size()
	var index := randi() % count
	# Avoid saying the same line twice in a row.
	while count > 1 and index == _last_quip_index:
		index = randi() % count
	_last_quip_index = index
	return index


## Pre-generated audio of an idle line, or null if the file doesn't exist yet.
func _load_quip_audio(index: int) -> AudioStream:
	var path := "%s%02d.mp3" % [QUIP_AUDIO_DIR, index + 1]
	if not ResourceLoader.exists(path):
		return null
	return load(path) as AudioStream


func _personality_key() -> String:
	return "masochist" if personality == Personality.MASOCHIST else "normal"


# ---- Model access -------------------------------------------------------------

## Sends a message to the model, one at a time. Returns the cleaned reply
## text or null if it failed.
func _ask(prompt: String):
	if _chat == null:
		return null
	_pending_requests += 1
	while _busy:
		await get_tree().process_frame
	_busy = true

	# Keeps the context short, small models degrade on long histories.
	_request_count += 1
	if _request_count % requests_before_reset == 0:
		await _chat.reset_history()

	var stream = _chat.ask(prompt)
	var reply = await stream.completed()
	_busy = false
	_pending_requests -= 1
	if reply == null:
		return null
	return _clean_reply(str(reply))


# Removes stage directions between asterisks and surrounding quotes.
func _clean_reply(raw: String) -> String:
	var regex := RegEx.new()
	regex.compile("\\*[^*]*\\*")
	var text := regex.sub(raw, "", true).strip_edges()
	return text.lstrip("\"«» ").rstrip("\"«» ")


# ---- Speech -------------------------------------------------------------------

func _setup_bubble() -> void:
	_speech_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_speech_label.width = bubble_width_px
	# The text grows upward, away from the mannequin's head.
	_speech_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM

	_bubble_timer = Timer.new()
	_bubble_timer.one_shot = true
	_bubble_timer.timeout.connect(_speech_label.hide)
	add_child(_bubble_timer)


func _setup_voice() -> void:
	var voices := DisplayServer.tts_get_voices_for_language("en")
	if voices.is_empty():
		push_warning("MannequinAgent: no English TTS voice found, text bubble only.")
		return
	_voice_id = voices[0]


## Cuts the current line (voice, system voice and bubble).
func _stop_speaking() -> void:
	DisplayServer.tts_stop()
	if _voice != null:
		_voice.stop()
	_speech_label.hide()
	_speech_end_msec = 0


func _is_speaking() -> bool:
	if _speech_pending or Time.get_ticks_msec() < _speech_end_msec:
		return true
	if _voice != null and _voice.playing:
		return true
	return DisplayServer.tts_is_speaking()


## Shows and speaks a line. `protect` shields it from hit reactions (used
## for explanations). Audio priority: `audio` if given (pre-generated),
## then ElevenLabs, then the system voice.
func _say_aloud(text: String, protect: bool = false, audio: AudioStream = null) -> void:
	# Frozen in ice: he can't talk (idle lines and reactions are dropped).
	if text.is_empty() or _mannequin.is_frozen():
		return
	# Reserve the speech slot right away: idle lines and hit reactions wait for it.
	_speech_pending = true
	if protect:
		_protected_until_msec = Time.get_ticks_msec() + 30000

	if audio == null and use_elevenlabs_api and _voice != null:
		audio = await _voice.fetch_stream(text, _personality_key())

	# Longer texts stay longer, so they can be read.
	var duration := maxf(bubble_duration, text.length() * 0.07)
	if audio != null:
		duration = maxf(bubble_duration, audio.get_length() + 1.0)
	_speech_label.text = text
	_speech_label.show()
	_bubble_timer.start(duration)
	_speech_end_msec = Time.get_ticks_msec() + int(duration * 1000.0)
	if protect:
		_protected_until_msec = _speech_end_msec
	_speech_pending = false

	DisplayServer.tts_stop()
	if audio != null:
		_voice.play_line(audio)
	elif not _voice_id.is_empty():
		DisplayServer.tts_speak(text, _voice_id, system_tts_volume)
