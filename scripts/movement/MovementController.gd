extends Node
class_name MovementController
## Applies squad movement orders: validates them with MovementRules, updates the
## authoritative SquadState, and resets every squad's movement when a new turn
## starts. Has no input or drawing code; it never touches visual nodes.
##
## An order is refused (TOO_CLOSE_TO_ENEMY) if, in the planned move, any model
## of the squad would end within MovementRules.ENEMY_GAP of an enemy model.
## Every ordinary move order passes through here (order_move, preview_move,
## check_move), so the rule holds for every one of them.

signal move_ordered(state: SquadState, from: Vector2, to: Vector2)
## `rejected_in_reverse` says whether it was to go backward.
signal move_rejected(state: SquadState, destination: Vector2, result: MovementRules.Result)
## Vehicles only: `state` turned on the spot by `degrees`, or could not.
signal turned(state: SquadState, degrees: float)
signal turn_rejected(state: SquadState, degrees: float, result: MovementRules.Result)
## Vehicles only: `state` repaired `system`.
signal repaired(state: SquadState, system: VehicleSystems.System)

var rejected_in_reverse := false

## Battlefield size in board units, used to reject off-board destinations.
var board_size := Vector2.ZERO
## When set, only the currently activated squad may be ordered to move.
var activation: ActivationController
## Battlefield terrain for difficult and impassable movement; none if null.
var terrain: TerrainMap
## How far the vehicle turned on the last accepted order_turn.
var last_turn: HullTurn.Sweep
## How the models moved on the last accepted order.
var last_plan: SquadMover.Plan


## A move order checked and planned without being applied (preview_move).
class MovePreview:
    extends RefCounted
    var state: SquadState
    var destination := Vector2.ZERO
    ## MovementRules.validate's verdict, judged as if the squad were activated.
    var result := MovementRules.Result.OK
    ## The plan order_move would apply (null unless result is OK).
    var plan: SquadMover.Plan
    ## model_id -> PackedVector2Array: each model's path as SquadMover steps it.
    var paths := {}
    ## Allowance the leader would spend, and how much of it on a vehicle's turn.
    var cost := 0.0
    var turn_cost := 0.0
    ## A vehicle driving backward.
    var reverse := false
    ## TURN_BLOCKED only: how far the vehicle could turn, and what stops it.
    var blocked_turn: HullTurn.Sweep
    ## TOO_CLOSE_TO_ENEMY only: model_id -> the final position at which that
    ## model would end within MovementRules.ENEMY_GAP of an enemy model.
    var too_close := {}


## check_move in small pieces, so that a long plan need not hold up a frame:
## call advance() until it returns true, then read `result`. Nothing on the
## battlefield may change meanwhile.
class MoveCheck:
    extends RefCounted
    var result := MovementRules.Result.OK
    var _movement: MovementController
    var _state: SquadState
    var _destination := Vector2.ZERO
    var _signature := []
    ## The plan being worked out; null when none is needed (any more).
    var _resolution: SquadMover.Resolution

    ## Works out a little more. Returns true once `result` stands.
    func advance() -> bool:
        if _resolution == null:
            return true
        if not _resolution.advance():
            return false
        var plan := _resolution.finish()
        _resolution = null
        _movement._keep_plan(_signature, plan)
        if not _movement._ends_near_enemy(_state, plan).is_empty():
            result = MovementRules.Result.TOO_CLOSE_TO_ENEMY
        return true


## The last plan worked out and what it was worked out from (_plan_signature):
## the order that follows a preview or a check takes it instead of planning the
## same move again.
var _kept_plan: SquadMover.Plan
var _kept_signature := []

var _battle: BattleState
var _turn_manager: TurnManager


func bind(battle: BattleState, turn_manager: TurnManager, board_units: Vector2) -> void:
    _battle = battle
    _turn_manager = turn_manager
    board_size = board_units
    battle.squad_added.connect(_begin_squad_turn)
    turn_manager.turn_started.connect(_on_turn_started)
    for state in battle.get_squads():
        _begin_squad_turn(state)


## Orders `state`'s leader to move to `destination` (board units); the
## followers make for their formation slots. Returns the result; only an OK
## order changes the squad's state. The resolved plan is kept in last_plan.
## `reverse`: a vehicle that can drives there backward.
func order_move(state: SquadState, destination: Vector2, reverse := false) -> MovementRules.Result:
    var activated := activation == null or activation.is_active_squad(state)
    var result := MovementRules.validate(state, destination, _turn_manager.current_phase, board_size, activated,
        terrain, _battle.get_squads(), reverse)
    var plan: SquadMover.Plan
    if result == MovementRules.Result.OK:
        plan = _plan_move(state, destination, reverse)
        if not _ends_near_enemy(state, plan).is_empty():
            result = MovementRules.Result.TOO_CLOSE_TO_ENEMY
    if result != MovementRules.Result.OK:
        report_rejection(state, destination, result, reverse)
        return result
    var from := state.board_position
    last_plan = plan
    var leader := state.get_leader()
    var leader_left := state.movement_allowance - leader.movement_used - last_plan.cost_of(leader)
    if state.is_vehicle():
        state.facing_degrees = last_plan.facing
        if ChargeRules.in_enemy_contact(state, _battle.get_squads()):
            _leave_combat(state)
    # An Agile vehicle that has moved its full distance may still turn.
    state.apply_model_moves(last_plan.moves, leader_left <= MovementRules.EPSILON and not VehicleRules.is_agile(state))
    _check_layout()
    move_ordered.emit(state, from, state.board_position)
    return result


