extends RefCounted
class_name UiTheme
## The interface's look, dark iron and brass: its colours, letter sizes and
## the Theme every screen uses. Brass marks what to do next (the current phase,
## the main button, the selected squad); blue and red mean only the players.
## Sizes are in the pixels of the 1600 x 900 design; none is under SMALL.

## The screen every size and place is given in; the window scales it.
const DESIGN_SIZE := Vector2(1600, 900)

const BACKGROUND := Color("12100e")
const BOX := Color("1d1a16")
const BOX_BORDER := Color("4a3f2e")
const WELL := Color("120f0d")
const BRASS := Color("b8924a")
const BRASS_LIGHT := Color("e0bb6c")
const ON_BRASS := Color("17120a")
const TEXT := Color("ece4d6")
const DIM_TEXT := Color("a89d8b")
const BUTTON := Color("2b2620")
const BUTTON_BORDER := Color("5c4f3c")
## Refused orders, and things that have gone wrong for a squad.
const WARNING := Color("f0a95c")
## Each player's colour: for text, and for filled shapes.
const PLAYER_TEXT := {TurnManager.PLAYER_ONE: Color("7db0ff"), TurnManager.PLAYER_TWO: Color("ff8378")}
const PLAYER_FILL := {TurnManager.PLAYER_ONE: Color("2f62b5"), TurnManager.PLAYER_TWO: Color("b03a32")}
const PLAYER_BAR := {TurnManager.PLAYER_ONE: Color("4d8ff5"), TurnManager.PLAYER_TWO: Color("e64f45")}

const SMALL := 13
const BODY := 15
const HEADING := 20
const TITLE := 24

const BODY_FONT: Font = preload("res://assets/fonts/barlow/Barlow-Medium.ttf")
const STRONG_FONT: Font = preload("res://assets/fonts/barlow/Barlow-SemiBold.ttf")
const HEADING_FONT: Font = preload("res://assets/fonts/barlow/BarlowCondensed-SemiBold.ttf")
const NARROW_FONT: Font = preload("res://assets/fonts/barlow/BarlowCondensed-Medium.ttf")

static var _theme: Theme


## The one Theme, built when first asked for.
static func theme() -> Theme:
    if _theme == null:
        _theme = _build()
    return _theme


static func player_text(player: int) -> Color:
    return PLAYER_TEXT.get(player, TEXT)


static func style(fill: Color, border: Color, width := 1, radius := 3) -> StyleBoxFlat:
    var box := StyleBoxFlat.new()
    box.bg_color = fill
    box.border_color = border
    box.set_border_width_all(width)
    box.set_corner_radius_all(radius)
    return box


## A label that wraps in the width it is given.
static func label(size := BODY, color := TEXT, font: Font = null) -> Label:
    var made := Label.new()
    made.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    made.mouse_filter = Control.MOUSE_FILTER_IGNORE
    made.add_theme_font_size_override("font_size", size)
    made.add_theme_color_override("font_color", color)
    if font:
        made.add_theme_font_override("font", font)
    return made


## A button that never takes the keyboard, whose keys go to the battlefield.
static func button(text := "") -> Button:
    var made := Button.new()
    made.text = text
    made.focus_mode = Control.FOCUS_NONE
    return made


## Marks `target` as the main thing to press: brass.
static func make_primary(target: Button) -> void:
    target.theme_type_variation = &"PrimaryButton"


