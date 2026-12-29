extends PanelContainer
class_name ActivationPanel
## Shows who may activate, the active squad and the squads already activated
## this phase, with one button to activate the selected squad or end the
## current activation, plus a Regroup button for a Shaken squad. It only
## reads state and sends orders to the ActivationController and
## MoraleController; it never changes game state itself.

@onready var player_label: Label = %ActivePlayerLabel
@onready var active_label: Label = %ActiveSquadLabel
@onready var activated_label: Label = %ActivatedLabel
@onready var action_button: Button = %ActionButton
@onready var hint_label: Label = %HintLabel
@onready var regroup_button: Button = %RegroupButton

var _activation: ActivationController
var _selection: SelectionManager
var _morale: MoraleController
var _shooting: ShootingController
var _seats := SeatSettings.new()
var _game_over := false
## In the Shooting phase, shows the weapon the active squad will fire and
## cycles through its choices, if its models carry more than one. Built in code.
var weapon_button: Button
## In the Movement phase, turns a vehicle on the spot (as Q/E do) and offers a
## repair for each system with major damage. Built in code.
var turn_label: Label
var turn_buttons: Array[Button] = []
var repair_buttons := {}

var _vehicle_orders: MovementDragInteraction
var _vehicle_box: VBoxContainer


func bind(activation: ActivationController, selection: SelectionManager) -> void:
    _activation = activation
    _selection = selection
    activation.activation_changed.connect(refresh)
    selection.selection_changed.connect(func(_state): refresh())
    action_button.pressed.connect(_on_action_pressed)
    regroup_button.pressed.connect(_on_regroup_pressed)
    refresh()


## The computer's activations are shown but offer no buttons.
func bind_seats(seats: SeatSettings) -> void:
    _seats = seats
    refresh()


## True if the squad activating, or due to, is the computer's.
func _is_computers_turn() -> bool:
    var active := _activation.active_squad
    return _seats.is_computer(active.get_player() if active else _activation.get_active_player())


func bind_shooting(shooting: ShootingController) -> void:
    _shooting = shooting
    weapon_button = Button.new()
    weapon_button.name = "WeaponButton"
    weapon_button.visible = false
    # Wrapped, or a long weapon text widens the panel over the battlefield.
    weapon_button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    weapon_button.pressed.connect(_on_weapon_pressed)
    action_button.get_parent().add_child(weapon_button)
    action_button.get_parent().move_child(weapon_button, action_button.get_index() + 1)
    refresh()


func bind_vehicle_orders(orders: MovementDragInteraction) -> void:
    _vehicle_orders = orders
    _vehicle_box = VBoxContainer.new()
    _vehicle_box.name = "VehicleBox"
    turn_label = Label.new()
    _vehicle_box.add_child(turn_label)
    var row := GridContainer.new()
    row.columns = 2
    _vehicle_box.add_child(row)
    for spec in [[-15, "Q"], [15, "E"], [-90, "Shift+Q"], [90, "Shift+E"]]:
        var degrees: int = spec[0]
        var button := Button.new()
        button.text = "%+d°" % degrees
        button.set_meta("degrees", degrees)
        button.focus_mode = Control.FOCUS_NONE  # keys go to the board, not the button
        button.set_meta("key", spec[1])
        button.pressed.connect(func() -> void: _vehicle_orders.turn(_vehicle_to_order(), degrees))
        row.add_child(button)
        turn_buttons.append(button)
    for system in VehicleSystems.System.values():
        var button := Button.new()
        button.text = "Repair %s" % VehicleSystems.SYSTEM_NAMES[system].to_lower()
        button.tooltip_text = "Stand still this round (no move, turn or charge) and repair it; it may still shoot"
        button.pressed.connect(func() -> void: _vehicle_orders.repair(_vehicle_to_order(), system))
        _vehicle_box.add_child(button)
        repair_buttons[system] = button
    action_button.get_parent().add_child(_vehicle_box)
    action_button.get_parent().move_child(_vehicle_box, action_button.get_index() + 1)
    refresh()


