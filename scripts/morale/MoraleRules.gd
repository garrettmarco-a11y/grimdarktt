extends RefCounted
class_name MoraleRules
## Morale rules as pure functions: tests, the shared movement and hit modifiers,
## what a squad may still do this turn, and fall-back geometry. Dice come from
## an injected DiceRoller; nothing here changes game state.
##
## Rules (approved by the project lead):
##   - A morale test rolls 2D6 and passes on a total equal to or below the
##     squad's Leadership, -1 if the squad is below half its starting strength
##     (a faction rule may change that: below_half_modifier).
##     A model with a Leadership bonus (a sergeant) adds it while alive; the
##     bonus is lost when that model is removed (base_leadership). A commander
##     in reach adds its own (command_modifier).
##   - Shaken: movement allowance halved; -1 to hit, applied as a Quality
##     target one higher (no automatic hit on a 6, so 7+ cannot hit).
##   - A Broken squad, or one that regrouped or took a rally test this turn,
##     may not shoot or charge.
##   - Only a Steady squad that is not restricted this turn may declare a
##     charge: Shaken and Broken squads cannot, nor can one that regrouped or
##     took a rally test this turn.
##   - Fall-back moves the leader anchor its full normal Movement straight
##     towards the nearest battlefield edge; ties go west, east, north, south.
##     Crossing the edge takes the squad off the battlefield.

enum Edge { WEST, EAST, NORTH, SOUTH }

## Tolerance for distance comparisons, in board units.
const EPSILON := 0.001


static func roll_2d6(dice: DiceRoller) -> Array[int]:
    return [dice.roll_d6(), dice.roll_d6()]


## The squad's Leadership before the below-half modifier: its profile's, plus
## the largest Leadership bonus among its living models (a sergeant's +1). The
## bonus belongs to that model, so it is lost when the model is removed.
static func base_leadership(state: SquadState) -> int:
    var profile := state.get_leader_profile()
    var bonus := 0
    for model in state.get_living_models():
        bonus = maxi(bonus, model.get_leadership_bonus())
    return (profile.leadership if profile else 0) + bonus


static func effective_leadership(state: SquadState) -> int:
    return base_leadership(state) + below_half_modifier(state) + command_modifier(state)


## Added to Leadership now for having a model within reach of a model of one of
## the squad's commanders, base to base (FactionRules.commander_range). Once,
## however many reach it. It reaches neither into a transport nor out of one.
static func command_modifier(state: SquadState) -> int:
    if state.transport:
        return 0
    for commander in state.commanders:
        if commander.transport == null and commander.get_model_count() > 0 and state.get_model_count() > 0 \
                and ChargeRules.closest_edge_distance(commander, state) <= state.data.rules.commander_range + EPSILON:
            return state.data.rules.commander_leadership
    return 0


## Added to Leadership now for being below half strength: -1, or what the
## squad's faction rule says; 0 at half strength or more.
static func below_half_modifier(state: SquadState) -> int:
    if not state.is_below_half_strength():
        return 0
    return state.data.rules.below_half_leadership if state.data and state.data.rules else -1


static func passes(total: int, leadership: int) -> bool:
    return total <= leadership


## Multiplier applied to a squad's normal Movement for this turn's allowance.
static func movement_factor(state: SquadState) -> float:
    return 0.5 if state.morale_status == SquadState.MoraleStatus.SHAKEN else 1.0


## The D6 roll a model of `state` needs to hit: its Quality, one higher while
## Shaken. Used by both shooting and assault.
static func hit_target(state: SquadState) -> int:
    var quality := state.data.profile.quality if state.data and state.data.profile else 0
    return quality + (1 if state.morale_status == SquadState.MoraleStatus.SHAKEN else 0)


## Whether morale lets `state` declare a charge this turn: Steady, and not
## restricted from initiating attacks (regrouped or took a rally test).
## Shaken squads may still shoot and fight, but not charge.
static func may_charge(state: SquadState) -> bool:
    return state.morale_status == SquadState.MoraleStatus.STEADY and not state.morale_restricted_this_turn


## Whether morale lets `state` shoot or charge this turn.
static func may_attack(state: SquadState) -> bool:
    return state.morale_status != SquadState.MoraleStatus.BROKEN and not state.morale_restricted_this_turn


static func edge_distance(anchor: Vector2, board_size: Vector2, edge: Edge) -> float:
    match edge:
        Edge.WEST:
            return anchor.x
        Edge.EAST:
            return board_size.x - anchor.x
        Edge.NORTH:
            return anchor.y
    return board_size.y - anchor.y


## The battlefield edge nearest `anchor`; ties go west, east, north, south.
static func nearest_edge(anchor: Vector2, board_size: Vector2) -> Edge:
    var best := Edge.WEST
    for edge in [Edge.EAST, Edge.NORTH, Edge.SOUTH]:
        if edge_distance(anchor, board_size, edge) < edge_distance(anchor, board_size, best) - EPSILON:
            best = edge
    return best


static func edge_direction(edge: Edge) -> Vector2:
    match edge:
        Edge.WEST:
            return Vector2.LEFT
        Edge.EAST:
            return Vector2.RIGHT
        Edge.NORTH:
            return Vector2.UP
    return Vector2.DOWN


## Where the anchor ends after falling back `distance` towards the nearest
## edge. May lie beyond the battlefield.
static func fallback_destination(anchor: Vector2, board_size: Vector2, distance: float) -> Vector2:
    return anchor + edge_direction(nearest_edge(anchor, board_size)) * distance


## True if `point` lies beyond the battlefield (on the edge is still on it).
static func is_off_board(point: Vector2, board_size: Vector2) -> bool:
    return point.x < -EPSILON or point.y < -EPSILON \
        or point.x > board_size.x + EPSILON or point.y > board_size.y + EPSILON


static func edge_name(edge: Edge) -> String:
    return ["west", "east", "north", "south"][edge]
