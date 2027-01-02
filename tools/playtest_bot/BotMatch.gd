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
const BotDecision := preload("res://scripts/computer/BotDecision.gd")
const BotPlayer := preload("res://scripts/computer/BotPlayer.gd")
const MatchDecisions := preload("res://scripts/computer/MatchDecisions.gd")
const MATCH_SCENE := "res://scenes/core/Main.tscn"
const PLAYERS := {
    "random": preload("RandomBot.gd"),
    "objective": preload("res://scripts/computer/ObjectiveBot.gd"),
    "aggressive": preload("res://scripts/computer/AggressiveBot.gd"),
}

## name -> the SeatSettings.TestVehicle and, for a speeder, its gun.
const TEST_VEHICLES := {
    "transport": [SeatSettings.TestVehicle.TRANSPORT, 0],
    "tank": [SeatSettings.TestVehicle.TANK, 0],
    "speeder_hunter": [SeatSettings.TestVehicle.SPEEDER, 0],
    "speeder_harasser": [SeatSettings.TestVehicle.SPEEDER, 1],
    "walker": [SeatSettings.TestVehicle.WALKER, 0],
}

## Frames with nothing to decide before the match counts as stuck (the game
## itself needs one now and then, between rounds in which nobody can act).
const STUCK_FRAMES := 10
## Far more decisions than any real match needs (about 100 a round at most).
const MAX_DECISIONS := 5000
const CONDITIONS := ["steady", "shaken", "broken"]
## What a match with transports also counts.
const TRANSPORT_STATS := {"got_in": 0, "got_out": 0, "got_out_late": 0, "passengers_lost": 0}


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
## Called with the match once its seats are set, before it starts (run_campaign.gd).
var before_start := Callable()
## player -> the ArmyData it fields, for a match with a size; empty to pick.
var armies := {}
## The vehicles both players' test armies add (names in TEST_VEHICLES).
var test_vehicles := PackedStringArray()
## Whether both players pick and play tactics cards.
var tactics := false
## One line per decision.
var trace := PackedStringArray()

var _game: Main
var _players := {}
var _decisions: MatchDecisions
var _errors := ErrorLog.new()
var _record := {}
var _problems := PackedStringArray()
var _fingerprint := ""


## Plays `scenario` with players named in PLAYERS, each side with an armored
## walker if asked, and returns the record. `forces` are both players' forces,
## as SeatSettings.Force; with a `size` (a name in ArmyRules.SIZES) each fields
## one of its faction's ready-made armies of that size instead, picked by the
## seed, or the one `armies` holds for it.
func play(tree: SceneTree, scenario: ScenarioData, scenario_id: String, p1: String, p2: String,
        match_seed: int, armored_walkers := false,
        forces := [SeatSettings.Force.STANDARD, SeatSettings.Force.STANDARD], size := "") -> Dictionary:
    OS.add_logger(_errors)
    _record = {"scenario": scenario_id, "p1": p1, "p2": p2, "seed": match_seed, "status": "finished", "problem": "",
        "winner": -1, "score": [0, 0], "rounds": [], "decisions": 0, "choices": {}, "models_left": {}, "lost_in_round": {},
        "acted_first": [],
        "stats": {"moves": 0, "moves_short": 0, "regroups": 0, "shots": {}, "shooting_passes": 0, "auto_passes": 0,
            "charges": 0, "charges_successful": 0}}
    if armored_walkers:
        _record["armored_walkers"] = true
    var factions: bool = forces != [SeatSettings.Force.STANDARD, SeatSettings.Force.STANDARD]
    if factions:
        _record["forces"] = forces.map(func(f: int) -> String: return SeatSettings.Force.keys()[f].to_lower())
    if size:
        _record["size"] = size.to_lower()
    if not test_vehicles.is_empty():
        _record["vehicles"] = Array(test_vehicles)
    if armored_walkers or factions or not test_vehicles.is_empty():
        _record.stats.merge({"turns": 0, "repairs": 0, "left_combat": 0, "walker_charges": 0, "system_damage": {},
            "walkers_destroyed": 0, "explosions": 0, "catastrophic_destructions": 0, "blast_removed": 0,
            "blast_wounds": 0})
    if "transport" in test_vehicles:
        _record.stats.merge(TRANSPORT_STATS)
    _players = {TurnManager.PLAYER_ONE: _new_player(p1, match_seed, "p1"),
        TurnManager.PLAYER_TWO: _new_player(p2, match_seed, "p2")}
    _game = load(MATCH_SCENE).instantiate()
    _game.scenario = scenario
    _game.seats.armored_walkers = armored_walkers
    _game.seats.tactics = tactics
    if tactics:
        _record.stats.merge({"picked": {"p1": [], "p2": []}, "tactics": {}})
    _game.seats.set_force(TurnManager.PLAYER_ONE, forces[0])
    _game.seats.set_force(TurnManager.PLAYER_TWO, forces[1])
    if not test_vehicles.is_empty():
        add_test_vehicles(_game.seats, test_vehicles)
    if size:
        _game.seats.match_size = ArmyRules.SIZES[size]
        for player in [TurnManager.PLAYER_ONE, TurnManager.PLAYER_TWO]:
            var faction := _game.seats.get_force_data(player)
            var army := _pick_army(faction, player, match_seed) if faction else null
            _game.seats.set_army(player, army)
            if army:
                _record.get_or_add("armies", {})["p%d" % player] = army.army_name
                if ArmyRules.transports_in(army) > 0:
                    _record.stats.merge(TRANSPORT_STATS)
    # The first pair of relays is rolled as the match is set up.
    _game.relays.dice = DiceRoller.new(_derived_seed(match_seed, "relays"))
    if before_start.is_valid():
        before_start.call(_game)
    tree.root.add_child(_game)
    _decisions = MatchDecisions.new(_game)
    _decisions.sampler.seed = _derived_seed(match_seed, "positions")
    var dice := DiceRoller.new(_derived_seed(match_seed, "dice"))
    for controller in [_game.turn_manager, _game.shooting, _game.charge, _game.engagement, _game.morale, _game.casualties,
            _game.tactics]:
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


