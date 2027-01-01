extends Node
class_name MoraleController
## Applies morale: mandatory tests when squads activate, regrouping, Broken
## rally tests, forced fall-back, and assault-loss tests. Rules come from
## MoraleRules; state changes go to SquadState, removals through BattleState,
## and activations end through the ActivationController. Has no input or
## drawing code.
##
##   - Morale phase (a procedure phase: resolve_morale_phase): every squad
##     flagged with losses when the phase begins takes one ordinary test, with
##     no activation (failure: Shaken; a Broken squad skips it), and its flag
##     clears. Tests alternate between the players starting with the priority
##     player, each player's squads in battle order. The results are published
##     together (morale_phase_resolved), then the phase completes.
##   - A Broken squad tests to rally at its first activation of each turn. A
##     pass clears Broken and allows half movement; a fail falls back its full
##     Movement and ends the activation. Either way it may not shoot or initiate
##     an assault for the rest of the turn. A Broken squad whose Movement
##     activation would otherwise be blocked only by engagement (see
##     ActivationController) activates just for this test: on a pass it does
##     not move and the activation ends at once; on a fail it falls back.
##   - A Broken squad that is successfully charged tests at once, before the
##     Assault (resolve_charged): a pass rallies it immediately (Steady, fights
##     normally); a fail destroys it.
##   - A failed assault-loss test makes the squad Broken; it falls back in the
##     Consolidation phase, with every other Broken participant (fall_back).
##   - A Shaken squad may regroup during its Movement activation: Shaken
##     clears, movement is capped at half, and it may not shoot or initiate an
##     assault for the rest of the turn.

signal morale_tested(result: MoraleResult)
## Every ordinary test of a Morale phase, in the order taken (possibly none).
## Emitted once per Morale phase, before the phase completes.
signal morale_phase_resolved(results: Array[MoraleResult])
signal regrouped(state: SquadState)

enum RegroupResult { OK, NO_SQUAD, NOT_ACTIVATED, WRONG_PHASE, NOT_SHAKEN }

var dice := DiceRoller.new()
## Battlefield size in board units, for fall-back.
var board_size := Vector2.ZERO
## Battlefield terrain: fall-back cannot cross impassable areas. None if null.
var terrain: TerrainMap

## Lets players play tactics cards after the Morale phase's tests; none if null.
var tactics: TacticsController

var _battle: BattleState
var _turn_manager: TurnManager
var _activation: ActivationController


func bind(battle: BattleState, turn_manager: TurnManager, activation: ActivationController,
        board_units: Vector2) -> void:
    _battle = battle
    _turn_manager = turn_manager
    _activation = activation
    board_size = board_units
    turn_manager.turn_started.connect(_on_turn_started)
    activation.squad_activated.connect(_on_squad_activated)


## Whether `state` may regroup now. Changes nothing.
func can_regroup(state: SquadState) -> RegroupResult:
    if state == null:
        return RegroupResult.NO_SQUAD
    if not _activation.is_active_squad(state):
        return RegroupResult.NOT_ACTIVATED
    if _turn_manager.current_phase != TurnManager.Phase.MOVEMENT:
        return RegroupResult.WRONG_PHASE
    if state.morale_status != SquadState.MoraleStatus.SHAKEN:
        return RegroupResult.NOT_SHAKEN
    return RegroupResult.OK


## The active Shaken squad regroups: Shaken clears, movement is capped at
## half its normal Movement, and it may not shoot or charge for the
## rest of the turn. The activation stays open for the move.
func regroup(state: SquadState) -> RegroupResult:
    var result := can_regroup(state)
    if result != RegroupResult.OK:
        return result
    state.morale_status = SquadState.MoraleStatus.STEADY
    state.morale_restricted_this_turn = true
    state.limit_movement_allowance(MovementRules.allowance_for(state.data) * 0.5)
    regrouped.emit(state)
    return result