## The vehicle the turn and repair buttons are for: the active squad, else the
## selected one if it could activate. Null if that is not a vehicle that can
## still be ordered in this Movement phase.
func _vehicle_to_order() -> SquadState:
    if _vehicle_orders == null or _game_over or _is_computers_turn():
        return null
    var state := _activation.active_squad if _activation.active_squad else _selection.selected_squad
    return state if _vehicle_orders.can_order_vehicle(state) else null


func _refresh_vehicle_box() -> void:
    if _vehicle_box == null:
        return
    var state := _vehicle_to_order()
    _vehicle_box.visible = state != null
    if state == null:
        return
    var free := VehicleRules.is_agile(state)
    turn_label.text = "Turn (free)" if free else "Turn (%.1f left)" % state.get_remaining_movement()
    for button in turn_buttons:
        var degrees: int = button.get_meta("degrees")
        button.tooltip_text = "Turn %d° on the spot for %.1f movement (%s)" % [absi(degrees),
            VehicleRules.turn_cost(state, degrees), button.get_meta("key")]
        if free:
            button.tooltip_text = "Turn %d° on the spot, free (%s)" % [absi(degrees), button.get_meta("key")]
        button.disabled = MovementRules.validate_turn(state, degrees, TurnManager.Phase.MOVEMENT) != MovementRules.Result.OK
    for system in repair_buttons:
        repair_buttons[system].visible = VehicleRules.may_repair(state) and system in state.systems.repairable()


func _on_weapon_pressed() -> void:
    if _is_computers_turn():
        return
    var firing := _weapon_squad()
    var options := _shooting.weapon_options(firing)
    if options.is_empty():
        return
    var index := options.find(_shooting.get_selected_weapon(firing))
    _shooting.select_weapon(firing, options[(index + 1) % options.size()])
    refresh()


## The squad whose weapon the Weapon button shows in the Shooting phase: the
## active squad, else the selected squad if it could activate (a target click
## activates it). Null outside Shooting or without a weapon choice.
func _weapon_squad() -> SquadState:
    if _shooting == null or _activation == null or _activation.get_phase() != TurnManager.Phase.SHOOTING:
        return null
    var firing := _activation.active_squad
    if firing == null and _activation.can_activate(_selection.selected_squad) == ActivationController.Result.OK:
        firing = _selection.selected_squad
    return firing if firing and _shooting.has_weapon_choice(firing) else null


func bind_morale(morale: MoraleController) -> void:
    _morale = morale
    morale.regrouped.connect(func(_state): refresh())
    morale.morale_tested.connect(func(_result): refresh())
    refresh()


## The game has ended: the panel stops offering activations for good.
func show_game_over() -> void:
    _game_over = true
    refresh()


