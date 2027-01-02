extends RefCounted
class_name ChargeRules
## Charge rules as pure functions: who may charge, declaration checks, the
## charge distance, each model's fixed target model, and success. Nothing here
## changes state or rolls dice.
##
## Rules (approved by the project lead):
##   - Only a squad that MoraleRules.may_charge allows (Steady, not
##     restricted), that is not committed to an engagement this round and not
##     in base contact with an enemy now, may declare a charge.
##   - It declares exactly one enemy squad as its target, before rolling.
##   - A declaration is refused, without spending the activation, unless some
##     living charging model is within the maximum possible charge (M + 6) of
##     some living target model, edge to edge in a straight line.
##   - Charge distance is the squad's Movement plus one D6, plus 1 with a war
##     drum (SquadData.charge_bonus) and 1 more against a squad it shot with an
##     Assault weapon this round, and 3 with All-Out Charge ready, rolled once per
##     squad, less what Snares take off: the most each model may move, independent of (and not consuming) its Movement-phase allowance. Difficult terrain doubles.
##   - Each model heads for the living target model nearest it (edge to edge)
##     when the charge begins, fixed for the charge; ties go to the lower
##     model_id.
##   - A vehicle (VehicleRules) may not charge with catastrophic leg damage, or
##     in a round in which it repaired itself or moved out of an engagement. Leg
##     damage halves its charge distance. It pays for turning towards the
##     target model out of that distance, so a target it could not reach after
##     the turn, even with a 6, is out of range.
##   - A squad in which any model fired a Heavy weapon, or double shots with a
##     Rifle, this round may not charge. A vehicle may. Nor may one that made a
##     forced march, or moved after shooting (Hit and Run).
##   - A unit that is slow to start (a campaign's scar) may not charge before
##     SquadData.first_charge_round.
##   - The charge succeeds if at least one charging model ends in base contact
##     with a model of the target squad. Charging models may never come into
##     base contact with any other enemy squad.

enum Result { OK, NO_SQUAD, NO_TARGET, WRONG_PHASE, NOT_ACTIVATED, OWN_SQUAD, MORALE_RESTRICTED, ALREADY_ENGAGED,
    TARGET_UNAVAILABLE, OUT_OF_RANGE, IMMOBILE, REPAIRED, LEFT_COMBAT,
    FIRED_HEAVY, LEFT_TRANSPORT, FIRED_DOUBLE, MARCHED, HAS_RUN, SLOW_TO_START }

## Highest possible charge roll.
const MAX_ROLL := 6


## True if `squad` is currently in base contact with any enemy among `squads`
## (an ongoing engagement).
static func in_enemy_contact(squad: SquadState, squads: Array) -> bool:
    for other in squads:
        if EngagementRules.squads_in_contact(squad, other):
            return true
    return false


## Why a vehicle may not charge at all this round, or OK (always, for any other
## squad).
static func vehicle_restriction(squad: SquadState) -> Result:
    if VehicleRules.is_immobile(squad):
        return Result.IMMOBILE
    if squad.repaired_this_turn:
        return Result.REPAIRED
    return Result.LEFT_COMBAT if squad.left_combat_this_turn else Result.OK


## True if `squad` may not charge this round because it fired a Heavy weapon.
## Vehicles are exempt.
static func is_held_by_heavy_fire(squad: SquadState) -> bool:
    return squad.fired_heavy_this_turn and not squad.is_vehicle()


## The same because it fired double shots with a Rifle. Vehicles are exempt.
static func is_held_by_double_fire(squad: SquadState) -> bool:
    return squad.fired_double_this_turn and not squad.is_vehicle()


## True if `squad` may not charge this round because it got out of a transport that
## had moved, or that was destroyed, or because it is inside one.
static func is_held_by_transport(squad: SquadState) -> bool:
    return squad.transport != null or squad.exit in [SquadState.Exit.LATE, SquadState.Exit.WRECKED]


## Whether `squad` may declare any charge this phase: morale allows it, it is
## not already engaged this round or in contact now, and an enemy squad exists.
static func can_declare_any(squad: SquadState, squads: Array, tracker: EngagementTracker) -> bool:
    if squad == null or squad.get_leader() == null or not MoraleRules.may_charge(squad) \
            or is_held_by_heavy_fire(squad) or is_held_by_double_fire(squad) or is_held_by_transport(squad) \
            or squad.marched > 0 or squad.has_run or squad.is_slow_now or vehicle_restriction(squad) != Result.OK:
        return false
    if tracker and tracker.is_committed(squad.squad_id):
        return false
    if in_enemy_contact(squad, squads):
        return false
    for other in squads:
        if other.get_player() != squad.get_player() and other.get_model_count() > 0:
            return true
    return false


