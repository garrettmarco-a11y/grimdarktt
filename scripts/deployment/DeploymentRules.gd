extends RefCounted
class_name DeploymentRules
## Deployment rules as pure functions: scenario deployment validation and
## whether a squad may be placed at a point. Nothing here changes state.
##
## Rules (approved by the project lead):
##   - Players alternate placing one squad at a time, the scenario's first
##     deployer first; a player with nothing left to place is skipped. Every
##     squad must be placed before round 1 begins.
##   - A squad is placed with its leader at the chosen point and every model in
##     its formation slot around it (SquadModel.formation_offset). Every
##     model's whole base must lie inside the player's deployment zone (edges
##     included) and on the battlefield; bases may touch but never overlap any
##     other base or impassable terrain.
##   - Deployment zones lie on the battlefield and are free of terrain: no
##     footprint, line-of-sight or impassable geometry overlaps them.
##   - Before placing, the player may rotate the formation as a whole about its
##     centre in 15 degree steps (ROTATION_STEP_DEGREES). Rotation keeps every
##     model's position relative to the others. A rotation that takes models
##     out of the zone or onto terrain is allowed, but those models are flagged
##     (flagged_models) and the placement is refused until they are clear.
##     The squad's facing records the rotation. For a vehicle it is the way
##     it faces (VehicleRules); for other squads it is visual only.
##   - A vehicle starts facing the opponent's deployment zone: from the centre
##     of its own zone towards the centre of theirs, to the nearest rotation
##     step (default_vehicle_steps). Its player may rotate it as usual.

enum Result { OK, NOT_DEPLOYING, NOT_YOUR_SQUAD, OUTSIDE_ZONE, OFF_BOARD, OVERLAPS_MODEL, IMPASSABLE }


## One rotation step, in degrees.
const ROTATION_STEP_DEGREES := 15
## Rotation steps in a full turn.
const STEPS_PER_TURN := 360 / ROTATION_STEP_DEGREES


## `steps` rotation steps reduced to one turn: 0 to STEPS_PER_TURN - 1.
static func normalize_steps(steps: int) -> int:
    return posmod(steps, STEPS_PER_TURN)


## The rotation, in steps, that faces from the centre of `own_zone` towards
## the centre of `enemy_zone`, to the nearest step (ties round up); 0 if the
## centres coincide.
static func default_vehicle_steps(own_zone: Rect2, enemy_zone: Rect2) -> int:
    var towards := enemy_zone.get_center() - own_zone.get_center()
    if towards.is_zero_approx():
        return 0
    return normalize_steps(roundi(fposmod(rad_to_deg(towards.angle()), 360.0) / ROTATION_STEP_DEGREES))


## The facing, in degrees (0 to 345, clockwise on screen from +x), that
## `steps` rotation steps give.
static func facing_degrees(steps: int) -> int:
    return normalize_steps(steps) * ROTATION_STEP_DEGREES


## Where `squad`'s living models would stand: model -> position, keeping their
## formation. Unrotated, the leader stands at `anchor`. `rotation_steps` turns
## the whole formation about its centre (the mean of its living models'
## slots), clockwise on screen; a whole number of turns is exactly unrotated.
static func formation_positions(squad: SquadState, anchor: Vector2, rotation_steps := 0) -> Dictionary:
    var positions := {}
    var leader := squad.get_leader()
    var leader_slot := leader.get_formation_slot() if leader else Vector2.ZERO
    var models := squad.get_living_models()
    for model in models:
        positions[model] = model.get_formation_slot() - leader_slot
    var steps := normalize_steps(rotation_steps)
    if steps != 0 and not models.is_empty():
        var center := Vector2.ZERO
        for model in models:
            center += positions[model]
        center /= models.size()
        var angle := deg_to_rad(facing_degrees(steps))
        for model in models:
            positions[model] = center + (positions[model] - center).rotated(angle)
    for model in models:
        positions[model] += anchor
    return positions


## The living models of `squad` that could not stand where they would with its
## leader at `anchor` and `rotation_steps` (see formation_positions): model ->
## Result (OUTSIDE_ZONE, OFF_BOARD, OVERLAPS_MODEL or IMPASSABLE, the first that
## applies in that order). Empty when every model is clear. For highlighting.
static func flagged_models(squad: SquadState, anchor: Vector2, zone: Rect2, board_size: Vector2,
        terrain: TerrainMap, placed: Array, rotation_steps := 0) -> Dictionary:
    var flagged := {}
    var positions := formation_positions(squad, anchor, rotation_steps)
    for key in positions:
        var model: ModelState = key
        var at: Vector2 = positions[model]
        var radius := model.get_base_radius()
        if not base_in_zone(at, radius, zone):
            flagged[model] = Result.OUTSIDE_ZONE
        elif not ModelPlacement.base_on_board(at, radius, board_size):
            flagged[model] = Result.OFF_BOARD
        elif _overlaps_placed(squad, at, radius, placed):
            flagged[model] = Result.OVERLAPS_MODEL
        elif terrain and terrain.base_crosses_impassable(at, at, radius):
            flagged[model] = Result.IMPASSABLE
    return flagged


