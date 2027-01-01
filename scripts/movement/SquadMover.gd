extends RefCounted
class_name SquadMover
## Resolves how a squad's models actually move: the leader goes to its
## destination and every follower heads for its formation slot, all advancing
## together in small steps so no model ever enters impassable terrain, or
## overlaps or passes through another, except that it may pass through (never
## end on) a friendly model of another squad. Pure: it reads states and returns a plan;
## SquadState.apply_model_moves applies it.
##
## Rules (approved by the project lead):
##   - Models move simultaneously in steps of at most STEP. Within a step they
##     are taken in a fixed order: front to back along the squad's direction
##     of travel (projection of the current position onto that direction,
##     compared exactly), ties broken by model_id. Each is checked against
##     every other living base where it stands at that moment, own squad
##     included: a model that has not moved yet this step is an obstacle where
##     it stands, so no model moves into space on the assumption that its
##     occupant will move later. Paths are swept continuously, not just checked
##     at their ends. The result therefore depends only on positions, ids and
##     the order, never on the order models happen to be stored in.
##   - Friendly models of other squads on foot, in every procedure: a model may
##     pass through them, but may not end its move overlapping one. The move is
##     first worked out as if they were not there. If a model then ends on some
##     of them, those are put in its way (only its own, and only those) and the
##     whole move is worked out again, until no model ends on one. So such a
##     model stops at them or slides round them, as at any other base, while
##     still passing through the friendly models it can clear. "Every other
##     living base" above therefore means enemies, the model's own squad and
##     the friendly models in its way. Friendly vehicles block like enemies.
##     In a voluntary move a follower whose slot such a model occupies heads
##     for free ground near it instead (_clear_slots).
##   - A vehicle with Hover passes over everyone in the same way, enemies
##     included (MovementRules.may_pass). In a charge its target still stops it,
##     and in consolidation every enemy does.
##   - Each model pays for the path it actually travels, from its own
##     remaining allowance (difficult terrain doubled along its centre path,
##     unless `pay_terrain` is false, as for fall-back).
##   - A blocked model advances to exact computed contact (not into the
##     ModelPlacement.CONTACT_TOLERANCE band, which only absorbs float32
##     rounding). A follower then tries one slide along the obstacle for that
##     step; if that is blocked too it stops where it is. There is no
##     pathfinding and no model is ever teleported.
##   - Congestion (voluntary moves only, plan_move): followers are matched to
##     the formation's slots by least total squared distance (assign_slots).
##     A model whose straight step and slide are both blocked may take a
##     detour step that brings it strictly closer (_detour); the leader only
##     round its own squad-mates. A model blocked only by squad-mates that are
##     still moving waits for them rather than stopping. A model held back by
##     cohesion never detours.
##   - A model that runs out of allowance stops where it is.
##   - Cohesion (voluntary moves only, plan_move): no step may take the
##     squad's cohesion deficit above what it was when the order began
##     (cohesion_deficit: the total edge-to-edge gap beyond
##     CohesionRules.MAX_GAP along a minimum spanning tree of its bases, 0
##     exactly when the squad is in cohesion). This holds along the whole of
##     every step, not only at its end (cohesive_reach), and a step is cut
##     back to the furthest point up to which it holds. So a squad in cohesion
##     stays in cohesion throughout, and a squad out of cohesion never ends an order worse
##     than it began it, while it may close up. A model held back only by
##     cohesion waits rather than stopping, as others may catch up; the move
##     ends when no model can make progress, short of the destination if need
##     be. Charges, fall-back and consolidation are not constrained.
##   - Vehicles (VehicleRules): a vehicle first turns towards where it is going,
##     out of the same budget, then goes straight there. It never slides, as it
##     cannot move sideways, and does not move at all if it cannot finish the
##     turn, or if its hull touches something before it has (HullTurn). In reverse it turns its rear that way and pays more for the way
##     (_Mover.cost_factor).

## Longest single step, in board units: well under half a base, so nothing
## can pass through a base between checks (paths are also swept exactly).
const STEP := 0.2
## Farther than a model can get in one step, with room for rounding and for
## the little it may creep before it slides (MIN_PROGRESS).
const STEP_REACH := STEP + 0.01
## Smallest progress that counts as moving; a model that cannot make this
## much progress, straight or sliding, stops.
const MIN_PROGRESS := 0.001
## Allowance tolerance, as in MovementRules.
const EPSILON := 0.001
## Extra clearance a charging model keeps from enemy squads other than its
## target: just beyond base-contact range (ENGAGEMENT_CONTACT plus its
## rounding allowance), so a charge can never make incidental contact.
const CHARGE_KEEP_OUT := ModelPlacement.ENGAGEMENT_CONTACT + 3.0 * ModelPlacement.CONTACT_TOLERANCE
const BISECTION_STEPS := 32
## Rounding allowance when comparing the deficits of a squad that is already
## out of cohesion. A squad in cohesion has a deficit of exactly 0 and gets
## none: it must stay exactly within CohesionRules' threshold.
const DEFICIT_TOLERANCE := 0.000001
const MAX_ITERATIONS := 5000
## Most times a move is worked out with friendly models added one by one to
## those in the way, before all of them are.
const MAX_ATTEMPTS := 20
## Voluntary moves: the turns from the direct line tried, in this order, when a
## model's straight step and its slide are both blocked (_detour).
const DETOUR_ANGLES := [30.0, -30.0, 60.0, -60.0, 85.0, -85.0]
## Where a follower looks for free ground when its slot is taken (_free_ground):
## rings round the slot, and the room it leaves beyond contact.
const SLOT_RINGS := 20
const SLOT_RING_STEP := 0.2
const SLOT_DIRECTIONS := 24
const SLOT_MARGIN := 0.01
enum { DETOUR_NONE, DETOURED, DETOUR_HELD }


## How each model of a squad moved.
class Plan:
    extends RefCounted
    ## model_id -> [final position, cost paid]; every living model is listed.
    var moves := {}
    ## model_id -> true if the model reached its target.
    var reached := {}
    ## Living models that stopped before their target.
    var fell_short: Array[ModelState] = []
    var leader_reached := true
    ## True if keeping cohesion held a model back from where it was heading.
    var cohesion_limited := false
    ## Vehicles only: the facing the squad ends with; NAN for any other squad.
    var facing := NAN
    ## Vehicles only: what the turn cost, and whether something stopped it.
    var turn_cost := 0.0
    var turn_blocked := false

    ## Records a vehicle's turn: its facing, and its cost as part of the path's.
    func add_turn(vehicle: SquadState, turn: VehicleRules.Turn) -> void:
        facing = turn.facing
        turn_cost = turn.cost
        turn_blocked = turn.blocked
        moves[vehicle.get_leader().model_id][1] += turn.cost

    func position_of(model: ModelState) -> Vector2:
        return moves[model.model_id][0]

    func cost_of(model: ModelState) -> float:
        return moves[model.model_id][1]