## Has both players field the test army with the vehicles `named`.
static func add_test_vehicles(seats: SeatSettings, named: PackedStringArray) -> void:
    for player in [TurnManager.PLAYER_ONE, TurnManager.PLAYER_TWO]:
        seats.set_test_army(player, true)
        for vehicle in named:
            seats.set_test_vehicle(player, TEST_VEHICLES[vehicle][0], true)
            if TEST_VEHICLES[vehicle][0] == SeatSettings.TestVehicle.SPEEDER:
                seats.set_speeder_gun(player, TEST_VEHICLES[vehicle][1])


func _pick_army(faction: ForceData, player: int, match_seed: int) -> ArmyData:
    if armies.has(player):
        return armies[player]
    var ready := faction.ready_made.filter(func(army: ArmyData) -> bool: return army.size == _game.seats.match_size)
    return ready[posmod(_derived_seed(match_seed, "army%d" % player), ready.size())]


func _run(tree: SceneTree) -> void:
    var idle_frames := 0
    _find_problems()
    while _record.status == "finished" and not _game.turn_manager.is_game_over():
        var decision := _decisions.next_decision(false)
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
            index = _decisions.choose_confirmed(decision, _players[decision.player])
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
    var refusal := _give_and_count(decision, option)
    if refusal:
        _problems.append("the game refused a legal order (%s): %s" % [refusal, line])
    if after_order.is_valid():
        after_order.call(_game)
    _find_problems()
    _fingerprint = (_fingerprint + line + _state_text()).sha256_text()


# --- Watching the match ---

## Gives the order and counts it. Returns why the game refused it, or "".
func _give_and_count(decision: BotDecision, option: Dictionary) -> String:
    var state := decision.squad
    var stats: Dictionary = _record.stats
    match option.type:
        "end":
            if decision.kind == BotDecision.Kind.SHOOT:
                stats.shooting_passes += 1
        "regroup":
            stats.regroups += 1
        "shoot":
            stats.shots[option.weapon.weapon_name] = stats.shots.get(option.weapon.weapon_name, 0) + 1
        "turn":
            stats.turns += 1
        "repair":
            stats.repairs += 1
        "get_in":
            stats.got_in += 1
        "get_out":
            stats.got_out += 1
            if TransportRules.has_moved(state.transport):
                stats.got_out_late += 1
    if option.type != "move":
        return _decisions.apply(decision, option)
    stats.moves += 1
    var was_coherent := CohesionRules.is_coherent(state)
    var refusal := _decisions.apply(decision, option)
    if state.board_position.distance_to(option.to) > MovementRules.EPSILON:
        stats.moves_short += 1
    if state.left_combat_this_turn:
        stats.left_combat += 1
    if was_coherent and not CohesionRules.is_coherent(state):
        _problems.append("an ordinary move broke %s's cohesion" % state.squad_id)
    if not refusal:
        _problems.append_array(BotChecks.movement_gap(_game, state))
    return refusal


