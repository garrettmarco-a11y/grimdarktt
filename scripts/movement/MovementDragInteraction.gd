extends Node
class_name MovementDragInteraction
## Turns a drag of the selected squad in the Movement phase into a move order,
## battlefield first: the player drags from one of the selected squad's
## models, sees the resulting move, and releases to order it, without pressing
## Activate. Interface behaviour only: who may activate stays with the
## ActivationController, whether and how the squad moves with the
## MovementController (MovementRules and SquadMover). No drawing code.
##
##   - A drag begins (SquadLayer.drag_started) only on the selected squad, in
##     the Movement phase. The squad moves by the drag's offset: its leader is
##     sent to where it stands plus (pointer - press point).
##   - While dragging, MovementController.preview_move plans the move exactly
##     as the order would be planned (same validation, same SquadMover plan),
##     changing nothing; preview_changed carries it and why the squad could
##     not move now, if it could not (refusal()).
##   - On release the move is re-checked: an invalid destination or a squad
##     that cannot move refuses the order, with the reason reported, and
##     activates nothing. Otherwise the squad is activated if it is not
##     already (ActivationController.activate), the order is given through
##     MovementController.order_move, and, if that leaves the squad with no
##     movement, its activation ends (ActivationController.end_activation).
##     With movement left the activation stays open for more legs or End.
##   - A Broken squad that has not yet tried to rally this turn is not
##     activated by a drag: its activation takes the rally test first, which can
##     halve its movement or make it fall back, so no preview could show the
##     move. The player activates it explicitly (Activate), then drags.
##   - Vehicles are also given their turns on the spot (turn) and repairs
##     (repair) here, which activate and end the activation as a drag does.
##   - A vehicle that can reverse drives backward on its next move after
##     set_reversing. It is forward gear again after that move, or when the
##     selection or the phase changes.
##   - The preview is dropped on release, on a right-click during the drag, a
##     selection or phase change, the squad leaving the battlefield or the game
##     ending.

## The drag preview changed: `preview` is null when there is none. `refusal`
## is Refusal.NONE when releasing would move the squad.
signal preview_changed(state: SquadState, preview: MovementController.MovePreview, refusal: Refusal)
## A release was refused because `state` cannot act (an ActivationController
## result), or must be activated explicitly first (Refusal.RALLY_FIRST).
signal activation_refused(state: SquadState, result: ActivationController.Result)
signal rally_required(state: SquadState)
signal reversing_changed

## Callable(state: SquadState) -> bool: whether `state`, its movement all used, still
## has something to do in its activation (getting into a transport), which then
## stays open. Never if unset.
var may_still_act := Callable()

enum Refusal { NONE, CANNOT_ACTIVATE, RALLY_FIRST, CANNOT_MOVE, INVALID_DESTINATION }
enum Outcome { MOVED, REFUSED, IGNORED }

var _turn_manager: TurnManager
var _activation: ActivationController
var _movement: MovementController
var _selection: SelectionManager
var _state: SquadState
var _press_point := Vector2.ZERO
var _preview: MovementController.MovePreview
## Where the pointer was last during the drag.
var _pointer := Vector2.ZERO
## The vehicle whose next move is backward, or null.
var _reversing: SquadState


func bind(turn_manager: TurnManager, activation: ActivationController, movement: MovementController,
        selection: SelectionManager, battle: BattleState) -> void:
    _turn_manager = turn_manager
    _activation = activation
    _movement = movement
    _selection = selection
    selection.selection_changed.connect(func(_s): _reset())
    turn_manager.phase_changed.connect(func(_p, _t): _reset())
    turn_manager.game_ended.connect(func(_t): cancel())
    battle.squad_removed.connect(func(s): if s == _state: cancel())


func _reset() -> void:
    cancel()
    set_reversing(null, false)


## True if the next move of `state` is backward.
func is_reversing(state: SquadState) -> bool:
    return state != null and state == _reversing


## Has the next move of `state` be backward, if it can be, or forward again. A
## drag under way follows at once.
func set_reversing(state: SquadState, on: bool) -> void:
    var next := state if on and VehicleRules.can_reverse(state) and can_order_vehicle(state) else null
    if next == _reversing:
        return
    _reversing = next
    reversing_changed.emit()
    if _state:
        drag_moved(_state, _pointer)


## The squad being dragged, or null.
func get_dragged() -> SquadState:
    return _state


func get_preview() -> MovementController.MovePreview:
    return _preview


## Where the leader would go for a pointer at `board_point`.
func destination_for(board_point: Vector2) -> Vector2:
    return _state.board_position + (board_point - _press_point) if _state else board_point


## Why `state` could not be moved by a drag now (Refusal.NONE if it could),
## from the authoritative checks.
func refusal(state: SquadState) -> Refusal:
    if _activation.is_active_squad(state):
        return Refusal.NONE if _movement.can_order_move(state) else Refusal.CANNOT_MOVE
    if _activation.can_activate(state) != ActivationController.Result.OK:
        return Refusal.CANNOT_ACTIVATE
    if state.morale_status == SquadState.MoraleStatus.BROKEN and not state.rally_attempted_this_turn:
        return Refusal.RALLY_FIRST
    return Refusal.NONE


## A drag of `state` began at `press_point` (board units). Ignored unless it is
## the selected squad in the Movement phase.
func drag_started(state: SquadState, press_point: Vector2) -> void:
    cancel()
    if state == null or state != _selection.selected_squad or _turn_manager.is_game_over() \
            or not MovementRules.moves_in(state, _turn_manager.current_phase):
        return
    _state = state
    _press_point = press_point
    drag_moved(state, press_point)


