extends RefCounted
## Plays one whole match without a screen: builds the ordinary match scene from
## a scenario, asks a BotPlayer for every decision, gives the order through the
## game's own controllers, checks the rules after each one, and returns a
## record. The match stops at its first problem.
##
## Everything random (dice, sampled positions, random players) comes from
## `match_seed`, so the same seed, players, scenario, commit and Godot version
## replay the same match.

const BotChecks := preload("BotChecks.gd")
const BotDecision := preload("BotDecision.gd")
const BotPlayer := preload("BotPlayer.gd")
const MATCH_SCENE := "res://scenes/core/Main.tscn"
const PLAYERS := {
    "random": preload("RandomBot.gd"),
    "objective": preload("ObjectiveBot.gd"),
    "aggressive": preload("AggressiveBot.gd"),
}

## Frames with nothing to decide before the match counts as stuck (the game
## itself needs one now and then, between rounds in which nobody can act).
const STUCK_FRAMES := 10
## Far more decisions than any real match needs (about 100 a round at most).
const MAX_DECISIONS := 5000
## Move orders one squad may be given in an activation.
const MAX_MOVE_ORDERS := 4
## Random positions offered for a move, besides those towards something.
const MOVE_SAMPLES := 24
## Legal placements offered per squad in deployment, and tries to find them.
const DEPLOY_SAMPLES := 12
const DEPLOY_TRIES := 400
const CONDITIONS := ["steady", "shaken", "broken"]


## Every error Godot logs while the match runs.
class ErrorLog extends Logger:
    var entries := PackedStringArray()
    var _mutex := Mutex.new()

    func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool,
            error_type: int, _backtraces: Array[ScriptBacktrace]) -> void:
        if error_type == ERROR_TYPE_WARNING:
            return
        _mutex.lock()
        entries.append("%s (%s:%d in %s)" % [rationale if rationale else code, file, line, function])
        _mutex.unlock()


## Called with the match (Main) after every order, before the checks. For
## tests, which use it to plant faults.
var after_order := Callable()
## One line per decision.
var trace := PackedStringArray()

var _game: Main
var _players := {}
var _sampler := RandomNumberGenerator.new()
var _errors := ErrorLog.new()
var _record := {}
var _problems := PackedStringArray()
var _move_orders := 0
var _fingerprint := ""


## Plays `scenario` with players named in PLAYERS and returns the record.
func play(tree: SceneTree, scenario: ScenarioData, scenario_id: String, p1: String, p2: String,
        match_seed: int) -> Dictionary:
    OS.add_logger(_errors)
    _record = {"scenario": scenario_id, "p1": p1, "p2": p2, "seed": match_seed, "status": "finished", "problem": "",
        "winner": -1, "score": [0, 0], "rounds": [], "decisions": 0, "choices": {}, "models_left": {}, "lost_in_round": {},
        "stats": {"moves": 0, "moves_short": 0, "regroups": 0, "shots": {}, "shooting_passes": 0, "auto_passes": 0,
            "charges": 0, "charges_successful": 0}}
    _players = {TurnManager.PLAYER_ONE: _new_player(p1, match_seed, "p1"),
        TurnManager.PLAYER_TWO: _new_player(p2, match_seed, "p2")}
    _sampler.seed = _derived_seed(match_seed, "positions")
    _game = load(MATCH_SCENE).instantiate()
    _game.scenario = scenario
    tree.root.add_child(_game)
    var dice := DiceRoller.new(_derived_seed(match_seed, "dice"))
    for controller in [_game.shooting, _game.charge, _game.engagement, _game.morale]:
        controller.dice = dice
    _follow_events()
    await _run(tree)
    for state in _all_squads():
        _record.models_left[String(state.squad_id)] = state.get_model_count()
    _record["fingerprint"] = _fingerprint
    tree.root.remove_child(_game)
    _game.queue_free()
    await tree.process_frame
    OS.remove_logger(_errors)
    return _record


