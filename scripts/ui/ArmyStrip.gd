extends HBoxContainer
class_name ArmyStrip
## Every squad of both armies in one row under the battlefield, Player 1's on
## the left: a chip each with its name, models left (wounds for a vehicle),
## and Shaken, Broken or Marked. A squad that has acted this phase is dimmed, and a
## destroyed one stays in its place, crossed out. Clicking a chip selects its
## squad, or, in deployment, takes it in hand if it is there to be placed.
##
## It reads the squads' state and shows it; only selecting is asked for, through
## the SelectionManager and the DeploymentController.

var chips: Array[ArmyChip] = []

var _battle: BattleState
var _deployment: DeploymentController
var _selection: SelectionManager
var _activation: ActivationController
var _seats := SeatSettings.new()


func _init() -> void:
    name = "ArmyStrip"
    add_theme_constant_override("separation", 5)


func bind(battle: BattleState, deployment: DeploymentController, selection: SelectionManager,
        activation: ActivationController) -> void:
    _battle = battle
    _deployment = deployment
    _selection = selection
    _activation = activation
    for player in [TurnManager.PLAYER_ONE, TurnManager.PLAYER_TWO]:
        if player == TurnManager.PLAYER_TWO:
            var gap := Control.new()
            gap.custom_minimum_size.x = 10.0
            gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
            add_child(gap)
        for state in battle.get_squads() + deployment.get_pending(player) + deployment.get_waiting(player):
            if state.get_player() == player:
                _add_chip(state)
    battle.squad_removed.connect(func(_state): refresh())
    deployment.deployment_changed.connect(refresh)  # also after each placement
    deployment.arrival_delayed.connect(func(_state): refresh())
    battle.squad_embarked.connect(func(_state): refresh())
    battle.squad_disembarked.connect(func(_state): refresh())
    selection.selection_changed.connect(func(_state): refresh())
    activation.activation_changed.connect(refresh)
    refresh()


func bind_seats(seats: SeatSettings) -> void:
    _seats = seats


func refresh() -> void:
    for chip in chips:
        _refresh_chip(chip)


## The chip of `state`, or null.
func chip_of(state: SquadState) -> ArmyChip:
    for chip in chips:
        if chip.state == state:
            return chip
    return null


func _add_chip(state: SquadState) -> void:
    var chip := ArmyChip.new(state)
    chip.pressed.connect(_on_chip_pressed.bind(state))
    state.models_changed.connect(func(_state): _refresh_chip(chip))
    state.morale_changed.connect(func(_state): _refresh_chip(chip))
    add_child(chip)
    chips.append(chip)


func _refresh_chip(chip: ArmyChip) -> void:
    var state := chip.state
    var waiting := state in _deployment.get_pending(state.get_player())
    var on_board := _is_in_battle(state) and not state.is_destroyed()
    var in_hand := _deployment.is_deploying() and _deployment.get_current_squad() == state
    var hidden := state in _deployment.get_waiting(state.get_player())
    chip.gone = not on_board and not waiting and not hidden
    chip.acted = not chip.gone and _activation.is_in_activation_phase() and _activation.has_activated(state)
    chip.selected = in_hand or (_selection.selected_squad == state and not chip.gone)
    chip.status = ""
    if chip.gone:
        chip.status = "Destroyed" if state.is_destroyed() else "Fled"
    elif hidden:
        chip.status = "Arrives later"
    elif waiting:
        chip.status = "Placing" if in_hand else "To place"
    elif state.morale_status != SquadState.MoraleStatus.STEADY:
        chip.status = "Shaken" if state.morale_status == SquadState.MoraleStatus.SHAKEN else "Broken"
    elif state.transport:
        chip.status = "Inside"
    elif state.is_marked:
        chip.status = "Marked"
    elif state.is_linked:
        chip.status = "Linked"
    chip.queue_redraw()


## On the battlefield, or inside a transport.
func _is_in_battle(state: SquadState) -> bool:
    return _battle.get_squad(state.squad_id) == state or _battle.is_aboard(state)


func _on_chip_pressed(state: SquadState) -> void:
    if _deployment.is_deploying() and state in _deployment.get_pending(state.get_player()):
        if not _seats.is_computer(state.get_player()):
            _deployment.select_squad(state)
    elif _is_in_battle(state) and not state.is_destroyed():
        _selection.select(state)