## The pointer is at `board_point`: recompute the preview.
func drag_moved(state: SquadState, board_point: Vector2) -> void:
    if _state == null or state != _state:
        return
    _pointer = board_point
    _preview = _movement.preview_move(_state, destination_for(board_point), is_reversing(_state))
    preview_changed.emit(_state, _preview, _current_refusal())


## Released at `board_point`: order the move if everything allows it.
func drag_released(state: SquadState, board_point: Vector2) -> Outcome:
    if _state == null or state != _state:
        return Outcome.IGNORED
    var destination := destination_for(board_point)
    cancel()
    return _order(state, destination)


## Abandons the drag, if any: nothing is ordered or activated.
func cancel() -> void:
    if _state == null and _preview == null:
        return
    var state := _state
    _state = null
    _preview = null
    preview_changed.emit(state, null, Refusal.NONE)


## True if vehicle `state` could now be given an order in the Movement phase,
## activating it first if need be.
func can_order_vehicle(state: SquadState) -> bool:
    return state != null and state.is_vehicle() and not state.movement_complete and not _turn_manager.is_game_over() \
        and MovementRules.moves_in(state, _turn_manager.current_phase) and refusal(state) == Refusal.NONE


## Whether vehicle `state` could turn on the spot by `degrees`, and how far.
func check_turn(state: SquadState, degrees: float) -> MovementRules.Result:
    return _movement.check_turn(state, degrees)


func possible_turn(state: SquadState, degrees: float) -> HullTurn.Sweep:
    return _movement.possible_turn(state, degrees)


## Turns vehicle `state` on the spot by `degrees` (clockwise positive).
func turn(state: SquadState, degrees: float) -> Outcome:
    if not can_order_vehicle(state):
        return Outcome.REFUSED
    cancel()
    var result := _movement.check_turn(state, degrees)
    if result != MovementRules.Result.OK:
        _movement.turn_rejected.emit(state, degrees, result)
        return Outcome.REFUSED
    if not _activation.is_active_squad(state):
        _activation.activate(state)
    _movement.order_turn(state, degrees)
    _end_if_complete(state)
    return Outcome.MOVED


## Has vehicle `state` repair `system` instead of moving.
func repair(state: SquadState, system: VehicleSystems.System) -> Outcome:
    if not can_order_vehicle(state) or not VehicleRules.may_repair(state) or system not in state.systems.repairable():
        return Outcome.REFUSED
    cancel()
    if not _activation.is_active_squad(state):
        _activation.activate(state)
    _movement.repair(state, system)
    _end_if_complete(state)
    return Outcome.MOVED


func _end_if_complete(state: SquadState) -> void:
    if state.movement_complete and _activation.is_active_squad(state) \
            and not (may_still_act.is_valid() and may_still_act.call(state)):
        _activation.end_activation()


func _current_refusal() -> Refusal:
    var why := refusal(_state)
    if why == Refusal.NONE and _preview.result != MovementRules.Result.OK:
        return Refusal.INVALID_DESTINATION
    return why


## Re-checks and orders the move of `state` to `destination` (see the header).
func _order(state: SquadState, destination: Vector2) -> Outcome:
    if _turn_manager.is_game_over() or not MovementRules.moves_in(state, _turn_manager.current_phase):
        return Outcome.REFUSED
    match refusal(state):
        Refusal.CANNOT_ACTIVATE:
            activation_refused.emit(state, _activation.can_activate(state))
            return Outcome.REFUSED
        Refusal.RALLY_FIRST:
            rally_required.emit(state)
            return Outcome.REFUSED
        Refusal.CANNOT_MOVE:
            _movement.report_rejection(state, destination, MovementRules.Result.MOVEMENT_COMPLETE \
                if state.movement_complete else MovementRules.Result.NOT_ACTIVATED)
            return Outcome.REFUSED
    var reverse := is_reversing(state)
    var preview := _movement.preview_move(state, destination, reverse)
    if preview.result != MovementRules.Result.OK:
        _movement.report_rejection(state, destination, preview.result, reverse)
        return Outcome.REFUSED
    if not _activation.is_active_squad(state):
        var activated := _activation.activate(state)
        if activated != ActivationController.Result.OK:
            activation_refused.emit(state, activated)
            return Outcome.REFUSED
        if not _activation.is_active_squad(state):
            return Outcome.REFUSED  # its activation ended at once (nothing to move)
        # Activating must not have changed the move that was previewed.
        var after := _movement.preview_move(state, destination, reverse)
        if after.result != MovementRules.Result.OK or not _same_plan(after.plan, preview.plan):
            _movement.report_rejection(state, destination, after.result \
                if after.result != MovementRules.Result.OK else MovementRules.Result.OUT_OF_RANGE, reverse)
            return Outcome.REFUSED
    if _movement.order_move(state, destination, reverse) != MovementRules.Result.OK:
        return Outcome.REFUSED
    set_reversing(state, false)
    _end_if_complete(state)
    return Outcome.MOVED


static func _same_plan(a: SquadMover.Plan, b: SquadMover.Plan) -> bool:
    if a == null or b == null or a.moves.size() != b.moves.size():
        return false
    for model_id in a.moves:
        if not b.moves.has(model_id) or a.moves[model_id][0] != b.moves[model_id][0] \
                or not is_equal_approx(a.moves[model_id][1], b.moves[model_id][1]):
            return false
    return true
