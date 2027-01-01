extends VBoxContainer
class_name ActivationPanel
## The buttons for a squad's activation: activate the selected squad or end the
## current activation, Regroup for a Shaken squad, the weapon to fire, and a
## vehicle's turns and repairs. Shown only while a person may act; each button
## only while it can be used. It only reads state and sends orders to the
## ActivationController and MoraleController; it never changes game state
## itself. The ActionPrompt says what to do.

## The mouse is over a turn button: where that turn would leave the vehicle; null
## once it is not.
signal turn_previewed(turn: HullTurn.Sweep)

var action_button: Button
var regroup_button: Button

var _activation: ActivationController
var _selection: SelectionManager
var _morale: MoraleController
var _shooting: ShootingController
var _seats := SeatSettings.new()
var _game_over := false
var _deployment: DeploymentController
## In the Shooting phase, shows the weapon the active squad will fire and
## cycles through its choices, if its models carry more than one. Built in code.
var weapon_button: Button
## In the Movement phase, turns a vehicle on the spot (as Q/E do) and offers a
## repair for each system with major damage. Built in code.
var turn_label: Label
var turn_buttons: Array[Button] = []
var repair_buttons := {}
## Has the vehicle's next move be backward, for one that can reverse.
var reverse_button: Button
## Puts the active squad into a transport beside it.
var get_in_button: Button
## For a selected transport: selects the squad inside, which has no token.
var passengers_button: Button

## Shown while a target waits for the choice of single or double shots.
var shots_row: HBoxContainer
var double_button: Button
var single_button: Button

var _shooting_input: ShootingInteraction
var _transports: TransportController
var _vehicle_orders: MovementDragInteraction
var _vehicle_box: VBoxContainer


func _init() -> void:
    name = "ActivationPanel"
    action_button = UiTheme.button("Activate")
    action_button.name = "ActionButton"
    UiTheme.make_primary(action_button)
    add_child(action_button)
    regroup_button = UiTheme.button("Regroup")
    regroup_button.name = "RegroupButton"
    regroup_button.tooltip_text = "Remove Shaken: half movement, no shooting or charging this turn"
    regroup_button.visible = false
    add_child(regroup_button)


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


## Nothing can be activated while `deployment` runs.
func bind_deployment(deployment: DeploymentController) -> void:
    _deployment = deployment
    deployment.deployment_changed.connect(refresh)
    refresh()


func bind_shooting(shooting: ShootingController) -> void:
    _shooting = shooting
    shooting.weapon_selected.connect(func(_firing, _weapon) -> void: refresh())
    weapon_button = UiTheme.button()
    weapon_button.name = "WeaponButton"
    weapon_button.visible = false
    weapon_button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    weapon_button.pressed.connect(_on_weapon_pressed)
    add_child(weapon_button)
    move_child(weapon_button, action_button.get_index() + 1)
    refresh()


func bind_shooting_input(input: ShootingInteraction) -> void:
    _shooting_input = input
    double_button = UiTheme.button("Double shots\n(no charge this round)")
    double_button.name = "DoubleShotsButton"
    double_button.pressed.connect(func() -> void: _choose_shots(true))
    single_button = UiTheme.button("Single shots")
    single_button.name = "SingleShotsButton"
    single_button.pressed.connect(func() -> void: _choose_shots(false))
    shots_row = HBoxContainer.new()
    shots_row.add_theme_constant_override("separation", 8)
    for button in [double_button, single_button]:
        button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        shots_row.add_child(button)
    add_child(shots_row)
    move_child(shots_row, action_button.get_index())
    input.pending_changed.connect(func(_firing, _target) -> void: refresh())
    refresh()


func _choose_shots(double: bool) -> void:
    if not _is_computers_turn():
        _shooting_input.choose_shots(double)


func bind_vehicle_orders(orders: MovementDragInteraction) -> void:
    _vehicle_orders = orders
    orders.reversing_changed.connect(refresh)
    _vehicle_box = VBoxContainer.new()
    _vehicle_box.name = "VehicleBox"
    var turn_row := HBoxContainer.new()
    turn_label = UiTheme.label(UiTheme.SMALL, UiTheme.DIM_TEXT)
    turn_label.autowrap_mode = TextServer.AUTOWRAP_OFF
    turn_row.add_child(turn_label)
    _vehicle_box.add_child(turn_row)
    for spec in [[-90, "Shift+Q"], [-15, "Q"], [15, "E"], [90, "Shift+E"]]:
        var degrees: int = spec[0]
        var button := UiTheme.button("%+d°" % degrees)
        button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        button.set_meta("degrees", degrees)
        button.set_meta("key", spec[1])
        button.pressed.connect(func() -> void: 
            _vehicle_orders.turn(_vehicle_to_order(), degrees)
            var state := _vehicle_to_order()
            turn_previewed.emit(_vehicle_orders.possible_turn(state, degrees) if state else null))
        button.mouse_entered.connect(func() -> void:
            var state := _vehicle_to_order()
            turn_previewed.emit(_vehicle_orders.possible_turn(state, degrees) if state else null))
        button.mouse_exited.connect(func() -> void: turn_previewed.emit(null))
        turn_row.add_child(button)
        turn_buttons.append(button)
    reverse_button = UiTheme.button("Reverse (R)")
    reverse_button.name = "ReverseButton"
    reverse_button.toggle_mode = true
    reverse_button.tooltip_text = "Its next move is straight backward, at double cost"
    reverse_button.pressed.connect(func() -> void:
        var state := _vehicle_to_order()
        _vehicle_orders.set_reversing(state, not _vehicle_orders.is_reversing(state)))
    _vehicle_box.add_child(reverse_button)
    var repair_row := HBoxContainer.new()
    _vehicle_box.add_child(repair_row)
    for system in VehicleSystems.System.values():
        var button := UiTheme.button("Repair %s" % VehicleSystems.SYSTEM_NAMES[system].to_lower())
        button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        button.add_theme_font_override("font", UiTheme.NARROW_FONT)
        button.tooltip_text = "Stand still this round (no move, turn or charge) and repair it; it may still shoot"
        button.pressed.connect(func() -> void: _vehicle_orders.repair(_vehicle_to_order(), system))
        repair_row.add_child(button)
        repair_buttons[system] = button
    add_child(_vehicle_box)
    move_child(_vehicle_box, action_button.get_index() + 1)
    refresh()