## Orders vehicle `state` to turn on the spot by `degrees` (clockwise on screen
## positive), paid for from its Movement. It turns only as far as its hull can.
func order_turn(state: SquadState, degrees: float) -> MovementRules.Result:
    var result := check_turn(state, degrees, activation == null or activation.is_active_squad(state))
    if result != MovementRules.Result.OK:
        turn_rejected.emit(state, degrees, result)
        return result
    last_turn = possible_turn(state, degrees)
    degrees = last_turn.degrees
    var was_engaged := ChargeRules.in_enemy_contact(state, _battle.get_squads())
    var leader := state.get_leader()
    var cost := VehicleRules.turn_cost(state, degrees)
    var left := state.get_remaining_movement() - cost
    state.facing_degrees = fposmod(state.facing_degrees + degrees, 360.0)
    state.turned_this_turn = true
    if was_engaged and not ChargeRules.in_enemy_contact(state, _battle.get_squads()):
        _leave_combat(state)
    state.apply_model_moves({leader.model_id: [leader.position, cost]},
        left <= MovementRules.EPSILON and not VehicleRules.is_agile(state))
    turned.emit(state, degrees)
    return result


## The verdict order_turn would give now, without giving the order.
func check_turn(state: SquadState, degrees: float, is_activated := true) -> MovementRules.Result:
    var result := MovementRules.validate_turn(state, degrees,
        _turn_manager.current_phase if _turn_manager else TurnManager.Phase.MOVEMENT, is_activated)
    if result == MovementRules.Result.OK and absf(possible_turn(state, degrees).degrees) < minf(HullTurn.SMALLEST, absf(degrees)):
        return MovementRules.Result.TURN_BLOCKED
    return result


## How far vehicle `state` could turn on the spot by `degrees` before its hull
## touches something.
func possible_turn(state: SquadState, degrees: float) -> HullTurn.Sweep:
    return HullTurn.on_the_spot(state, degrees, get_squads(), terrain, board_size)


## Vehicle `state` has moved or turned out of close combat.
func _leave_combat(state: SquadState) -> void:
    state.left_combat_this_turn = not state.data.vehicle.has_breakaway
    state.broke_away_this_turn = state.data.vehicle.has_breakaway


## The squads on the battlefield. For display.
func get_squads() -> Array[SquadState]:
    var none: Array[SquadState] = []
    return _battle.get_squads() if _battle else none


## True if vehicle `state`, activated, could repair something now.
func can_repair(state: SquadState) -> bool:
    return VehicleRules.may_repair(state) and _turn_manager.current_phase == TurnManager.Phase.MOVEMENT \
        and (activation == null or activation.is_active_squad(state))


## Orders vehicle `state` to stand still and repair `system`'s major damage.
## Returns false, changing nothing, if it cannot.
func repair(state: SquadState, system: VehicleSystems.System) -> bool:
    if not can_repair(state) or system not in state.systems.repairable():
        return false
    state.repair_system(system)
    repaired.emit(state, system)
    return true


## True if `state` could be given an ordinary move order now: it is the Movement
## phase, `state` is the activated squad (any squad when no activation is
## bound), its movement is not complete, and engagement does not hold it (a
## rally-only activation gains no movement). Read-only, for display; it uses
## the same checks as order_move and the activation controller.
func can_order_move(state: SquadState) -> bool:
    if state == null or _turn_manager == null or not MovementRules.moves_in(state, _turn_manager.current_phase):
        return false
    if state.movement_complete or state.is_destroyed() or state.transport:
        return false
    if activation == null:
        return true
    return activation.is_active_squad(state) \
        and not activation.is_engaged_restricted(state, TurnManager.Phase.MOVEMENT)


## The verdict order_move would give for a move of `state` to `destination`
## now, without giving the order or emitting anything. The move is planned
## only if a model could end near an enemy (MovementRules.could_end_near_enemy),
## so this is cheap enough to test many destinations (the computer players).
func check_move(state: SquadState, destination: Vector2, reverse := false) -> MovementRules.Result:
    var check := begin_check(state, destination, reverse)
    while not check.advance():
        pass
    return check.result


## check_move, prepared but not yet worked out (MoveCheck). With `plan_always`
## the move is planned even where the result does not depend on it, so that the
## order that follows finds its plan ready.
func begin_check(state: SquadState, destination: Vector2, reverse := false, plan_always := false) -> MoveCheck:
    var check := MoveCheck.new()
    var squads := _battle.get_squads()
    check.result = MovementRules.validate(state, destination, _turn_manager.current_phase, board_size,
        activation == null or activation.is_active_squad(state), terrain, squads, reverse)
    if check.result != MovementRules.Result.OK or not (plan_always or MovementRules.could_end_near_enemy(state, squads)):
        return check
    check._movement = self
    check._state = state
    check._destination = destination
    check._signature = _plan_signature(state, destination, reverse)
    check._resolution = SquadMover.begin_move(state, destination, squads, terrain, board_size, Callable(), reverse)
    return check


