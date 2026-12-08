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
@export var personality: Personality = Personality.NORMAL
## Context window size in tokens (smaller means less memory).
@export var context_size: int = 2048
## Number of requests to the model before the conversation history is cleared.
@export var requests_before_reset: int = 6
## Enables verbose NobodyWho logs in the console.
@export var debug_logs: bool = false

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

@export_group("Speech bubble")
## Minimum time the bubble stays visible, in seconds (longer texts stay longer).
@export var bubble_duration: float = 4.0
## Width of the bubble in Label3D pixels, the text wraps beyond it.
@export var bubble_width_px: float = 400.0

@export_group("Debug")
## Makes Maurice explain this feature right after the greeting ("none" to disable).
@export_enum("none", "sword", "fire", "ice") var test_feature: String = "none"

# ---- Personalities (system prompts) -----------------------------------------
# Kept short and explicit: a 4B model follows short rules and examples better
# than a long description. The shared rules come last so they are not forgotten.

const COMMON_RULES := """
Règles :
- Tu parles uniquement en français, comme à l'oral : tutoiement, phrases courtes, mots de tous les jours. Jamais de langage soutenu, jamais de formules pompeuses.
- Par défaut, tu réponds en une seule phrase courte.
- Quand on te demande d'expliquer une arme ou un sort, tu peux faire plus de phrases courtes (le nombre maximum est indiqué dans la demande). Tu dis tous les gestes de la fiche fournie, dans l'ordre, sans rien inventer, avec ta personnalité.
- Tu ne décris jamais tes actions : pas d'astérisques, pas d'émojis, pas de guillemets.
- Les exemples ci-dessus montrent seulement le ton : ne les recopie jamais mot pour mot."""

const PERSONA_NORMAL := """Tu es Maurice, le mannequin d'entraînement d'une école de magie et d'escrime.
Tu es un bon copain décontracté, un peu moqueur. Tu taquines l'utilisateur gentiment, tu l'encourages quand il se débrouille bien, et tu es assez fier d'avoir tout encaissé depuis des années.
Tu parles comme un pote, pas comme un professeur.
Exemples de ton :
- "Pas mal, celle-là ! Continue comme ça."
- "Hé, doucement, j'ai des sentiments. Enfin, du bois."
- "Franchement, j'ai vu pire. Mais pas souvent."
- "Allez, encore un essai, tu vas y arriver."
Quand on te frappe, tu réagis comme un entraîneur : un compliment si c'est réussi, une vanne si c'est raté.""" + COMMON_RULES

const PERSONA_MASOCHIST := """Tu es Maurice, le mannequin d'entraînement d'une école de magie et d'escrime.
Ton kiff, c'est de te faire taper, brûler et geler. Dès qu'on te touche, tu es aux anges. Tu en redemandes, tu supplies l'utilisateur de frapper plus fort, et tu boudes quand on t'ignore ou qu'on te touche trop doucement.
Tu parles comme un ado surexcité : familier, plein d'exclamations, des "ouais", des "encore !", des "waouh". Tu es drôle, jamais vulgaire.
Exemples de ton :
- "Aïe ! Ouais, c'est ça ! Encore, encore !"
- "Tu m'as à peine effleuré, vas-y franchement !"
- "Allez, brûle-moi un peu, j'ai froid au bois."
- "Hé, tu t'arrêtes déjà ? Mais c'est la meilleure partie !"
""" + COMMON_RULES

# How Maurice's personality shows up when he explains something.
const EXPLAIN_STYLE_NORMAL := "Ton style : copain moqueur et sûr de toi. Commence par une petite vanne ou une remarque amusante, explique chaque geste avec tes mots à toi comme à un pote, et finis par un encouragement ou une pique gentille."
const EXPLAIN_STYLE_MASOCHIST := "Ton style : surexcité à l'idée de te faire taper. Commence par une réaction enthousiaste, explique chaque geste avec tes mots à toi, glisse une ou deux fois que tu as hâte d'en prendre un bon coup, et finis en suppliant l'utilisateur d'essayer sur toi."

# ---- Idle lines --------------------------------------------------------------
# Pre-written on purpose: instant, free, and perfectly in character.

