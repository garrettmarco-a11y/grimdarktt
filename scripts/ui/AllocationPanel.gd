extends PanelContainer
class_name AllocationPanel
## Lets the defender allocate each unsaved wound: one button per living model
## in the target squad, disabled for any model the next wound may not go to
## (once a model is wounded in a resolution, it takes the rest until destroyed). Shown only while wounds await allocation, from shooting
## or assault. It sends each choice to the CasualtyAllocator and never changes
## game state itself.

@onready var title_label: Label = %TitleLabel
@onready var model_buttons: VBoxContainer = %ModelButtons

var _allocator: CasualtyAllocator


func bind(allocator: CasualtyAllocator) -> void:
    _allocator = allocator
    allocator.allocation_required.connect(func(_result, _left): refresh())
    allocator.resolved.connect(func(_result): refresh())
    allocator.strike_allocated.connect(func(_result): refresh())
    allocator.queue_resolved.connect(func(_results): refresh())
    refresh()


func refresh() -> void:
    for child in model_buttons.get_children():
        model_buttons.remove_child(child)
        child.queue_free()
    var result := _allocator.get_pending_result() if _allocator else null
    visible = result != null
    if result == null:
        return
    var target := result.target_squad
    var left := _allocator.get_wounds_left()
    title_label.text = "Player %d: allocate %d wound%s to %s" % [result.get_allocating_player(), left,
        "" if left == 1 else "s", target.data.display_name]
    if result.strike_count > 0:
        # Queued simultaneous strikes: say which strike these wounds come from.
        title_label.text += "\nfrom %s" % result.describe_strike()
    for model in target.get_living_models():
        var button := Button.new()
        button.text = "%s (%d W)" % [model.get_model_name(), model.wounds_remaining]
        button.set_meta("model_id", model.model_id)
        button.disabled = not _allocator.can_allocate(model.model_id)
        button.pressed.connect(_allocator.allocate_wound.bind(model.model_id))
        model_buttons.add_child(button)


## The button for model `model_id`, or null.
func get_button(model_id: int) -> Button:
    for button in model_buttons.get_children():
        if button.get_meta("model_id") == model_id:
            return button
    return null
