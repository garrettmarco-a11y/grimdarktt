extends RefCounted
class_name TransportRules
## Transport rules as pure functions: who fits, who may get in or out, and where
## a squad that gets out stands. Nothing here changes state.
##
## Rules (approved by the project lead):
##   - A transport (VehicleProfile.capacity) carries one friendly squad, on foot,
##     that takes no more places than it has. A model takes one place, or two on
##     a base larger than the standard one.
##   - A squad gets in at the end of its own move, if every model is within
##     REACH of the transport, edge to edge. Not while it is Broken, not while an
##     enemy touches the transport, and not in a round in which it got out of one.
##     Getting in ends its activation.
##   - It gets out in its own Movement activation; staying inside uses that up.
##     Every model is placed within REACH of the transport, edge to edge, in
##     cohesion, more than MovementRules.ENEMY_GAP from every enemy, on the
##     battlefield and clear of other bases and impassable terrain. If they do
##     not all fit, it stays inside. Not in a round in which it got in.
##   - If the transport has not moved this round (turning and repairing count),
##     the squad then acts normally. Otherwise it may shoot, but neither move
##     further nor charge.
##   - A squad inside cannot be shot at or charged and does not count for
##     objectives: it is not on the battlefield (BattleState). It cannot shoot
##     either, unless the transport is Open Top (VehicleProfile.is_open_top): then
##     the whole squad may, measured and seen from the transport, in any
##     direction, but not in a round in which the transport is or was in close
##     combat.
##   - When the transport is destroyed, each model inside rolls a D6; for each
##     LOST_ON or more one model is lost. In a catastrophic destruction all are.
##     The survivors are placed as if getting out; a model with no room is lost.
##     They cannot shoot or charge for the rest of the round, and the losses
##     count for the next Morale test. The wreck's own blast does not hit them.

enum Result { OK, NOT_NOW, NOT_A_TRANSPORT, OCCUPIED, TOO_BIG, TOO_FAR, BROKEN, TRANSPORT_ENGAGED, SAME_ROUND, NO_ROOM, NEVER_RIDES }

## Furthest a model may be from the transport to get in, or after getting out.
const REACH := 3.0
const LOST_ON := 4
const EPSILON := 0.001
## Distance between the places tried for a model that gets out.
const GRID := 0.25
## Directions tried, one after another, for a squad that does not fit where asked.
const DIRECTIONS := 12


## Where the models of a squad would stand if it got out.
class Exit:
    extends RefCounted
    ## model_id -> position, for every model there is room for.
    var positions := {}
    var is_complete := false


static func is_transport(state: SquadState) -> bool:
    return state != null and state.is_vehicle() and state.data.vehicle.capacity > 0


## The places `squad` takes up inside.
static func places_for(squad: SquadState) -> int:
    return places_of(squad.get_living_models().map(func(model: ModelState) -> SquadModel: return model.definition))


## The places `models` (SquadModels) take up: one each, or two on a larger base.
static func places_of(models: Array) -> int:
    var places := 0
    for model: SquadModel in models:
        places += 1 if model == null or model.base_radius <= SquadModel.DEFAULT_BASE_RADIUS + EPSILON else 2
    return places


## Whether `transport` could carry `squad`, wherever they are.
static func check_fit(squad: SquadState, transport: SquadState) -> Result:
    if not is_transport(transport) or squad == null or squad.is_vehicle() or squad.is_destroyed() \
            or squad.get_player() != transport.get_player():
        return Result.NOT_A_TRANSPORT
    if squad.data.never_rides:
        return Result.NEVER_RIDES
    if transport.passengers:
        return Result.OCCUPIED
    return Result.OK if places_for(squad) <= transport.data.vehicle.capacity else Result.TOO_BIG


## Whether `squad`, activated in the Movement phase, may get into `transport` where
## they stand. `squads` are those on the battlefield.
static func check_getting_in(squad: SquadState, transport: SquadState, squads: Array) -> Result:
    var fit := check_fit(squad, transport)
    if fit != Result.OK:
        return fit
    if squad.transport or squad.exit != SquadState.Exit.NONE:
        return Result.SAME_ROUND
    if squad.morale_status == SquadState.MoraleStatus.BROKEN:
        return Result.BROKEN
    if ChargeRules.in_enemy_contact(transport, squads):
        return Result.TRANSPORT_ENGAGED
    var base := transport.get_leader()
    for model in squad.get_living_models():
        if ModelPlacement.model_gap(model, base) \
                > REACH + EPSILON:
            return Result.TOO_FAR
    return Result.OK


## True if `transport` has moved, turned or repaired itself this round.
static func has_moved(transport: SquadState) -> bool:
    return transport.movement_used > 0.0 or transport.turned_this_turn or transport.repaired_this_turn \
        or transport.left_combat_this_turn or transport.broke_away_this_turn


