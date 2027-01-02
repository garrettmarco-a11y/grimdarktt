extends RefCounted
## The hookup between a match (Main) and scripted players: what the match is
## waiting for, the legal options, and giving the option chosen through the
## game's own controllers, exactly as a person's orders are given. Used by the
## game's computer opponent (ComputerController) and by the playtest bot
## (tools/playtest_bot), so both play by the same choices.
##
## The board is continuous, so movement and deployment offer a sample of legal
## positions, drawn from `sampler`.

const BotDecision := preload("BotDecision.gd")
const BotPlayer := preload("BotPlayer.gd")

## Move orders one squad may be given in an activation.
const MAX_MOVE_ORDERS := 4
## Turns on the spot offered to a vehicle, in degrees.
const TURNS := [45.0, -45.0, 90.0, -90.0, 135.0, -135.0, 180.0]
## Random positions offered for a move, besides those towards something.
const MOVE_SAMPLES := 24
## The same for driving backward, for a vehicle that can.
const REVERSE_SAMPLES := 8
## Directions in which a squad is offered to get out of its transport.
const EXIT_DIRECTIONS := 8
## Legal placements offered per squad in deployment, and tries to find them.
const DEPLOY_SAMPLES := 12
const DEPLOY_TRIES := 400
## The same for a squad arriving along the edges, where fewer places are legal.
const ARRIVAL_TRIES := 900
## Distance between the places tried one after another (_first_free_place).
const DEPLOY_GRID := 0.25
## An army whose formations take more than this part of its zone is tight.
const TIGHT_ZONE := 0.3
const QUARTER_TURN := 90 / DeploymentRules.ROTATION_STEP_DEGREES

var sampler := RandomNumberGenerator.new()

var _game: Main
var _move_orders := 0
## The check of the option last given to advance_confirm.
var _check: MovementController.MoveCheck
var _checked_option := {}


func _init(game: Main) -> void:
    _game = game


# --- Decisions ---

## The player whose choice the match is waiting for, or NO_PLAYER if it is
## waiting for none (or is not under way). Cheap, unlike next_decision.
func choosing_player() -> int:
    if _game.tactics.picking_player() != TurnManager.NO_PLAYER:
        return _game.tactics.picking_player()
    if _game.tactics.question:
        return _game.tactics.question.player
    if _game.deployment.is_deploying():
        return _game.deployment.current_player
    if _game.casualties.is_pending():
        var pending := _game.casualties.get_pending_result()
        return pending.get_allocating_player() if pending else TurnManager.NO_PLAYER
    if _game.engagement.get_declaring_squad():
        return _game.engagement.get_declaring_squad().get_player()
    if _game.activation.active_squad:
        return _game.activation.active_squad.get_player()
    if _game.turn_manager.state == TurnManager.State.IN_PHASE:
        return _game.turn_manager.active_player
    return TurnManager.NO_PLAYER


