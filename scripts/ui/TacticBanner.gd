extends PanelContainer
class_name TacticBanner
## Says for a few seconds, over the top of the battlefield, which tactics card was
## just played, on what and with what effect. The results box keeps the same words.

const SHOW_SECONDS := 4.0

var title: Label
var effect: Label

var _left := 0.0


func _init() -> void:
    name = "TacticBanner"
    visible = false
    mouse_filter = Control.MOUSE_FILTER_IGNORE
    var look := UiTheme.style(Color(UiTheme.BOX, 0.95), UiTheme.BRASS, 2)
    look.set_content_margin_all(10.0)
    add_theme_stylebox_override("panel", look)
    var rows := VBoxContainer.new()
    rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
    add_child(rows)
    title = UiTheme.label(UiTheme.TITLE, UiTheme.TEXT, UiTheme.HEADING_FONT)
    effect = UiTheme.label(16)
    for label in [title, effect]:
        label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        rows.add_child(label)


func show_play(play: TacticsController.Play) -> void:
    title.text = TacticText.title(play)
    title.add_theme_color_override("font_color", UiTheme.player_text(play.use.player))
    effect.text = TacticText.effect(play)
    _left = SHOW_SECONDS
    visible = true


func _process(delta: float) -> void:
    if visible:
        _left -= delta
        visible = _left > 0.0