class _Mover:
    extends RefCounted
    var model: ModelState
    var position: Vector2
    ## A vehicle's faces the way it does after its turn.
    var shape: Footprint
    var target: Vector2
    var budget: float
    var cost := 0.0
    ## What each unit of its way costs (VehicleRules.REVERSE_FACTOR backward).
    var cost_factor := 1.0
    var may_slide := true
    ## Fall-back leader only: may cross the board edge (its target is the exit).
    var may_leave_board := false
    var stopped := false
    ## The last step was cut short (or prevented) to keep cohesion.
    var cohesion_blocked := false
    var ever_cohesion_blocked := false
    ## Friendly models of other squads that this model may not pass through,
    ## because it would end on them ([centre, Footprint] pairs).
    var solid_friends := []

    ## Back to where it stood, to work the move out again.
    func restart() -> void:
        position = model.position
        cost = 0.0
        stopped = false
        cohesion_blocked = false
        ever_cohesion_blocked = false


## A plan being worked out, one round of steps at a time (see begin_charge).
class Resolution:
    extends RefCounted
    var movers: Array[_Mover] = []
    var obstacles := []
    var leader: ModelState
    var heading := Vector2.ZERO
    var terrain: TerrainMap
    var board_size := Vector2.ZERO
    var pay_terrain := true
    ## A vehicle and the turn it makes before it moves, else null.
    var vehicle: SquadState
    var turn: VehicleRules.Turn
    ## The cohesion context (see _advance), or null if cohesion is not kept.
    var cohesion = null
    var observer := Callable()
    ## Living models that may be passed but not ended on ([centre, Footprint]
    ## pairs): those of the player's other squads on foot, or with Hover everyone's.
    var friends := []
    var _iterations := 0
    ## Times the move has been worked out so far (see _make_friends_solid).
    var _attempts := 1
    ## What the observer is to be told, kept until it is known that this
    ## attempt stands.
    var _observed: Array[Dictionary] = []

    ## Steps every model still moving once. Returns true when there is nothing
    ## left to do.
    func advance() -> bool:
        if not _step():
            return false
        if _is_stuck_on_friends():
            # It cannot get off the friendly models its hull has swung over:
            # it turns only as far as it can without ending on them.
            var stopped := movers[0]
            var asked := VehicleRules.angle_between(vehicle.facing_degrees, turn.facing)
            turn.stop_after(vehicle, HullTurn.clear_of(stopped.model.get_footprint(), stopped.position, asked, friends))
            stopped.shape = stopped.model.get_footprint_facing(turn.facing)
            _observed.clear()
            return true
        if not SquadMover._make_friends_solid(movers, friends):
            for positions in _observed:
                observer.call(positions)
            _observed.clear()
            return true
        # A model would end on a friendly one: work the move out again.
        _attempts += 1
        if _attempts > MAX_ATTEMPTS:
            # Never needed in practice: every friendly model in the way,
            # which cannot leave an overlap.
            for mover in movers:
                mover.solid_friends = friends.duplicate()
        for mover in movers:
            mover.restart()
        _iterations = 0
        _observed.clear()
        return false

    ## True if a vehicle that has turned but not moved overlaps a friendly model.
    func _is_stuck_on_friends() -> bool:
        if turn == null or movers.is_empty() or movers[0].shape.is_round() or movers[0].position != movers[0].model.position:
            return false
        var mover := movers[0]
        return friends.any(func(friend: Array) -> bool: return mover.shape.overlaps(mover.position, friend[1], friend[0]))

    ## One round of steps. Returns true when no model can make progress.
    func _step() -> bool:
        if _iterations >= MAX_ITERATIONS:
            return true
        _iterations += 1
        var active := movers.filter(func(m: _Mover) -> bool: return not m.stopped)
        if active.is_empty():
            return true
        active.sort_custom(func(a: _Mover, b: _Mover) -> bool:
            var da := a.position.dot(heading)
            var db := b.position.dot(heading)
            if da != db:
                return da > db
            return a.model.model_id < b.model.model_id)
        var progressed := false
        for mover in active:
            var before: Vector2 = mover.position
            SquadMover._advance(mover, movers, obstacles, terrain, board_size, pay_terrain, cohesion)
            progressed = progressed or mover.position != before
            if observer.is_valid():
                var positions := {}
                for m in movers:
                    positions[m.model.model_id] = m.position
                _observed.append(positions)
        # With cohesion kept, no progress means every model is stopped, or
        # waiting on cohesion with nothing left to wait for.
        return cohesion != null and not progressed

    ## The plan, once advance() has returned true.
    func finish() -> Plan:
        var plan := Plan.new()
        for mover in movers:
            plan.moves[mover.model.model_id] = [mover.position, mover.cost]
            var reached := mover.position.distance_to(mover.target) <= ModelPlacement.CONTACT_TOLERANCE
            plan.reached[mover.model.model_id] = reached
            if not reached:
                plan.fell_short.append(mover.model)
                plan.cohesion_limited = plan.cohesion_limited or mover.ever_cohesion_blocked
                if mover.model == leader:
                    plan.leader_reached = false
        if turn:
            plan.add_turn(vehicle, turn)
        return plan

    func run() -> Plan:
        while not advance():
            pass
        return finish()


## Plans a voluntary move: the leader of `squad` to `destination`, each
## follower to its formation slot relative to the leader's destination, the
## formation turned to the squad's facing.
## `others` are the other squads on the battlefield (their living models are
## obstacles). The caller has validated the leader's own path.
## `observer`, if valid, is called after every single model advance with a
## Dictionary model_id -> current position (for tests).
## `reverse`: a vehicle drives backward.
static func plan_move(squad: SquadState, destination: Vector2, others: Array, terrain: TerrainMap,
        board_size: Vector2, observer := Callable(), reverse := false) -> Plan:
    return begin_move(squad, destination, others, terrain, board_size, observer, reverse).run()