## The decision the match is waiting for, or null if it is waiting for none.
## With `check_moves` false, move options are checked only as far as is cheap
## (MovementRules.validate) and marked "unconfirmed": the caller must confirm
## the one it chooses, which can mean planning the move, before giving it as an
## order, and choose again without it if it is refused (choose_confirmed). So
## a squad is judged by where its leader would stand, as one shape, and its
## models are placed only for the move chosen.
func next_decision(check_moves := true) -> BotDecision:
    var decision := BotDecision.new()
    decision.game = _game
    var squads := _game.battle.get_squads()
    if _game.tactics.picking_player() != TurnManager.NO_PLAYER:
        decision.kind = BotDecision.Kind.PICK
        decision.player = _game.tactics.picking_player()
        for cards in Tactics.full_picks(_game.tactics.available(decision.player)):
            decision.options.append({"type": "pick", "cards": cards})
        return decision
    if _game.tactics.question:
        decision.kind = BotDecision.Kind.TACTIC
        decision.player = _game.tactics.question.player
        decision.options.append({"type": "keep"})
        for use in _game.tactics.question.uses:
            decision.options.append({"type": "tactic", "use": use})
        return decision
    if _game.deployment.is_deploying():
        decision.kind = BotDecision.Kind.DEPLOY
        decision.player = _game.deployment.current_player
        decision.options = _deploy_options()
        return decision
    if _game.casualties.is_pending():
        decision.kind = BotDecision.Kind.ALLOCATE
        decision.squad = _game.casualties.get_pending_result().target_squad
        decision.player = decision.squad.get_player()
        for id in _game.casualties.get_eligible_model_ids():
            decision.options.append({"type": "wound", "model_id": id})
        return decision
    if _game.engagement.get_declaring_squad():
        decision.kind = BotDecision.Kind.ASSAULT_TARGET
        decision.squad = _game.engagement.get_declaring_squad()
        decision.player = decision.squad.get_player()
        for target in _game.engagement.get_target_options(decision.squad):
            decision.options.append({"type": "target", "target": target})
        return decision
    if _game.activation.active_squad:
        decision.squad = _game.activation.active_squad
        decision.player = decision.squad.get_player()
        decision.options.append({"type": "end"})
        for use in _game.abilities.uses_for(decision.squad):
            decision.options.append({"type": "ability", "use": use})
        for use in _game.probe.uses_for(decision.squad):
            decision.options.append({"type": "piece", "use": use})
        match _game.turn_manager.current_phase:
            TurnManager.Phase.MOVEMENT:
                decision.kind = BotDecision.Kind.MOVE
                decision.options.append_array(_move_options(decision.squad, check_moves))
            TurnManager.Phase.SHOOTING when decision.squad.has_run:
                decision.kind = BotDecision.Kind.MOVE
                decision.options.append_array(_move_options(decision.squad, check_moves))
            TurnManager.Phase.SHOOTING:
                decision.kind = BotDecision.Kind.SHOOT
                decision.options.append_array(_shoot_options(decision.squad))
            TurnManager.Phase.CHARGE:
                decision.kind = BotDecision.Kind.CHARGE
                for target in ChargeRules.valid_targets(decision.squad, squads, _game.engagements):
                    decision.options.append({"type": "charge", "target": target})
        # Last, so that what the squad could do without them is judged first.
        for use in _game.tactics.uses_for(decision.squad):
            decision.options.append({"type": "tactic", "use": use})
        return decision
    if _game.turn_manager.state == TurnManager.State.IN_PHASE:
        decision.kind = BotDecision.Kind.ACTIVATE
        decision.player = _game.turn_manager.active_player
        for state in _game.battle.get_all_squads():
            if _game.activation.can_activate(state) == ActivationController.Result.OK:
                decision.options.append({"type": "activate", "squad": state})
        if _game.abilities.can_ask_strategist(decision.player):
            decision.options.append({"type": "strategist"})
        return decision
    return null


