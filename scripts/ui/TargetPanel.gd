extends HFlowContainer
class_name TargetPanel
## Lets the player whose squad must declare its Assault-phase target choose
## it: one button per enemy squad of the engagement. Shown only while a person's
## declaration is awaited. It sends the choice to the EngagementController and
## never changes game state itself. The ActionPrompt says whose target it is.

var _controller: EngagementController
var _seats := SeatSettings.new()


func _init() -> void:
    name = "TargetPanel"
    visible = false


func bind(controller: EngagementController) -> void:
    _controller = controller
    controller.target_declaration_required.connect(func(_squad, _options): refresh())
    controller.target_declared.connect(func(_squad, _target): refresh())
    controller.strikes_rolled.connect(func(_engagement, _results): refresh())
    controller.assault_completed.connect(refresh)
    refresh()


## The computer declares its own squads' targets: a person gets no buttons then.
func bind_seats(seats: SeatSettings) -> void:
    _seats = seats
    refresh()


func refresh() -> void:
    for child in get_children():
        remove_child(child)
        child.queue_free()
    var squad := _controller.get_declaring_squad() if _controller else null
    visible = squad != null and not _seats.is_computer(squad.get_player())
    if not visible:
        return
    for target in _controller.get_target_options(squad):
        var button := UiTheme.button(target.data.display_name)
        button.set_meta("squad_id", target.squad_id)
        button.pressed.connect(_controller.declare_target.bind(squad, target))
        add_child(button)


## The button for enemy squad `squad_id`, or null.
func get_button(squad_id: StringName) -> Button:
    for button in get_children():
        if button.get_meta("squad_id") == squad_id:
            return button
    return null
