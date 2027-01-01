extends RefCounted
class_name FormationRules
## The default formation for standard small-base squads, as a pure rule: five
## models wide, with as many ranks as needed (5 x N). Formation is a
## preferred arrangement, used to deploy a squad and to give each follower a
## slot to head for when it moves; it is not a rule of play. Cohesion
## (CohesionRules), which movement enforces, is what keeps a squad together.
##
## Each rank runs along the y axis, as every formation in the game does
## (unrotated; deployment may turn the whole formation, see DeploymentRules): the sergeant at the centre of the first rank,
## then alternately above and below it, 1.2 apart. Each further rank stands
## 1.2 behind the one before, in -x, in the same order. With bases of radius
## 0.5 that leaves 0.2 between neighbours, well inside cohesion.
## The fixed forces' small-base squads use exactly these offsets in their data
## (tests check it); squads on larger bases, such as the Support Squad, keep
## their own.

## Base radius of a standard small base.
const SMALL_BASE_RADIUS := 0.5
## Models per rank.
const RANK_WIDTH := 5
## Centre-to-centre spacing, within a rank and between ranks.
const SPACING := 1.2
## Order within a rank, in multiples of SPACING: centre, then alternately
## above and below.
const RANK_ORDER: Array[int] = [0, -1, 1, -2, 2]


## The formation offsets of a small-base squad of `count` models, the sergeant
## (the first) at (0, 0).
static func ranks_of_five(count: int) -> Array[Vector2]:
    var offsets: Array[Vector2] = []
    for i in count:
        offsets.append(slot(i, SPACING))
    return offsets


## The place of model number `index` (the leader is 0) in ranks of five,
## `spacing` apart.
static func slot(index: int, spacing: float) -> Vector2:
    return Vector2(-(index / RANK_WIDTH), RANK_ORDER[index % RANK_WIDTH]) * spacing


## Centre-to-centre spacing of models with bases of `base_radius`: the gap
## between small bases, whatever their size.
static func spacing_for(base_radius: float) -> float:
    return base_radius * 2.0 + SPACING - SMALL_BASE_RADIUS * 2.0


## The ground one model takes in a formation: its base, and the gap to the next.
static func room_for(shape: Footprint) -> float:
    var room := shape.size() + Vector2.ONE * (SPACING - SMALL_BASE_RADIUS * 2.0)
    return room.x * room.y


## True if every model of `squad` stands on a standard small base.
static func is_small_base(squad: SquadData) -> bool:
    return not squad.models.is_empty() and squad.models.all(func(m: SquadModel) -> bool:
        return is_equal_approx(m.base_radius, SMALL_BASE_RADIUS))