func _follow_events() -> void:
    var stats: Dictionary = _record.stats
    if tactics:
        _game.tactics.picks_completed.connect(func() -> void:
            for player in [TurnManager.PLAYER_ONE, TurnManager.PLAYER_TWO]:
                stats.picked["p%d" % player] = _game.tactics.hand(player).map(Tactics.name_of))
        _game.tactics.tactic_played.connect(func(play: TacticsController.Play) -> void:
            var card := Tactics.name_of(play.use.card)
            stats.tactics[card] = stats.tactics.get(card, 0) + 1)
    # How often each ability was used, by name.
    stats.abilities = {}
    var count_use := func(ability_name: String) -> void:
        stats.abilities[ability_name] = stats.abilities.get(ability_name, 0) + 1
    _game.abilities.ability_used.connect(func(use: AbilityController.Use) -> void: count_use.call(AbilityText.NAMES[use.ability]))
    _game.probe.piece_used.connect(func(use: ProbeController.Use) -> void:
        count_use.call("Probe piece: %s%s" % [ProbeController.Kind.keys()[use.kind].to_lower(), ", failed" if use.failed else ""]))
    _game.shooting.target_marked.connect(func(_firing: SquadState, _target: SquadState) -> void: count_use.call("Mark"))
    _game.charge.charge_resolved.connect(func(result: ChargeResult) -> void:
        if result.aura:
            count_use.call("Aura"))
    _game.shooting.squad_auto_passed.connect(func(_state: SquadState) -> void: stats.auto_passes += 1)
    _game.charge.charge_resolved.connect(func(result: ChargeResult) -> void:
        stats.charges += 1
        if result.charger.is_vehicle():
            stats.walker_charges += 1
        if result.succeeded:
            stats.charges_successful += 1)
    var count_damage := func(result: CombatResult) -> void:
        if result.warded_by:
            count_use.call("Ward")
        if result.system_damage:
            var what := "%s %s" % [VehicleSystems.SEVERITY_NAMES[result.system_damage.severity],
                VehicleSystems.SYSTEM_NAMES[result.system_damage.system].to_lower()]
            stats.system_damage[what] = stats.system_damage.get(what, 0) + 1
    if stats.has("walkers_destroyed"):
        _game.casualties.vehicle_destroyed.connect(_count_destruction)
    if stats.has("passengers_lost"):
        # Counted once those without room are known.
        _game.casualties.resolved.connect(func(result: CombatResult) -> void:
            if result.destruction:
                stats.passengers_lost += result.destruction.passengers_removed())
        _game.engagement.engagement_resolved.connect(func(outcome: EngagementOutcome) -> void:
            for strike in outcome.results:
                if strike.destruction:
                    stats.passengers_lost += strike.destruction.passengers_removed())
    _game.casualties.resolved.connect(count_damage)
    _game.casualties.queue_resolved.connect(func(results: Array[CombatResult]) -> void: results.map(count_damage))
    _game.battle.squad_removed.connect(func(state: SquadState) -> void:
        _record.lost_in_round[String(state.squad_id)] = _game.turn_manager.turn_number)
    _game.turn_manager.priority_rolled.connect(func(_turn: int, player: int, _rolls: Array) -> void:
        _record.acted_first.append(player))
    _game.objective_scoring.round_scored.connect(_on_round_scored)


## Counts a destroyed walker, whether it exploded, and what its blast (and any
## blast it set off) did.
func _count_destruction(destruction: ExplosionRules.Destruction) -> void:
    var stats: Dictionary = _record.stats
    stats.walkers_destroyed += 1
    if destruction.is_catastrophic():
        stats.catastrophic_destructions += 1
    if not destruction.exploded:
        return
    stats.explosions += 1
    for hit in destruction.hits:
        stats.blast_wounds += hit.wounds_lost
        stats.blast_removed += hit.removed
        if hit.destruction:
            _count_destruction(hit.destruction)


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
    for state in _game.battle.get_all_squads():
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
    for state in _game.battle.get_all_squads():
        text += "%s %d" % [state.squad_id, state.morale_status]
        for model in state.get_living_models():
            text += " %d:%d:%.6f:%.6f" % [model.model_id, model.wounds_remaining, model.position.x, model.position.y]
        if state.is_vehicle():
            text += " facing %.6f systems %s" % [state.facing_degrees, VehicleSystems.System.values().map(
                func(system: int) -> int: return state.systems.severity_of(system))]
    return text


## Every squad of the match, lost or not.
func _all_squads() -> Array[SquadState]:
    var squads := _game.deployment.get_deployed()
    for player in _players:
        squads.append_array(_game.deployment.get_pending(player))
        squads.append_array(_game.deployment.get_waiting(player))
    return squads


static func _new_player(player_name: String, match_seed: int, seat: String) -> BotPlayer:
    var player: BotPlayer = PLAYERS[player_name].new()
    player.rng.seed = _derived_seed(match_seed, seat)
    return player


## A separate, repeatable, non-negative seed for each use within a match.
static func _derived_seed(match_seed: int, use: String) -> int:
    return hash("%d %s" % [match_seed, use])