## A squad on the losing side of an engagement tests (EngagementController
## calls this for each, after CombatScoring); on a failure it becomes Broken, unless it
## stands its ground (Tactics).
## It falls back in the Consolidation phase (ConsolidationController calls
## fall_back), not here.
## A squad broken mid-turn first tries to rally at its first activation of the
## next turn, and may not shoot or charge for the rest of this one.
func resolve_assault_loss(state: SquadState) -> MoraleResult:
    var result := _test(state, MoraleResult.Kind.ASSAULT_LOSS)
    result.stood_ground = not result.passed and state.stands_ground
    if not result.passed and not result.stood_ground:
        state.morale_status = SquadState.MoraleStatus.BROKEN
        state.rally_attempted_this_turn = true
        state.morale_restricted_this_turn = true
        result.status_after = state.morale_status
    morale_tested.emit(result)
    return result


## A Broken squad that has just been successfully charged tests at once
## (ChargeController calls this before the charge result is reported). A pass
## rallies it immediately: it becomes Steady and fights normally in the
## Assault. A fail destroys it: it is removed from the battlefield.
func resolve_charged(state: SquadState) -> MoraleResult:
    var result := _test(state, MoraleResult.Kind.CHARGED)
    if result.passed:
        state.morale_status = SquadState.MoraleStatus.STEADY
        result.status_after = state.morale_status
    else:
        result.removed = true
        state.remove_all_models()
        _battle.remove_squad(state.squad_id)
    morale_tested.emit(result)
    return result


## Forced fall-back of a Broken squad, with no test (the Consolidation phase
## calls this for every Broken participant). See _fall_back.
func fall_back(state: SquadState) -> MoraleResult:
    var result := MoraleResult.new()
    result.squad = state
    result.kind = MoraleResult.Kind.FALL_BACK
    result.status_before = state.morale_status
    result.status_after = state.morale_status
    result.passed = true
    _fall_back(state, result)
    morale_tested.emit(result)
    return result


## The Morale phase procedure (Main registers it with the TurnManager): runs
## every ordinary test due (run_ordinary_tests), publishes them, lets the players
## play their Morale cards, then completes the phase.
func resolve_morale_phase() -> void:
    var results := run_ordinary_tests()
    morale_phase_resolved.emit(results)
    if tactics:
        tactics.after_morale_tests(results, _complete_morale_phase)
    else:
        _complete_morale_phase()


func _complete_morale_phase() -> void:
    if _turn_manager.state == TurnManager.State.PROCEDURE_IN_PROGRESS \
            and _turn_manager.current_phase == TurnManager.Phase.MORALE:
        _turn_manager.complete_procedure_phase(TurnManager.Phase.MORALE)


## The squads due an ordinary Morale test now (lost models, or their commander,
## since their last one), in test order: alternating between the players, starting with the
## priority player, each player's squads in battle order; when one player has
## none left, the other's follow.
func ordinary_test_order() -> Array[SquadState]:
    var queues := {TurnManager.PLAYER_ONE: [], TurnManager.PLAYER_TWO: []}
    for state in _battle.get_all_squads():
        if state.tests_morale() and (state.lost_models_since_morale or state.lost_commander_since_morale) \
                and queues.has(state.get_player()):
            queues[state.get_player()].append(state)
    var first := _turn_manager.priority_player
    if not queues.has(first):
        first = TurnManager.PLAYER_ONE
    var second := TurnManager.PLAYER_TWO if first == TurnManager.PLAYER_ONE else TurnManager.PLAYER_ONE
    var order: Array[SquadState] = []
    var i := 0
    while i < queues[first].size() or i < queues[second].size():
        if i < queues[first].size():
            order.append(queues[first][i])
        if i < queues[second].size():
            order.append(queues[second][i])
        i += 1
    return order


## Takes the ordinary test of every squad due one, captured before any test
## (ordinary_test_order), each exactly once, and clears its loss flag. Returns
## the tests taken; a Broken squad takes none (its flag still clears).
func run_ordinary_tests() -> Array[MoraleResult]:
    var results: Array[MoraleResult] = []
    for state in ordinary_test_order():
        if state.morale_status != SquadState.MoraleStatus.BROKEN:
            var result := _test(state, MoraleResult.Kind.ORDINARY)
            result.commander_lost = state.lost_commander_since_morale
            if not result.passed:
                state.morale_status = SquadState.MoraleStatus.SHAKEN
                result.status_after = state.morale_status
            results.append(result)
            morale_tested.emit(result)
        state.clear_morale_losses()
    return results


