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

## Move orders one squad may be given in an activation.
const MAX_MOVE_ORDERS := 4
## Turns on the spot offered to a vehicle, in degrees.
const TURNS := [45.0, -45.0, 90.0, -90.0, 135.0, -135.0, 180.0]
## Random positions offered for a move, besides those towards something.
const MOVE_SAMPLES := 24
## Legal placements offered per squad in deployment, and tries to find them.
const DEPLOY_SAMPLES := 12
const DEPLOY_TRIES := 400

var sampler := RandomNumberGenerator.new()

var _game: Main
var _move_orders := 0


func _init(game: Main) -> void:
    _game = game


# --- Decisions ---

## The player whose choice the match is waiting for, or NO_PLAYER if it is
## waiting for none (or is not under way). Cheap, unlike next_decision.
func choosing_player() -> int:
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
## each before judging it, which can mean planning the move, so the work can be
## spread over frames (ComputerController).
func next_decision(check_moves := true) -> BotDecision:
    var decision := BotDecision.new()
    decision.game = _game
    var squads := _game.battle.get_squads()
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
        match _game.turn_manager.current_phase:
            TurnManager.Phase.MOVEMENT:
                decision.kind = BotDecision.Kind.MOVE
                decision.options.append_array(_move_options(decision.squad, check_moves))
            TurnManager.Phase.SHOOTING:
                decision.kind = BotDecision.Kind.SHOOT
                decision.options.append_array(_shoot_options(decision.squad))
            TurnManager.Phase.CHARGE:
                decision.kind = BotDecision.Kind.CHARGE
                for target in ChargeRules.valid_targets(decision.squad, squads, _game.engagements):
                    decision.options.append({"type": "charge", "target": target})
        return decision
    if _game.turn_manager.state == TurnManager.State.IN_PHASE:
        decision.kind = BotDecision.Kind.ACTIVATE
        decision.player = _game.turn_manager.active_player
        for state in squads:
            if _game.activation.can_activate(state) == ActivationController.Result.OK:
                decision.options.append({"type": "activate", "squad": state})
        return decision
    return null


## Legal placements for each squad the player has left. Half the tries use
## quarter turns, which fit the zones best, or for a vehicle its default
## facing (towards the opponent's zone).
func _deploy_options() -> Array[Dictionary]:
    var options: Array[Dictionary] = []
    var player := _game.deployment.current_player
    var zone := _game.deployment.zone_for(player)
    for state in _game.deployment.get_pending(player):
        var found := 0
        for i in DEPLOY_TRIES:
            var at := Vector2(sampler.randf_range(zone.position.x, zone.end.x),
                sampler.randf_range(zone.position.y, zone.end.y))
            var steps := sampler.randi_range(0, DeploymentRules.STEPS_PER_TURN - 1)
            if i % 2 == 0:
                steps -= steps % (90 / DeploymentRules.ROTATION_STEP_DEGREES)
                if state.is_vehicle():
                    steps = _game.deployment.default_vehicle_steps(player)
            if DeploymentRules.check_placement(state, at, zone, _game.game_board.board_size, _game.terrain,
                    _game.battle.get_squads(), steps) == DeploymentRules.Result.OK:
                options.append({"type": "place", "squad": state, "to": at, "steps": steps})
                found += 1
                if found == DEPLOY_SAMPLES:
                    break
    return options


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
    return _turn_options(state, options) if state.is_vehicle() else options


## `options` with the turns on the spot vehicle `state` may make.
static func _turn_options(state: SquadState, options: Array[Dictionary]) -> Array[Dictionary]:
    for degrees in TURNS:
        if MovementRules.validate_turn(state, degrees, TurnManager.Phase.MOVEMENT) == MovementRules.Result.OK:
            options.append({"type": "turn", "degrees": degrees})
    return options


## True if `option` of `decision` may be given. Only a move offered unconfirmed
## (next_decision(false)) needs checking: in full, as the order would be
## (MovementController.check_move), which may plan the move. It is then
## confirmed, either way: a refused one must be dropped from the options.
func confirm(decision: BotDecision, option: Dictionary) -> bool:
    if not option.get("unconfirmed", false):
        return true
    option.erase("unconfirmed")
    return _game.movement.check_move(decision.squad, option.to) == MovementRules.Result.OK


## How much of `reach` is left once a vehicle has turned towards `point`.
static func _reach_towards(state: SquadState, point: Vector2, reach: float) -> float:
    return maxf(reach - VehicleRules.turn_cost_to(state, point), 0.0) if state.is_vehicle() else reach


func _shoot_options(state: SquadState) -> Array[Dictionary]:
    var options: Array[Dictionary] = []
    var weapons := _game.shooting.weapon_options(state)
    if not _game.shooting.has_weapon_choice(state):
        weapons = weapons.slice(0, 1)
    for target in _game.shooting.valid_targets(state):
        for weapon in weapons:
            options.append({"type": "shoot", "target": target, "weapon": weapon,
                "in_range": ShootingRules.shot_outlook(state, target, _game.shooting.line_of_sight, weapon) \
                    == ShootingRules.ShotOutlook.CAN_FIRE})
    return options


# --- Orders ---

## Gives the order through the game's controllers. Returns why the game refused
## it, or "".
func apply(decision: BotDecision, option: Dictionary) -> String:
    var state := decision.squad
    match option.type:
        "place":
            var deployment := _game.deployment
            deployment.select_squad(option.squad)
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
            return _refusal(MovementRules.Result, _game.movement.order_move(state, option.to))
        "turn":
            _move_orders += 1
            return _refusal(MovementRules.Result, _game.movement.order_turn(state, option.degrees))
        "repair":
            return "" if _game.movement.repair(state, option.system) else "the repair was not accepted"
        "shoot":
            if not _game.shooting.select_weapon(state, option.weapon):
                return "the weapon could not be chosen"
            return _refusal(ShootingRules.OrderResult, _game.shooting.order_shot(state, option.target))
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
