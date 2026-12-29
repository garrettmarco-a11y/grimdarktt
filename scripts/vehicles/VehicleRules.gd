extends RefCounted
class_name VehicleRules
## Vehicle rules as pure functions: facing, turning, armor zones, firing arc
## and what system damage takes away. Nothing here changes state. Every
## function gives an ordinary squad the ordinary answer.
##
## Rules (approved by the project lead):
##   - A vehicle moves only straight ahead. To go anywhere it first turns to
##     face that way, paying its VehicleProfile's rate for the angle turned.
##     Difficult terrain never makes a turn dearer. It may also turn on the
##     spot.
##   - An Agile vehicle (VehicleProfile.is_agile) turns for nothing and moves in
##     any direction, keeping its facing. It turns to face its target when it
##     charges or consolidates.
##   - Charges and consolidation moves pay for the turn out of their own
##     distance. If that is not enough to finish the turn, it turns as far as it
##     can and stays where it is.
##   - An attack comes from the zone (front or rear) in which the attacking
##     model's centre stands; exactly on the boundary is front.
##   - It cannot shoot at models whose centre is in its blind arc.
##   - It may leave an engagement by moving in the Movement phase, but then may
##     not shoot or charge that round, unless it has Breakaway
##     (VehicleProfile.has_breakaway). Enemy models still block its way.
##   - Repair: instead of moving in its Movement activation it may repair one
##     system's major damage. It always works. It may not move, turn or charge
##     that round, but may shoot.
##   - With catastrophic leg damage it may still turn (at half its Movement) and
##     repair, but may not move, charge or consolidate.
##   - It never tests morale.

enum Zone { FRONT, REAR }

## Tolerance for angles, in degrees: absorbs rounding, so that the exact
## boundary between zones is front.
const ANGLE_EPSILON := 0.001
const LEG_DAMAGE_FACTOR := 0.5


## A turn paid for out of a limited distance.
class Turn:
    extends RefCounted
    var facing := 0.0
    var cost := 0.0
    ## False if there was not enough distance to finish the turn.
    var complete := true


# --- Facing and turning ---

## The facing, in degrees, that looks from `from` to `to`.
static func facing_towards(from: Vector2, to: Vector2) -> float:
    return fposmod(rad_to_deg((to - from).angle()), 360.0)


## Degrees from `from` to `to` the shorter way: -180 to 180, clockwise on
## screen positive.
static func angle_between(from: float, to: float) -> float:
    return wrapf(to - from, -180.0, 180.0)


## True if `state` is an Agile vehicle.
static func is_agile(state: SquadState) -> bool:
    return state.is_vehicle() and state.data.vehicle.is_agile


## Movement that turning by `degrees` costs `state` (0 for an ordinary squad
## and an Agile vehicle).
static func turn_cost(state: SquadState, degrees: float) -> float:
    return absf(degrees) / state.data.vehicle.degrees_per_unit if state.is_vehicle() and not is_agile(state) else 0.0


## Movement `state` spends turning before it can go straight to `point`.
static func turn_cost_to(state: SquadState, point: Vector2) -> float:
    if not state.is_vehicle() or point.is_equal_approx(state.board_position):
        return 0.0
    return turn_cost(state, angle_between(state.facing_degrees, facing_towards(state.board_position, point)))


## No turn: vehicle `state` keeps its facing.
static func no_turn(state: SquadState) -> Turn:
    var turn := Turn.new()
    turn.facing = state.facing_degrees
    turn.complete = true
    return turn


## The turn of vehicle `state` towards `point`, paid for out of `distance`.
static func turn_towards(state: SquadState, point: Vector2, distance: float) -> Turn:
    var turn := Turn.new()
    turn.facing = state.facing_degrees
    if point.is_equal_approx(state.board_position):
        return turn
    var wanted := facing_towards(state.board_position, point)
    var angle := angle_between(state.facing_degrees, wanted)
    turn.cost = turn_cost(state, angle)
    turn.facing = wanted
    if turn.cost > distance:
        turn.complete = false
        turn.facing = fposmod(state.facing_degrees + angle * distance / turn.cost, 360.0)
        turn.cost = distance
    return turn


# --- Armor zones and firing arc ---

## The zone of `state` that an attack from `point` strikes.
static func zone_facing(state: SquadState, point: Vector2) -> Zone:
    return Zone.REAR if _is_behind(state, point, state.data.vehicle.rear_arc_degrees) else Zone.FRONT


## True if `state` is a vehicle that cannot shoot at `point`.
static func is_in_blind_arc(state: SquadState, point: Vector2) -> bool:
    return state.is_vehicle() and _is_behind(state, point, state.data.vehicle.blind_arc_degrees)


## The armor save of vehicle `state` against an attack on `zone`, its plating
## damage included (0: no save). A save made worse than 6+ needs cover to count.
static func armor_save(state: SquadState, zone: Zone) -> int:
    var save := state.data.profile.armor_save
    if zone == Zone.REAR and state.data.vehicle.rear_armor_save >= 0:
        save = state.data.vehicle.rear_armor_save
    if save <= 0:
        return 0
    match state.systems.severity_of(VehicleSystems.System.PLATING):
        VehicleSystems.Severity.NONE:
            return save
        VehicleSystems.Severity.CATASTROPHIC:
            return save + 2
    return save + 1


static func toughness(state: SquadState, zone: Zone) -> int:
    if zone == Zone.REAR and state.data.vehicle.rear_toughness >= 0:
        return state.data.vehicle.rear_toughness
    return state.data.profile.toughness


## True if `point` lies strictly inside the arc of `width` degrees centred
## directly behind vehicle `state`.
static func _is_behind(state: SquadState, point: Vector2, width: float) -> bool:
    if point.is_equal_approx(state.board_position):
        return false
    var from_front := absf(angle_between(state.facing_degrees, facing_towards(state.board_position, point)))
    return from_front > 180.0 - width / 2.0 + ANGLE_EPSILON


# --- What damage and earlier orders leave it able to do ---

## True if catastrophic leg damage keeps `state` from moving.
static func is_immobile(state: SquadState) -> bool:
    return state.is_vehicle() \
        and state.systems.severity_of(VehicleSystems.System.LEGS) == VehicleSystems.Severity.CATASTROPHIC


## Multiplies `state`'s Movement and its charge distance.
static func movement_factor(state: SquadState) -> float:
    return LEG_DAMAGE_FACTOR if state.is_vehicle() and state.systems.is_damaged(VehicleSystems.System.LEGS) else 1.0


## Added to `state`'s hit target.
static func hit_modifier(state: SquadState) -> int:
    if not state.is_vehicle():
        return 0
    return 1 if state.systems.severity_of(VehicleSystems.System.WEAPONS) \
        in [VehicleSystems.Severity.MINOR, VehicleSystems.Severity.MAJOR] else 0


## Whether `state` could repair something, given that it has not acted yet in
## its Movement activation.
static func may_repair(state: SquadState) -> bool:
    return state != null and state.is_vehicle() and not state.movement_complete and state.movement_used == 0.0 \
        and not state.turned_this_turn \
        and not state.systems.repairable().is_empty()