func refresh() -> void:
    if _activation == null:
        return
    _refresh_vehicle_box()
    if _game_over:
        player_label.text = "Game over"
        active_label.text = "Active: none"
        activated_label.text = "Done: none"
        regroup_button.visible = false
        if weapon_button:
            weapon_button.visible = false
        action_button.text = "Activate"
        action_button.disabled = true
        hint_label.text = "No further activations"
        return
    var player := _activation.get_active_player()
    # With a computer in the match the label is longer; it must stay two lines,
    # clear of the allocation panel below.
    player_label.text = "No activations left"
    if player != TurnManager.NO_PLAYER:
        player_label.text = _seats.label(player) if _seats.has_computer() else "Player %d to activate" % player
    var active := _activation.active_squad
    active_label.text = "Active: %s" % (active.data.display_name if active else "none")
    var names := PackedStringArray()
    for state in _activation.get_activated_squads():
        names.append(state.data.display_name)
    activated_label.text = "Done: %s" % (", ".join(names) if not names.is_empty() else "none")

    if _is_computers_turn():
        regroup_button.visible = false
        if weapon_button:
            weapon_button.visible = false
        action_button.text = "End activation" if active else "Activate"
        action_button.disabled = true
        hint_label.text = "" if _activation.locked else "The computer is playing"
        return

    regroup_button.visible = _morale != null and active != null \
        and _morale.can_regroup(active) == MoraleController.RegroupResult.OK
    if weapon_button:
        var firing := _weapon_squad()
        weapon_button.visible = firing != null
        if firing:
            var weapon := _shooting.get_selected_weapon(firing)
            var described := weapon.weapon_name
            if not weapon.special_text().is_empty():
                described += " (%s)" % weapon.special_text()
            if weapon.is_heavy and not firing.is_vehicle():
                described += "\n(no charge this round)"
            weapon_button.text = "Weapon: %s" % described
            if not _activation.is_active_squad(firing) and not _shooting.has_chosen_weapon(firing):
                weapon_button.text = "Choose weapon: %s" % described
    if active:
        action_button.text = "End activation"
        action_button.disabled = _activation.locked
        if _activation.locked:
            hint_label.text = "Waiting for wound allocation"
            return
        if not MoraleRules.may_attack(active) and _activation.get_phase() == TurnManager.Phase.SHOOTING:
            hint_label.text = "Morale: cannot shoot this turn"
            return
        match _activation.get_phase():
            TurnManager.Phase.MOVEMENT:
                hint_label.text = "Drag a model to move; right-click remains available"
                if active.is_vehicle():
                    hint_label.text = "Drag it to turn and move; the buttons turn it on the spot"
                    if VehicleRules.is_agile(active):
                        hint_label.text = "Drag it to move any way, keeping its facing; the buttons turn it, free"
            TurnManager.Phase.SHOOTING:
                hint_label.text = "Right-click a ringed enemy squad to shoot (not one engaged in combat)"
            TurnManager.Phase.CHARGE:
                hint_label.text = "Right-click an enemy squad to charge, or end to hold"
            _:
                hint_label.text = ""
        return
    action_button.text = "Activate"
    var selected := _selection.selected_squad
    var result := _activation.can_activate(selected)
    action_button.disabled = result != ActivationController.Result.OK
    match result:
        ActivationController.Result.OK:
            hint_label.text = "Activate %s" % selected.data.display_name
            if _activation.get_phase() == TurnManager.Phase.SHOOTING:
                hint_label.text = "Right-click a ringed enemy squad to shoot with %s, or Activate then End to hold" \
                    % selected.data.display_name
            elif _activation.get_phase() == TurnManager.Phase.MOVEMENT:
                hint_label.text = "Drag %s to move it (activates it), or Activate" % selected.data.display_name
            elif _activation.get_phase() == TurnManager.Phase.CHARGE:
                hint_label.text = "Right-click an enemy squad to preview a charge by %s, or Activate then End to hold" \
                    % selected.data.display_name
        ActivationController.Result.NO_SQUAD:
            hint_label.text = "Select one of your squads"
        ActivationController.Result.WRONG_PLAYER:
            hint_label.text = "Not Player %d's squad" % player
        ActivationController.Result.ALREADY_ACTIVATED:
            hint_label.text = "Already activated this phase"
        ActivationController.Result.NOT_ELIGIBLE:
            hint_label.text = "Not eligible this phase"
            if _activation.get_phase() == TurnManager.Phase.CHARGE and ChargeRules.is_held_by_heavy_fire(selected):
                hint_label.text = HUD.heavy_fire_text(selected)
        ActivationController.Result.ENGAGED:
            hint_label.text = "Engaged this round: fights in Assault"
        _:
            hint_label.text = ""


func _on_action_pressed() -> void:
    if _is_computers_turn():
        return
    if _activation.active_squad:
        _activation.end_activation()
    else:
        _activation.activate(_selection.selected_squad)


func _on_regroup_pressed() -> void:
    if _morale and _activation.active_squad and not _is_computers_turn():
        _morale.regroup(_activation.active_squad)
