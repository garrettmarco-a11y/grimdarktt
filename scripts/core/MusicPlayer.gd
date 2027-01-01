extends Node
class_name MusicPlayer
## The background music. It is loaded once with the game (the "Music" autoload), so
## it plays on when one screen takes the place of another. Each screen asks
## for a list of tracks with `play`; asking for the list that is already playing
## changes nothing, and a different one fades in after the old one has faded out.
## The volume is one of four steps, kept in the game's own folder.

## The tracks, in the order they play; after the last comes the first again.
const MENU: Array[String] = ["res://assets/music/desolate_world.ogg"]
const MATCH: Array[String] = [
    "res://assets/music/cyberveil.ogg",
    "res://assets/music/earthshine.ogg",
    "res://assets/music/d_free.ogg",
]
const LEVEL_NAMES := ["Off", "Low", "Medium", "High"]
## Loudness of each step but Off, as a part of the file's own.
const LEVEL_VOLUMES := [0.0, 0.2, 0.45, 1.0]
const DEFAULT_LEVEL := 2
const FADE_SECONDS := 1.5

## Where the volume is kept. Tests use a file of their own.
static var path := "user://settings.cfg"
## The one player, or null where the game runs without it.
static var instance: MusicPlayer

signal level_changed

## Index in LEVEL_NAMES.
var level := DEFAULT_LEVEL
## The list playing now, and the place in it.
var tracks: Array[String] = []
var track := 0
var player := AudioStreamPlayer.new()

## How far faded in, from 0 to 1.
var _fade := 1.0
var _tween: Tween


func _init() -> void:
    instance = self


func _ready() -> void:
    # In a browser the default would unpack whole tracks into memory. Streamed,
    # the music falls silent whenever a frame takes longer than the sound
    # prepared ahead, hence the long audio/driver/output_latency.web in
    # project.godot (Godot's own is 50 ms).
    player.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
    add_child(player)
    player.finished.connect(_next)
    load_level()


## Plays `list` from its start, unless it is already playing.
static func play(list: Array[String]) -> void:
    if instance:
        instance._change_to(list)


## A button that shows the volume and steps through Off, Low, Medium and High.
static func make_button() -> Button:
    return LevelButton.new(instance, "Music", "How loud the music is")


func next_level() -> void:
    set_level((level + 1) % LEVEL_NAMES.size())


## Sets the volume and keeps it for the next time the game is opened.
func set_level(to: int) -> void:
    _apply_level(to)
    save_level("music", level)


func load_level() -> void:
    _apply_level(saved_level("music", DEFAULT_LEVEL))


## Keeps the level of "music" or "sound" in the settings file.
static func save_level(section: String, to: int) -> void:
    var settings := ConfigFile.new()
    settings.load(path)
    settings.set_value(section, "level", to)
    settings.save(path)


## The level kept for "music" or "sound", or `default` without a usable one.
static func saved_level(section: String, default: int) -> int:
    var settings := ConfigFile.new()
    var saved = settings.get_value(section, "level", default) if settings.load(path) == OK else default
    return clampi(saved, 0, LEVEL_NAMES.size() - 1) if saved is int else default


func _apply_level(to: int) -> void:
    level = to
    _update_volume()
    # Off stands still, and goes on from the same place.
    player.stream_paused = level == 0
    level_changed.emit()


func _change_to(list: Array[String]) -> void:
    if list == tracks:
        return
    var was_playing := not tracks.is_empty()
    tracks = list
    if _tween:
        _tween.kill()
    _tween = create_tween()
    if was_playing:
        _tween.tween_method(_set_fade, _fade, 0.0, FADE_SECONDS)
    _tween.tween_callback(_start.bind(0))
    _tween.tween_method(_set_fade, 0.0, 1.0, FADE_SECONDS)


func _start(index: int) -> void:
    track = index
    player.stream = load(tracks[index])
    player.play()
    player.stream_paused = level == 0


func _next() -> void:
    _start((track + 1) % tracks.size())


func _set_fade(to: float) -> void:
    _fade = to
    _update_volume()


func _update_volume() -> void:
    player.volume_linear = LEVEL_VOLUMES[level] * _fade


## Shows the level of `player` (the MusicPlayer or the SoundPlayer) and steps it on.
class LevelButton extends Button:
    var _player: Node
    var _label: String

    func _init(player: Node, label: String, tip: String) -> void:
        _player = player
        _label = label
        name = label + "Button"
        focus_mode = Control.FOCUS_NONE
        tooltip_text = tip
        visible = player != null
        if player:
            pressed.connect(player.next_level)
            player.level_changed.connect(_show_level)
            _show_level()

    func _show_level() -> void:
        text = "%s: %s" % [_label, LEVEL_NAMES[_player.level]]
