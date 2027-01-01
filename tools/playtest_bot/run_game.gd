extends SceneTree
## Plays whole matches through the game's own computer opponent
## (ComputerController) as the running game does, waits, gliding models and
## rolling dice included, but with the clock run as fast as it will go. Reports
## any match that got stuck, gave a refused order or ended a computer move
## within 1 of an enemy (BotChecks.movement_gap). See README.md.
##
##   godot --headless --path . -s res://tools/playtest_bot/run_game.gd -- --matches=10 --seed=1
##
## Plays --matches of each scenario with each mix of computer styles. With
## --people, also with random orders standing in for a person in either seat or
## both. With --forces, plays every pairing of the forces instead of only the
## Standard one, on each scenario. Exits with 0 if every match finished cleanly, else 1.

const SCENARIOS := ["res://data/scenarios/fixed_scenario.tres", "res://data/scenarios/offset_front.tres",
    "res://data/scenarios/long_front.tres", "res://data/scenarios/opposite_corners.tres",
    "res://data/scenarios/dead_signal.tres"]
const RandomBot := preload("RandomBot.gd")
const BotMatch := preload("BotMatch.gd")
const BotChecks := preload("BotChecks.gd")
## Seconds of match time each frame stands for.
const FRAME := 0.05
## Frames without an order before a match counts as stuck: a minute of match time.
const STUCK_FRAMES := 1200


## Counts the errors Godot logs (a refused order is one).
class ErrorLog extends Logger:
    var count := 0

    func _log_error(_function: String, _file: String, _line: int, _code: String, _rationale: String, _editor_notify: bool,
            error_type: int, _backtraces: Array[ScriptBacktrace]) -> void:
        if error_type != ERROR_TYPE_WARNING:
            count += 1


var _errors := ErrorLog.new()


func _initialize() -> void:
    _main.call_deferred()


func _main() -> void:
    var matches := 10
    var first_seed := 1
    var people := false
    var walkers := false
    var vehicles := false
    var tactics := false
    var forces := [SeatSettings.Force.STANDARD]
    for argument in OS.get_cmdline_user_args():
        if argument == "--people":
            people = true
        elif argument == "--walkers":
            walkers = true
        elif argument == "--vehicles":
            vehicles = true
        elif argument == "--tactics":
            tactics = true
        elif argument == "--forces":
            forces = SeatSettings.Force.values()
        elif argument.begins_with("--matches=") and argument.get_slice("=", 1).is_valid_int():
            matches = int(argument.get_slice("=", 1))
        elif argument.begins_with("--seed=") and argument.get_slice("=", 1).is_valid_int():
            first_seed = int(argument.get_slice("=", 1))
        else:
            printerr("Options: --matches=N --seed=N --people --walkers --vehicles --tactics --forces")
            quit(2)
            return
    OS.add_logger(_errors)
    var played := 0
    var bad := 0
    for path in SCENARIOS:
        for p1 in SeatSettings.SEAT_NAMES.size():
            for p2 in SeatSettings.SEAT_NAMES.size():
                if not people and (p1 == SeatSettings.Seat.PERSON or p2 == SeatSettings.Seat.PERSON):
                    continue
                for force1 in forces:
                    for force2 in forces:
                        for i in matches:
                            var what := "%s, %s against %s, %s against %s, seed %d" % [path.get_file(),
                                SeatSettings.SEAT_NAMES[p1], SeatSettings.SEAT_NAMES[p2], SeatSettings.force_name(force1),
                                SeatSettings.force_name(force2), first_seed + i]
                            var problem: String = await _play(path, p1, p2, first_seed + i, walkers, force1, force2, vehicles, tactics)
                            played += 1
                            if problem:
                                bad += 1
                                print("%s: %s" % [what, problem])
    print("%d matches, %d stuck or with errors" % [played, bad])
    quit(1 if bad > 0 else 0)


## Returns what went wrong, or "".
func _play(path: String, p1: int, p2: int, match_seed: int, walkers: bool, force1: int, force2: int,
        vehicles := false, tactics := false) -> String:
    var errors := _errors.count
    var game: Main = load("res://scenes/core/Main.tscn").instantiate()
    game.scenario = load(path)
    game.seats.set_seat(TurnManager.PLAYER_ONE, p1)
    game.seats.set_seat(TurnManager.PLAYER_TWO, p2)
    game.seats.armored_walkers = walkers
    game.seats.set_force(TurnManager.PLAYER_ONE, force1)
    game.seats.set_force(TurnManager.PLAYER_TWO, force2)
    if vehicles:
        # Both guns, by turns.
        BotMatch.add_test_vehicles(game.seats, ["transport", "tank", ["speeder_hunter", "speeder_harasser"][match_seed % 2]])
    game.seats.tactics = tactics
    game.seats.speed = SeatSettings.Speed.FAST
    root.add_child(game)
    game.computer.set_process(false)  # driven below, many frames of match time to each real one
    var decisions := game.computer.decisions
    decisions.sampler.seed = match_seed
    for controller in [game.turn_manager, game.shooting, game.charge, game.engagement, game.morale, game.casualties]:
        controller.dice = DiceRoller.new(match_seed)
    var person := RandomBot.new()
    person.rng.seed = match_seed
    var given := [0]
    var gaps := []  # an Array, so the lambda below adds to this one
    game.computer.order_given.connect(func(decision, option) -> void:
        given[0] += 1
        if option.type == "move":
            gaps.append_array(BotChecks.movement_gap(game, decision.squad)))
    var idle := 0
    while not game.turn_manager.is_game_over() and idle < STUCK_FRAMES and _errors.count == errors and gaps.is_empty():
        var before: int = given[0]
        if game.computer.is_choosing():
            game.computer._process(FRAME)
            _animate(game)
        else:
            var decision := decisions.next_decision()
            if decision != null and not decision.options.is_empty():
                decisions.apply(decision, decision.options[person.choose(decision)])
                given[0] += 1
        if given[0] == before:
            idle += 1
            # The game itself needs a real frame now and then, between rounds.
            if not game.computer.is_choosing() or idle % 100 == 0:
                await process_frame
        else:
            idle = 0
    var problem := ""
    if not gaps.is_empty():
        problem = "; ".join(PackedStringArray(gaps))
    elif _errors.count > errors:
        problem = "Godot logged an error"
    elif not game.turn_manager.is_game_over():
        problem = "stuck in round %d" % game.turn_manager.turn_number
    elif game.objective_scoring.result == null:
        problem = "no result"
    game.queue_free()
    await process_frame
    return problem


## Moves the models' glides and the dice on by one frame of match time.
func _animate(game: Main) -> void:
    for token in game.squad_layer.get_tokens():
        if token.is_moving():
            token.advance(FRAME)
    if not game.hud.results.is_settled():
        game.hud.results.advance(FRAME)