static func _overlaps_placed(squad: SquadState, at: Vector2, radius: float, placed: Array) -> bool:
    for other in placed:
        if other == squad:
            continue
        for model in other.get_living_models():
            if ModelPlacement.bases_overlap(at, radius, model.position, model.get_base_radius()):
                return true
    return false


## Whether `squad` may be placed with its leader at `anchor` (and its
## formation turned by `rotation_steps`) inside `zone`, on a battlefield of
## `board_size` with `terrain` (none if null), given the squads already
## `placed`.
static func check_placement(squad: SquadState, anchor: Vector2, zone: Rect2, board_size: Vector2,
        terrain: TerrainMap, placed: Array, rotation_steps := 0) -> Result:
    var positions := formation_positions(squad, anchor, rotation_steps)
    for model in positions:
        if not base_in_zone(positions[model], model.get_base_radius(), zone):
            return Result.OUTSIDE_ZONE
    for model in positions:
        if not ModelPlacement.base_on_board(positions[model], model.get_base_radius(), board_size):
            return Result.OFF_BOARD
    var models: Array = positions.keys()
    for i in models.size():
        var a: ModelState = models[i]
        for j in range(i + 1, models.size()):
            var b: ModelState = models[j]
            if ModelPlacement.bases_overlap(positions[a], a.get_base_radius(), positions[b], b.get_base_radius()):
                return Result.OVERLAPS_MODEL
        for other in placed:
            if other == squad:
                continue
            for model in other.get_living_models():
                if ModelPlacement.bases_overlap(positions[a], a.get_base_radius(), model.position, model.get_base_radius()):
                    return Result.OVERLAPS_MODEL
        if terrain and terrain.base_crosses_impassable(positions[a], positions[a], a.get_base_radius()):
            return Result.IMPASSABLE
    return Result.OK


## True if a base of `radius` at `center` lies wholly inside `zone` (edges
## included, within ModelPlacement.CONTACT_TOLERANCE).
static func base_in_zone(center: Vector2, radius: float, zone: Rect2) -> bool:
    var tolerance := ModelPlacement.CONTACT_TOLERANCE
    return center.x - radius >= zone.position.x - tolerance and center.x + radius <= zone.end.x + tolerance \
        and center.y - radius >= zone.position.y - tolerance and center.y + radius <= zone.end.y + tolerance


## Why `scenario`'s deployment cannot be used on a battlefield of `board_size`
## with `terrain` (none if null); empty when it is valid.
static func setup_errors(scenario: ScenarioData, board_size: Vector2, terrain: TerrainMap,
        forces: Array[ForceEntry] = scenario.forces) -> PackedStringArray:
    var errors := PackedStringArray()
    if forces.is_empty():
        return errors
    if scenario.first_deployer not in [TurnManager.PLAYER_ONE, TurnManager.PLAYER_TWO]:
        errors.append("the first deployer must be player 1 or 2, not %d" % scenario.first_deployer)
    var ids := {}
    for setup in scenario.squad_setups:
        if setup and setup.squad:
            ids[setup.squad.squad_id] = true
    for i in forces.size():
        var entry := forces[i]
        if entry == null or entry.squad == null:
            errors.append("force entry #%d has no squad" % i)
            continue
        if entry.player not in [TurnManager.PLAYER_ONE, TurnManager.PLAYER_TWO]:
            errors.append("force entry #%d (%s) belongs to no player (%d)" % [i, entry.squad_id, entry.player])
        if entry.squad_id == &"" or ids.has(entry.squad_id):
            errors.append("force entry #%d needs a unique squad id, not '%s'" % [i, entry.squad_id])
        ids[entry.squad_id] = true
    var board := Rect2(Vector2.ZERO, board_size)
    for player in [TurnManager.PLAYER_ONE, TurnManager.PLAYER_TWO]:
        var zone := scenario.zone_for(player)
        if not forces.any(func(e: ForceEntry) -> bool: return e != null and e.player == player):
            continue
        if zone.size.x <= 0.0 or zone.size.y <= 0.0 or not board.encloses(zone):
            errors.append("player %d's deployment zone %s is not a non-empty area on the battlefield" % [player, zone])
            continue
        if terrain:
            for placed in terrain.get_placed():
                for polygon in [placed.footprint, placed.los_blocker, placed.impassable_area]:
                    if polygon.size() >= 3 and TerrainGeometry.polygons_overlap(polygon, rect_polygon(zone)):
                        errors.append("player %d's deployment zone overlaps terrain '%s'" % [player, placed.piece.terrain_name])
                        break
    return errors


static func rect_polygon(rect: Rect2) -> PackedVector2Array:
    return PackedVector2Array([rect.position, Vector2(rect.end.x, rect.position.y), rect.end,
        Vector2(rect.position.x, rect.end.y)])