## plan_move, prepared but not yet worked out (as begin_charge).
static func begin_move(squad: SquadState, destination: Vector2, others: Array, terrain: TerrainMap,
        board_size: Vector2, observer := Callable(), reverse := false) -> Resolution:
    var leader := squad.get_leader()
    var targets := _clear_slots(squad, assign_slots(squad, destination), others, terrain, board_size) if leader else {}
    var direction := (destination - leader.position) if leader else Vector2.ZERO
    return _begin(squad, targets, direction, others, terrain, board_size, true, squad.movement_allowance, 0.0, observer,
        false, null, false, true, reverse)


## Voluntary moves: where each living model of `squad` heads when its leader
## goes to `destination`. The leader takes its own slot. The followers fill
## the formation's other slots (each living follower's formation slot,
## relative to the leader's, placed at the destination), matched to them so
## that the total of the squared distances travelled is least.
## Why: a squad that is not standing in its formation (after a charge,
## casualties or a turn) would otherwise send each model to its own slot
## across the paths of the others, and models that arrive first wall the
## rest off. With squared distances, models moving in step along straight
## lines never meet, and a squad already in formation that simply moves keeps
## every model's own slot (the unique best match for a pure translation).
## Ties keep the lower model_id on the earlier slot (deterministic).
## The formation is turned to the squad's facing (formation_offset), so a squad
## rotated at deployment keeps that orientation when it moves.
static func assign_slots(squad: SquadState, destination: Vector2) -> Dictionary:
    var leader := squad.get_leader()
    var targets := {}
    targets[leader.model_id] = destination
    var followers: Array[ModelState] = []
    for model in squad.get_living_models():
        if model != leader:
            followers.append(model)
    followers.sort_custom(func(a: ModelState, b: ModelState) -> bool: return a.model_id < b.model_id)
    var slots: Array[Vector2] = []
    for model in followers:
        slots.append(destination + formation_offset(squad, model))
    var cost := []
    for model in followers:
        var row := PackedFloat64Array()
        for slot in slots:
            row.append(model.position.distance_squared_to(slot))
        cost.append(row)
    var match := _min_cost_matching(cost)
    for i in followers.size():
        targets[followers[i].model_id] = slots[match[i]]
    return targets


## `targets` (assign_slots) with every follower whose slot is taken by a friendly
## model of another squad sent to free ground near that slot instead, so that it
## does not stop on the near side and hold its squad back with it. Free ground is
## within the model's reach, off every other base and slot, more than
## MovementRules.ENEMY_GAP from enemies, and linked to the rest of the squad. If
## any such follower finds none, `targets` stay as they are.
static func _clear_slots(squad: SquadState, targets: Dictionary, others: Array, terrain: TerrainMap, board_size: Vector2) -> Dictionary:
    if squad.is_vehicle():
        return targets
    var friends := []
    var solids := []
    for other: SquadState in others:
        if other == squad:
            continue
        var is_enemy := other.get_player() != squad.get_player()
        for model in other.get_living_models():
            var base := [model.position, model.get_footprint().grown(MovementRules.ENEMY_GAP + SLOT_MARGIN if is_enemy else 0.0)]
            solids.append(base)
            if MovementRules.may_pass(squad, other):
                friends.append(base)
    var is_on := func(shape: Footprint, at: Vector2, bases: Array) -> bool:
        return bases.any(func(base: Array) -> bool: return shape.overlaps(at, base[1], base[0]))
    var leader := squad.get_leader()
    var settled: Array[ModelState] = [leader]
    var clear: Array[ModelState] = []
    var taken: Array[ModelState] = []
    for model in squad.get_living_models():
        if model != leader:
            (taken if is_on.call(model.get_footprint(), targets[model.model_id], friends) else clear).append(model)
    if taken.is_empty():
        return targets
    var result := targets.duplicate()
    var is_linked := func(model: ModelState, at: Vector2) -> bool:
        return settled.any(func(mate: ModelState) -> bool:
            return at.distance_to(result[mate.model_id]) - model.get_base_radius() - mate.get_base_radius() <= CohesionRules.MAX_GAP)
    var by_distance := func(a: ModelState, b: ModelState) -> bool:
        var da := _leader_distance(result, leader, a)
        var db := _leader_distance(result, leader, b)
        return da < db if da != db else a.model_id < b.model_id
    clear.sort_custom(by_distance)
    taken.sort_custom(by_distance)
    while not (clear.is_empty() and taken.is_empty()):
        # Those whose slots are free and already linked keep them.
        var next := -1
        for i in clear.size():
            if is_linked.call(clear[i], result[clear[i].model_id]):
                next = i
                break
        if next >= 0:
            settled.append(clear.pop_at(next))
            continue
        # A free slot linked to nothing else has to give way too.
        var model: ModelState = taken.pop_front() if not taken.is_empty() else clear.pop_front()
        var kept := settled + clear
        var spot := _free_ground(squad, model, result[model.model_id], func(at: Vector2) -> bool:
            return is_linked.call(model, at) and not is_on.call(model.get_footprint(), at, solids) \
                and not kept.any(func(mate: ModelState) -> bool:
                    return at.distance_to(result[mate.model_id]) < model.get_base_radius() + mate.get_base_radius() + SLOT_MARGIN),
            terrain, board_size)
        if spot == Vector2.INF:
            return targets
        result[model.model_id] = spot
        settled.append(model)
    return result


static func _leader_distance(targets: Dictionary, leader: ModelState, model: ModelState) -> float:
    return targets[model.model_id].distance_to(targets[leader.model_id])


## The place nearest `slot`, in rings round it, where `is_free` (Vector2 -> bool)
## holds and that `model` of `squad` can stand on and afford to reach in a straight
## line; Vector2.INF if there is none.
static func _free_ground(squad: SquadState, model: ModelState, slot: Vector2, is_free: Callable, terrain: TerrainMap,
        board_size: Vector2) -> Vector2:
    var shape := model.get_footprint()
    var budget := squad.movement_allowance - model.movement_used
    for ring in range(1, SLOT_RINGS + 1):
        for i in SLOT_DIRECTIONS:
            var at := slot + Vector2.from_angle(TAU * i / SLOT_DIRECTIONS) * (ring * SLOT_RING_STEP)
            if model.position.distance_to(at) <= budget and shape.is_on_board(at, board_size) and is_free.call(at) \
                    and (terrain == null or not terrain.is_impassable_for(shape, model.position, at)) \
                    and _cost(model.position, at, terrain, not squad.ignores_difficult_ground()) <= budget:
                return at
    return Vector2.INF