## Legal placements for the squad that needs most room of those the player has
## left, so that no large squad is left until there is nowhere to put it. Half
## the tries use quarter turns, which fit the zones best, or for a vehicle its
## default facing (towards the opponent's zone). An army that nearly fills its
## zone is offered only the first place that is free (_first_free_place), as is
## a squad for which chance finds no place: placed at random, the first squads
## would leave gaps too small for the last. Equal squads go by name, compared as
## text: comparing StringNames follows memory addresses, which vary between runs.
func _deploy_options() -> Array[Dictionary]:
    var options: Array[Dictionary] = []
    var player := _game.deployment.current_player
    var zone := _game.deployment.zone_for(player)
    var pending := _game.deployment.get_pending(player)
    pending.sort_custom(func(a: SquadState, b: SquadState) -> bool:
        return _room_for(a) > _room_for(b) or _room_for(a) == _room_for(b) and String(a.squad_id) < String(b.squad_id))
    var room := 0.0
    for state in pending + _game.battle.get_squads():
        if state.get_player() == player:
            room += _room_for(state)
    var transports := pending.filter(TransportRules.is_transport)
    var inside: SquadState = null
    if not transports.is_empty():
        # A transport goes first, with the squad that fills it best.
        for state in pending:
            if TransportRules.check_fit(state, transports[0]) == TransportRules.Result.OK \
                    and (inside == null or TransportRules.places_for(state) > TransportRules.places_for(inside)):
                inside = state
        pending.erase(transports[0])
        pending.push_front(transports[0])
    var is_arriving := _game.deployment.is_arriving()
    var is_tight := not is_arriving and room > zone.get_area() * TIGHT_ZONE
    for state in pending:
        zone = _game.deployment.zone_for_squad(state)
        for i in (0 if is_tight else ARRIVAL_TRIES if is_arriving else DEPLOY_TRIES):
            var at := Vector2(sampler.randf_range(zone.position.x, zone.end.x),
                sampler.randf_range(zone.position.y, zone.end.y))
            var steps := sampler.randi_range(0, DeploymentRules.STEPS_PER_TURN - 1)
            if i % 2 == 0:
                steps -= steps % QUARTER_TURN
                if state.is_vehicle():
                    steps = _game.deployment.default_steps(player)
            if _may_place(state, at, steps, zone):
                options.append({"type": "place", "squad": state, "to": at, "steps": steps})
                if options.size() == DEPLOY_SAMPLES:
                    break
        if options.is_empty():
            options.append_array(_first_free_place(state, zone))
        if not options.is_empty():
            break
    if inside:
        for option in options:
            if option.squad == transports[0]:
                option["inside"] = inside
    return options


## The first place on a fine grid, along the zone's length, where `state` may
## stand, as a list of one option; none if there is no such place. A player
## below the opponent looks from the far corner, as if the board were turned half
## round, so that neither army is packed nearer the enemy than the other. Zones
## side by side are both searched from the top left.
func _first_free_place(state: SquadState, zone: Rect2) -> Array[Dictionary]:
    var opponent := _game.deployment.zone_for(TurnManager.other_player(state.get_player()))
    var is_below := zone.position.y > opponent.position.y
    var formations := {}
    for steps in range(0, DeploymentRules.STEPS_PER_TURN, QUARTER_TURN):
        formations[steps] = PackedVector2Array(DeploymentRules.formation_positions(state, Vector2.ZERO, steps).values())
    # However it is turned, its base covers at least this much round its centre.
    var radius := state.get_leader().get_footprint().inner_reach()
    # Most places are taken, and by the same base as the place before, so a
    # look at that one first saves checking them in full.
    var taken: Array[Vector3] = []
    for squad in _game.battle.get_squads():
        for model in squad.get_living_models():
            taken.append(Vector3(model.position.x, model.position.y, model.get_footprint().inner_reach() + radius - DEPLOY_GRID / 100.0))
    for y in range(floori(zone.size.y / DEPLOY_GRID) + 1):
        for x in range(floori(zone.size.x / DEPLOY_GRID) + 1):
            var offset := Vector2(x, y) * DEPLOY_GRID
            var at := zone.end - offset if is_below else zone.position + offset
            for steps in formations:
                if _is_clear(formations[steps], at, radius, zone, taken) and _may_place(state, at, steps, zone):
                    return [{"type": "place", "squad": state, "to": at, "steps": steps}]
    return []


## False if one of the bases of `radius` at `offsets` from `at` is plainly out
## of `zone` or on one of the `taken` bases (centre, and the distance to keep):
## a quick look before _may_place. Moves the base found in the way to the front.
static func _is_clear(offsets: PackedVector2Array, at: Vector2, radius: float, zone: Rect2, taken: Array[Vector3]) -> bool:
    var inside := zone.grow(0.01 - radius)
    for offset in offsets:
        if not inside.has_point(at + offset):
            return false
    for i in taken.size():
        var base := taken[i]
        var center := Vector2(base.x, base.y) - at
        for offset in offsets:
            if offset.distance_squared_to(center) < base.z * base.z:
                taken[i] = taken[0]
                taken[0] = base
                return false
    return true


