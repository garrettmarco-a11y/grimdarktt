extends UiBox
class_name ResultsBox
## "What just happened": the latest result, with arrows back through every
## earlier one of the match. Each result shows its outcome and the dice it
## belongs to; the full report opens in the same place with "Model by model"
## and scrolls. A new result returns the box to the latest, once the dice on
## show have settled.
##
## The HUD adds the results (add) and brings them up to date as their wounds are
## allocated (Entry's fields, then refresh). Display only.

## One result.
class Entry:
    ## What the HUD finds it again by; "" for results never added to.
    var key := ""
    var title := ""
    ## Shown above an earlier result: "Round 2, Shooting".
    var when := ""
    ## The attacks whose dice belong to it: one for a shot or a strike, every
    ## strike for an engagement's result.
    var attacks: Array[CombatResult] = []
    ## The outcome, a line each.
    var lines := PackedStringArray()
    ## The full report, opened with "Model by model"; "" for none beyond the lines.
    var detail := ""

    ## Everything it says, but for the dice.
    func text() -> String:
        var parts := PackedStringArray([title])
        parts.append_array(lines)
        if not detail.is_empty():
            parts.append(detail)
        return "\n".join(parts)

## Seconds a result stays after its dice settle, if a newer one is waiting.
const HOLD_TIME := 0.8
const DETAIL_CLOSED := "Model by model"
const DETAIL_OPEN := "Back to the result"

var entries: Array[Entry] = []
## Index in `entries` of the result on show; -1 for none.
var shown_index := -1
var title_label: Label
var lines_label: Label
var detail_label: Label
var older_button: Button
var newer_button: Button
var detail_button: Button
var count_label: Label

var _body: VBoxContainer
var _scroll: ScrollContainer
var _dice: Array[DiceView] = []
## What goes above each attack's dice when there are several.
var _dice_box: VBoxContainer
## The result the box goes to once the dice on show have settled, or -1.
var _next_index := -1
var _hold := 0.0


func _init() -> void:
    super("What just happened")
    name = "ResultsBox"
    older_button = _arrow("‹", "The result before this one")
    older_button.pressed.connect(func() -> void: show_index(shown_index - 1))
    count_label = UiTheme.label(UiTheme.SMALL, UiTheme.DIM_TEXT)
    count_label.autowrap_mode = TextServer.AUTOWRAP_OFF
    caption_row.add_child(count_label)
    newer_button = _arrow("›", "The result after this one")
    newer_button.pressed.connect(func() -> void: show_index(shown_index + 1))
    title_label = UiTheme.label(UiTheme.HEADING, UiTheme.TEXT, UiTheme.HEADING_FONT)
    rows.add_child(title_label)
    _body = add_scroll()
    _scroll = _body.get_parent()
    lines_label = UiTheme.label()
    _dice_box = VBoxContainer.new()
    _dice_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _body.add_child(_dice_box)
    _body.add_child(lines_label)
    detail_label = UiTheme.label(14)
    _body.add_child(detail_label)
    detail_button = UiTheme.button(DETAIL_CLOSED)
    detail_button.theme_type_variation = &"TextButton"
    detail_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
    detail_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
    detail_button.pressed.connect(func() -> void: open_detail(not detail_label.visible))
    rows.add_child(detail_button)
    _show(-1, false)


## Adds a result, the latest from now on. It is shown at once, or, if the dice
## of the last one are still rolling, a moment after they settle.
func add(entry: Entry) -> void:
    var rolling := not _dice_settled() and shown_index == entries.size() - 1 or _next_index >= 0
    entries.append(entry)
    if rolling:
        _next_index = entries.size() - 1
        _hold = HOLD_TIME
        _show_count()
        set_process(true)
    else:
        _show(entries.size() - 1, true)


func latest() -> Entry:
    return entries.back() if not entries.is_empty() else null


## The latest result with `key`, or null.
func find(key: String) -> Entry:
    for i in range(entries.size() - 1, -1, -1):
        if entries[i].key == key:
            return entries[i]
    return null