## Where `model` stands in `squad`'s formation relative to its leader, with
## the formation turned to the squad's facing (clockwise on screen, as at
## deployment: DeploymentRules.formation_positions). Turning about the leader
## or about the formation's centre gives the same relative layout. A facing of
## 0 is exactly the unrotated offset.
static func formation_offset(squad: SquadState, model: ModelState) -> Vector2:
    var offset := model.get_formation_slot() - squad.get_leader().get_formation_slot()
    if fposmod(squad.facing_degrees, 360.0) == 0.0:
        return offset
    return offset.rotated(deg_to_rad(squad.facing_degrees))


## Minimum-cost perfect matching of a square cost matrix (rows to columns),
## by the Hungarian algorithm (O(n^3)). Returns the column of each row.
static func _min_cost_matching(cost: Array) -> PackedInt32Array:
    var n := cost.size()
    var u := PackedFloat64Array()
    var v := PackedFloat64Array()
    var p := PackedInt32Array()  # p[j]: row matched to column j (1-based; 0 = none)
    var way := PackedInt32Array()
    u.resize(n + 1)
    v.resize(n + 1)
    p.resize(n + 1)
    way.resize(n + 1)
    u.fill(0.0)
    v.fill(0.0)
    p.fill(0)
    way.fill(0)
    for i in range(1, n + 1):
        p[0] = i
        var j0 := 0
        var minv := PackedFloat64Array()
        minv.resize(n + 1)
        minv.fill(INF)
        var used := []
        used.resize(n + 1)
        used.fill(false)
        while true:
            used[j0] = true
            var i0 := p[j0]
            var delta := INF
            var j1 := 0
            for j in range(1, n + 1):
                if not used[j]:
                    var cur: float = cost[i0 - 1][j - 1] - u[i0] - v[j]
                    if cur < minv[j]:
                        minv[j] = cur
                        way[j] = j0
                    if minv[j] < delta:
                        delta = minv[j]
                        j1 = j
            for j in n + 1:
                if used[j]:
                    u[p[j]] += delta
                    v[j] -= delta
                else:
                    minv[j] -= delta
            j0 = j1
            if p[j0] == 0:
                break
        while true:
            var j1 := way[j0]
            p[j0] = p[j1]
            j0 = j1
            if j0 == 0:
                break
    var result := PackedInt32Array()
    result.resize(n)
    for j in range(1, n + 1):
        if p[j] > 0:
            result[p[j] - 1] = j - 1
    return result


## Plans a forced move of every living model of `squad` by `distance` in
## `direction` (a unit vector), as for fall-back: difficult terrain is not
## paid for, everything physical still blocks, and each model may travel the
## full `distance` regardless of what it has already moved this turn.
## If `leader_exit` is a Vector2, the leader instead heads for that point on
## the board edge and may cross the edge to reach it (plan.leader_reached then
## means it left the battlefield); everyone else stays on the board.
static func plan_shift(squad: SquadState, direction: Vector2, distance: float, others: Array,
        terrain: TerrainMap, board_size: Vector2, observer := Callable(), leader_exit: Variant = null) -> Plan:
    var targets := {}
    for model in squad.get_living_models():
        targets[model.model_id] = model.position + direction * distance
    var leader := squad.get_leader()
    if leader_exit != null and leader:
        targets[leader.model_id] = leader_exit
    return _resolve(squad, targets, direction, others, terrain, board_size, false, -1.0, distance, observer,
        leader_exit != null)


## Plans a charge by `squad` against `target`: every living model heads for
## the target model nearest it when the charge begins (ChargeRules), moving at
## most `distance` and paying double inside difficult terrain, from a fresh
## budget that ignores Movement-phase use. Models stop on contact with the
## target; every model may slide once per step around an obstacle; impassable
## terrain, the board edge and bases still block (friendly squads' models only
## where a model would end on one), and enemy squads other
## than the target cannot be brought into base contact at all.
static func plan_charge(squad: SquadState, target: SquadState, distance: float, others: Array,
        terrain: TerrainMap, board_size: Vector2, observer := Callable()) -> Plan:
    return begin_charge(squad, target, distance, others, terrain, board_size, observer).run()


## plan_charge, prepared but not yet worked out: call advance() until it
## returns true, then finish(). It gives the same plan, in small pieces, so
## that a long plan need not hold up a frame.
static func begin_charge(squad: SquadState, target: SquadState, distance: float, others: Array,
        terrain: TerrainMap, board_size: Vector2, observer := Callable()) -> Resolution:
    var targets := {}
    var heading := Vector2.ZERO
    for model in squad.get_living_models():
        var aim := ChargeRules.nearest_target_model(model, target)
        targets[model.model_id] = aim.position if aim else model.position
    var leader := squad.get_leader()
    if leader:
        heading = targets[leader.model_id] - leader.position
    return _begin(squad, targets, heading, others, terrain, board_size, true, -1.0, distance, observer, false, target)


## Plans consolidation for `squad` after an engagement: every model listed in
## `moving` heads for the living model of `target` nearest it (ChargeRules'
## nearest-model rule, fixed for the move) up to `distance`, ignoring
## difficult terrain; squad-mates not listed (those already in base contact)
## stay where they are and block like any base. Impassable terrain, the board
## edge and bases still block (as for a charge), every moving model may slide once per
## step, and models stop on contact. Contact with any enemy is allowed.
static func plan_consolidate(squad: SquadState, moving: Array, target: SquadState, distance: float, others: Array,
        terrain: TerrainMap, board_size: Vector2, observer := Callable()) -> Plan:
    var targets := {}
    var heading := Vector2.ZERO
    for model in moving:
        var aim := ChargeRules.nearest_target_model(model, target)
        targets[model.model_id] = aim.position if aim else model.position
        if heading == Vector2.ZERO and aim:
            heading = aim.position - model.position
    return _resolve(squad, targets, heading, others, terrain, board_size, false, -1.0, distance, observer, false, null, true)


static func _resolve(squad: SquadState, targets: Dictionary, direction: Vector2, others: Array,
        terrain: TerrainMap, board_size: Vector2, pay_terrain: bool, allowance: float,
        fixed_budget: float, observer: Callable, leader_leaves := false, charge_target: SquadState = null,
        all_slide := false) -> Plan:
    return _begin(squad, targets, direction, others, terrain, board_size, pay_terrain, allowance, fixed_budget, observer,
        leader_leaves, charge_target, all_slide).run()