func _run(tree: SceneTree) -> void:
    var idle_frames := 0
    _find_problems()
    while _record.status == "finished" and not _game.turn_manager.is_game_over():
        var decision := _next_decision()
        if decision == null or decision.options.is_empty():
            idle_frames += 1
            if idle_frames > STUCK_FRAMES:
                _stop("stuck", "nothing to decide, but the match is not over")
            await tree.process_frame
            continue
        idle_frames = 0
        if _record.decisions >= MAX_DECISIONS:
            _stop("stuck", "still not over after %d decisions" % MAX_DECISIONS)
            return
        var index := 0
        if decision.options.size() > 1:
            var kind := BotDecision.kind_name(decision.kind)
            _record.choices[kind] = _record.choices.get(kind, 0) + 1
            index = _players[decision.player].choose(decision)
            if index < 0 or index >= decision.options.size():
                _stop("failed", "player %d chose option %d of %d" % [decision.player, index, decision.options.size()])
                return
        _give_order(decision, decision.options[index])
    if _record.status == "finished":
        var result := _game.objective_scoring.result
        for problem in BotChecks.final_result(result, _game.objective_scoring.scores):
            _stop("failed", problem)
        if result:
            _record.winner = result.winner
            _record.score = [result.scores[TurnManager.PLAYER_ONE], result.scores[TurnManager.PLAYER_TWO]]


func _give_order(decision: BotDecision, option: Dictionary) -> void:
    var line := "%s P%d %s%s" % [_when(), decision.player, "%s: " % decision.squad.squad_id if decision.squad else "",
        BotDecision.describe(option)]
    trace.append(line)
    _record.decisions += 1
    var refusal := _apply(decision, option)
    if refusal:
        _problems.append("the game refused a legal order (%s): %s" % [refusal, line])
    if after_order.is_valid():
        after_order.call(_game)
    _find_problems()
    _fingerprint = (_fingerprint + line + _state_text()).sha256_text()


# --- Decisions ---

## The decision the match is waiting for, or null if it is waiting for none.
func _next_decision() -> BotDecision:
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
                decision.options.append_array(_move_options(decision.squad))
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
## quarter turns, which fit the zones best.
func _deploy_options() -> Array[Dictionary]:
    var options: Array[Dictionary] = []
    var player := _game.deployment.current_player
    var zone := _game.deployment.zone_for(player)
    for state in _game.deployment.get_pending(player):
        var found := 0
        for i in DEPLOY_TRIES:
            var at := Vector2(_sampler.randf_range(zone.position.x, zone.end.x),
                _sampler.randf_range(zone.position.y, zone.end.y))
            var steps := _sampler.randi_range(0, DeploymentRules.STEPS_PER_TURN - 1)
            if i % 2 == 0:
                steps -= steps % (90 / DeploymentRules.ROTATION_STEP_DEGREES)
            if DeploymentRules.check_placement(state, at, zone, _game.game_board.board_size, _game.terrain,
                    _game.battle.get_squads(), steps) == DeploymentRules.Result.OK:
                options.append({"type": "place", "squad": state, "to": at, "steps": steps})
                found += 1
                if found == DEPLOY_SAMPLES:
                    break
    return options


## Legal destinations: a spread of random ones, and some straight towards every
## objective and enemy squad.
func _move_options(state: SquadState) -> Array[Dictionary]:
    var options: Array[Dictionary] = []
    if _game.morale.can_regroup(state) == MoraleController.RegroupResult.OK:
        options.append({"type": "regroup"})
    var reach := state.get_remaining_movement()
    if not _game.movement.can_order_move(state) or _move_orders >= MAX_MOVE_ORDERS or reach < 0.1:
        return options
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
            points.append(from + (landmark - from).limit_length(reach * share))
    for i in MOVE_SAMPLES:
        points.append(from + Vector2.from_angle(_sampler.randf() * TAU) * reach * sqrt(_sampler.randf()))
    for point in points:
        if from.distance_to(point) >= 0.1 and MovementRules.validate(state, point, TurnManager.Phase.MOVEMENT,
                _game.game_board.board_size, true, _game.terrain, _game.battle.get_squads()) == MovementRules.Result.OK:
            options.append({"type": "move", "to": point})
    return options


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
func _apply(decision: BotDecision, option: Dictionary) -> String:
    var state := decision.squad
    var stats: Dictionary = _record.stats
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
            if decision.kind == BotDecision.Kind.SHOOT:
                stats.shooting_passes += 1
            return "" if _game.activation.end_activation() else "the activation did not end"
        "regroup":
            stats.regroups += 1
            return _refusal(MoraleController.RegroupResult, _game.morale.regroup(state))
        "move":
            _move_orders += 1
            stats.moves += 1
            var was_coherent := CohesionRules.is_coherent(state)
            var result := _game.movement.order_move(state, option.to)
            if state.board_position.distance_to(option.to) > MovementRules.EPSILON:
                stats.moves_short += 1
            if was_coherent and not CohesionRules.is_coherent(state):
                _problems.append("an ordinary move broke %s's cohesion" % state.squad_id)
            return _refusal(MovementRules.Result, result)
        "shoot":
            stats.shots[option.weapon.weapon_name] = stats.shots.get(option.weapon.weapon_name, 0) + 1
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