func _may_place(state: SquadState, at: Vector2, steps: int, zone: Rect2) -> bool:
    return DeploymentRules.check_placement(state, at, zone, _game.game_board.board_size, _game.terrain,
        _game.battle.get_squads(), steps, _game.deployment.barred_zone(state)) == DeploymentRules.Result.OK


## The ground `state` takes in deployment: a square for each of its models, as
## its formation spaces them.
static func _room_for(state: SquadState) -> float:
    var room := 0.0
    for model in state.get_living_models():
        room += FormationRules.room_for(model.get_footprint())
    return room


## Legal destinations: a spread of random ones, and some straight towards every
## objective and enemy squad. Each is checked as the order would be
## (MovementController.check_move), so none ends near an enemy; or, without
## `check_moves`, only by MovementRules.validate and marked "unconfirmed".
func _move_options(state: SquadState, check_moves := true) -> Array[Dictionary]:
    var options: Array[Dictionary] = []
    if _game.morale.can_regroup(state) == MoraleController.RegroupResult.OK:
        options.append({"type": "regroup"})
    if _game.movement.can_repair(state):
        for system in state.systems.repairable():
            options.append({"type": "repair", "system": system})
    for transport in _game.transports.transports_for(state):
        options.append({"type": "get_in", "transport": transport})
    if state.transport:
        return _exit_options(state, options)
    var reach := state.get_remaining_movement()
    if not _game.movement.can_order_move(state) or _move_orders >= MAX_MOVE_ORDERS:
        return options
    if reach < 0.1:
        # An Agile vehicle may still turn, for nothing.
        return _turn_options(state, options) if VehicleRules.is_agile(state) else options
    var from := state.board_position
    var points: Array[Vector2] = []
    var landmarks: Array[Vector2] = []
    for objective in _game.objectives:
        landmarks.append(objective.position)
    for other in _game.battle.get_squads():
        if other.get_player() != state.get_player():
            landmarks.append(other.board_position)
    for landmark in landmarks:
        for share in [1.0, 0.75, 0.5]:
            points.append(from + (landmark - from).limit_length(_reach_towards(state, landmark, reach) * share))
    for i in MOVE_SAMPLES:
        var direction := Vector2.from_angle(sampler.randf() * TAU)
        points.append(from + direction * _reach_towards(state, from + direction, reach) * sqrt(sampler.randf()))
    for point in points:
        if from.distance_to(point) < 0.1:
            continue
        if check_moves:
            if _game.movement.check_move(state, point) == MovementRules.Result.OK:
                options.append({"type": "move", "to": point})
        elif MovementRules.validate(state, point, TurnManager.Phase.MOVEMENT, _game.game_board.board_size, true,
                _game.terrain, _game.battle.get_squads()) == MovementRules.Result.OK:
            options.append({"type": "move", "to": point, "unconfirmed": true})
    if VehicleRules.can_reverse(state):
        _add_reverse_options(state, options, landmarks, reach, check_moves)
    return _turn_options(state, options) if state.is_vehicle() else options


## Adds the places where `state` may get out of its transport: towards every
## objective and enemy squad, and all round. None if it does not fit anywhere.
func _exit_options(state: SquadState, options: Array[Dictionary]) -> Array[Dictionary]:
    var from := state.transport.board_position
    if not _game.transports.may_get_out(state) or not _game.transports.preview_exit(state, from).is_complete:
        return options
    var directions: Array[Vector2] = []
    for objective in _game.objectives:
        directions.append(from.direction_to(objective.position))
    for other in _game.battle.get_squads():
        if other.get_player() != state.get_player():
            directions.append(from.direction_to(other.board_position))
    for i in EXIT_DIRECTIONS:
        directions.append(Vector2.from_angle(TAU * i / EXIT_DIRECTIONS))
    var hull := state.transport.get_leader().get_footprint()
    for direction in directions:
        options.append({"type": "get_out", "to": from + direction * (hull.edge_towards(direction.angle()) + TransportRules.REACH)})
    return options