## Everything a plan needs before its first step.
static func _begin(squad: SquadState, targets: Dictionary, direction: Vector2, others: Array,
        terrain: TerrainMap, board_size: Vector2, pay_terrain: bool, allowance: float,
        fixed_budget: float, observer: Callable, leader_leaves := false, charge_target: SquadState = null,
        all_slide := false, keep_cohesion := false, reverse := false) -> Resolution:
    var leader := squad.get_leader()
    var movers: Array[_Mover] = []
    var turn: VehicleRules.Turn
    if squad.is_vehicle() and targets.has(leader.model_id):
        turn = VehicleRules.turn_towards(squad, targets[leader.model_id],
            maxf(allowance - leader.movement_used, 0.0) if allowance >= 0.0 else fixed_budget, reverse)
        if allowance >= 0.0 and VehicleRules.is_agile(squad):
            turn = VehicleRules.no_turn(squad)  # an ordinary move, sideways or backwards if need be
    var models := squad.get_living_models()
    models.sort_custom(func(a: ModelState, b: ModelState) -> bool: return a.model_id < b.model_id)
    var obstacles := []
    # Living models it may pass, but not end on.
    var friends := []
    # Cohesion: the squad-mates that are not moving still count towards it.
    var mates := []
    for model in models:
        if not targets.has(model.model_id):
            # A squad-mate that is not moving stands where it is, as an obstacle.
            obstacles.append([model.position, model.get_footprint()])
            mates.append([model.position, model.get_base_radius()])
            continue
        var mover := _Mover.new()
        mover.model = model
        mover.position = model.position
        mover.shape = model.get_footprint()
        mover.target = targets[model.model_id]
        mover.budget = maxf(allowance - model.movement_used, 0.0) if allowance >= 0.0 else fixed_budget
        mover.may_slide = model != leader or charge_target != null or all_slide
        if turn:
            mover.budget = mover.budget - turn.cost if turn.complete else 0.0
            mover.may_slide = false
            mover.cost_factor = VehicleRules.REVERSE_FACTOR if reverse else 1.0
        mover.may_leave_board = leader_leaves and model == leader
        movers.append(mover)
    for other in others:
        if other == squad:
            continue
        # A charge may touch only its declared target: every other enemy squad
        # is kept out beyond base-contact range.
        var keep_out := 0.0
        if charge_target != null and other != charge_target and other.get_player() != squad.get_player():
            keep_out = CHARGE_KEEP_OUT
        var is_enemy: bool = other.get_player() != squad.get_player()
        # Consolidation (all_slide) ends at the first enemy, even with Hover.
        var passes: bool = MovementRules.may_pass(squad, other) and other != charge_target and not (is_enemy and all_slide)
        var into := friends if passes else obstacles
        for model in other.get_living_models():
            into.append([model.position, model.get_footprint().grown(keep_out)])
    if turn and not movers.is_empty() and not movers[0].shape.is_round():
        # A voluntary move's turn has been checked with the order.
        var mover := movers[0]
        if allowance < 0.0:
            var asked := VehicleRules.angle_between(squad.facing_degrees, turn.facing)
            var sweep := HullTurn.sweep(mover.shape, mover.position, asked, obstacles,
                TerrainRules.for_squad(squad, terrain), board_size)
            if not sweep.is_complete:
                turn.stop_after(squad, sweep.degrees)
                mover.budget = 0.0
        mover.shape = mover.shape.facing(turn.facing)
    var heading := direction.normalized() if direction.length() > EPSILON else Vector2.ZERO
    # Cohesion context: the non-moving squad-mates, and the most deficit any
    # step may leave (the squad's deficit when the order began).
    var cohesion = null
    if keep_cohesion:
        var start := mates.duplicate()
        for mover in movers:
            start.append([mover.position, mover.shape.radius])
        var start_deficit := cohesion_deficit(start)
        cohesion = {"mates": mates, "allowed": start_deficit + (DEFICIT_TOLERANCE if start_deficit > 0.0 else 0.0)}
    var resolution := Resolution.new()
    resolution.movers = movers
    resolution.obstacles = obstacles
    resolution.friends = friends
    resolution.leader = leader
    if turn:
        resolution.vehicle = squad
        resolution.turn = turn
    resolution.heading = heading
    resolution.terrain = TerrainRules.for_squad(squad, terrain)
    resolution.board_size = board_size
    resolution.pay_terrain = pay_terrain and not squad.ignores_difficult_ground()
    resolution.cohesion = cohesion
    resolution.observer = observer
    return resolution


## For every mover that ended on friendly models of other squads, puts those
## models in its way (_Mover.solid_friends). Returns whether there were any:
## the move must then be worked out again. Each attempt adds at least one, so
## this ends.
static func _make_friends_solid(movers: Array[_Mover], friends: Array) -> bool:
    var found := false
    for mover in movers:
        for friend in friends:
            if friend not in mover.solid_friends \
                    and mover.shape.overlaps(mover.position, friend[1], friend[0]):
                mover.solid_friends.append(friend)
                found = true
    return found


