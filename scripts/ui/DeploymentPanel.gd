extends PanelContainer
class_name DeploymentPanel
## Shows deployment while it runs, where the ActivationPanel sits: which player
## is placing, the squad in hand, where it may go, and the squads already
## placed, with a button to put another of the player's squads in hand. It sends
## the choice to the DeploymentController and never changes game state itself.
## Built in code.

var player_label: Label
var squad_label: Label
var zone_label: Label
var deployed_label: Label
var switch_button: Button
var hint_label: Label

var _deployment: DeploymentController


func _init() -> void:
    visible = false
    offset_left = 4.0
    offset_top = 64.0
    offset_right = 152.0
    offset_bottom = 200.0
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
    deployed_label = _label(rows)
    hint_label = _label(rows)


func bind(deployment: DeploymentController) -> void:
    _deployment = deployment
    deployment.deployment_changed.connect(refresh)
    refresh()


func refresh() -> void:
    visible = _deployment != null and _deployment.is_deploying()
    if not visible:
        return
    var player := _deployment.current_player
    var squad := _deployment.get_current_squad()
    var zone := _deployment.zone_for(player)
    player_label.text = "Deployment: Player %d to place" % player
    squad_label.text = "Placing: %s (%d models)" % [squad.data.display_name, squad.get_model_count()]
    zone_label.text = "Zone: x %s-%s" % [_number(zone.position.x), _number(zone.end.x)]
    switch_button.visible = _deployment.get_pending(player).size() > 1
    var names := PackedStringArray()
    for state in _deployment.get_deployed():
        names.append("P%d %s" % [state.get_player(), state.data.display_name])
    deployed_label.text = "Placed: %s" % (", ".join(names) if not names.is_empty() else "none")
    hint_label.text = "Right-click inside your zone to place the squad (its sergeant at the point)"


static func _number(value: float) -> String:
    return str(int(value)) if value == floorf(value) else String.num(value, 2)


func _label(parent: Node) -> Label:
    var label := Label.new()
    label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    parent.add_child(label)
    return label