## Adds places vehicle `state` may drive to backward, as _move_options does: some
## towards each of `landmarks`, some straight back, some anywhere.
func _add_reverse_options(state: SquadState, options: Array[Dictionary], landmarks: Array[Vector2], reach: float,
        check_moves: bool) -> void:
    var from := state.board_position
    var towards: Array[Vector2] = landmarks.duplicate()
    towards.append(from - Vector2.from_angle(deg_to_rad(state.facing_degrees)) * reach)
    for i in REVERSE_SAMPLES:
        towards.append(from + Vector2.from_angle(sampler.randf() * TAU) * reach)
    for point in towards:
        for share in [1.0, 0.5]:
            var to := from + (point - from).limit_length(_reach_towards(state, point, reach, true) * share)
            if from.distance_to(to) < 0.1:
                continue
            if check_moves:
                if _game.movement.check_move(state, to, true) == MovementRules.Result.OK:
                    options.append({"type": "move", "to": to, "reverse": true})
            elif MovementRules.validate(state, to, TurnManager.Phase.MOVEMENT, _game.game_board.board_size, true,
                    _game.terrain, _game.battle.get_squads(), true) == MovementRules.Result.OK:
                options.append({"type": "move", "to": to, "reverse": true, "unconfirmed": true})


## `options` with the turns on the spot vehicle `state` may make.
func _turn_options(state: SquadState, options: Array[Dictionary]) -> Array[Dictionary]:
    for degrees in TURNS:
        if _game.movement.check_turn(state, degrees) == MovementRules.Result.OK:
            options.append({"type": "turn", "degrees": _game.movement.possible_turn(state, degrees).degrees})
    return options


## True if `option` of `decision` may be given. Only a move offered unconfirmed
## (next_decision(false)) needs checking: in full, as the order would be
## (MovementController.check_move), which may plan the move. It is then
## confirmed, either way: a refused one must be dropped from the options.
func confirm(decision: BotDecision, option: Dictionary) -> bool:
    if not option.get("unconfirmed", false):
        return true
    while not advance_confirm(decision, option):
        pass
    return _check.result == MovementRules.Result.OK


## confirm in small pieces: call it until it returns true. `option` is then no
## longer marked, and confirm_failed() says whether it was refused. The move is
## always planned here, piece by piece, and the order takes that plan: planning
## a large squad's move in one go would hold the game up.
func advance_confirm(decision: BotDecision, option: Dictionary) -> bool:
    if not is_same(option, _checked_option):
        _checked_option = option
        _check = _game.movement.begin_check(decision.squad, option.to, option.get("reverse", false), true)
    if not _check.advance():
        return false
    option.erase("unconfirmed")
    _checked_option = {}
    return true


## Whether the option last confirmed was refused.
func confirm_failed() -> bool:
    return _check.result != MovementRules.Result.OK


## The index of the option `player` chooses among those that may be given.
## Refused ones are removed from `decision.options`; -1 if none are left.
func choose_confirmed(decision: BotDecision, player: BotPlayer) -> int:
    while not decision.options.is_empty():
        var index := player.choose(decision) if decision.options.size() > 1 else 0
        if index < 0 or index >= decision.options.size() or confirm(decision, decision.options[index]):
            return index
        decision.options.remove_at(index)
    return -1


## How far `state` can go with `reach` once a vehicle has turned towards `point`,
## or its rear to it to go there in `reverse`.
static func _reach_towards(state: SquadState, point: Vector2, reach: float, reverse := false) -> float:
    if not state.is_vehicle():
        return reach
    return maxf(reach - VehicleRules.turn_cost_to(state, point, reverse), 0.0) \
        / (VehicleRules.REVERSE_FACTOR if reverse else 1.0)