## Checks a declaration of `charger` against `target`. Changes nothing.
static func validate(charger: SquadState, target: SquadState, phase: TurnManager.Phase, charger_is_activated: bool,
        squads: Array, tracker: EngagementTracker) -> Result:
    if charger == null:
        return Result.NO_SQUAD
    if target == null:
        return Result.NO_TARGET
    if phase != TurnManager.Phase.CHARGE:
        return Result.WRONG_PHASE
    if not charger_is_activated:
        return Result.NOT_ACTIVATED
    if target.get_player() == charger.get_player():
        return Result.OWN_SQUAD
    if not MoraleRules.may_charge(charger):
        return Result.MORALE_RESTRICTED
    if is_held_by_heavy_fire(charger):
        return Result.FIRED_HEAVY
    if is_held_by_double_fire(charger):
        return Result.FIRED_DOUBLE
    if is_held_by_transport(charger):
        return Result.LEFT_TRANSPORT
    if charger.marched > 0:
        return Result.MARCHED
    if charger.has_run:
        return Result.HAS_RUN
    if charger.is_slow_now:
        return Result.SLOW_TO_START
    if vehicle_restriction(charger) != Result.OK:
        return vehicle_restriction(charger)
    if (tracker and tracker.is_committed(charger.squad_id)) or in_enemy_contact(charger, squads):
        return Result.ALREADY_ENGAGED
    var engagement := tracker.engagement_of(target.squad_id) if tracker else null
    if target.get_model_count() == 0 or (engagement and engagement.resolved):
        return Result.TARGET_UNAVAILABLE
    if gap_once_turned(charger, target) + turn_cost_towards(charger, target) > max_charge_distance(charger, target) + MovementRules.EPSILON:
        return Result.OUT_OF_RANGE
    return Result.OK


## Enemy squads `charger` could legally declare a charge against now: exactly
## those validate() accepts (as the activated squad in the Charge phase).
static func valid_targets(charger: SquadState, squads: Array, tracker: EngagementTracker) -> Array[SquadState]:
    var targets: Array[SquadState] = []
    for other in squads:
        if other.get_player() != charger.get_player() \
                and validate(charger, other, TurnManager.Phase.CHARGE, true, squads, tracker) == Result.OK:
            targets.append(other)
    return targets


## What vehicle `charger` pays to turn towards the model of `target` it would
## head for (0 for any other squad).
static func turn_cost_towards(charger: SquadState, target: SquadState) -> float:
    if not charger.is_vehicle():
        return 0.0
    return VehicleRules.turn_cost_to(charger, nearest_target_model(charger.get_leader(), target).position)


## Most a charge by `squad` at `target` could ever reach: Movement + 6, and its
## bonuses. Without a target, no Assault bonus is counted.
static func max_charge_distance(squad: SquadState, target: SquadState = null) -> float:
    return charge_distance(squad, MAX_ROLL, target)


## Distance each model may move for a charge at `target` with `roll` on the D6.
static func charge_distance(squad: SquadState, roll: int, target: SquadState = null) -> float:
    return maxf((MovementRules.allowance_for(squad.data) + roll + squad.data.charge_bonus + assault_bonus(squad, target) \
        + (Tactics.ALL_OUT_BONUS if squad.readied == Tactics.Card.ALL_OUT_CHARGE else 0)) \
        * VehicleRules.movement_factor(squad) - squad.snared, 0.0)


## What `squad` adds to its charge roll against `target`: 1 if it shot it with an
## Assault weapon this round.
static func assault_bonus(squad: SquadState, target: SquadState) -> int:
    return 1 if target and target.squad_id in squad.assaulted_this_turn else 0


## Smallest straight-line edge-to-edge distance between any living model of
## `a` and any living model of `b` (INF if either has none).
static func closest_edge_distance(a: SquadState, b: SquadState) -> float:
    var best := INF
    for ma in a.get_living_models():
        for mb in b.get_living_models():
            best = minf(best, _edge_distance(ma, mb))
    return best


## closest_edge_distance once `a`, if it has a hull, has turned towards the model
## of `b` it would head for: its front reaches further than its sides.
static func gap_once_turned(a: SquadState, b: SquadState) -> float:
    var leader := a.get_leader()
    if leader == null or leader.get_footprint().is_round() or b.get_leader() == null:
        return closest_edge_distance(a, b)
    var shape := leader.get_footprint_facing(VehicleRules.facing_towards(leader.position, nearest_target_model(leader, b).position))
    var best := INF
    for model in b.get_living_models():
        best = minf(best, shape.gap(leader.position, model.get_footprint(), model.position))
    return best


## The living model of `target` nearest `model`, edge to edge; ties go to the
## lower model_id. Null if the target has none.
static func nearest_target_model(model: ModelState, target: SquadState) -> ModelState:
    var best: ModelState = null
    var best_distance := INF
    for candidate in target.get_living_models():
        var d := _edge_distance(model, candidate)
        if d < best_distance:
            best = candidate
            best_distance = d
    return best


## True if some living model of `charger` is in base contact with a living
## model of `target`.
static func succeeded(charger: SquadState, target: SquadState) -> bool:
    return EngagementRules.squads_in_contact(charger, target)


static func _edge_distance(a: ModelState, b: ModelState) -> float:
    return ModelPlacement.model_gap(a, b)
