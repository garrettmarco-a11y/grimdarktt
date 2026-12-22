extends SceneTree
## Plays whole matches through the game's own computer opponent
## (ComputerController), as the running game does but without its waits, and
## reports any that got stuck or gave a refused order. See README.md.
##
##   godot --headless --path . -s res://tools/playtest_bot/run_game.gd -- --matches=10 --seed=1
##
## Plays --matches of each scenario with each mix of computer styles. With
## --people, also with random orders standing in for a person in either seat or
## both. Exits with 0 if every match finished cleanly, else 1.

const SCENARIOS := ["res://data/scenarios/fixed_scenario.tres", "res://data/scenarios/offset_front.tres"]
const RandomBot := preload("RandomBot.gd")
## Frames without an order before a match counts as stuck.
const STUCK_FRAMES := 20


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
    for argument in OS.get_cmdline_user_args():
        if argument == "--people":
            people = true
        elif argument.begins_with("--matches=") and argument.get_slice("=", 1).is_valid_int():
            matches = int(argument.get_slice("=", 1))
        elif argument.begins_with("--seed=") and argument.get_slice("=", 1).is_valid_int():
            first_seed = int(argument.get_slice("=", 1))
        else:
            printerr("Options: --matches=N --seed=N --people")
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
                for i in matches:
                    var what := "%s, %s against %s, seed %d" % [path.get_file(), SeatSettings.SEAT_NAMES[p1],
                        SeatSettings.SEAT_NAMES[p2], first_seed + i]
                    var problem: String = await _play(path, p1, p2, first_seed + i)
                    played += 1
                    if problem:
                        bad += 1
                        print("%s: %s" % [what, problem])
    print("%d matches, %d stuck or with errors" % [played, bad])
    quit(1 if bad > 0 else 0)


## Returns what went wrong, or "".
func _play(path: String, p1: int, p2: int, match_seed: int) -> String:
    var errors := _errors.count
    var game: Main = load("res://scenes/core/Main.tscn").instantiate()
    game.scenario = load(path)
    game.seats.set_seat(TurnManager.PLAYER_ONE, p1)
    game.seats.set_seat(TurnManager.PLAYER_TWO, p2)
    root.add_child(game)
    game.computer.instant = true
    game.computer.set_process(false)  # driven below, many orders a frame
    var decisions := game.computer.decisions
    decisions.sampler.seed = match_seed
    for controller in [game.shooting, game.charge, game.engagement, game.morale]:
        controller.dice = DiceRoller.new(match_seed)
    var person := RandomBot.new()
    person.rng.seed = match_seed
    var given := [0]
    game.computer.order_given.connect(func(_decision, _option) -> void: given[0] += 1)
    var idle := 0
    while not game.turn_manager.is_game_over() and idle < STUCK_FRAMES and _errors.count == errors:
        var before: int = given[0]
        if game.computer.is_choosing():
            game.computer._process(0.0)
        else:
            var decision := decisions.next_decision()
            if decision != null and not decision.options.is_empty():
                decisions.apply(decision, decision.options[person.choose(decision)])
                given[0] += 1
        if given[0] == before:
            idle += 1
            await process_frame
        else:
            idle = 0
    var problem := ""
    if _errors.count > errors:
        problem = "Godot logged an error"
    elif not game.turn_manager.is_game_over():
        problem = "stuck in round %d" % game.turn_manager.turn_number
    elif game.objective_scoring.result == null:
        problem = "no result"
    game.queue_free()
    await process_frame
    return problem
