extends VBoxContainer
class_name DeploymentPanel
## The choices while a person deploys: a button to put another of the player's
## squads in hand and buttons to rotate the formation (the same as Q/E,
## Shift+Q/E), with the squad's facing and where it may go. It sends the choice
## to the DeploymentController and never changes game state itself. The
## ActionPrompt says who places what, and the army strip which are placed.

var switch_button: Button
var facing_label: Label
## For a transport in hand: who starts inside; pressing it offers the next.
var load_button: Button
## Rotation buttons: -90, -15, +15 and +90 degrees.
var rotate_buttons: Array[Button] = []

var _deployment: DeploymentController
var _seats := SeatSettings.new()


func _init() -> void:
    name = "DeploymentPanel"
    visible = false
    facing_label = UiTheme.label(UiTheme.SMALL, UiTheme.DIM_TEXT)
    add_child(facing_label)
    var rotate_row := HBoxContainer.new()
    add_child(rotate_row)
    for spec in [[-6, "-90°", "Rotate 90° counter-clockwise (Shift+Q)"], [-1, "-15°", "Rotate 15° counter-clockwise (Q)"],
            [1, "+15°", "Rotate 15° clockwise (E)"], [6, "+90°", "Rotate 90° clockwise (Shift+E)"]]:
        var button := UiTheme.button(spec[1])
        button.tooltip_text = spec[2]
        button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        var steps: int = spec[0]
        button.pressed.connect(func(): _deployment.rotate(steps))
        rotate_row.add_child(button)
        rotate_buttons.append(button)
    load_button = UiTheme.button()
    load_button.tooltip_text = "Choose a squad to start the match inside, placed together with the transport"
    load_button.pressed.connect(_on_load_pressed)
    add_child(load_button)
    switch_button = UiTheme.button("Place another squad first")
    switch_button.pressed.connect(func(): _deployment.select_next_squad())
    add_child(switch_button)


func bind(deployment: DeploymentController) -> void:
    _deployment = deployment
    deployment.deployment_changed.connect(refresh)
    refresh()


## The computer places its own squads: a person gets no buttons then.
func bind_seats(seats: SeatSettings) -> void:
    _seats = seats
    refresh()


func refresh() -> void:
    visible = _deployment != null and _deployment.is_deploying() and not _seats.is_computer(_deployment.current_player)
    if not visible:
        return
    var player := _deployment.current_player
    var zone := _deployment.zone_for_squad(_deployment.get_current_squad())
    facing_label.text = "Facing %d°. Zone: x %s-%s, y %s-%s" % [_deployment.get_facing_degrees(), _number(zone.position.x),
        _number(zone.end.x), _number(zone.position.y), _number(zone.end.y)]
    if _deployment.is_arriving():
        facing_label.text = "Facing %d°. Within %d of an edge, over %d from every enemy" % [_deployment.get_facing_degrees(),
            int(DeploymentRules.ARRIVAL_DEPTH), int(DeploymentRules.ARRIVAL_GAP)]
    load_button.visible = not _deployment.get_loadable().is_empty()
    var inside := _deployment.get_loaded()
    load_button.text = "Starts inside: %s" % (inside.data.display_name if inside else "nobody")
    switch_button.visible = _deployment.get_pending(player).size() > 1


func _on_load_pressed() -> void:
    var choices: Array[SquadState] = [null]
    choices.append_array(_deployment.get_loadable())
    _deployment.load_squad(choices[(choices.find(_deployment.get_loaded()) + 1) % choices.size()])


static func _number(value: float) -> String:
    return str(int(value)) if value == floorf(value) else String.num(value, 2)
