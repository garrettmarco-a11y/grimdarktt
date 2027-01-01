extends Node
class_name SoundPlayer
## The sound effects (the "Sounds" autoload). Anything asks for one by name with
## `play`, at once or after a wait; the sounds of a match are chosen by MatchSounds.
## Presentation only: nothing waits for a sound, and the variation played comes
## from a random generator of its own, never from the game's dice.
##
## The files are assets/sfx/<name><variation>.ogg, made by
## tools/sounds/make_sounds.py. A gun's name ends in its volley's size ("rifle_m").

const FOLDER := "res://assets/sfx/"
## Variations of each sound that has more than one.
const VARIATIONS := {"explosion": 2}
## Sounds with only one file.
const SINGLE: Array[String] = ["wreck", "round", "objective", "tactic", "broken", "match_end", "mark", "button", "refuse"]
const DEFAULT_VARIATIONS := 3
## At most this many play at once; the quietest gives way.
const MAX_PLAYING := 8
## How loud each sound was made, for choosing which gives way. Others are 0.15.
const LOUDNESS := {"explosion": 0.25, "cannon": 0.25, "blast": 0.2, "auto": 0.19, "rail": 0.19, "wreck": 0.19,
    "scatter": 0.18, "plasma": 0.17, "match_end": 0.16, "armor": 0.1, "dice": 0.08, "refuse": 0.04, "mark": 0.03, "button": 0.02}
const DEFAULT_LOUDNESS := 0.15
## The sounds of squads on the move (assets/sfx/move_<name>_<variation>.ogg) and
## how many variations each has. They repeat for as long as `keep_moving` asks,
## beside the others: at most one of each, and none gives way.
const MOVES := {"march": 2, "charge": 2, "gallop": 2, "skitter": 2, "walker": 1, "engine": 1, "speeder": 1}
## A move is heard for at least this long, then fades.
const MOVE_SECONDS := 0.5
const MOVE_FADE := 0.4
## The same sound again within this many seconds is heard once.
const REPEAT_SECONDS := 0.08
## Each playing is up to this much higher or lower than the file.
const PITCH_SPREAD := 0.04
## Loudness of each step of MusicPlayer.LEVEL_NAMES, as a part of the file's own.
const LEVEL_VOLUMES := [0.0, 0.3, 0.6, 1.0]
const DEFAULT_LEVEL := 2

## The one player, or null where the game runs without it.
static var instance: SoundPlayer

signal level_changed
## `sound` starts now (also when the level is Off, which only silences it).
signal played(sound: String)

## Index in MusicPlayer.LEVEL_NAMES.
var level := DEFAULT_LEVEL

var _voices: Array[AudioStreamPlayer] = []
## The loudness of what each voice last played.
var _voice_loudness: Array[float] = []
## Sounds still to come: [seconds left, name].
var _waiting: Array[Array] = []
## The moves being heard, by name: each one's voice, and the seconds until it has faded.
var _moves := {}
var _move_left := {}
var _clock := 0.0
## When each sound last started, by `_clock`.
var _started := {}
var _random := RandomNumberGenerator.new()


func _init() -> void:
    instance = self


func _ready() -> void:
    for i in MAX_PLAYING:
        var voice := AudioStreamPlayer.new()
        add_child(voice)
        _voices.append(voice)
        _voice_loudness.append(0.0)
    load_level()
    get_tree().node_added.connect(_on_node_added)


## Plays `sound` after `wait` seconds.
static func play(sound: String, wait := 0.0) -> void:
    if instance:
        instance._waiting.append([wait, sound])


static func is_waiting(sound: String) -> bool:
    return instance != null and instance._waiting.any(func(entry: Array) -> bool: return entry[1] == sound)


## Drops `sound`, or everything for "", if it has not started yet.
static func cancel(sound := "") -> void:
    if instance:
        instance._waiting = instance._waiting.filter(func(entry: Array) -> bool: return sound != "" and entry[1] != sound)


## Keeps the sound of a move going, or starts it. Call it in every frame of the
## move; without that it fades.
static func keep_moving(sound: String) -> void:
    if instance:
        instance._keep_moving(sound)


static func move_path_of(sound: String, variation: int) -> String:
    return "%smove_%s_%d.ogg" % [FOLDER, sound, variation]


