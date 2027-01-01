extends Button
class_name ViewButton
## Switches the battlefield between figures (the art view) and symbols (the
## tactical view), also with the V key. The choice is kept in the settings file
## beside the music's.

signal view_changed(is_tactical: bool)

var is_tactical := false


func _init() -> void:
    name = "ViewButton"
    focus_mode = Control.FOCUS_NONE
    tooltip_text = "Show units as figures or as symbols"
    var key := InputEventKey.new()
    key.keycode = KEY_V
    shortcut = Shortcut.new()
    shortcut.events = [key]
    is_tactical = saved_view()
    pressed.connect(_switch)
    _show_view()


static func saved_view() -> bool:
    var settings := ConfigFile.new()
    var saved = settings.get_value("view", "tactical", false) if settings.load(MusicPlayer.path) == OK else false
    return saved if saved is bool else false


func _switch() -> void:
    is_tactical = not is_tactical
    _show_view()
    var settings := ConfigFile.new()
    settings.load(MusicPlayer.path)
    settings.set_value("view", "tactical", is_tactical)
    settings.save(MusicPlayer.path)
    view_changed.emit(is_tactical)


func _show_view() -> void:
    text = "View: %s" % ("Tactical" if is_tactical else "Art")