# --- Watching the match ---

func _follow_events() -> void:
    var stats: Dictionary = _record.stats
    _game.shooting.squad_auto_passed.connect(func(_state: SquadState) -> void: stats.auto_passes += 1)
    _game.charge.charge_resolved.connect(func(result: ChargeResult) -> void:
        stats.charges += 1
        if result.succeeded:
            stats.charges_successful += 1)
    _game.battle.squad_removed.connect(func(state: SquadState) -> void:
        _record.lost_in_round[String(state.squad_id)] = _game.turn_manager.turn_number)
    _game.objective_scoring.round_scored.connect(_on_round_scored)


func _on_round_scored(score: VictoryRules.RoundScore) -> void:
    var previous := VictoryRules.zero_scores()
    for earlier in _record.rounds:
        previous[TurnManager.PLAYER_ONE] += earlier.points[0]
        previous[TurnManager.PLAYER_TWO] += earlier.points[1]
    _problems.append_array(BotChecks.round_score(_game, score, previous))
    var control := {}
    for entry in score.entries:
        control[entry.objective.display_name] = entry.status.player
    var conditions := {}
    for state in _game.battle.get_squads():
        conditions[String(state.squad_id)] = CONDITIONS[state.morale_status]
    _record.rounds.append({"points": [score.points[TurnManager.PLAYER_ONE], score.points[TurnManager.PLAYER_TWO]],
        "control": control, "conditions": conditions})


## Stops the match if anything is wrong now.
func _find_problems() -> void:
    if not _game.casualties.is_pending():
        _problems.append_array(BotChecks.battlefield(_game))
    for error in _errors.entries:
        _problems.append("Godot logged an error: %s" % error)
    if not _problems.is_empty():
        _stop("failed", "; ".join(_problems))


func _stop(status: String, problem: String) -> void:
    if _record.status == "finished":
        _record.status = status
        _record.problem = "%s: %s" % [_when(), problem]


func _when() -> String:
    if _game.turn_manager.turn_number == 0:
        return "Deployment"
    return "Round %d %s" % [_game.turn_manager.turn_number, TurnManager.phase_to_string(_game.turn_manager.current_phase)]


## Everything about the squads that play can change, as text.
func _state_text() -> String:
    var text := ""
    for state in _game.battle.get_squads():
        text += "%s %d" % [state.squad_id, state.morale_status]
        for model in state.get_living_models():
            text += " %d:%d:%.6f:%.6f" % [model.model_id, model.wounds_remaining, model.position.x, model.position.y]
    return text


## Every squad of the match, lost or not.
func _all_squads() -> Array[SquadState]:
    var squads := _game.deployment.get_deployed()
    for player in _players:
        squads.append_array(_game.deployment.get_pending(player))
    return squads


static func _new_player(player_name: String, match_seed: int, seat: String) -> BotPlayer:
    var player: BotPlayer = PLAYERS[player_name].new()
    player.rng.seed = _derived_seed(match_seed, seat)
    return player


## A separate, repeatable, non-negative seed for each use within a match.
static func _derived_seed(match_seed: int, use: String) -> int:
    return hash("%d %s" % [match_seed, use])