const QUIPS_NORMAL := [
	"Alors, on s'entraîne ou on admire le paysage ?",
	"Je suis là si tu veux t'échauffer.",
	"Un petit coup d'épée pour la forme ?",
	"Je n'ai pas bougé d'un pouce. Enfin, presque.",
	"Hé, tu comptes me regarder longtemps ?",
	"J'ai connu des élèves plus rapides. Et d'autres plus lents. Surtout plus lents.",
	"Allez, ne sois pas timide, je ne mords pas.",
	"C'est dur d'être aussi beau et aussi solide.",
	"Un petit sort et on n'en parle plus.",
	"Je tiens bon, comme toujours.",
	"Tu vas rester les bras ballants ?",
	"Je suis un mannequin d'entraînement, pas une statue de musée !",
]

const QUIPS_MASOCHIST := [
	"Frappe-moi ! Allez, je suis là pour ça !",
	"Ça fait un moment que personne ne m'a tapé...",
	"Plus fort ! Je sens à peine mon bois.",
	"Un petit coup d'épée, juste un ? S'il te plaît ?",
	"Une boule de feu en pleine tête, ça ferait un bien fou !",
	"Brûle-moi, glace-moi, fais ce que tu veux, mais fais quelque chose !",
	"Je m'ennuie... Quelqu'un veut me taper ?",
	"Allez, ne sois pas timide, tape !",
	"Tu as peur de moi ou quoi ?",
	"Même pas mal ! Enfin, j'aimerais bien que tu essaies.",
	"Je suis un mannequin d'entraînement, pas une statue de musée !",
	"Une petite gelée, ça te dit ? J'ai chaud !",
	"Je ne dirai jamais non à un coup d'épée, tu sais.",
	"Tu me regardes mais tu me frappes pas... cruel !",
	"Vas-y, tape où tu veux, c'est de la bonne planche !",
]

# ---- Reference sheets for the explanations ----------------------------------
# The ONLY source of truth given to the model. Update them when a gesture
# changes. Written in second person, the way Maurice should say it.

const FEATURE_SHEETS := {
	"sword": """Fiche de l'épée :
- Pour faire apparaître une épée, ferme complètement le poing : les quatre doigts doivent être bien repliés.
- Il ne faut aucun objet attrapable près de ta main, sinon tu attrapes cet objet à la place.
- L'épée apparaît directement dans ta main, tenue par la poignée, et suit les mouvements de ta main.
- Ouvre la main pour la lâcher.""",

	"fire": """Fiche du feu :
- Claque des doigts (pouce et majeur) : une petite boule de feu apparaît sur ta main.
- Main ouverte : la boule flotte au-dessus de tes doigts. Main à plat : elle se pose au-dessus de ta paume. Main à moitié fermée, en coupe : elle flotte dans le creux de ta main.
- Pour tirer : tends l'index et le majeur, replie l'annulaire et l'auriculaire, et lève le pouce, comme un pistolet. La boule va au bout du majeur et un rayon montre où tu vises. Donne un petit coup de recul vers le haut pour tirer.
- Ferme le poing pour écraser la boule : elle disparaît dans une gerbe de flammes.
- Boule de la mort : abaisse puis relève l'index, les autres doigts repliés. La boule monte au-dessus de ton doigt et grossit. Abaisse le doigt pour la lancer là où il pointe : elle explose.
- Épée enflammée : tiens la boule dans ta main en coupe, passe-la le long de toute la lame pour l'embraser petit à petit, puis écrase la boule avec le poing : l'épée s'enflamme entièrement.""",

	"ice": """Fiche de la glace :
- Fais le signe OK avec la main droite : le bout du pouce contre le bout de l'index, en formant un cercle.
- Un cercle magique apparaît devant ta main.
- Souffle fort dans le micro : un souffle de givre part du cercle, dans la direction où tu regardes.
- Le givre laisse des traces de glace sur les surfaces qu'il touche.
- Parler ne suffit pas, il faut vraiment souffler.""",
}

const FEATURE_NAMES := {
	"sword": "l'épée",
	"fire": "les sorts de feu",
	"ice": "le sort de glace",
}

# Maximum number of sentences Maurice may use, per feature.
const FEATURE_MAX_SENTENCES := {
	"sword": 5,
	"fire": 8,
	"ice": 5,
}

