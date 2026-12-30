extends UiBox
class_name MoveBox
## "Your move": who must act, one instruction, and every button and choice
## there is. The heading and instruction come from the ActionPrompt. A refused
## order or a preview takes the instruction's place (show_notice) until
## something changes (clear_notice); the last result is never touched.
##
## The controls below the instruction are the panels the HUD adds to `rows`,
## each shown only while it has something to choose.

## The heading's letter sizes, largest first: a long name gets smaller ones.
const HEADING_SIZES := [24, 22, 20, 18, 16]
enum Notice { REFUSED, PREVIEW, INFO }

const NOTICE_COLORS := {
    Notice.REFUSED: UiTheme.WARNING,
    Notice.PREVIEW: UiTheme.BRASS_LIGHT,
    Notice.INFO: UiTheme.TEXT,
}
## The instruction's room, so that the buttons under it stay where they are
## whether it takes one line or two.
const INSTRUCTION_HEIGHT := 40.0

var heading: Label
var instruction: Label
## The target's cover against the squad about to shoot. Hidden until the
## terrain rules that need it give it a text (show_cover).
var cover_line: Label
## The notice shown in the instruction's place, or "".
var notice := ""

var _prompt: ActionPrompt


func _init() -> void:
    super("Your move", true)
    name = "MoveBox"
    heading = UiTheme.label(UiTheme.TITLE, UiTheme.TEXT, UiTheme.HEADING_FONT)
    heading.autowrap_mode = TextServer.AUTOWRAP_OFF
    heading.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    rows.add_child(heading)
    instruction = UiTheme.label()
    instruction.custom_minimum_size.y = INSTRUCTION_HEIGHT
    rows.add_child(instruction)
    cover_line = UiTheme.label(UiTheme.SMALL, UiTheme.DIM_TEXT)
    cover_line.name = "CoverLine"
    cover_line.visible = false
    rows.add_child(cover_line)


func bind_prompt(prompt: ActionPrompt) -> void:
    _prompt = prompt
    prompt.changed.connect(_refresh)
    _refresh()


## Shows `text` in the instruction's place.
func show_notice(text: String, kind := Notice.REFUSED) -> void:
    notice = text
    instruction.add_theme_color_override("font_color", NOTICE_COLORS[kind])
    _refresh()


## Something changed: the instruction is what counts again.
func clear_notice() -> void:
    if notice.is_empty():
        return
    notice = ""
    instruction.add_theme_color_override("font_color", UiTheme.TEXT)
    _refresh()


## The target's cover, on its own line; "" hides it.
func show_cover(text: String) -> void:
    cover_line.text = text
    cover_line.visible = not text.is_empty()


func _refresh() -> void:
    if _prompt:
        heading.text = _prompt.heading
        heading.add_theme_color_override("font_color", UiTheme.player_text(_prompt.player))
        for letters in HEADING_SIZES:
            heading.add_theme_font_size_override("font_size", letters)
            if UiTheme.HEADING_FONT.get_string_size(heading.text, HORIZONTAL_ALIGNMENT_LEFT, -1, letters).x \
                    <= size.x - SIDE_MARGIN * 2.0:
                break
    instruction.text = notice if not notice.is_empty() else (_prompt.text if _prompt else "")
    instruction.visible = not instruction.text.is_empty()
