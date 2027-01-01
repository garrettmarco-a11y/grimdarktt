extends RefCounted
class_name MovementRules
## Movement rules as pure functions: allowance, distance and order validation.
## No scene, animation or input dependencies, so it is testable on its own.
##
## Rules (agreed with the project lead):
##   - Orders are only accepted in the Movement phase (and after a shot with the card
##     Hit and Run), and only for the squad that is currently activated. The squad's leader receives the order;
##     SquadMover resolves how every model moves.
##   - Every model's allowance for the turn is the leader's M characteristic.
##     Until models carry their own profiles, the squad's single profile
##     stands in for the leader's. Morale can reduce it
##     (MoraleRules.movement_factor, applied by MovementController).
##   - Movement costs the distance a model actually travels, summed over every
##     order (leg) this turn; distance through difficult terrain costs double,
##     measured along the model's centre path. Each model has its own budget.
##   - An order is valid if the leader's whole base stays on the battlefield,
##     its base never overlaps impassable terrain or an enemy model on the
##     straight path to the destination, nor a friendly vehicle, it does not end
##     overlapping a friendly model of another squad (it may pass through one on
##     foot), and the path's cost
##     fits the leader's remaining allowance. The leader's own followers are not
##     checked here: they move at the same time (see SquadMover).
##   - A vehicle with Hover passes over every model and vehicle, of either side,
##     and may end on none (may_pass).
##   - Once the leader has no allowance left the squad's movement is complete.
##   - A vehicle also pays for turning to face its destination, and cannot move
##     at all with catastrophic leg damage (VehicleRules).
##   - A move may not end with any model of the squad within ENEMY_GAP, edge
##     to edge, of an enemy model: every model must end more than ENEMY_GAP
##     away. Models may pass closer on the way. A squad already that close
##     may stay where it is, but any move it makes must end clear. validate
##     checks the leader's destination; MovementController checks every
##     model's final position in the planned move (ends_near_enemy).
##   - Forced fall-back moves bypass these rules (see MoraleController), as do
##     charges and consolidation, which are how models reach close combat.

enum Result { OK, NO_SQUAD, WRONG_PHASE, NOT_ACTIVATED, MOVEMENT_COMPLETE, OFF_BOARD, OUT_OF_RANGE, IMPASSABLE,
    BLOCKED_BY_MODEL, ENDS_ON_FRIEND, TOO_CLOSE_TO_ENEMY, IMMOBILE, CANNOT_REVERSE, INSIDE_TRANSPORT,
    TURN_BLOCKED, BLOCKED_BY_FRIENDLY_VEHICLE }

## Tolerance for float comparisons, in board units.
const EPSILON := 0.001
## How far, edge to edge, every model must end a move from every enemy model:
## more than this. A gap of ENEMY_GAP + EPSILON or less counts as within it,
## as CohesionRules counts a gap of MAX_GAP + EPSILON as linked, so a model
## at exactly ENEMY_GAP is too close however float rounding falls.
const ENEMY_GAP := 1.0


static func allowance_for(squad: SquadData) -> float:
    if squad == null or squad.profile == null:
        return 0.0
    return maxf(squad.profile.movement, 0.0)


## True if `state` moves by orders in `phase`: the Movement phase or, after a shot with
## Hit and Run, the Shooting phase.
static func moves_in(state: SquadState, phase: TurnManager.Phase) -> bool:
    return phase == TurnManager.Phase.MOVEMENT or phase == TurnManager.Phase.SHOOTING and state != null and state.has_run


## True if the models of `mover` may go through those of `other`, another squad, on
## their way: its player's squads on foot and, with Hover, anyone.
static func may_pass(mover: SquadState, other: SquadState) -> bool:
    return VehicleRules.hovers(mover) or other.get_player() == mover.get_player() and not other.is_vehicle()


static func distance(from: Vector2, to: Vector2) -> float:
    return from.distance_to(to)


## Checks a move order for `state`'s leader to `destination` (board units)
## during `phase`, on a board of `board_size` units. `squad_is_activated` says
## whether `state` is the currently activated squad; `others` are the squads
## whose models may block the leader. `reverse`: a vehicle driving backward.
## Changes nothing.
static func validate(state: SquadState, destination: Vector2, phase: TurnManager.Phase,
        board_size: Vector2, squad_is_activated := true, terrain: TerrainMap = null, others: Array = [],
        reverse := false) -> Result:
    if state == null:
        return Result.NO_SQUAD
    if not moves_in(state, phase):
        return Result.WRONG_PHASE
    if not squad_is_activated:
        return Result.NOT_ACTIVATED
    if state.movement_complete:
        return Result.MOVEMENT_COMPLETE
    var leader := state.get_leader()
    if leader == null:
        return Result.NO_SQUAD
    if state.transport:
        return Result.INSIDE_TRANSPORT
    if VehicleRules.is_immobile(state):
        return Result.IMMOBILE
    if reverse and not VehicleRules.can_reverse(state):
        return Result.CANNOT_REVERSE
    var ground := terrain
    terrain = TerrainRules.for_squad(state, terrain)
    var shape := leader.get_footprint()
    if state.is_vehicle() and not shape.is_round():
        # It drives there facing that way, or away from it.
        shape = shape.facing(VehicleRules.facing_for(state, destination, reverse))
    if not shape.is_on_board(destination, board_size):
        return Result.OFF_BOARD
    if is_turn_blocked(state, destination, others, ground, board_size, reverse):
        return Result.TURN_BLOCKED
    if terrain and terrain.is_impassable_for(shape, leader.position, destination):
        return Result.IMPASSABLE
    for other in others:
        if other == state:
            continue
        var friendly: bool = other.get_player() == state.get_player()
        var passes := may_pass(state, other)
        for model in other.get_living_models():
            if friendly and shape.overlaps(destination, model.get_footprint(), model.position):
                return Result.ENDS_ON_FRIEND
            if not passes and shape.path_hits(leader.position, destination, model.get_footprint(), model.position):
                return Result.BLOCKED_BY_FRIENDLY_VEHICLE if friendly else Result.BLOCKED_BY_MODEL
    if leader_cost(state, destination, terrain, reverse) > state.get_remaining_movement() + EPSILON:
        return Result.OUT_OF_RANGE
    if near_enemy(state, destination, shape, others):
        return Result.TOO_CLOSE_TO_ENEMY
    return Result.OK