## Moves one model one step toward its target (or stops it).
## `solid` are the bases in every mover's way; the mover's solid_friends are in
## its way too.
## `cohesion` (null: cohesion not kept) is {mates: the squad's non-moving
## bases, allowed: the most deficit a step may leave}.
static func _advance(mover: _Mover, movers: Array[_Mover], solid: Array, terrain: TerrainMap,
        board_size: Vector2, pay_terrain: bool, cohesion = null) -> void:
    var to_target := mover.target - mover.position
    if to_target.length() <= ModelPlacement.CONTACT_TOLERANCE or mover.budget - mover.cost <= EPSILON:
        mover.stopped = true
        return
    var step := to_target.limit_length(STEP)
    var start := mover.position
    # Only bases this close can be touched by a step in any direction, and a
    # blocked step is tried many times over, so leave out all the others.
    var obstacles := _bases_near(mover, solid) + _bases_near(mover, mover.solid_friends)
    var mates := _mates_near(mover, movers)
    var start_cost := mover.cost
    mover.cohesion_blocked = false
    _try(mover, step, movers, mates, obstacles, terrain, board_size, pay_terrain, cohesion)
    if mover.position.distance_to(start) >= MIN_PROGRESS or mover.position == mover.target:
        return
    var held := mover.cohesion_blocked
    if mover.may_slide:
        var normal := _blocking_normal(mover, step, mates, obstacles, terrain, board_size)
        if normal != Vector2.ZERO and step.dot(normal) < 0.0:
            var slide := step - normal * step.dot(normal)
            # A slide does not point at the target, so it never snaps onto it, in
            # any procedure: that snap would skip the checks on the jump (it could
            # leave a fall-back model overlapping a base by up to ~0.002).
            _try(mover, slide, movers, mates, obstacles, terrain, board_size, pay_terrain, cohesion, false)
            if mover.position.distance_to(start) >= MIN_PROGRESS:
                return
            held = held or mover.cohesion_blocked
    # No real progress: stay exactly where it was rather than creep.
    mover.position = start
    mover.cost = start_cost
    if cohesion != null:
        # Voluntary moves only: a bounded detour, then waiting on squad-mates.
        # The leader keeps to its ordered line, except to step round its own
        # squad-mates (its line was checked against everything else).
        # Only a model that is physically blocked detours: one held back by
        # cohesion waits for its squad-mates instead.
        if not held and (mover.may_slide or _blocked_only_by_mates(mover, step, mates, obstacles, terrain, board_size, false)):
            var detour := _detour(mover, step, movers, mates, obstacles, terrain, board_size, pay_terrain, cohesion)
            if detour == DETOURED:
                return
            held = held or detour == DETOUR_HELD
        if not held and _blocked_only_by_mates(mover, step, mates, obstacles, terrain, board_size, true):
            return  # it waits: the squad-mate in its way may yet move on
    if held:
        mover.ever_cohesion_blocked = true  # it waits: a squad-mate may yet catch up
    else:
        mover.stopped = true


## Those of `bases` ([centre, Footprint] pairs) that one step of `mover` could
## touch.
static func _bases_near(mover: _Mover, bases: Array) -> Array:
    return bases.filter(func(base: Array) -> bool:
        return mover.position.distance_to(base[0]) <= mover.shape.reach() + base[1].reach() + STEP_REACH)


## The moving squad-mates that one step of `mover` could touch.
static func _mates_near(mover: _Mover, movers: Array[_Mover]) -> Array[_Mover]:
    return movers.filter(func(other: _Mover) -> bool:
        return other != mover and mover.position.distance_to(other.position) <= mover.shape.reach() + other.shape.reach() + STEP_REACH)


## A detour for a model whose straight step and slide are both blocked:
## steps turned DETOUR_ANGLES from the direct line, keeping whichever brings it
## closest to its target. One is taken only if it brings the model strictly
## closer (by MIN_PROGRESS), so detours can never go back and forth. Each is
## an ordinary _try: obstacles, terrain, the board edge, allowance, path cost
## and cohesion all apply as to any step. Returns DETOURED (the model moved),
## DETOUR_HELD (none moved, and cohesion cut at least one) or DETOUR_NONE.
static func _detour(mover: _Mover, step: Vector2, movers: Array[_Mover], mates: Array[_Mover], obstacles: Array,
        terrain: TerrainMap, board_size: Vector2, pay_terrain: bool, cohesion) -> int:
    var start := mover.position
    var start_cost := mover.cost
    var before := start.distance_to(mover.target)
    var best_distance := before - MIN_PROGRESS
    var best_position := start
    var best_cost := start_cost
    var held := false
    for angle in DETOUR_ANGLES:
        mover.position = start
        mover.cost = start_cost
        mover.cohesion_blocked = false
        # No snap onto the target: a turned step does not point at it.
        _try(mover, step.rotated(deg_to_rad(angle)), movers, mates, obstacles, terrain, board_size, pay_terrain, cohesion, false)
        held = held or mover.cohesion_blocked
        var distance := mover.position.distance_to(mover.target)
        # Strictly better only: ties keep the earlier angle in the fixed order.
        if mover.position.distance_to(start) >= MIN_PROGRESS and distance < best_distance:
            best_distance = distance
            best_position = mover.position
            best_cost = mover.cost
    mover.cohesion_blocked = false
    mover.position = best_position
    mover.cost = best_cost
    if best_position != start:
        return DETOURED
    return DETOUR_HELD if held else DETOUR_NONE


## True if what blocks `mover`'s straight `step` is only its moving
## squad-mates: no other squad, no squad-mate that is not moving, no
## impassable terrain and no board edge. With `still_moving`, only squad-mates
## that have not stopped (so the way may yet clear) count.
static func _blocked_only_by_mates(mover: _Mover, step: Vector2, mates: Array[_Mover], obstacles: Array,
        terrain: TerrainMap, board_size: Vector2, still_moving: bool) -> bool:
    var from := mover.position
    var to := from + step
    if not mover.shape.is_on_board(to, board_size, 0.0):
        return false
    if terrain and terrain.is_impassable_for(mover.shape, from, to, 0.0):
        return false
    for obstacle in obstacles:
        if _path_hits(from, to, mover.shape, obstacle[0], obstacle[1], 0.0):
            return false
    var blocked := false
    for other in mates:
        if _path_hits(from, to, mover.shape, other.position, other.shape, 0.0):
            if still_moving and other.stopped:
                return false
            blocked = true
    return blocked


