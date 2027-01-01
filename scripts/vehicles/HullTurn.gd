extends RefCounted
class_name HullTurn
## How far a vehicle's hull can turn on the spot before it touches something, as
## pure functions. A round base always turns freely.
##
## Rules (approved by the project lead):
##   - A turn stops at whatever the hull touches: an enemy, a friendly vehicle,
##     impassable terrain or the edge of the battlefield. It may swing through
##     friendly models on foot, but not end on them. With Hover it swings over
##     every model and vehicle, and may end on none.
##   - Outside a charge or a consolidation move, it stops just short of an enemy
##     it does not touch yet, so that turning alone never starts close combat.

## The hull is looked at at least this often, in degrees, while something is
## close by; further from everything it skips ahead.
const STEP := 0.25
const BISECTION_STEPS := 24
## Rounding allowance for a gap, in board units, well within
## ModelPlacement.CONTACT_TOLERANCE.
const NOISE := 0.000002
## A turn that stops at a friendly model stops this many degrees sooner.
const BACK_OFF := 0.0005
## A turn smaller than this, in degrees, is no turn.
const SMALLEST := 1.0


## What came of a turn.
class Sweep:
    extends RefCounted
    ## Degrees it can turn, clockwise on screen positive: at most as asked.
    var degrees := 0.0
    ## Whether it can turn all the way, and otherwise the centre of the model in
    ## its way, or INF for terrain or the edge of the battlefield.
    var is_complete := true
    var blocker := Vector2.INF


## How far `shape` can turn at `at` by `degrees` among `solids` ([centre,
## Footprint] pairs), `terrain` (the vehicle's own view of it) and the edges of a
## board of `board_size`.
static func sweep(shape: Footprint, at: Vector2, degrees: float, solids: Array, terrain: TerrainMap,
        board_size: Vector2) -> Sweep:
    var result := Sweep.new()
    result.degrees = degrees
    if shape.is_round() or degrees == 0.0:
        return result
    var reach := shape.reach()
    for solid in solids:
        var other: Footprint = solid[1]
        if at.distance_to(solid[0]) < reach + other.reach():
            _stop_at(result, shape, func(turned: Footprint) -> float: return turned.gap(at, other, solid[0]), solid[0])
    if terrain:
        for polygon in terrain.impassable_near(Rect2(at, Vector2.ZERO).grow(reach)):
            _stop_at(result, shape, func(turned: Footprint) -> float: return turned.gap_to_polygon(at, polygon), Vector2.INF)
    if at.x < reach or at.y < reach or at.x > board_size.x - reach or at.y > board_size.y - reach:
        _stop_at(result, shape, func(turned: Footprint) -> float: return turned.gap_to_edge(at, board_size), Vector2.INF)
    return result


## Shortens `result` to where `gap_of` (Footprint -> gap) says `shape` touches.
static func _stop_at(result: Sweep, shape: Footprint, gap_of: Callable, blocker: Vector2) -> void:
    var facing := rad_to_deg(shape.angle)
    var way := signf(result.degrees)
    var limit := absf(result.degrees)
    # It may start in contact, or by rounding a hair closer: never closer still.
    var least := minf(gap_of.call(shape), 0.0) - NOISE
    var turned := 0.0
    while turned < limit:
        var clear := turned
        var room: float = gap_of.call(shape.facing(facing + way * turned)) - least
        # No point of the core moves more than its reach times the angle.
        turned = minf(turned + maxf(rad_to_deg(room / shape.half.length()), STEP), limit)
        if gap_of.call(shape.facing(facing + way * turned)) >= least:
            continue
        for i in BISECTION_STEPS:
            var middle := (clear + turned) / 2.0
            if gap_of.call(shape.facing(facing + way * middle)) >= least:
                clear = middle
            else:
                turned = middle
        result.degrees = way * clear
        result.is_complete = false
        result.blocker = blocker
        return


## The most of a turn by `degrees` that does not end on one of `friends`
## ([centre, Footprint] pairs). `shape` stands clear of them now.
static func clear_of(shape: Footprint, at: Vector2, degrees: float, friends: Array) -> float:
    var facing := rad_to_deg(shape.angle)
    var on_friend := func(turn: float) -> bool:
        var turned := shape.facing(facing + turn)
        return friends.any(func(friend: Array) -> bool: return turned.overlaps(at, friend[1], friend[0]))
    if shape.is_round() or not on_friend.call(degrees):
        return degrees
    var blocked := degrees
    while absf(blocked) > STEP:
        var clear := blocked - signf(degrees) * STEP
        if on_friend.call(clear):
            blocked = clear
            continue
        for i in BISECTION_STEPS:
            var middle := (clear + blocked) / 2.0
            if on_friend.call(middle):
                blocked = middle
            else:
                clear = middle
        # Not at the very limit, where rounding could make it an overlap.
        return move_toward(clear, 0.0, BACK_OFF)
    return 0.0


## The models of `others` in the way of a turn of vehicle `state` in the Movement
## phase, as `solids` for sweep: those it may not pass (MovementRules.may_pass).
static func solids_for(state: SquadState, others: Array) -> Array:
    var solids := []
    var leader := state.get_leader()
    for other: SquadState in others:
        if other != state and not MovementRules.may_pass(state, other):
            for model in other.get_living_models():
                solids.append([model.position, _kept_clear(leader, model, other.get_player() != state.get_player())])
    return solids


## The models of `others` that vehicle `state` may turn over, but not end on.
static func passed_by(state: SquadState, others: Array) -> Array:
    var passed := []
    var leader := state.get_leader()
    for other: SquadState in others:
        if other != state and MovementRules.may_pass(state, other):
            for model in other.get_living_models():
                passed.append([model.position, _kept_clear(leader, model, other.get_player() != state.get_player())])
    return passed


## The ground of `model` that `leader`'s hull must keep off: a little more than its
## own if it is an enemy not touched yet.
static func _kept_clear(leader: ModelState, model: ModelState, is_enemy: bool) -> Footprint:
    if not is_enemy or ModelPlacement.models_in_contact(leader, model):
        return model.get_footprint()
    return model.get_footprint().grown(minf(SquadMover.CHARGE_KEEP_OUT, ModelPlacement.model_gap(leader, model)))


## How far vehicle `state` can turn on the spot by `degrees` in the Movement
## phase, where it also has to end clear of whatever it swings over.
static func on_the_spot(state: SquadState, degrees: float, others: Array, terrain: TerrainMap, board_size: Vector2) -> Sweep:
    var leader := state.get_leader()
    var result := towards(state, degrees, others, terrain, board_size)
    var clear := clear_of(leader.get_footprint(), leader.position, result.degrees, passed_by(state, others))
    if clear != result.degrees:
        result.degrees = clear
        result.is_complete = false
        result.blocker = Vector2.INF
    return result


## The same for a turn that a drive follows: it may be over its friends then.
static func towards(state: SquadState, degrees: float, others: Array, terrain: TerrainMap, board_size: Vector2) -> Sweep:
    var leader := state.get_leader()
    return sweep(leader.get_footprint(), leader.position, degrees,
        [] if leader.get_footprint().is_round() else solids_for(state, others),
        TerrainRules.for_squad(state, terrain), board_size)
