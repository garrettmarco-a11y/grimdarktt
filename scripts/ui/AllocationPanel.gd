extends GridContainer
class_name AllocationPanel
## Lets the defender allocate each unsaved wound: one button per living model
## in the target squad, disabled for any model the next wound may not go to
## (once a model is wounded in a resolution, it takes the rest until destroyed).
## Shown only while wounds await allocation, from shooting or assault, to a
## person: the computer places its own squads' wounds. It sends each choice to
## the CasualtyAllocator and never changes game state itself. The ActionPrompt says how many wounds there are and where from.
##
## A large squad gets a grid of more columns, so that it fits in the box. A name
## too long for its column goes on two lines.
##
## Hovering a model's button reports that model (model_hovered), so the
## battlefield can ring it; leaving the button, or any change to the options
## (an allocation made, the allocation finished), reports none.

## The model whose option the pointer is over: `squad` and its `model_id`, or
## null and -1 for none.
signal model_hovered(squad: SquadState, model_id: int)

## With more living models than this, there are three columns instead of two,
## and four with more than THREE_COLUMN_OPTIONS.
const TWO_COLUMN_OPTIONS := 6
const THREE_COLUMN_OPTIONS := 12

var _allocator: CasualtyAllocator
var _seats := SeatSettings.new()
## The model_id of the option under the pointer, or -1.
var hovered_model_id := -1


func _init() -> void:
    name = "AllocationPanel"
    visible = false


func bind(allocator: CasualtyAllocator) -> void:
    _allocator = allocator
    allocator.allocation_required.connect(func(_result, _left): refresh())
    allocator.resolved.connect(func(_result): refresh())
    allocator.strike_allocated.connect(func(_result): refresh())
    allocator.queue_resolved.connect(func(_results): refresh())
    refresh()


## The computer allocates its own squads' wounds: a person gets no buttons then.
func bind_seats(seats: SeatSettings) -> void:
    _seats = seats
    refresh()


func refresh() -> void:
    # The options are rebuilt (or removed), so no old option stays hovered.
    _set_hovered(null, -1)
    for child in get_children():
        remove_child(child)
        child.queue_free()
    var result := _allocator.get_pending_result() if _allocator else null
    visible = result != null and not _seats.is_computer(result.get_allocating_player())
    if not visible:
        return
    var target := result.target_squad
    var many := target.get_model_count() > TWO_COLUMN_OPTIONS
    columns = 4 if target.get_model_count() > THREE_COLUMN_OPTIONS else 3 if many else 2
    for model in target.get_living_models():
        var button := UiTheme.button("%s (%d\u00a0W)" % [model.get_model_name(), model.wounds_remaining])
        # In narrow columns a model's last wound goes without saying.
        if many and model.wounds_remaining == 1:
            button.text = model.get_model_name()
        button.tooltip_text = "%s, %d wound%s left" % [model.get_model_name(), model.wounds_remaining,
            "" if model.wounds_remaining == 1 else "s"]
        button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        button.theme_type_variation = &"SlimButton"
        # A long name takes a second line rather than being cut off.
        button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        button.add_theme_font_override("font", UiTheme.NARROW_FONT)
        if columns == 4:
            button.add_theme_font_size_override("font_size", UiTheme.SMALL)
        button.set_meta("model_id", model.model_id)
        button.disabled = not _allocator.can_allocate(model.model_id)
        button.pressed.connect(_allocator.allocate_wound.bind(model.model_id))
        button.mouse_entered.connect(_set_hovered.bind(target, model.model_id))
        button.mouse_exited.connect(_on_option_exited.bind(model.model_id))
        add_child(button)


func _on_option_exited(model_id: int) -> void:
    if hovered_model_id == model_id:
        _set_hovered(null, -1)


func _set_hovered(squad: SquadState, model_id: int) -> void:
    if model_id == hovered_model_id:
        return
    hovered_model_id = model_id
    model_hovered.emit(squad, model_id)


## The button for model `model_id`, or null.
func get_button(model_id: int) -> Button:
    for button in get_children():
        if button.get_meta("model_id") == model_id:
            return button
    return null