## Advances `mover` as far along `step` as its allowance and every obstacle
## allow, paying for the distance travelled.
## `may_snap`: a full step that ends within rounding of the target lands
## exactly on it (only for straight steps aimed at the target; never for a
## slide or a detour, which do not point at it, so the snap would be an
## unchecked jump).
static func _try(mover: _Mover, step: Vector2, movers: Array[_Mover], mates: Array[_Mover], obstacles: Array,
        terrain: TerrainMap, board_size: Vector2, pay_terrain: bool, cohesion = null, may_snap := true) -> void:
    var from := mover.position
    var left := (mover.budget - mover.cost) / mover.cost_factor
    var reach := 1.0
    if _cost(from, from + step, terrain, pay_terrain) > left:
        reach = _bisect(func(t: float) -> bool: return _cost(from, from + step * t, terrain, pay_terrain) <= left, 1.0)
    # A full step may end within the float-rounding band of contact (e.g.
    # formation-mates moving together); a blocked step is cut back to exact
    # computed contact, never into the band.
    if not _legal(mover, from, from + step * reach, mates, obstacles, terrain, board_size, ModelPlacement.CONTACT_TOLERANCE):
        reach = _bisect(func(t: float) -> bool: return _legal(mover, from, from + step * t, mates, obstacles, terrain, board_size, 0.0), reach)
    if reach <= 0.0:
        return
    var to := from + step * reach
    # The step itself may already end inside the rounding band, so the jump onto
    # the target is checked too: it could otherwise take the model just past it.
    if may_snap and reach >= 1.0 and from.distance_to(mover.target) <= step.length() + ModelPlacement.CONTACT_TOLERANCE \
            and _legal(mover, from, mover.target, mates, obstacles, terrain, board_size, ModelPlacement.CONTACT_TOLERANCE):
        to = mover.target  # the final step lands exactly on the target
    if cohesion != null:
        # Cohesion: never leave more deficit than the order began with, at any
        # point of the step, not only at its end (see cohesive_reach). Any
        # shorter part of a legal step is legal too, so cutting it back keeps
        # it legal, but for rounding where it runs along a base.
        var fixed: Array = (cohesion["mates"] as Array).duplicate()
        for other in movers:
            if other != mover:
                fixed.append([other.position, other.shape.radius])
        var part := cohesive_reach(from, to, mover.shape.radius, fixed, cohesion["allowed"])
        if part < 1.0:
            mover.cohesion_blocked = true
            var whole := to
            to = from.lerp(whole, part)
            if not _legal(mover, from, to, mates, obstacles, terrain, board_size, ModelPlacement.CONTACT_TOLERANCE):
                to = from.lerp(whole, _bisect(func(t: float) -> bool:
                    return _legal(mover, from, from.lerp(whole, t), mates, obstacles, terrain, board_size, 0.0), part))
            if from.distance_to(to) < MIN_PROGRESS:
                return
    mover.cost += _cost(from, to, terrain, pay_terrain) * mover.cost_factor
    mover.position = to


## How far one base of `radius` may travel along the straight segment
## `from` -> `to`, as a fraction in [0, 1], with the squad's cohesion deficit
## at most `allowed` at EVERY point of the travelled part, not only at its end.
## `fixed` are the squad's other bases ([centre, radius] pairs), which do not
## move meanwhile. The deficit at `from` must already be within `allowed`.
##
## Why not simply bisect on the deficit: it is a minimum over spanning trees,
## and as the base moves its nearest links change, so the deficit along a
## segment can be fine, then too large, then fine again (a base can lose its
## last link to part of the squad and pick up another a little further on).
## Bisection assumes "fine up to a point, too large beyond", and checking only
## the end of a step would let a base jump such a gap.
##
## What is guaranteed instead: for any ONE fixed spanning tree T, each link's
## excess, max(|p - q| - radii - threshold, 0), is a convex function of the
## position p, so it is convex along the segment, and so is T's total. A
## convex function never exceeds the larger of its two end values on a
## segment. The deficit is the minimum over all trees, so it is at most T's
## total everywhere. Hence, if T's total is within `allowed` at both ends of
## a part of the segment, the deficit is within `allowed` along all of it.
## For each candidate tree that is within `allowed` at `from`, the parts that
## qualify form one interval starting at `from` (a convex function's
## sublevel set), so their union does too, and bisection on "some candidate
## tree is within `allowed` here" finds its end exactly.
##
## The candidate trees, all fixed for the segment: the minimum spanning tree
## at `from` (the one the deficit itself uses), the minimum spanning tree of
## the raw gaps at `from` (which prefers the tightest links when several are
## within reach), and the minimum spanning tree at `to` (which lets a base
## hand over from one link to another it already reaches). This is
## conservative: a part is refused only if none of these trees covers it,
## never accepted unless one does.
static func cohesive_reach(from: Vector2, to: Vector2, radius: float, fixed: Array, allowed: float) -> float:
    if fixed.is_empty() or from == to:
        return 1.0
    var bases := [[from, radius]]
    bases.append_array(fixed)
    # Candidates are built only as needed: usually the first already covers
    # the whole step.
    var trees := []
    for i in 3:
        var tree: PackedInt32Array
        match i:
            0: tree = _spanning_tree(bases, true)
            1: tree = _spanning_tree(_with_first_at(bases, to), true)
            _: tree = _spanning_tree(bases, false)
        var spec := _tree_spec(bases, tree)
        if _tree_total(spec, from, radius) > allowed:
            continue
        if _tree_total(spec, to, radius) <= allowed:
            return 1.0
        trees.append(spec)
    if trees.is_empty():
        return 0.0  # already beyond `allowed` (rounding): do not move
    var keeps := func(t: float) -> bool:
        var at := from.lerp(to, t)
        for spec in trees:
            if _tree_total(spec, at, radius) <= allowed:
                return true
        return false
    return _bisect(keeps, 1.0)


static func _with_first_at(bases: Array, at: Vector2) -> Array:
    var moved := bases.duplicate()
    moved[0] = [at, bases[0][1]]
    return moved


## Excess of one link beyond CohesionRules' threshold (as cohesion_deficit).
static func _excess(a: Vector2, ra: float, b: Vector2, rb: float) -> float:
    return maxf(a.distance_to(b) - ra - rb - CohesionRules.MAX_GAP - CohesionRules.EPSILON, 0.0)


## Parent index of every base in a minimum spanning tree rooted at base 0
## (Prim): of the excesses if `clamped`, else of the raw gaps beyond the
## threshold (negative within it).
static func _spanning_tree(bases: Array, clamped: bool) -> PackedInt32Array:
    var n := bases.size()
    var parent := PackedInt32Array()
    parent.resize(n)
    parent.fill(-1)
    var centers := PackedVector2Array()
    var radii := PackedFloat64Array()
    var best := PackedFloat64Array()
    for base in bases:
        centers.append(base[0])
        radii.append(base[1])
        best.append(INF)
    # The bases not in the tree yet, in order.
    var left := PackedInt32Array(range(n))
    best[0] = -INF
    while not left.is_empty():
        var pick := left[0]
        for i in left:
            if best[i] < best[pick]:
                pick = i
        left.remove_at(left.find(pick))
        var center := centers[pick]
        var radius := radii[pick]
        for i in left:
            var w := center.distance_to(centers[i]) - radius - radii[i] - CohesionRules.MAX_GAP - CohesionRules.EPSILON
            if clamped and w < 0.0:
                w = 0.0
            if w < best[i]:
                best[i] = w
                parent[i] = pick
    return parent


## A tree as [total excess of the links not touching base 0 (fixed while
## base 0 moves), [[centre, radius] of each base linked to base 0]].
static func _tree_spec(bases: Array, parent: PackedInt32Array) -> Array:
    var fixed_total := 0.0
    var linked := []
    for i in range(1, bases.size()):
        var j := parent[i]
        if j == 0:
            linked.append(bases[i])
        else:
            fixed_total += _excess(bases[i][0], bases[i][1], bases[j][0], bases[j][1])
    return [fixed_total, linked]


