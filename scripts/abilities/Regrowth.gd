extends RefCounted
class_name Regrowth
## Squads that grow lost models back (SquadData.regrows). As each round after the
## first opens, before anyone arrives and before the roll for who acts first, each
## such squad on the battlefield gets one back, with all its wounds:
##   - Not while it is Broken or inside a transport, nor once it is destroyed.
##   - The last in the squad's order returns first, so a lost leader returns last.
##   - It stands at the free place nearest the leader that is within
##     CohesionRules.MAX_GAP of a squad mate and, as after any move, more than
##     MovementRules.ENEMY_GAP from every enemy. Without one it doesn't return.

## How far from the leader, and how finely, places are tried.
const REACH := 8.0
const STEP := 0.5


## Grows a model back in each squad in `battle` that may. Returns whether there was
## room, by squad (SquadState -> bool).
static func run(battle: BattleState, terrain: TerrainMap, board_size: Vector2) -> Dictionary:
    var grown := {}
    for squad in battle.get_squads():
        var model := returning_model(squad)
        if model == null:
            continue
        var at := place_for(squad, model, battle.get_squads(), terrain, board_size)
        grown[squad] = at != Vector2.INF
        if grown[squad]:
            squad.regrow(model.model_id, at)
    return grown


## The model `squad` would grow back now, or null.
static func returning_model(squad: SquadState) -> ModelState:
    if not squad.data.regrows or squad.is_destroyed() or squad.transport != null \
            or squad.morale_status == SquadState.MoraleStatus.BROKEN:
        return null
    var found: ModelState = null
    for model in squad.get_models():
        if model.removed and (found == null or model.model_id > found.model_id):
            found = model
    return found


## Where `model` would return among `squads`, all those on the battlefield, or
## Vector2.INF without room.
static func place_for(squad: SquadState, model: ModelState, squads: Array, terrain: TerrainMap, board_size: Vector2) -> Vector2:
    var centre := squad.get_leader().position
    var best := Vector2.INF
    var steps := roundi(REACH / STEP)
    for x in range(-steps, steps + 1):
        for y in range(-steps, steps + 1):
            var at := centre + Vector2(x, y) * STEP
            if at.distance_to(centre) < best.distance_to(centre) and _is_free(squad, model, at, squads, terrain, board_size):
                best = at
    return best


static func _is_free(squad: SquadState, model: ModelState, at: Vector2, squads: Array, terrain: TerrainMap,
        board_size: Vector2) -> bool:
    var shape := model.get_footprint()
    var is_near := func(mate: ModelState) -> bool:
        return shape.gap(at, mate.get_footprint(), mate.position) <= CohesionRules.MAX_GAP
    if not shape.is_on_board(at, board_size) or not squad.get_living_models().any(is_near):
        return false
    var ground := TerrainRules.for_squad(squad, terrain)
    if ground and ground.is_impassable_for(shape, at, at) or MovementRules.near_enemy(squad, at, shape, squads):
        return false
    return not squads.any(func(other: SquadState) -> bool:
        return other.get_living_models().any(func(standing: ModelState) -> bool:
            return shape.overlaps(at, standing.get_footprint(), standing.position)))
