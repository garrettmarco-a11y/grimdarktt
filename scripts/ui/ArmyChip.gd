extends Button
class_name ArmyChip
## One squad's chip in the ArmyStrip, which sets what it shows.

const STATUS_COLOR := UiTheme.WARNING
const BAR_HEIGHT := 4.0
const NAME_SIZE := 15
const PADDING := 8.0
## How much of its colour a squad that has acted, or is gone, keeps.
const ACTED_ALPHA := 0.5
const GONE_ALPHA := 0.4

var state: SquadState
var selected := false
var acted := false
## Destroyed, or fled from the battlefield.
var gone := false
## "Shaken", "Broken", "Destroyed"...; empty for nothing to say.
var status := ""

static var _box := UiTheme.style(UiTheme.BOX, UiTheme.BOX_BORDER)
static var _selected_box := UiTheme.style(Color("362c1c"), UiTheme.BRASS_LIGHT)


func _init(shown: SquadState) -> void:
    state = shown
    name = "Chip_%s" % shown.squad_id
    focus_mode = Control.FOCUS_NONE
    size_flags_horizontal = Control.SIZE_EXPAND_FILL
    tooltip_text = "Player %d's %s" % [shown.get_player(), shown.data.display_name]
    for each in ["normal", "hover", "pressed", "disabled", "focus"]:
        add_theme_stylebox_override(each, StyleBoxEmpty.new())
    mouse_entered.connect(queue_redraw)
    mouse_exited.connect(queue_redraw)


## Models left of those it started with, "8/10"; a vehicle's wounds, "4/6 W".
func count_text() -> String:
    if state.is_vehicle():
        return "%d/%d W" % [_wounds_left(), state.data.profile.wounds]
    return "%d/%d" % [state.get_model_count(), state.get_models().size()]


## The part of the squad that is left, from 0 to 1.
func strength() -> float:
    if state.is_vehicle():
        return float(_wounds_left()) / state.data.profile.wounds
    return float(state.get_model_count()) / state.get_models().size()


## `title` cut to `width` at `font_size`, keeping the number that tells it from
## the army's other squads of its kind: "Complian… 3".
static func fitted_title(title: String, width: float, font_size: int) -> String:
    var fits := func(text: String) -> bool:
        return UiTheme.HEADING_FONT.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= width
    if fits.call(title):
        return title
    var number := title.get_slice(" ", title.get_slice_count(" ") - 1)
    var ending := "… " + number if number.is_valid_int() else "…"
    var stem := title.trim_suffix(" " + number) if number.is_valid_int() else title
    while not stem.is_empty() and not fits.call(stem + ending):
        stem = stem.left(-1).strip_edges()
    return stem + ending


func _wounds_left() -> int:
    var left := 0
    for model in state.get_living_models():
        left += model.wounds_remaining
    return left


func _draw() -> void:
    var alpha := GONE_ALPHA if gone else (ACTED_ALPHA if acted and not selected else 1.0)
    draw_style_box(_selected_box if selected else _box, Rect2(Vector2.ZERO, size))
    if is_hovered() and not selected and not gone:
        draw_rect(Rect2(Vector2.ONE, size - Vector2.ONE * 2.0), Color(1, 1, 1, 0.05))
    var width := size.x - PADDING * 2.0
    var text := Color(UiTheme.TEXT, alpha)
    var title := state.data.display_name
    var narrow := UiTheme.HEADING_FONT
    var title_size := NAME_SIZE
    while title_size > UiTheme.SMALL and narrow.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, title_size).x > width:
        title_size -= 1
    draw_string(narrow, Vector2(PADDING, 16.0), fitted_title(title, width, title_size), HORIZONTAL_ALIGNMENT_LEFT, width, title_size, text)
    draw_string(UiTheme.NARROW_FONT, Vector2(PADDING, 30.0), count_text(), HORIZONTAL_ALIGNMENT_LEFT, width, UiTheme.SMALL, text)
    if not status.is_empty():
        draw_string(UiTheme.HEADING_FONT, Vector2(PADDING, 30.0), status, HORIZONTAL_ALIGNMENT_RIGHT, width, UiTheme.SMALL,
            Color(UiTheme.DIM_TEXT if gone or status in ["Placing", "To place"] else STATUS_COLOR, maxf(alpha, 0.75)))
    var bar := Rect2(1.0, size.y - BAR_HEIGHT - 1.0, (size.x - 2.0), BAR_HEIGHT)
    draw_rect(bar, UiTheme.WELL)
    bar.size.x *= strength()
    draw_rect(bar, Color(UiTheme.PLAYER_BAR[state.get_player()], alpha))
    if gone:
        draw_line(Vector2(PADDING, 11.0), Vector2(size.x - PADDING, 11.0), Color(UiTheme.TEXT, 0.7), 1.5)