func _on_turn_started(_turn: int) -> void:
    for state in _battle.get_all_squads():
        state.morale_restricted_this_turn = false
        state.rally_attempted_this_turn = false


func _on_squad_activated(state: SquadState) -> void:
    if state.morale_status == SquadState.MoraleStatus.BROKEN and not state.rally_attempted_this_turn:
        _rally(state)


func _rally(state: SquadState) -> void:
    state.rally_attempted_this_turn = true
    state.morale_restricted_this_turn = true
    var result := _test(state, MoraleResult.Kind.RALLY)
    if result.passed:
        state.morale_status = SquadState.MoraleStatus.STEADY
        result.status_after = state.morale_status
        state.limit_movement_allowance(MovementRules.allowance_for(state.data) * 0.5)
        morale_tested.emit(result)
        if _activation.is_active_squad(state) \
                and _activation.is_engaged_restricted(state, _turn_manager.current_phase):
            # A rally-only activation: the squad is still engaged, so it may
            # not move; the activation ends here.
            _activation.end_activation()
        return
    _fall_back(state, result)
    morale_tested.emit(result)
    if not result.removed and _activation.is_active_squad(state):
        _activation.end_activation()


## Falls the squad back its full normal Movement towards the battlefield edge
## nearest its leader, bypassing voluntary movement validation. Every living
## model moves the full distance in that direction together (see
## SquadMover.plan_shift): difficult terrain costs nothing extra, but bases
## never end overlapping other models, of any squad, or impassable terrain.
## Friendly squads' models may be passed through.
##   - If that distance would carry the leader's centre off the battlefield,
##     the leader heads for the edge and may cross it. If it gets there,
##     unblocked, the whole squad leaves the battlefield and is removed.
##   - Otherwise (the leader stays on, or is blocked short of the edge by a
##     model or impassable terrain) every model ends where it stopped, its
##     whole base on the board: a model reaching the edge or an obstacle stops
##     there, and a fully blocked model stays where it is. A follower reaching
##     the edge never removes the squad. There is no further penalty.
func _fall_back(state: SquadState, result: MoraleResult) -> void:
    var distance := MovementRules.allowance_for(state.data)
    var from := state.board_position
    var edge := MoraleRules.nearest_edge(from, board_size)
    var direction := MoraleRules.edge_direction(edge)
    result.fell_back = true
    result.fallback_from = from
    result.fallback_edge = edge
    result.fallback_to = from + direction * distance
    var squads := _battle.get_squads()
    if MoraleRules.is_off_board(result.fallback_to, board_size):
        var exit := from + direction * MoraleRules.edge_distance(from, board_size, edge)
        var leaving := SquadMover.plan_shift(state, direction, distance, squads, terrain, board_size, Callable(), exit)
        if leaving.leader_reached:
            result.removed = true
            state.remove_all_models()
            _battle.remove_squad(state.squad_id)
            return
    # The leader stays on the battlefield: everyone, leader included, keeps
    # their whole base on the board.
    var plan := SquadMover.plan_shift(state, direction, distance, squads, terrain, board_size)
    state.apply_model_moves(plan.moves, true)
    result.fallback_to = state.board_position


func _test(state: SquadState, kind: MoraleResult.Kind) -> MoraleResult:
    var result := MoraleResult.new()
    result.squad = state
    result.kind = kind
    result.status_before = state.morale_status
    result.status_after = state.morale_status
    result.base_leadership = MoraleRules.base_leadership(state)
    result.below_half = state.is_below_half_strength()
    result.below_half_modifier = MoraleRules.below_half_modifier(state)
    result.command_modifier = MoraleRules.command_modifier(state)
    result.leadership = MoraleRules.effective_leadership(state)
    result.dice = MoraleRules.roll_2d6(dice)
    result.total = result.dice[0] + result.dice[1]
    result.passed = MoraleRules.passes(result.total, result.leadership)
    return result