func _shoot_options(state: SquadState) -> Array[Dictionary]:
    var options: Array[Dictionary] = []
    var weapons := _game.shooting.weapon_options(state)
    if not _game.shooting.has_weapon_choice(state):
        weapons = weapons.slice(0, 1)
    for target in _game.shooting.valid_targets(state):
        for weapon in weapons:
            if not ShootingRules.can_bear(state, target, weapon):
                continue
            var option := {"type": "shoot", "target": target, "weapon": weapon,
                "in_range": ShootingRules.shot_outlook(state, target, _game.shooting.line_of_sight, weapon) \
                    == ShootingRules.ShotOutlook.CAN_FIRE}
            if _game.shooting.has_shots_choice(state, target, weapon):
                options.append(option.merged({"double": true}))
                option["double"] = false
            options.append(option)
    return options


# --- Orders ---

## Gives the order through the game's controllers. Returns why the game refused
## it, or "".
func apply(decision: BotDecision, option: Dictionary) -> String:
    var state := decision.squad
    match option.type:
        "pick":
            var cards: Array[Tactics.Card] = []
            cards.assign(option.cards)
            return _game.tactics.pick(decision.player, cards)
        "keep":
            return "" if _game.tactics.answer(null) else "the card could not be kept"
        "tactic":
            return "" if (_game.tactics.answer(option.use) if _game.tactics.question else _game.tactics.play(option.use)) \
                else "the card could not be played"
        "place":
            var deployment := _game.deployment
            deployment.select_squad(option.squad)
            if option.has("inside") and not deployment.load_squad(option.inside):
                return "the squad could not start inside"
            deployment.rotate(option.steps - deployment.get_rotation_steps(decision.player))
            return _refusal(DeploymentRules.Result, deployment.place(option.to))
        "activate":
            _move_orders = 0
            return _refusal(ActivationController.Result, _game.activation.activate(option.squad))
        "end":
            return "" if _game.activation.end_activation() else "the activation did not end"
        "regroup":
            return _refusal(MoraleController.RegroupResult, _game.morale.regroup(state))
        "move":
            _move_orders += 1
            return _refusal(MovementRules.Result, _game.movement.order_move(state, option.to,
                option.get("reverse", false)))
        "get_in":
            return _refusal(TransportRules.Result, _game.transports.get_in(state, option.transport))
        "get_out":
            return _refusal(TransportRules.Result, _game.transports.get_out(state, option.to))
        "turn":
            _move_orders += 1
            return _refusal(MovementRules.Result, _game.movement.order_turn(state, option.degrees))
        "repair":
            return "" if _game.movement.repair(state, option.system) else "the repair was not accepted"
        "shoot":
            if not _game.shooting.select_weapon(state, option.weapon):
                return "the weapon could not be chosen"
            return _refusal(ShootingRules.OrderResult, _game.shooting.order_shot(state, option.target,
                option.get("double", false)))
        "ability":
            return "" if _game.abilities.apply(option.use) else "the ability could not be used"
        "piece":
            return "" if _game.probe.apply(option.use) else "the Probe piece could not be used"
        "strategist":
            return "" if _game.abilities.ask_strategist(decision.player) else "the strategist could not be asked"
        "charge":
            return _refusal(ChargeRules.Result, _game.charge.declare_charge(state, option.target))
        "target":
            return "" if _game.engagement.declare_target(state, option.target) else "the target was not accepted"
        "wound":
            return _refusal(DamageRules.AllocationResult, _game.casualties.allocate_wound(option.model_id))
    return "unknown option type %s" % option.type


## The name of `result` in `results` (an enum whose 0 is OK), or "" for OK.
static func _refusal(results: Dictionary, result: int) -> String:
    return "" if result == 0 else String(results.find_key(result))