## `entry` changed: shows it as it now is, if it is on show.
func refresh(entry: Entry) -> void:
    if shown() == entry:
        _show_texts()


## The result on show, or null.
func shown() -> Entry:
    return entries[shown_index] if shown_index >= 0 else null


## Steps to result `index`; its dice are shown settled.
func show_index(index: int) -> void:
    if index < 0 or index >= entries.size() or index == shown_index:
        return
    _next_index = -1
    _show(index, false)


## Shows `entry` with its dice rolling, as the one the match waits for now.
func bring_up(entry: Entry) -> void:
    var index := entries.find(entry)
    if index >= 0 and index != shown_index:
        _next_index = -1
        _show(index, true)


func open_detail(open: bool) -> void:
    detail_label.visible = open
    _dice_box.visible = not open
    lines_label.visible = not open and not lines_label.text.is_empty()
    detail_button.text = DETAIL_OPEN if open else DETAIL_CLOSED
    _scroll.scroll_vertical = 0


## False while dice are rolling, or a newer result waits its turn: the computer
## gives its next order once this is true.
func is_settled() -> bool:
    return _next_index < 0 and _dice_settled()


## The dice on show, one view for each attack.
func get_dice() -> Array[DiceView]:
    return _dice


func _process(delta: float) -> void:
    advance_wait(delta)


## Moves the dice and the wait for a newer result on by `delta` seconds at once
## (for tests and tools that do not run in real time).
func advance(delta: float) -> void:
    for view in _dice:
        if not view.is_settled():
            view.advance(delta)
    advance_wait(delta)


## Goes on to the result that is waiting, if any, once the dice have settled
## and been seen.
func advance_wait(delta: float) -> void:
    if _next_index < 0:
        set_process(false)
        return
    if not _dice_settled():
        return
    _hold -= delta
    if _hold <= 0.0:
        var index := _next_index
        _next_index = -1
        _show(index, true)


func _dice_settled() -> bool:
    return _dice.all(func(view: DiceView) -> bool: return view.is_settled())


func _show(index: int, rolling: bool) -> void:
    shown_index = index
    for child in _dice_box.get_children():
        _dice_box.remove_child(child)
        child.queue_free()
    _dice.clear()
    var entry := shown()
    var several := entry != null and entry.attacks.size() > 1
    # The result is why the dice matter: with several attacks it comes first.
    _body.move_child(lines_label, 0 if several else 1)
    for attack in entry.attacks if entry else []:
        if several:
            var title := UiTheme.label(16, UiTheme.TEXT, UiTheme.HEADING_FONT)
            title.text = HUD.attack_title(attack)
            _dice_box.add_child(title)
        var view := DiceView.new()
        _dice_box.add_child(view)
        view.show_result(attack, several)
        if not rolling or several:
            view.settle()
        _dice.append(view)
    open_detail(false)
    _show_texts()


func _show_texts() -> void:
    var entry := shown()
    title_label.text = entry.title if entry else "Nothing yet"
    lines_label.text = "\n".join(entry.lines) if entry else ""
    lines_label.visible = not detail_label.visible and not lines_label.text.is_empty()
    detail_label.text = entry.detail if entry else ""
    detail_button.visible = entry != null and not entry.detail.is_empty()
    _show_count()


func _show_count() -> void:
    var latest_shown := shown_index == entries.size() - 1 or _next_index >= 0
    caption.text = "What just happened" if latest_shown or shown() == null else "Earlier: %s" % shown().when
    count_label.text = "%d of %d" % [shown_index + 1, entries.size()] if not entries.is_empty() else ""
    older_button.disabled = shown_index <= 0
    newer_button.disabled = shown_index >= entries.size() - 1


func _arrow(text: String, tip: String) -> Button:
    var button := UiTheme.button(text)
    button.theme_type_variation = &"TextButton"
    button.tooltip_text = tip
    button.custom_minimum_size.x = 26.0
    button.add_theme_font_size_override("font_size", 22)
    button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    caption_row.add_child(button)
    return button