## Checks and plans a move of `state` to `destination` exactly as order_move
## would, judged as if `state` were the activated squad, without applying it:
## the same MovementRules.validate, the same SquadMover plan and the same
## check that no model ends near an enemy, plus each model's stepped path.
## Changes nothing (read-only, for the drag preview).
## Whether the squad may be activated is for the ActivationController.
func preview_move(state: SquadState, destination: Vector2, reverse := false) -> MovePreview:
    var preview := MovePreview.new()
    preview.state = state
    preview.destination = destination
    preview.reverse = reverse
    preview.result = MovementRules.validate(state, destination,
        _turn_manager.current_phase if _turn_manager else TurnManager.Phase.MOVEMENT, board_size, true, terrain,
        _battle.get_squads() if _battle else [], reverse)
    if preview.result == MovementRules.Result.TURN_BLOCKED:
        preview.blocked_turn = MovementRules.turn_before(state, destination, get_squads(), terrain, board_size, reverse)
    if preview.result != MovementRules.Result.OK:
        return preview
    preview.cost = order_cost(state, destination, reverse)
    preview.turn_cost = VehicleRules.turn_cost_to(state, destination, reverse)
    for model in state.get_living_models():
        preview.paths[model.model_id] = PackedVector2Array([model.position])
    preview.plan = _plan_move(state, destination, reverse, func(current: Dictionary) -> void:
        for model_id in current:
            var path: PackedVector2Array = preview.paths[model_id]
            if path[path.size() - 1] != current[model_id]:
                path.append(current[model_id])
                preview.paths[model_id] = path)
    var near := _ends_near_enemy(state, preview.plan)
    if not near.is_empty():
        preview.result = MovementRules.Result.TOO_CLOSE_TO_ENEMY
        for model in near:
            preview.too_close[model.model_id] = preview.plan.position_of(model)
        preview.plan = null
        preview.paths.clear()
    return preview


## Reports a refused move (move_rejected) found by preview_move, with the same
## feedback as a refused order_move.
func report_rejection(state: SquadState, destination: Vector2, result: MovementRules.Result,
        reverse := false) -> void:
    rejected_in_reverse = reverse
    move_rejected.emit(state, destination, result)


## The one movement plan both order_move and preview_move use. `observer` only
## watches; it never changes the plan.
func _plan_move(state: SquadState, destination: Vector2, reverse := false, observer := Callable()) -> SquadMover.Plan:
    var signature := _plan_signature(state, destination, reverse)
    if observer.is_valid() or signature != _kept_signature:
        _keep_plan(signature, SquadMover.plan_move(state, destination, _battle.get_squads(), terrain, board_size, observer, reverse))
    return _kept_plan


func _keep_plan(signature: Array, plan: SquadMover.Plan) -> void:
    _kept_signature = signature
    _kept_plan = plan


## Everything about the battlefield that a plan depends on: the move ordered,
## how far each of the squad's models may still go, and where every model stands.
func _plan_signature(state: SquadState, destination: Vector2, reverse: bool) -> Array:
    var signature := [state, destination, reverse, terrain, board_size, state.movement_allowance, state.facing_degrees,
        state.crosses_freely]
    for squad in _battle.get_squads():
        signature.append(squad)
        for model in squad.get_living_models():
            signature.append_array([model.model_id, model.position, model.movement_used])
    return signature


## The models of `state` that would end within MovementRules.ENEMY_GAP of an
## enemy model if `plan` were applied.
func _ends_near_enemy(state: SquadState, plan: SquadMover.Plan) -> Array[ModelState]:
    return MovementRules.ends_near_enemy(state, plan.moves, _battle.get_squads(), plan.facing)


## Allowance the leader would spend on a move to `destination`, for feedback.
func order_cost(state: SquadState, destination: Vector2, reverse := false) -> float:
    return MovementRules.leader_cost(state, destination, TerrainRules.for_squad(state, terrain), reverse)


## Movement must never leave bases overlapping; report it if it ever does.
func _check_layout() -> void:
    for pair in ModelPlacement.find_overlaps(_battle.get_squads()):
        push_error("MovementController: %s overlaps %s" % [ModelPlacement.describe(pair[0], pair[1]),
            ModelPlacement.describe(pair[2], pair[3])])


func _on_turn_started(_turn: int) -> void:
    for state in _battle.get_all_squads():
        state.start_vehicle_turn()
        _begin_squad_turn(state)


func _begin_squad_turn(state: SquadState) -> void:
    state.begin_turn_movement(MovementRules.allowance_for(state.data) * MoraleRules.movement_factor(state) \
        * VehicleRules.movement_factor(state))