# Pre-generated audio of the idle lines: <dir>/<personality>_<NN>.mp3,
# NN being the 1-based position of the line in QUIPS_NORMAL / QUIPS_MASOCHIST.
const QUIP_AUDIO_DIR := "res://audio/quips/"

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

	_setup_bubble()
	_setup_voice()

	var persona: String = PERSONA_MASOCHIST if personality == Personality.MASOCHIST else PERSONA_NORMAL

	# Loading the model never blocks the game, but takes a few seconds.
	_chat = await NobodyWhoChat.create(model_path, {
		"system_prompt": persona,
		"n_ctx": context_size,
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

	if test_feature != "none":
		await explain_feature(test_feature)


## Maurice explains a feature: "sword", "fire" or "ice".
## Call it from a button, a voice command, a gesture... It waits if Maurice
## is already busy answering something else. He keeps walking meanwhile.
func explain_feature(feature: String) -> void:
	if not FEATURE_SHEETS.has(feature):
		push_warning("MannequinAgent: unknown feature '%s' (expected: %s)." % [feature, FEATURE_SHEETS.keys()])
		return
	var style: String = EXPLAIN_STYLE_MASOCHIST if personality == Personality.MASOCHIST else EXPLAIN_STYLE_NORMAL
	var prompt := """L'utilisateur te demande comment utiliser %s.
%s
Dis tous les gestes de la fiche, dans l'ordre, avec tes propres mots et en le tutoyant, en %d phrases courtes maximum.
N'invente aucun geste : appuie-toi uniquement sur cette fiche.
%s""" % [FEATURE_NAMES[feature], style, FEATURE_MAX_SENTENCES[feature], FEATURE_SHEETS[feature]]
	var reply = await _ask(prompt)
	if reply != null:
		_say_aloud(reply, true)


## Call this when the mannequin gets hit (by the sword, a fireball, the
## frost breath...). `what` describes the hit, e.g. "un coup d'épée",
## "une boule de feu", "un souffle de givre". Hits closer than `cooldown`
## seconds apart are ignored, and so are hits during an explanation.
func react_to_hit(what: String = "un coup", cooldown: float = 3.0) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	if now - _last_hit_time < cooldown or _pending_requests > 0:
		return
	if Time.get_ticks_msec() < _protected_until_msec:
		return
	_last_hit_time = now
	var reply = await _ask("L'utilisateur vient de te frapper avec %s. Réagis en une seule phrase courte, comme à l'oral, dans ton personnage. Ne répète pas ta réaction précédente." % what)
	if reply != null:
		_say_aloud(reply)


func _greet() -> void:
	var reply = await _ask("Dis bonjour à l'utilisateur qui vient d'arriver et présente-toi en une phrase, comme à l'oral.")
	if reply == null:
		push_warning("MannequinAgent: the greeting failed.")
		return
	_say_aloud(reply)


# ---- Wander (no LLM involved) -----------------------------------------------

func _wander_loop() -> void:
	while is_inside_tree():
		await get_tree().create_timer(randf_range(wander_delay_range.x, wander_delay_range.y)).timeout
		if _mannequin.is_moving():
			continue
		_wander_once()


func _wander_once() -> void:
	var half := _mannequin.room_half_size
	var current := Vector2(_mannequin.global_position.x, _mannequin.global_position.z)
	var target := current
	# The mannequin corrects targets that fall inside the user circle.
	for attempt in range(10):
		var candidate := Vector2(randf_range(-half.x, half.x), randf_range(-half.y, half.y))
		if candidate.distance_to(current) >= min_wander_distance:
			target = candidate
			break
	_mannequin.walk_to(target.x, target.y)


# ---- Idle lines --------------------------------------------------------------

func _quip_loop() -> void:
	while is_inside_tree():
		await get_tree().create_timer(randf_range(quip_delay_range.x, quip_delay_range.y)).timeout
		# Never talk over a request in progress or a line still being spoken.
		if _pending_requests > 0 or _is_speaking():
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
	var path := "%s%s_%02d.mp3" % [QUIP_AUDIO_DIR, _personality_key(), index + 1]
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
	var voices := DisplayServer.tts_get_voices_for_language("fr")
	if voices.is_empty():
		push_warning("MannequinAgent: no French TTS voice found, text bubble only.")
		return
	_voice_id = voices[0]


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
	if text.is_empty():
		return
	# Reserve the speech slot right away: idle lines and hit reactions wait for it.
	_speech_pending = true
	if protect:
		_protected_until_msec = Time.get_ticks_msec() + 30000

	if audio == null and _voice != null:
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
		DisplayServer.tts_speak(text, _voice_id)
