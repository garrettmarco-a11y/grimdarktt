extends RefCounted
class_name TerrainRules
## Terrain combat rules as pure functions: model and squad cover, the squad's
## majority armour save, and the cover modifiers.
##
## Rules (approved by the project lead):
##   - Cover protects from shooting only, never in close combat.
##   - A model has cover from a shot if it stands in a footprint that gives it,
##     or if the shot crosses, on its way to the model, a piece that covers what
##     is behind it (TerrainPiece.covers_behind). The best such cover counts;
##     covers never add up (TerrainMap.cover_from).
##   - The shot is traced from the centre of the shooting squad's leader to the
##     centre of each target model. A piece the leader stands in, or whose edge
##     is within SHOOT_OVER of its base, covers nobody behind it.
##   - Footprints never overlap; on a boundary shared by touching footprints
##     the less protective cover applies (TerrainMap.cover_at).
##   - A vehicle never has better than LIGHT cover.
##   - A vehicle may not enter a piece that bars vehicles (ruins) unless it is a
##     Ruin Walker (for_squad).
##   - A squad's cover is the category holding most of its living models; ties
##     go to the less protective category (NONE < LIGHT < HEAVY).
##   - A squad's armour save is the most common among its living models; ties go
##     to the worse save (higher target number; 0, no save, is worst). For a
##     vehicle this is its front save; the save each attack really meets is
##     decided by the zone it strikes (VehicleRules).
##   - LIGHT and HEAVY cover give +1 to armour saves; HEAVY also gives -1 to
##     enemy hit rolls. Both are always recalculated from current positions.


## How near its leader's base a piece may be for a squad to fire over it.
const SHOOT_OVER := 1.0


## `terrain` as `state` meets it when it moves or is placed: a vehicle that is no
## Ruin Walker finds pieces that bar vehicles impassable, and one that hovers finds
## no difficult ground where it can.
static func for_squad(state: SquadState, terrain: TerrainMap) -> TerrainMap:
    if terrain == null or state == null or not state.is_vehicle():
        return terrain
    return terrain.vehicle_view(not state.data.vehicle.is_ruin_walker, state.data.vehicle.hovers)


## The cover the footprint `model` stands in gives it, whoever shoots.
static func model_cover(state: SquadState, model: ModelState, terrain: TerrainMap) -> TerrainPiece.Cover:
    if terrain == null:
        return TerrainPiece.Cover.NONE
    return terrain.cover_at(state.get_model_position(model))


## Living models per cover category: [none, light, heavy].
static func cover_counts(state: SquadState, terrain: TerrainMap) -> Array[int]:
    var counts: Array[int] = [0, 0, 0]
    for model in state.get_living_models():
        counts[model_cover(state, model, terrain)] += 1
    return counts


## The cover `state` has from every side: that of the ground it stands in.
static func squad_cover(state: SquadState, terrain: TerrainMap) -> TerrainPiece.Cover:
    return _majority_cover(state, cover_counts(state, terrain))


## The cover `target` has from a shot by `firing`, from where both stand now. A
## targeting link ignores light cover (SquadData.ignores_light_cover).
static func shot_cover(target: SquadState, firing: SquadState, terrain: TerrainMap) -> TerrainPiece.Cover:
    var cover := _cover_from(target, firing, terrain)
    var ignored := firing != null and firing.data != null and firing.data.ignores_light_cover
    return TerrainPiece.Cover.NONE if ignored and cover == TerrainPiece.Cover.LIGHT else cover


static func _cover_from(target: SquadState, firing: SquadState, terrain: TerrainMap) -> TerrainPiece.Cover:
    var leader := firing.get_leader() if firing else null
    if terrain == null or leader == null:
        return squad_cover(target, terrain)
    var counts: Array[int] = [0, 0, 0]
    for model in target.get_living_models():
        counts[terrain.cover_from(leader.position, model.position, leader.get_footprint(), SHOOT_OVER)] += 1
    return _majority_cover(target, counts)


## The category with most models, ties to the less protective; at most LIGHT for
## a vehicle.
static func _majority_cover(state: SquadState, counts: Array[int]) -> TerrainPiece.Cover:
    var best := TerrainPiece.Cover.NONE
    for cover in [TerrainPiece.Cover.LIGHT, TerrainPiece.Cover.HEAVY]:
        if counts[cover] > counts[best]:
            best = cover
    if state.is_vehicle() and best == TerrainPiece.Cover.HEAVY:
        return TerrainPiece.Cover.LIGHT
    return best


static func model_armor_save(state: SquadState, model: ModelState) -> int:
    if state.is_vehicle():
        return VehicleRules.armor_save(state, VehicleRules.Zone.FRONT)
    var override := model.definition.armor_save_override if model.definition else -1
    if override >= 0:
        return state.adapted_save(override)
    return state.adapted_save(state.data.profile.armor_save if state.data and state.data.profile else 0)


## The squad's armour save: the most common among living models, ties to the
## worse save. A squad without living models falls back to its profile.
static func majority_armor_save(state: SquadState) -> int:
    var counts := {}
    for model in state.get_living_models():
        var save := model_armor_save(state, model)
        counts[save] = counts.get(save, 0) + 1
    if counts.is_empty():
        return state.data.profile.armor_save if state.data and state.data.profile else 0
    var best: int = counts.keys()[0]
    for save in counts:
        if counts[save] > counts[best] or (counts[save] == counts[best] and _save_rank(save) > _save_rank(best)):
            best = save
    return best


## Added to the attacker's hit target.
static func cover_hit_modifier(cover: TerrainPiece.Cover) -> int:
    return 1 if cover == TerrainPiece.Cover.HEAVY else 0


## Subtracted from the defender's save target.
static func cover_save_bonus(cover: TerrainPiece.Cover) -> int:
    return 1 if cover != TerrainPiece.Cover.NONE else 0


## Larger is worse; no save (0) ranks worst.
static func _save_rank(save: int) -> int:
    return 7 if save <= 0 else save