static func variations(sound: String) -> int:
    return 1 if sound in SINGLE else VARIATIONS.get(sound, DEFAULT_VARIATIONS)


## The file of one variation, counted from 1: "rifle_m2.ogg", "armor_2.ogg".
static func path_of(sound: String, variation: int) -> String:
    var joint := "" if sound.right(2) in ["_s", "_m", "_l"] else "_"
    return "%s%s%s%d.ogg" % [FOLDER, sound, joint, variation]


## A button that shows the volume and steps through Off, Low, Medium and High.
static func make_button() -> Button:
    return MusicPlayer.LevelButton.new(instance, "Sound", "How loud the sound effects are")


func _process(delta: float) -> void:
    advance(delta)


func advance(delta: float) -> void:
    _clock += delta
    _fade_moves(delta)
    var due: Array[String] = []
    for entry in _waiting:
        entry[0] -= delta
        if entry[0] <= 0.0:
            due.append(entry[1])
    if due.is_empty():
        return
    _waiting = _waiting.filter(func(entry: Array) -> bool: return entry[0] > 0.0)
    for sound in due:
        _start(sound)


func _start(sound: String) -> void:
    if _clock - _started.get(sound, -INF) < REPEAT_SECONDS:
        return
    _started[sound] = _clock
    played.emit(sound)
    if level == 0:
        return
    var loudness := loudness_of(sound)
    var voice := _voice_for(loudness)
    if voice < 0:
        return
    _voice_loudness[voice] = loudness
    _voices[voice].stream = load(path_of(sound, _random.randi_range(1, variations(sound))))
    _voices[voice].pitch_scale = _random.randf_range(1.0 - PITCH_SPREAD, 1.0 + PITCH_SPREAD)
    _voices[voice].play()


func _keep_moving(sound: String) -> void:
    if _moves.has(sound):
        _move_left[sound] = maxf(_move_left[sound], MOVE_FADE)
        return
    var stream: AudioStreamOggVorbis = load(move_path_of(sound, _random.randi_range(1, MOVES[sound])))
    stream.loop = true
    var voice := AudioStreamPlayer.new()
    voice.stream = stream
    add_child(voice)
    _moves[sound] = voice
    _move_left[sound] = MOVE_SECONDS + MOVE_FADE
    voice.volume_linear = LEVEL_VOLUMES[level]
    played.emit("move_" + sound)
    if level > 0:
        voice.play()


func _fade_moves(delta: float) -> void:
    for sound: String in _moves.keys():
        _move_left[sound] -= delta
        var voice: AudioStreamPlayer = _moves[sound]
        if _move_left[sound] <= 0.0:
            voice.stop()
            voice.queue_free()
            _moves.erase(sound)
            _move_left.erase(sound)
        else:
            voice.volume_linear = LEVEL_VOLUMES[level] * minf(_move_left[sound] / MOVE_FADE, 1.0)


## "rifle_m" and "dice_few" are as loud as "rifle" and "dice".
static func loudness_of(sound: String) -> float:
    return LOUDNESS.get(sound, LOUDNESS.get(sound.get_slice("_", 0), DEFAULT_LOUDNESS))


## A voice that is free, or else the quietest one's, unless the new sound is
## quieter still (-1).
func _voice_for(loudness: float) -> int:
    var quietest := 0
    for i in _voices.size():
        if not _voices[i].playing:
            return i
        if _voice_loudness[i] < _voice_loudness[quietest]:
            quietest = i
    return quietest if _voice_loudness[quietest] <= loudness else -1


func next_level() -> void:
    set_level((level + 1) % MusicPlayer.LEVEL_NAMES.size())


## Sets the volume and keeps it, beside the music's, for the next time.
func set_level(to: int) -> void:
    _apply_level(to)
    MusicPlayer.save_level("sound", level)


func load_level() -> void:
    _apply_level(MusicPlayer.saved_level("sound", DEFAULT_LEVEL))


func _apply_level(to: int) -> void:
    level = to
    for voice in _voices:
        voice.volume_linear = LEVEL_VOLUMES[level]
        if level == 0:
            voice.stop()
    level_changed.emit()


## Every button in the game clicks.
func _on_node_added(node: Node) -> void:
    if node is BaseButton and not node.pressed.is_connected(_click):
        node.pressed.connect(_click)


func _click() -> void:
    play("button")