## True if the squad inside `squad`'s transport may shoot from it, as far as the
## transport is concerned.
static func can_shoot_from_inside(squad: SquadState, squads: Array) -> bool:
    return squad.transport != null and squad.transport.data.vehicle.is_open_top \
        and not squad.transport.left_combat_this_turn and not ChargeRules.in_enemy_contact(squad.transport, squads)


## Where `squad` would stand if it got out of `transport` as near to `towards` as
## there is room, its leader first. If there is not room for all of it there, the
## other sides of the transport are tried; if nowhere, `is_complete` is false and
## the positions are those of the place with room for the most models. `squads`
## are those on the battlefield.
static func plan_exit(squad: SquadState, transport: SquadState, towards: Vector2, squads: Array,
        board_size: Vector2, terrain: TerrainMap) -> Exit:
    return plan_exit_among(squad, transport, towards, free_places(squad, transport, squads, board_size, terrain))


## plan_exit with `places` from free_places, which stay the same until something
## on the battlefield moves.
static func plan_exit_among(squad: SquadState, transport: SquadState, towards: Vector2, places: Dictionary) -> Exit:
    var best := _fill(squad, towards, places)
    if best.is_complete:
        return best
    var centre := transport.board_position
    var shape := transport.get_leader_or_last().get_footprint()
    var first := (towards - centre).angle()
    for i in range(1, DIRECTIONS):
        # Nearest directions first: a little to one side, then to the other.
        var turned := TAU / DIRECTIONS * ceilf(i / 2.0) * (1.0 if i % 2 == 1 else -1.0)
        var reach := shape.edge_towards(first + turned) + REACH / 2.0
        var tried := _fill(squad, centre + Vector2.from_angle(first + turned) * reach, places)
        if tried.positions.size() > best.positions.size():
            best = tried
        if best.is_complete:
            break
    return best


## Every place on a fine grid where a model of `squad` could stand on getting out
## of `transport`, the rest of the squad aside: base radius -> positions.
static func free_places(squad: SquadState, transport: SquadState, squads: Array, board_size: Vector2,
        terrain: TerrainMap) -> Dictionary:
    var places := {}
    var ground := TerrainRules.for_squad(squad, terrain)
    var centre := transport.board_position
    var hull := transport.get_leader_or_last().get_footprint()
    for model in squad.get_living_models():
        var radius := model.get_base_radius()
        if places.has(radius):
            continue
        var furthest := hull.reach() + radius + REACH
        # What may be in the way: centre, shape, and the distance to keep from it.
        var bases := []
        for other: SquadState in squads:
            if other == squad or other == transport:
                continue
            var gap := MovementRules.ENEMY_GAP + 2.0 * EPSILON if other.get_player() != squad.get_player() else 0.0
            for standing in other.get_living_models():
                var shape := standing.get_footprint()
                var keep := radius + gap
                if standing.position.distance_to(centre) < furthest + shape.reach() + keep:
                    bases.append([standing.position, shape, keep])
        var free := PackedVector2Array()
        var steps := ceili(furthest / GRID)
        for x in range(-steps, steps + 1):
            for y in range(-steps, steps + 1):
                var at := centre + Vector2(x, y) * GRID
                var distance := hull.gap_to_point(centre, at)
                if distance < radius or distance > radius + REACH or not ModelPlacement.base_on_board(at, radius, board_size):
                    continue
                if bases.any(func(base: Array) -> bool: return base[1].gap_to_point(base[0], at) < base[2]):
                    continue
                if ground == null or not ground.base_crosses_impassable(at, at, radius):
                    free.append(at)
        places[radius] = free
    return places


## Places the models one by one, each as near to `towards` as it can stand clear
## of and linked to (CohesionRules) those before it.
static func _fill(squad: SquadState, towards: Vector2, places: Dictionary) -> Exit:
    var exit := Exit.new()
    var placed: Array[Vector3] = []
    var models := squad.get_living_models()
    for model in models:
        var radius := model.get_base_radius()
        var best := Vector2.INF
        var nearest := INF
        for at: Vector2 in places[radius]:
            var distance := at.distance_squared_to(towards)
            if distance >= nearest:
                continue
            var is_clear := true
            var is_linked := placed.is_empty()
            for base in placed:
                var gap := at.distance_to(Vector2(base.x, base.y)) - radius - base.z
                if gap < 0.0:
                    is_clear = false
                    break
                is_linked = is_linked or gap <= CohesionRules.MAX_GAP
            if is_clear and is_linked:
                best = at
                nearest = distance
        if best == Vector2.INF:
            continue
        exit.positions[model.model_id] = best
        placed.append(Vector3(best.x, best.y, radius))
    exit.is_complete = exit.positions.size() == models.size() and not models.is_empty()
    return exit
