extends PanelContainer
class_name DeploymentPanel
## Shows deployment while it runs, where the ActivationPanel sits: which player
## is placing, the squad in hand, where it may go, and the squads already
## placed, with a button to put another of the player's squads in hand and
## buttons to rotate the formation (the same as Q/E, Shift+Q/E). It sends
## the choice to the DeploymentController and never changes game state itself.
## Built in code.

var player_label: Label
var squad_label: Label
var zone_label: Label
var deployed_label: Label
var switch_button: Button
var facing_label: Label
## Rotation buttons: -15, +15, -90 and +90 degrees.
var rotate_buttons: Array[Button] = []
var hint_label: Label

var _deployment: DeploymentController
var _seats := SeatSettings.new()


func _init() -> void:
    visible = false
    offset_left = 4.0
    offset_top = 64.0
    offset_right = 152.0
    offset_bottom = 240.0
    var margin := MarginContainer.new()
    for side in ["left", "top", "right", "bottom"]:
        margin.add_theme_constant_override("margin_" + side, 8 if side in ["left", "right"] else 6)
    add_child(margin)
    var rows := VBoxContainer.new()
    margin.add_child(rows)
    player_label = _label(rows)
    player_label.add_theme_color_override("font_color", Color(1.0, 0.86, 0.35))
    squad_label = _label(rows)
    zone_label = _label(rows)
    switch_button = Button.new()
    switch_button.text = "Switch squad"
    switch_button.pressed.connect(func(): _deployment.select_next_squad())
    rows.add_child(switch_button)
    facing_label = _label(rows)
    var rotate_row := GridContainer.new()
    rotate_row.columns = 2
    rows.add_child(rotate_row)
    for spec in [[-1, "-15°", "Rotate 15° counter-clockwise (Q)"], [1, "+15°", "Rotate 15° clockwise (E)"],
            [-6, "-90°", "Rotate 90° counter-clockwise (Shift+Q)"], [6, "+90°", "Rotate 90° clockwise (Shift+E)"]]:
        var button := Button.new()
        button.text = spec[1]
        button.tooltip_text = spec[2]
        button.focus_mode = Control.FOCUS_NONE  # keys go to the board, not the button
        var steps: int = spec[0]
        button.pressed.connect(func(): _deployment.rotate(steps))
        rotate_row.add_child(button)
        rotate_buttons.append(button)
    deployed_label = _label(rows)
    hint_label = _label(rows)


func bind(deployment: DeploymentController) -> void:
    _deployment = deployment
    deployment.deployment_changed.connect(refresh)
    refresh()


## The computer places its own squads: the panel then offers no buttons.
func bind_seats(seats: SeatSettings) -> void:
    _seats = seats
    refresh()


func refresh() -> void:
    visible = _deployment != null and _deployment.is_deploying()
    if not visible:
        return
    var player := _deployment.current_player
    var squad := _deployment.get_current_squad()
    var zone := _deployment.zone_for(player)
    player_label.text = "Deployment: %s to place" % _seats.label(player)
    squad_label.text = "Placing: %s (%d models)" % [squad.data.display_name, squad.get_model_count()] \
        if not squad.is_vehicle() else "Placing: %s" % squad.data.display_name
    zone_label.text = "Zone: x %s-%s" % [_number(zone.position.x), _number(zone.end.x)]
    switch_button.visible = _deployment.get_pending(player).size() > 1
    facing_label.text = "Facing: %d°" % _deployment.get_facing_degrees()
    var names := PackedStringArray()
    for state in _deployment.get_deployed():
        names.append("P%d %s" % [state.get_player(), state.data.display_name])
    deployed_label.text = "Placed: %s" % (", ".join(names) if not names.is_empty() else "none")
    var computers := _seats.is_computer(player)
    switch_button.disabled = computers
    for button in rotate_buttons:
        button.disabled = computers
    if computers:
        hint_label.text = "The computer is placing a squad"
        return
    hint_label.text = "Right-click inside your zone to place the squad (its sergeant at the point). " \
        + "Q/E rotate 15°, Shift+Q/E 90°; red models must be moved before placing"
    if squad.is_vehicle():
        # Short: by now most squads are listed above it.
        hint_label.text = "Right-click to place it; Q/E turn it (arrow: its front)"


static func _number(value: float) -> String:
    return str(int(value)) if value == floorf(value) else String.num(value, 2)


func _label(parent: Node) -> Label:
    var label := Label.new()
    label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    parent.add_child(label)
    return label
