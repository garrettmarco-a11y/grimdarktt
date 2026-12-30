extends Panel
class_name UiBox
## One of the screen's fixed boxes. It stands where the HUD puts it and never
## changes size: what is inside is laid out in `rows`, and anything that would
## not fit is cut off rather than reaching over a neighbour (see overflow).

const SIDE_MARGIN := 15
const END_MARGIN := 9

var rows: VBoxContainer
## The small line that says what the box is for.
var caption: Label
## The caption's row, for anything that goes beside it.
var caption_row: HBoxContainer

var _margin: MarginContainer


func _init(caption_text := "", highlighted := false) -> void:
    clip_contents = true
    var look := UiTheme.style(UiTheme.BOX, UiTheme.BRASS if highlighted else UiTheme.BOX_BORDER)
    if highlighted:
        look.border_width_top = 3
    add_theme_stylebox_override("panel", look)
    _margin = MarginContainer.new()
    _margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _margin.set_anchors_preset(Control.PRESET_FULL_RECT)
    for side in ["left", "right"]:
        _margin.add_theme_constant_override("margin_" + side, SIDE_MARGIN)
    for end in ["top", "bottom"]:
        _margin.add_theme_constant_override("margin_" + end, END_MARGIN)
    add_child(_margin)
    rows = VBoxContainer.new()
    rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
    rows.add_theme_constant_override("separation", 5)
    _margin.add_child(rows)
    caption_row = HBoxContainer.new()
    caption_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
    rows.add_child(caption_row)
    caption = UiTheme.label(UiTheme.SMALL, UiTheme.DIM_TEXT)
    caption.autowrap_mode = TextServer.AUTOWRAP_OFF
    caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    caption.text = caption_text
    caption_row.add_child(caption)


## How many pixels of the content do not fit in the box: 0 when all of it does.
func overflow() -> float:
    return maxf(_margin.get_combined_minimum_size().y - size.y, 0.0)


## A part that fills the rest of the box and scrolls if it has to.
func add_scroll() -> VBoxContainer:
    var scroll := ScrollContainer.new()
    scroll.name = "Scroll"
    scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
    rows.add_child(scroll)
    var column := VBoxContainer.new()
    column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    column.mouse_filter = Control.MOUSE_FILTER_IGNORE
    column.add_theme_constant_override("separation", 5)
    scroll.add_child(column)
    return column