func bind_transports(transports: TransportController) -> void:
    _transports = transports
    get_in_button = UiTheme.button()
    get_in_button.pressed.connect(func() -> void:
        var choices := _transports.transports_for(_activation.active_squad)
        if not choices.is_empty() and not _is_computers_turn():
            _transports.get_in(_activation.active_squad, choices[0]))
    passengers_button = UiTheme.button()
    passengers_button.pressed.connect(func() -> void: _selection.select(_selection.selected_squad.passengers))
    for button in [get_in_button, passengers_button]:
        button.visible = false
        add_child(button)
        move_child(button, action_button.get_index() + 1)
    transports.got_out.connect(func(_squad, _transport) -> void: refresh())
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
    turn_label.text = "Turn (free)" if free else "Turn"
    for button in turn_buttons:
        var degrees: int = button.get_meta("degrees")
        button.tooltip_text = "Turn %d° on the spot for %.1f movement (%s)" % [absi(degrees),
            VehicleRules.turn_cost(state, degrees), button.get_meta("key")]
        if free:
            button.tooltip_text = "Turn %d° on the spot, free (%s)" % [absi(degrees), button.get_meta("key")]
        var result := _vehicle_orders.check_turn(state, degrees)
        button.disabled = result != MovementRules.Result.OK
        if result == MovementRules.Result.TURN_BLOCKED:
            button.tooltip_text = "Something is in the way of its hull (%s)" % button.get_meta("key")
        elif result == MovementRules.Result.OK and not _vehicle_orders.possible_turn(state, degrees).is_complete:
            button.tooltip_text = "Turn %d° on the spot, as far as its hull can (%s)" % [
                roundi(absf(_vehicle_orders.possible_turn(state, degrees).degrees)), button.get_meta("key")]
    reverse_button.visible = VehicleRules.can_reverse(state)
    reverse_button.disabled = VehicleRules.is_immobile(state)
    reverse_button.set_pressed_no_signal(_vehicle_orders.is_reversing(state))
    reverse_button.text = "Reversing: next move goes backward (R)" if _vehicle_orders.is_reversing(state) else "Reverse (R)"
    for system in repair_buttons:
        repair_buttons[system].text = "Repair %s" % VehicleSystems.name_of(state, system).to_lower()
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
    return firing if firing and not firing.has_run and _shooting.has_weapon_choice(firing) else null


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
    var active := _activation.active_squad
    var may_act := not _game_over and not _is_computers_turn() and not _activation.locked \
        and not (_deployment != null and _deployment.is_deploying())
    visible = may_act
    action_button.text = "End activation" if active else "Activate"
    action_button.disabled = not may_act or (active == null
        and _activation.can_activate(_selection.selected_squad) != ActivationController.Result.OK)
    action_button.visible = not action_button.disabled
    regroup_button.visible = may_act and _morale != null and active != null \
        and _morale.can_regroup(active) == MoraleController.RegroupResult.OK
    if _transports:
        var choices: Array[SquadState] = []
        if may_act and active:
            choices = _transports.transports_for(active)
        get_in_button.visible = not choices.is_empty()
        if not choices.is_empty():
            get_in_button.text = "Get into the %s (ends activation)" % choices[0].data.display_name
        var selected := _selection.selected_squad
        passengers_button.visible = may_act and active == null and selected != null and selected.passengers != null
        if passengers_button.visible:
            passengers_button.text = "Select %s inside" % selected.passengers.data.display_name
    if double_button:
        shots_row.visible = may_act and _shooting_input.is_asking_shots()
    if weapon_button:
        var firing := _weapon_squad() if may_act else null
        weapon_button.visible = firing != null
        if firing:
            weapon_button.text = _weapon_text(firing)


func _weapon_text(firing: SquadState) -> String:
    var weapon := _shooting.get_selected_weapon(firing)
    var described := weapon.name_with_type()
    if not weapon.special_text().is_empty():
        described += " (%s)" % weapon.special_text()
    if weapon.type == WeaponProfile.Type.HEAVY and not firing.is_vehicle():
        described += "\n(no charge this round)"
    if not _activation.is_active_squad(firing) and not _shooting.has_chosen_weapon(firing):
        return "Choose weapon: %s" % described
    return "Weapon: %s" % described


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
