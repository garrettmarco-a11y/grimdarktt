extends PanelContainer
class_name AllocationPanel
## Lets the defender allocate each unsaved wound: one button per living model
## in the target squad, disabled for any model the next wound may not go to
## (once a model is wounded in a resolution, it takes the rest until destroyed). Shown only while wounds await allocation, from shooting
## or assault. It sends each choice to the CasualtyAllocator and never changes
## game state itself.
##
## Hovering a model's button reports that model (model_hovered), so the
## battlefield can ring it; leaving the button, or any change to the options
## (an allocation made, the allocation finished), reports none.

## The model whose option the pointer is over: `squad` and its `model_id`, or
## null and -1 for none.
signal model_hovered(squad: SquadState, model_id: int)

@onready var title_label: Label = %TitleLabel
@onready var model_buttons: VBoxContainer = %ModelButtons

var _allocator: CasualtyAllocator
var _seats := SeatSettings.new()
## The model_id of the option under the pointer, or -1.
var hovered_model_id := -1


func bind(allocator: CasualtyAllocator) -> void:
    _allocator = allocator
    allocator.allocation_required.connect(func(_result, _left): refresh())
    allocator.resolved.connect(func(_result): refresh())
    allocator.strike_allocated.connect(func(_result): refresh())
    allocator.queue_resolved.connect(func(_results): refresh())
    refresh()


## The computer allocates its own squads' wounds: its options are only shown.
func bind_seats(seats: SeatSettings) -> void:
    _seats = seats
    refresh()


func refresh() -> void:
    # The options are rebuilt (or removed), so no old option stays hovered.
    _set_hovered(null, -1)
    for child in model_buttons.get_children():
        model_buttons.remove_child(child)
        child.queue_free()
    var result := _allocator.get_pending_result() if _allocator else null
    visible = result != null
    if result == null:
        return
    var target := result.target_squad
    var left := _allocator.get_wounds_left()
    title_label.text = "%s: allocate %d wound%s to %s" % [_seats.label(result.get_allocating_player()), left,
        "" if left == 1 else "s", target.data.display_name]
    if result.has_extra_damage():
        var damage := _allocator.get_next_damage()
        title_label.text = "%s: allocate %d hit%s to %s\nThe next hit takes %d wound%s" % [
            _seats.label(result.get_allocating_player()), left, "" if left == 1 else "s", target.data.display_name,
            damage, "" if damage == 1 else "s"]
    if result.strike_count > 0:
        # Queued simultaneous strikes: say which strike these wounds come from.
        title_label.text += "\nfrom %s" % result.describe_strike()
    for model in target.get_living_models():
        var button := Button.new()
        button.text = "%s (%d W)" % [model.get_model_name(), model.wounds_remaining]
        button.set_meta("model_id", model.model_id)
        button.disabled = _seats.is_computer(result.get_allocating_player()) \
            or not _allocator.can_allocate(model.model_id)
        button.pressed.connect(_allocator.allocate_wound.bind(model.model_id))
        button.mouse_entered.connect(_set_hovered.bind(target, model.model_id))
        button.mouse_exited.connect(_on_option_exited.bind(model.model_id))
        model_buttons.add_child(button)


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
    for button in model_buttons.get_children():
        if button.get_meta("model_id") == model_id:
            return button
    return null