## True if vehicle `state` cannot turn as far as it must before it drives to
## `destination` (HullTurn).
static func is_turn_blocked(state: SquadState, destination: Vector2, others: Array, terrain: TerrainMap,
        board_size: Vector2, reverse := false) -> bool:
    return not turn_before(state, destination, others, terrain, board_size, reverse).is_complete


## The turn vehicle `state` makes before it drives to `destination`, as far as it
## can go. Complete for any other squad and for a vehicle on a round base.
static func turn_before(state: SquadState, destination: Vector2, others: Array, terrain: TerrainMap,
        board_size: Vector2, reverse := false) -> HullTurn.Sweep:
    if not state.is_vehicle() or state.get_leader().get_footprint().is_round() \
            or destination.is_equal_approx(state.board_position):
        return HullTurn.Sweep.new()
    return HullTurn.towards(state, VehicleRules.angle_between(state.facing_degrees,
        VehicleRules.facing_for(state, destination, reverse)), others, terrain, board_size)


## True if a base of this `shape` at `center` is within ENEMY_GAP, edge to edge,
## of a living model of a squad in `others` that is an enemy of `state`.
static func near_enemy(state: SquadState, center: Vector2, shape: Footprint, others: Array) -> bool:
    for other in others:
        if other == state or other.get_player() == state.get_player():
            continue
        for model in other.get_living_models():
            if shape.gap(center, model.get_footprint(), model.position) <= ENEMY_GAP + EPSILON:
                return true
    return false


## The living models of `state` that would end within ENEMY_GAP of an enemy
## model in `others`, at the final positions in `moves` (model_id -> [position,
## ...], as in SquadMover.Plan.moves; a model not listed stays where it is). A
## vehicle ends facing `facing`, or as it does now if NAN.
static func ends_near_enemy(state: SquadState, moves: Dictionary, others: Array, facing := NAN) -> Array[ModelState]:
    var found: Array[ModelState] = []
    for model in state.get_living_models():
        var at: Vector2 = moves[model.model_id][0] if moves.has(model.model_id) else model.position
        var shape := model.get_footprint() if is_nan(facing) else model.get_footprint_facing(facing)
        if near_enemy(state, at, shape, others):
            found.append(model)
    return found


## False only if no move this turn could take a model of `state` to within
## ENEMY_GAP of an enemy model in `others`: each model is further from every
## enemy than its own remaining allowance can close (a path is never shorter
## than the straight line). A cheap test, so callers may skip planning a move.
static func could_end_near_enemy(state: SquadState, others: Array) -> bool:
    for model in state.get_living_models():
        var reach := maxf(state.movement_allowance - model.movement_used, 0.0)
        # However a hull turns, it stays within the circle round it.
        if near_enemy(state, model.position, Footprint.circle(model.get_footprint().reach() + reach), others):
            return true
    return false


## Checks an order for vehicle `state` to turn on the spot by `degrees`.
static func validate_turn(state: SquadState, degrees: float, phase: TurnManager.Phase,
        squad_is_activated := true) -> Result:
    if state == null or not state.is_vehicle() or state.get_leader() == null:
        return Result.NO_SQUAD
    if not moves_in(state, phase):
        return Result.WRONG_PHASE
    if not squad_is_activated:
        return Result.NOT_ACTIVATED
    if state.movement_complete:
        return Result.MOVEMENT_COMPLETE
    if VehicleRules.turn_cost(state, degrees) > state.get_remaining_movement() + EPSILON:
        return Result.OUT_OF_RANGE
    return Result.OK


## Allowance the leader would spend going straight from where it stands to
## `destination` (difficult terrain doubled), a vehicle's turn included. `terrain`
## is the squad's own view of it (TerrainRules.for_squad).
static func leader_cost(state: SquadState, destination: Vector2, terrain: TerrainMap = null, reverse := false) -> float:
    var leader := state.get_leader()
    if leader == null:
        return 0.0
    var path := terrain.movement_cost(leader.position, destination) if terrain and not state.ignores_difficult_ground() \
        else distance(leader.position, destination)
    return path * (VehicleRules.REVERSE_FACTOR if reverse else 1.0) \
        + VehicleRules.turn_cost_to(state, destination, reverse)