## A tree's total excess with base 0 (of `radius`) at `at`.
static func _tree_total(spec: Array, at: Vector2, radius: float) -> float:
    var total: float = spec[0]
    for base in spec[1]:
        total += _excess(at, radius, base[0], base[1])
    return total


## How far `bases` ([centre, radius] pairs) are from one cohesive chain: the
## total of each link's edge-to-edge gap beyond CohesionRules.MAX_GAP, along
## the minimum spanning tree of those excesses (Prim). The threshold is
## CohesionRules' own (MAX_GAP + EPSILON), so the deficit is 0 exactly when
## CohesionRules.is_coherent would say the bases are in cohesion.
static func cohesion_deficit(bases: Array) -> float:
    var n := bases.size()
    if n <= 1:
        return 0.0
    var in_tree := []
    var best := []
    in_tree.resize(n)
    best.resize(n)
    for i in n:
        in_tree[i] = false
        best[i] = INF
    best[0] = 0.0
    var total := 0.0
    for k in n:
        var pick := -1
        for i in n:
            if not in_tree[i] and (pick < 0 or best[i] < best[pick]):
                pick = i
        in_tree[pick] = true
        total += best[pick]
        for i in n:
            if not in_tree[i]:
                var gap: float = (bases[pick][0] as Vector2).distance_to(bases[i][0]) - bases[pick][1] - bases[i][1]
                var excess := maxf(gap - CohesionRules.MAX_GAP - CohesionRules.EPSILON, 0.0)
                if excess < best[i]:
                    best[i] = excess
    return total


## Largest t in [0, upper] for which `ok(t)` holds, assuming ok(0) and that
## ok is monotone (true up to some point, false beyond). Every caller's
## predicate is: allowance (cost grows along the path), physical legality (a
## prefix of a clear swept path is clear) and cohesive_reach (see there).
static func _bisect(ok: Callable, upper: float) -> float:
    var low := 0.0
    var high := upper
    for i in BISECTION_STEPS:
        var mid := (low + high) * 0.5
        if ok.call(mid):
            low = mid
        else:
            high = mid
    return low


static func _cost(from: Vector2, to: Vector2, terrain: TerrainMap, pay_terrain: bool) -> float:
    if pay_terrain and terrain:
        return terrain.movement_cost(from, to)
    return from.distance_to(to)


## True if `mover`'s base can travel straight from `from` to `to`, with
## `tolerance` allowed for float rounding at contact (0 for exact contact).
## Any path legal with tolerance 0 is legal with CONTACT_TOLERANCE, and any
## path legal with CONTACT_TOLERANCE ends where ModelPlacement finds no
## overlap: movement and validation agree by construction.
static func _legal(mover: _Mover, from: Vector2, to: Vector2, mates: Array[_Mover], obstacles: Array,
        terrain: TerrainMap, board_size: Vector2, tolerance: float) -> bool:
    if not mover.may_leave_board and not mover.shape.is_on_board(to, board_size, tolerance):
        return false
    if terrain and terrain.is_impassable_for(mover.shape, from, to, tolerance):
        return false
    for other in mates:
        if _path_hits(from, to, mover.shape, other.position, other.shape, tolerance):
            return false
    for obstacle in obstacles:
        if _path_hits(from, to, mover.shape, obstacle[0], obstacle[1], tolerance):
            return false
    return true


## True if the path from `from` to `to` brings the base into overlap with the
## base at `other`. A base that starts closer than contact (rounding at
## contact, or an invalid layout) may move along or away from it, never
## closer, and never below the shared contact tolerance.
static func _path_hits(from: Vector2, to: Vector2, shape: Footprint, other: Vector2, other_shape: Footprint,
        tolerance: float) -> bool:
    if not (shape.is_round() and other_shape.is_round()):
        var before := shape.gap(from, other_shape, other)
        if before < -tolerance:
            var after := shape.gap(to, other_shape, other)
            return after < before or after < -ModelPlacement.CONTACT_TOLERANCE
        return shape.path_hits(from, to, other_shape, other, tolerance)
    var radius := shape.radius
    var other_radius := other_shape.radius
    var contact := radius + other_radius - tolerance
    if from.distance_to(other) < contact:
        return to.distance_to(other) < from.distance_to(other) \
            or to.distance_to(other) < radius + other_radius - ModelPlacement.CONTACT_TOLERANCE
    return ModelPlacement.path_hits_base(from, to, radius, other, other_radius, tolerance)


## Outward normal of whatever blocks `mover`'s `step`: another base, impassable
## terrain or the board edge. Vector2.ZERO if nothing identifiable blocks it.
static func _blocking_normal(mover: _Mover, step: Vector2, mates: Array[_Mover], obstacles: Array,
        terrain: TerrainMap, board_size: Vector2) -> Vector2:
    var probe := mover.position + step
    var best := INF
    var normal := Vector2.ZERO
    var bases := []
    for other in mates:
        bases.append([other.position, other.shape])
    bases.append_array(obstacles)
    var best_at := Vector2.ZERO
    for base in bases:
        var gap: float = mover.shape.gap(probe, base[1], base[0])
        if not _path_hits(mover.position, probe, mover.shape, base[0], base[1], 0.0):
            continue
        # Nearest blocker wins; exact ties go to the lower x, then y, so the
        # choice never depends on the order bases are listed in.
        var at: Vector2 = base[0]
        if gap < best or (gap == best and (at.x < best_at.x or (at.x == best_at.x and at.y < best_at.y))):
            best = gap
            best_at = at
            normal = (base[1] as Footprint).normal_towards(at, mover.position)
    if normal != Vector2.ZERO:
        return normal
    if terrain and terrain.is_impassable_for(mover.shape, mover.position, probe, 0.0):
        var nearest = terrain.nearest_impassable_point(mover.position)
        if nearest != null:
            return (mover.position - nearest).normalized()
    if not mover.may_leave_board and not mover.shape.is_on_board(probe, board_size, 0.0):
        var radius := mover.shape.radius  # only models on round bases slide
        if probe.x < radius:
            return Vector2.RIGHT
        if probe.y < radius:
            return Vector2.DOWN
        if probe.x > board_size.x - radius:
            return Vector2.LEFT
        return Vector2.UP
    return Vector2.ZERO