static func _build() -> Theme:
    var made := Theme.new()
    made.default_font = BODY_FONT
    made.default_font_size = BODY
    made.set_color("font_color", "Label", TEXT)
    made.set_constant("line_spacing", "Label", 1)
    made.set_stylebox("panel", "PanelContainer", style(BOX, BOX_BORDER))
    made.set_constant("separation", "VBoxContainer", 6)
    made.set_constant("separation", "HBoxContainer", 6)
    for type in ["h_separation", "v_separation"]:
        made.set_constant(type, "GridContainer", 5)
    _add_button(made, "Button", BUTTON, BUTTON_BORDER, TEXT)
    made.set_type_variation(&"PrimaryButton", "Button")
    _add_button(made, "PrimaryButton", BRASS, Color("d3ae66"), ON_BRASS)
    # Little room beside the words, for many buttons in a row.
    made.set_type_variation(&"SlimButton", "Button")
    _add_button(made, "SlimButton", BUTTON, BUTTON_BORDER, TEXT, 3)
    # Text that can be pressed, without a button's box.
    made.set_type_variation(&"TextButton", "Button")
    for state in ["normal", "hover", "pressed", "disabled", "focus"]:
        made.set_stylebox(state, "TextButton", StyleBoxEmpty.new())
    made.set_color("font_color", "TextButton", BRASS_LIGHT)
    made.set_color("font_hover_color", "TextButton", TEXT)
    made.set_color("font_pressed_color", "TextButton", BRASS)
    made.set_color("font_disabled_color", "TextButton", Color(DIM_TEXT, 0.35))
    for state in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
        made.set_stylebox(state, "CheckBox", StyleBoxEmpty.new())
    made.set_icon("unchecked", "CheckBox", _check_icon(false))
    made.set_icon("checked", "CheckBox", _check_icon(true))
    made.set_constant("h_separation", "CheckBox", 9)
    for state in ["normal", "focus", "read_only"]:
        made.set_stylebox(state, "LineEdit", _padded(style(WELL, BRASS if state == "focus" else BUTTON_BORDER), 9, 5))
    made.set_color("font_color", "LineEdit", TEXT)
    made.set_color("font_placeholder_color", "LineEdit", Color(DIM_TEXT, 0.7))
    made.set_color("caret_color", "LineEdit", BRASS_LIGHT)
    made.set_color("font_disabled_color", "PopupMenu", Color(DIM_TEXT, 0.5))
    made.set_stylebox("panel", "AcceptDialog", _padded(style(BOX, BOX_BORDER), 14, 12))
    made.set_stylebox("panel", "PopupMenu", _padded(style(BOX, BUTTON_BORDER), 6, 6))
    made.set_stylebox("hover", "PopupMenu", style(BUTTON, BUTTON, 0))
    made.set_color("font_color", "PopupMenu", TEXT)
    made.set_color("font_hover_color", "PopupMenu", BRASS_LIGHT)
    made.set_stylebox("panel", "TooltipPanel", _padded(style(WELL, BOX_BORDER), 8, 5))
    made.set_color("font_color", "TooltipLabel", TEXT)
    made.set_font_size("font_size", "TooltipLabel", SMALL)
    made.set_stylebox("scroll", "VScrollBar", _padded(style(WELL, WELL, 0), 3, 0))
    for state in ["grabber", "grabber_highlight", "grabber_pressed"]:
        made.set_stylebox(state, "VScrollBar", style(BUTTON_BORDER if state == "grabber" else BRASS, BRASS, 0))
    return made


static func _add_button(to: Theme, type: String, fill: Color, border: Color, text: Color, sides := 9.0) -> void:
    to.set_stylebox("normal", type, _padded(style(fill, border), sides, 5))
    to.set_stylebox("hover", type, _padded(style(fill.lightened(0.08), BRASS_LIGHT), sides, 5))
    to.set_stylebox("pressed", type, _padded(style(fill.darkened(0.15), BRASS_LIGHT), sides, 5))
    to.set_stylebox("disabled", type, _padded(style(Color(fill, 0.35), Color(border, 0.35)), sides, 5))
    to.set_stylebox("focus", type, StyleBoxEmpty.new())
    for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
        to.set_color(state, type, text)
    to.set_color("font_disabled_color", type, Color(text, 0.4))
    to.set_font_size("font_size", type, 14)


## A box as large as a line of text, brass with a tick when `on`.
static func _check_icon(on: bool) -> Texture2D:
    var tick := '<path d="M5 10.5l3.5 3.5L15 6.5" fill="none" stroke="#%s" stroke-width="2.4"/>' % ON_BRASS.to_html(false)
    return DPITexture.create_from_string(('<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20">'
        + '<rect x="1.5" y="1.5" width="17" height="17" rx="2" fill="#%s" stroke="#%s" stroke-width="1.5"/>%s</svg>') % [
        (BRASS if on else WELL).to_html(false), (BRASS_LIGHT if on else DIM_TEXT).to_html(false), tick if on else ""])


static func _padded(box: StyleBox, sides: float, ends: float) -> StyleBox:
    box.content_margin_left = sides
    box.content_margin_right = sides
    box.content_margin_top = ends
    box.content_margin_bottom = ends
    return box
