extends SceneTree
## Native headless test runner (no external framework).
##
## Run from the project root:
##   godot --headless --path . --import
##   godot --headless --path . -s res://tests/run_tests.gd
##
## Every method whose name starts with "test_" is run. The process exits with
## code 0 when all checks pass and 1 when any check fails.
##
## Besides its checks, a test fails if, while it runs:
##   - a GDScript runtime error occurs (which also ends the test early: GDScript
##     abandons the function at the failing line), or
##   - the number of other logged errors (push_error and engine errors) differs
##     from its entry in EXPECTED_ERRORS (none if absent).
## Errors are captured by a Logger registered with OS.add_logger, which Godot
## calls synchronously as each error is logged.

const P1 := TurnManager.PLAYER_ONE
const P2 := TurnManager.PLAYER_TWO
const Phase := TurnManager.Phase

## Tests that deliberately trigger logged errors (push_error or engine errors),
## and how many each must log. Any other test must log none. Runtime script
## errors can never be expected.
const EXPECTED_ERRORS := {
    "test_activation_is_per_squad_and_guarded": 3,
    "test_removal_during_activation": 2,
    "test_squad_state_references_data_and_keeps_identity": 2,
    "test_battle_state_add_and_remove": 2,
    "test_model_states_built_from_data": 1,
    "test_models_removed_at_zero_wounds": 1,
    "test_footprint_overlap_validation": 7,
    "test_narrow_footprint_overlap": 1,
    "test_invalid_starting_layout_rejected_in_main": 2,
    "test_procedure_phase_waits_for_its_procedure": 5,
    "test_procedure_may_complete_synchronously": 1,
    "test_tracker_charges_merges_and_locked_targets": 3,
    "test_destroyed_and_resolved_squads_in_the_record": 1,
    "test_allocation_queue_guards": 1,
    "test_assault_fights_engagements_in_order_and_completes_the_phase": 1,
    "test_required_procedures_are_checked": 1,
    "test_validate_order_with_missing_or_inconsistent_battlefield_fails_explicitly": 4,
    "test_unbound_shooting_controller_cannot_bypass_engagement": 1,
    "test_invalid_objective_setup_rejected_in_main": 1,
    "test_nothing_happens_after_game_end": 5,
    "test_invalid_round_limit_rejected_in_main": 2,
    "test_invalid_terrain_setup_prevents_game_start": 1,
    "test_playtest_bot_reports_a_logged_error": 1,
}

var _failures: Array[String] = []
var _error_log := ErrorLog.new()


## Records every error Godot logs (push_error, engine errors and GDScript
## runtime errors), with where it happened.
class ErrorLog extends Logger:
    var entries: Array[Dictionary] = []
    var _mutex := Mutex.new()

    func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool,
            error_type: int, script_backtraces: Array[ScriptBacktrace]) -> void:
        var backtrace := ""
        var where := "%s:%d in %s" % [file, line, function]
        for trace in script_backtraces:
            if not trace.is_empty():
                backtrace += trace.format(8, 4)
                if error_type != ERROR_TYPE_SCRIPT and trace.get_frame_count() > 0:
                    # push_error and engine errors: report the script that called them.
                    where = "%s:%d in %s" % [trace.get_frame_file(0), trace.get_frame_line(0), trace.get_frame_function(0)]
        _mutex.lock()
        entries.append({"type": error_type, "message": code if rationale.is_empty() else "%s (%s)" % [rationale, code],
            "where": where, "backtrace": backtrace.rstrip("\n")})
        _mutex.unlock()

    func _log_message(_message: String, _error: bool) -> void:
        pass

    func count() -> int:
        _mutex.lock()
        var n := entries.size()
        _mutex.unlock()
        return n

    func since(start: int) -> Array[Dictionary]:
        _mutex.lock()
        var found: Array[Dictionary] = entries.slice(start)
        _mutex.unlock()
        return found


## Dice that return a fixed sequence of rolls, for deterministic tests.
## Running out of scripted rolls fails the current test.
class ScriptedDice extends DiceRoller:
    static var exhausted_count := 0
    var rolls: Array[int] = []

    func _init(values: Array[int]) -> void:
        rolls = values.duplicate()

    func roll_d6() -> int:
        if rolls.is_empty():
            exhausted_count += 1
            push_error("ScriptedDice: no scripted rolls left")
            return 1
        return rolls.pop_front()


## Rolls for who acts first that always go to `player`. Tests use it unless they
## are about the roll, so that a random one never decides them.
class FirstPlayerDice extends DiceRoller:
    var player: int
    var _for_player_one := false

    func _init(first_player: int) -> void:
        player = first_player

    func roll_d6() -> int:
        _for_player_one = not _for_player_one
        return 6 if _for_player_one == (player == TurnManager.PLAYER_ONE) else 1


## Counts end_activation calls, to catch an activation being ended twice.
class CountingActivation extends ActivationController:
    var end_calls := 0

    func end_activation() -> bool:
        end_calls += 1
        return super()


func _initialize() -> void:
    OS.add_logger(_error_log)
    # Never the armies of whoever runs the tests.
    ArmyStore.path = "user://test_armies.json"
    DirAccess.remove_absolute(ArmyStore.path)
    MusicPlayer.path = "user://test_settings.cfg"
    DirAccess.remove_absolute(MusicPlayer.path)
    # Every match a test opens starts with Player 1 acting first (see
    # FirstPlayerDice), unless the test chose its own dice beforehand.
    node_added.connect(func(node: Node) -> void:
        if node is TurnManager and not (node.dice is ScriptedDice or node.dice is FirstPlayerDice):
            node.dice = FirstPlayerDice.new(P1))
    _run_all.call_deferred()


func _run_all() -> void:
    var failed_tests := 0
    var test_count := 0
    var test_names := {}
    var outside := _error_log.since(0)
    for method in get_method_list():
        var method_name: String = method["name"]
        if not method_name.begins_with("test_"):
            continue
        test_count += 1
        test_names[method_name] = true
        var failures_before := _failures.size()
        var exhausted_before := ScriptedDice.exhausted_count
        var errors_before := _error_log.count()
        await call(method_name)
        if ScriptedDice.exhausted_count != exhausted_before:
            _failures.append("ScriptedDice ran out of scripted rolls")
        _check_logged_errors(method_name, _error_log.since(errors_before))
        if _failures.size() == failures_before:
            print("PASS  %s" % method_name)
        else:
            failed_tests += 1
            print("FAIL  %s" % method_name)
            for i in range(failures_before, _failures.size()):
                print("        %s" % _failures[i])

    var runner_problems := 0
    for name in EXPECTED_ERRORS:
        if not test_names.has(name):
            runner_problems += 1
            print("RUNNER  EXPECTED_ERRORS names %s, which is not a test" % name)
    for entry in outside:
        runner_problems += 1
        print("RUNNER  error logged before any test ran: %s (%s)" % [entry.message, entry.where])
    print("")
    print("%d tests, %d failed" % [test_count, failed_tests])
    quit(1 if failed_tests > 0 or runner_problems > 0 or test_count == 0 else 0)


## Fails the current test for any runtime script error it caused, and for
## logged errors beyond (or short of) what EXPECTED_ERRORS allows it.
func _check_logged_errors(method_name: String, entries: Array[Dictionary]) -> void:
    var logged: Array[Dictionary] = []
    for entry in entries:
        if entry.type == Logger.ERROR_TYPE_SCRIPT:
            var report := "script error: %s\n          at %s" % [entry.message, entry.where]
            if not entry.backtrace.is_empty():
                report += "\n" + entry.backtrace
            _failures.append(report)
        elif entry.type == Logger.ERROR_TYPE_ERROR:
            logged.append(entry)
    var expected: int = EXPECTED_ERRORS.get(method_name, 0)
    if logged.size() != expected:
        var report := "expected %d logged error(s), got %d:" % [expected, logged.size()]
        for entry in logged:
            report += "\n          %s (%s)" % [entry.message, entry.where]
        _failures.append(report)


func _check(condition: bool, message: String) -> void:
    if not condition:
        _failures.append(message)


func _check_eq(actual: Variant, expected: Variant, message: String) -> void:
    if actual != expected:
        _failures.append("%s: expected %s, got %s" % [message, str(expected), str(actual)])


## A TurnManager whose rolls for who acts first always go to `first`.
func _new_turn_manager(first := P1) -> TurnManager:
    var tm := TurnManager.new()
    tm.dice = FirstPlayerDice.new(first)
    return tm


func _new_game(first := P1) -> TurnManager:
    var tm := _new_turn_manager(first)
    tm.start_game()
    return tm


## Begins the current phase and completes every activation. Returns acting players in order.
func _play_phase(tm: TurnManager, p1_count: int, p2_count: int) -> Array:
    var actors := []
    tm.begin_phase(p1_count, p2_count)
    while tm.state == TurnManager.State.IN_PHASE:
        if actors.size() > p1_count + p2_count:
            _failures.append("_play_phase: phase did not end after %d activations" % actors.size())
            break
        actors.append(tm.start_activation())
        tm.end_activation()
    return actors



## Plays out the rest of the current game turn with one activation each.
func _finish_turn(tm: TurnManager) -> void:
    var turn := tm.turn_number
    while tm.turn_number == turn:
        _play_phase(tm, 1, 1)


func test_initial_state() -> void:
    var tm := _new_game()
    _check_eq(tm.current_phase, Phase.MOVEMENT, "initial phase")
    _check_eq(tm.turn_number, 1, "initial turn")
    _check_eq(tm.priority_player, P1, "initial priority")
    _check_eq(tm.state, TurnManager.State.AWAITING_PHASE_START, "initial state")
    tm.free()


func test_phase_order() -> void:
    var tm := _new_game()
    var changes := []
    tm.phase_changed.connect(func(phase, turn): changes.append([phase, turn]))
    for i in 3:
        _play_phase(tm, 1, 1)
    _check_eq(changes, [
        [Phase.SHOOTING, 1], [Phase.MORALE, 1], [Phase.CHARGE, 1], [Phase.ASSAULT, 1], [Phase.CONSOLIDATION, 1],
        [Phase.MOVEMENT, 2],
    ], "phase_changed sequence: six phases; Morale, Assault and Consolidation (no procedure registered) end at once")
    tm.free()


func test_alternating_activation() -> void:
    var tm := _new_game()
    _check_eq(_play_phase(tm, 3, 3), [P1, P2, P1, P2, P1, P2], "actors with 3 vs 3")
    tm.free()


func test_higher_roll_acts_first_whatever_the_squad_counts() -> void:
    for case in [[[5, 3], P1, 1, 3, [P1, P2, P2, P2]], [[2, 4], P2, 3, 1, [P2, P1, P1, P1]]]:
        var tm := _new_turn_manager()
        tm.dice = ScriptedDice.new(Array(case[0], TYPE_INT, "", null))
        var started := []
        tm.phase_started.connect(func(_phase, _turn, priority): started.append(priority))
        tm.start_game()
        _check_eq(_play_phase(tm, case[2], case[3]), case[4], "rolls %s: actors in round 1" % [case[0]])
        _check_eq(started, [case[1]], "priority reported by phase_started")
        tm.free()


func test_priority_rolled_each_round_and_held_through_it() -> void:
    var tm := _new_turn_manager()
    tm.dice = ScriptedDice.new([1, 2, 6, 5, 3, 4])
    var log := {"rolled": [], "phases": []}
    tm.priority_rolled.connect(func(turn, player, rolls): log.rolled.append([turn, player, rolls]))
    tm.phase_started.connect(func(phase, turn, priority): log.phases.append([turn, phase, priority]))
    tm.start_game()
    for turn in 2:
        _finish_turn(tm)
    _check_eq(log.rolled, [[1, P2, [[1, 2]]], [2, P1, [[6, 5]]], [3, P2, [[3, 4]]]], "one roll a round, round 1 included")
    var expected := []
    for turn in [1, 2]:
        for phase in Phase.values():
            expected.append([turn, phase, P2 if turn == 1 else P1])
    _check_eq(log.phases, expected, "the result holds for all six phases")
    tm.free()


func test_equal_priority_rolls_are_rolled_again() -> void:
    var tm := _new_turn_manager()
    tm.dice = ScriptedDice.new([4, 4, 1, 1, 2, 6])
    var seen := []
    tm.priority_rolled.connect(func(turn, player, rolls): seen.append([turn, player, rolls]))
    tm.start_game()
    _check_eq(seen, [[1, P2, [[4, 4], [1, 1], [2, 6]]]], "rolled until they differ, every tie reported")
    _check_eq(HUD.format_priority_roll(1, P2, seen[0][2]), "Round 1: Both rolled 4 and rolled again. " +
        "Both rolled 1 and rolled again. Player 1 rolled 2, Player 2 rolled 6. Player 2 acts first.", "the report shows each tie")
    tm.free()


func test_priority_roll_is_fair() -> void:
    var tm := _new_turn_manager()
    tm.dice = DiceRoller.new(1)
    var firsts := {P1: 0, P2: 0}
    for i in 4000:
        tm._roll_priority()
        firsts[tm.priority_player] += 1
    _check(absi(firsts[P1] - firsts[P2]) < 260, "each player wins about half: %s" % firsts)  # about 4 sigma
    tm.free()


func test_priority_roll_on_screen() -> void:
    var main: Node = await _fixed_main()
    main.turn_manager.dice = ScriptedDice.new([3, 3, 2, 5, 6, 1, 1, 4])
    _deploy_all(main)
    var banner: Label = main.hud.phase_banner.first_label
    _check_eq(_latest(main), "Round 1 begins\nRound 1: Both rolled 3 and rolled again. Player 1 rolled 2, Player 2 rolled 5. Player 2 acts first.",
        "the first roll comes after deployment and is reported")
    _check_eq(banner.text, "Player 2 acts first", "the banner names who acts first")
    _check_eq(main.activation.get_active_player(), P2, "and Player 2 does")
    while main.turn_manager.turn_number == 1:
        _check_eq(banner.text, "Player 2 acts first", "all round long: %s" % banner.text)
        _complete_phase(main.activation, main.battle, main.turn_manager)
    var roll := "Round 2: Player 1 rolled 6, Player 2 rolled 1. Player 1 acts first."
    _check(_latest(main).begins_with("End of round 1\nRound 1 scoring:") and _latest(main).ends_with(roll),
        "the finished round's scoring stays above the roll: %s" % _latest(main))
    _check_eq([main.hud.phase_banner.round_label.text, banner.text], ["Round 2 of 5", "Player 1 acts first"],
        "the banner follows the new roll")
    while main.turn_manager.turn_number == 2:
        _complete_phase(main.activation, main.battle, main.turn_manager)
    _check(_latest(main).contains("Round 2 scoring:") and not _latest(main).contains("Round 1") and not _latest(main).contains(roll),
        "each round is a result of its own: %s" % _latest(main))
    await process_frame
    var fresh: Main = main.start_new_match()
    await process_frame
    fresh.turn_manager.dice = ScriptedDice.new([1, 2])
    _deploy_all(fresh)
    _check_eq(_latest(fresh), "Round 1 begins\nRound 1: Player 1 rolled 1, Player 2 rolled 2. Player 2 acts first.",
        "a rematch rolls again, with nothing left of the last match")
    fresh.queue_free()
    await process_frame


func test_skips_player_with_no_remaining_activations() -> void:
    var tm := _new_game()
    _check_eq(_play_phase(tm, 0, 2), [P2, P2], "Player 1 has none")
    _check_eq(_play_phase(tm, 1, 3), [P1, P2, P2, P2], "Player 1 runs out mid-phase")
    tm.free()


func test_empty_phase_ends_immediately() -> void:
    var tm := _new_game()
    _check_eq(_play_phase(tm, 0, 0), [], "no activations")
    _check_eq(tm.current_phase, Phase.SHOOTING, "phase advanced")
    _check_eq(tm.priority_player, P1, "priority stays as rolled")
    tm.free()


func test_turn_advances_after_consolidation() -> void:
    var tm := _new_game()
    var turns := []
    tm.turn_started.connect(func(turn): turns.append(turn))
    for i in 2:
        _play_phase(tm, 1, 2)
    _check_eq(tm.current_phase, Phase.CHARGE, "Morale (a procedure, none registered) passes; it does not end the turn")
    _check_eq(tm.turn_number, 1, "turn before Assault and Consolidation")
    _play_phase(tm, 1, 0)
    _check_eq(tm.current_phase, Phase.MOVEMENT, "phase after the Assault and Consolidation procedures")
    _check_eq(tm.turn_number, 2, "turn after Consolidation")
    _check_eq(turns, [2], "turn_started emissions")
    tm.free()


func test_activation_is_per_squad_and_guarded() -> void:
    var tm := _new_game()
    var events := []
    tm.activation_started.connect(func(player, phase): events.append(["start", player, phase]))
    tm.activation_ended.connect(func(player, phase): events.append(["end", player, phase]))
    tm.begin_phase(2, 1)
    _check_eq(tm.start_activation(), P1, "first activation")
    _check_eq(tm.get_remaining_activations(P1), 2, "count unchanged until activation ends")
    tm.end_activation()
    _check_eq(tm.get_remaining_activations(P1), 1, "one squad activation consumed")
    _check_eq(events, [["start", P1, Phase.MOVEMENT], ["end", P1, Phase.MOVEMENT]], "activation signals")
    print("        (the next 3 errors are expected)")
    _check(not tm.end_activation(), "end_activation without a started activation is rejected")
    tm.start_activation()
    _check_eq(tm.start_activation(), TurnManager.NO_PLAYER, "second concurrent activation rejected")
    _check(not tm.begin_phase(1, 1), "begin_phase rejected mid-phase")
    tm.free()


func test_remove_waiting_squad_from_other_player() -> void:
    var tm := _new_game()
    tm.begin_phase(2, 2)
    _check(tm.remove_squad_activation(P2), "removal accepted")
    _check_eq(tm.get_remaining_activations(P2), 1, "count reduced immediately")
    var actors := []
    while tm.state == TurnManager.State.IN_PHASE:
        actors.append(tm.start_activation())
        tm.end_activation()
    _check_eq(actors, [P1, P2, P1], "play continues with reduced count")
    tm.free()


func test_removal_passes_play_when_next_player_runs_out() -> void:
    var tm := _new_game()
    tm.begin_phase(1, 1)
    _check(tm.remove_squad_activation(P1), "removal accepted")
    _check_eq(tm.active_player, P2, "play passes to Player 2")
    tm.free()


func test_removal_ends_phase_when_both_run_out() -> void:
    var tm := _new_game()
    var ended := []
    tm.phase_ended.connect(func(phase, _turn): ended.append(phase))
    tm.begin_phase(1, 1)
    tm.start_activation()
    tm.end_activation()
    _check(tm.remove_squad_activation(P2), "removal accepted")
    _check_eq(ended, [Phase.MOVEMENT], "phase ended")
    _check_eq(tm.current_phase, Phase.SHOOTING, "next phase reached")
    tm.free()


func test_removal_during_activation() -> void:
    var tm := _new_game()
    tm.begin_phase(2, 1)
    tm.start_activation()
    _check(tm.remove_squad_activation(P2), "opponent's waiting squad removed mid-activation")
    _check(tm.remove_squad_activation(P1), "own waiting squad removed mid-activation")
    _check_eq(tm.active_player, P1, "acting squad's activation still in progress")
    print("        (the next 2 errors are expected)")
    _check(not tm.remove_squad_activation(P1), "acting squad cannot be removed")
    _check(not tm.remove_squad_activation(P2), "player with no squads left cannot lose one")
    tm.end_activation()
    _check_eq(tm.current_phase, Phase.SHOOTING, "phase ends with the acting squad's activation")
    tm.free()


func test_board_rect_follows_size_and_scale() -> void:
    var board := GameBoard.new()
    # Temporary test fixture values, not the battlefield's final dimensions.
    board.board_size = Vector2(10.0, 8.0)
    board.pixels_per_unit = 5.0
    _check_eq(board.get_board_rect(), Rect2(0.0, 0.0, 50.0, 40.0), "board rect")
    _check_eq(board.units_to_pixels(Vector2(2.0, 3.5)), Vector2(10.0, 17.5), "units to pixels")
    _check_eq(board.pixels_to_units(Vector2(10.0, 17.5)), Vector2(2.0, 3.5), "pixels to units")
    board.free()


func test_board_contains_point_is_continuous() -> void:
    var board := GameBoard.new()
    board.board_size = Vector2(10.0, 8.0)
    _check(board.contains_point(Vector2(3.37, 7.91)), "off-grid interior point")
    _check(board.contains_point(Vector2.ZERO), "corner is on the board")
    _check(board.contains_point(Vector2(10.0, 8.0)), "far corner is on the board")
    _check(not board.contains_point(Vector2(-0.01, 4.0)), "left of the edge")
    _check(not board.contains_point(Vector2(5.0, 8.01)), "below the edge")
    board.free()


func test_grid_line_positions() -> void:
    _check_eq(GameBoard.grid_line_positions(6.0, 24.0), PackedFloat32Array([6.0, 12.0, 18.0]), "edges excluded")
    _check_eq(GameBoard.grid_line_positions(5.0, 12.0), PackedFloat32Array([5.0, 10.0]), "uneven length")
    _check_eq(GameBoard.grid_line_positions(0.5, 1.5), PackedFloat32Array([0.5, 1.0]), "fractional step")
    _check_eq(GameBoard.grid_line_positions(0.0, 10.0).size(), 0, "zero step draws nothing")


func test_board_layout_in_main_scene() -> void:
    var main: Node = _legacy_main()
    root.add_child(main)
    await process_frame
    var board := main.get_node("GameBoard") as GameBoard
    var banner := main.hud.phase_banner as Control
    var board_rect := board.get_global_transform() * board.get_board_rect()
    var design := Vector2(ProjectSettings.get_setting("display/window/size/viewport_width"),
        ProjectSettings.get_setting("display/window/size/viewport_height"))
    _check_eq(design, HUD.DESIGN_SIZE, "the design viewport is the screen's")
    # With the "expand" stretch aspect the visible area may exceed the design
    # size (the headless window here is square); the board must fit it.
    var viewport := main.get_viewport().get_visible_rect()
    _check(viewport.encloses(board_rect), "board %s fits the visible area %s" % [board_rect, viewport])
    _check(not board_rect.intersects(banner.get_global_rect()), "board clears the phase banner")
    main.queue_free()
    await process_frame


## Main.tscn on the legacy placeholder setup (tests/fixtures/legacy_scenario.tres):
## two squads already placed and no deployment, as before Task 3.1. Not yet in
## the tree, so a test may change its scenario first.
func _legacy_main() -> Node:
    var main: Node = load("res://scenes/core/Main.tscn").instantiate()
    main.scenario = load("res://tests/fixtures/legacy_scenario.tres").duplicate()
    return main


func _load_main() -> Node:
    var main: Node = _legacy_main()
    root.add_child(main)
    await process_frame
    return main


func _make_state(squad_id: StringName, player: int, position := Vector2.ZERO) -> SquadState:
    # Temporary test fixture values, not game balance data.
    var squad := SquadData.new()
    squad.squad_id = squad_id
    squad.display_name = String(squad_id)
    squad.player = player
    squad.profile = UnitProfile.new()
    var model := SquadModel.new()
    model.model_name = "Trooper"
    squad.models.append(model)
    return SquadState.new(squad, position)


## Sends a left click at `position` in viewport coordinates. In-local-coords input
## avoids the headless window's tiny size rescaling the click.
func _click(position: Vector2) -> void:
    var click := InputEventMouseButton.new()
    click.button_index = MOUSE_BUTTON_LEFT
    click.position = position
    click.global_position = position
    click.pressed = true
    root.push_input(click, true)
    var release := click.duplicate() as InputEventMouseButton
    release.pressed = false
    root.push_input(release, true)


## Sends a right click at `position` in viewport coordinates.
func _right_click(position: Vector2) -> void:
    var click := InputEventMouseButton.new()
    click.button_index = MOUSE_BUTTON_RIGHT
    click.position = position
    click.global_position = position
    click.pressed = true
    root.push_input(click, true)
    var release := click.duplicate() as InputEventMouseButton
    release.pressed = false
    root.push_input(release, true)


func test_placeholder_squads_have_identity_and_stats() -> void:
    var main: Node = await _load_main()
    var squads: Array[SquadState] = main.battle.get_squads()
    _check_eq(squads.size(), 2, "placeholder squad count")
    var ids := {}
    for state in squads:
        var squad := state.data
        _check(squad != null, "%s has squad data" % state.squad_id)
        if squad == null:
            continue
        ids[state.squad_id] = true
        _check(state.squad_id != &"", "squad has an id")
        _check(squad.display_name != "", "%s has a name" % state.squad_id)
        _check(squad.profile != null, "%s has a profile" % state.squad_id)
        if squad.profile:
            var p := squad.profile
            _check(p.movement > 0.0 and p.quality > 0 and p.toughness > 0 and p.wounds > 0 and p.leadership > 0,
                "%s has positive placeholder stats" % state.squad_id)
    _check_eq(ids.size(), squads.size(), "squad ids are unique")
    _check_eq(main.get_node("GameBoard/Squads").get_tokens().size(), squads.size(), "one token per squad")
    main.queue_free()
    await process_frame


func test_placeholder_squads_player_affiliation() -> void:
    var main: Node = await _load_main()
    var p1_squad: SquadState = main.battle.get_squad(&"p1_line_squad")
    var p2_squad: SquadState = main.battle.get_squad(&"p2_raider_squad")
    _check(p1_squad != null and p2_squad != null, "both placeholder squads found by id")
    if p1_squad and p2_squad:
        _check_eq(p1_squad.get_player(), P1, "Line Squad belongs to Player 1")
        _check_eq(p2_squad.get_player(), P2, "Raider Squad belongs to Player 2")
        var layer: SquadLayer = main.get_node("GameBoard/Squads")
        _check_eq(layer.get_token(&"p1_line_squad").get_player(), P1, "Line Squad token drawn for Player 1")
        _check(SquadToken.PLAYER_COLORS[P1] != SquadToken.PLAYER_COLORS[P2], "players drawn in different colours")
    main.queue_free()
    await process_frame


func test_squad_state_references_data_and_keeps_identity() -> void:
    var squad: SquadData = load("res://data/squads/p1_line_squad.tres")
    var state := SquadState.new(squad, Vector2(3.0, 4.0))
    _check_eq(state.data, squad, "state references its SquadData")
    _check_eq(state.squad_id, &"p1_line_squad", "id taken from data")
    _check_eq(state.get_player(), P1, "player read from data")
    state.board_position = Vector2(9.5, 1.25)
    _check_eq(state.squad_id, &"p1_line_squad", "id unchanged after moving")
    print("        (the next 2 errors are expected)")
    state.squad_id = &"renamed"
    state.data = SquadData.new()
    _check_eq(state.squad_id, &"p1_line_squad", "id cannot be reassigned")
    _check_eq(state.data, squad, "data cannot be reassigned")


func test_squad_state_owns_position() -> void:
    var state := _make_state(&"alpha", P1, Vector2(2.0, 3.0))
    _check_eq(state.board_position, Vector2(2.0, 3.0), "start position stored in state")
    var moves := []
    state.position_changed.connect(func(s): moves.append(s.board_position))
    state.board_position = Vector2(7.25, 3.5)
    state.board_position = Vector2(7.25, 3.5)
    _check_eq(moves, [Vector2(7.25, 3.5)], "position_changed emitted once per actual change")


func test_battle_state_add_and_remove() -> void:
    var battle := BattleState.new()
    var alpha := _make_state(&"alpha", P1)
    var bravo := _make_state(&"bravo", P2)
    var removed := []
    battle.squad_removed.connect(func(s): removed.append(s))
    _check(battle.add_squad(alpha) and battle.add_squad(bravo), "squads added")
    _check_eq(battle.get_squads(), [alpha, bravo], "squads in insertion order")
    _check_eq(battle.get_squad(&"bravo"), bravo, "lookup by id")
    print("        (the next 2 errors are expected)")
    _check(not battle.add_squad(_make_state(&"alpha", P2)), "duplicate id rejected")
    _check(not battle.remove_squad(&"missing"), "unknown id rejected")
    _check(battle.remove_squad(&"alpha"), "squad removed")
    _check_eq(removed, [alpha], "squad_removed reported")
    _check_eq(battle.get_squad(&"alpha"), null, "removed squad gone")


func test_tokens_follow_squad_state_position() -> void:
    var main: Node = await _load_main()
    var board: GameBoard = main.get_node("GameBoard")
    var layer: SquadLayer = main.get_node("GameBoard/Squads")
    for state in main.battle.get_squads():
        var token := layer.get_token(state.squad_id)
        _check_eq(token.state, state, "%s token draws its state" % state.squad_id)
        _check_eq(token.position, board.units_to_pixels(state.board_position), "%s start pixel position" % state.squad_id)
        _check(board.contains_point(state.board_position), "%s is on the board" % state.squad_id)
        _check_eq(layer.token_at(token.position), token, "%s is hit at its centre" % state.squad_id)
    _check_eq(layer.token_at(Vector2(-50.0, -50.0)), null, "no squad off the board")

    var squad: SquadState = main.battle.get_squad(&"p1_line_squad")
    var token := layer.get_token(&"p1_line_squad")
    var old_pixels := token.position
    squad.board_position = Vector2(20.5, 7.75)
    var new_pixels := board.units_to_pixels(Vector2(20.5, 7.75))
    _check_eq(token.target_position, new_pixels, "token targets the new state position")
    _check_eq(token.position, old_pixels, "token animates rather than jumping")
    token.advance(100.0)
    _check_eq(token.position, new_pixels, "token arrives at the state position")
    _check_eq(layer.token_at(token.position), token, "token clickable at its new position")
    _check(not "board_position" in token, "token keeps no board position of its own")
    token.position = Vector2.ZERO
    _check_eq(squad.board_position, Vector2(20.5, 7.75), "moving the token does not change the state")
    main.queue_free()
    await process_frame


func test_layer_follows_battle_additions_and_removals() -> void:
    var main: Node = await _load_main()
    var layer: SquadLayer = main.get_node("GameBoard/Squads")
    var extra := _make_state(&"extra", P2, Vector2(24.0, 24.0))
    main.battle.add_squad(extra)
    _check(layer.get_token(&"extra") != null, "token created for an added squad")
    _check_eq(layer.get_tokens().size(), 3, "three tokens")
    main.battle.remove_squad(&"extra")
    _check_eq(layer.get_token(&"extra"), null, "token removed with its squad")
    _check_eq(layer.get_tokens().size(), 2, "two tokens")
    extra.board_position = Vector2(1.0, 1.0)
    main.queue_free()
    await process_frame


func test_select_updates_selection() -> void:
    var selection := SelectionManager.new()
    var alpha := _make_state(&"alpha", P1)
    var changes := []
    selection.selection_changed.connect(func(s): changes.append(s))
    _check_eq(selection.selected_squad, null, "nothing selected initially")
    selection.select(alpha)
    _check_eq(selection.selected_squad, alpha, "selected squad state")
    _check_eq(selection.get_selected_squad_id(), &"alpha", "selected squad id")
    selection.select(alpha)
    _check_eq(changes, [alpha], "reselecting the same squad emits once")
    alpha.board_position = Vector2(5.0, 5.0)
    _check_eq(selection.selected_squad, alpha, "selection unaffected by position change")
    selection.free()


func test_selecting_another_squad_replaces_selection() -> void:
    var selection := SelectionManager.new()
    var alpha := _make_state(&"alpha", P1)
    var bravo := _make_state(&"bravo", P2)
    selection.select(alpha)
    selection.select(bravo)
    _check_eq(selection.selected_squad, bravo, "selection moved to the other player's squad")
    _check_eq(selection.get_selected_squad_id(), &"bravo", "selected id updated")
    selection.free()


func test_clear_selection() -> void:
    var selection := SelectionManager.new()
    var alpha := _make_state(&"alpha", P1)
    var changes := []
    selection.selection_changed.connect(func(s): changes.append(s))
    selection.select(alpha)
    selection.clear_selection()
    _check_eq(selection.selected_squad, null, "nothing selected")
    _check_eq(selection.get_selected_squad_id(), &"", "no selected id")
    _check_eq(changes, [alpha, null], "selection_changed reports the clear")
    selection.free()


func test_selection_cleared_when_selected_squad_removed() -> void:
    var battle := BattleState.new()
    var selection := SelectionManager.new()
    selection.bind_battle(battle)
    var alpha := _make_state(&"alpha", P1)
    var bravo := _make_state(&"bravo", P2)
    battle.add_squad(alpha)
    battle.add_squad(bravo)
    selection.select(alpha)
    battle.remove_squad(&"bravo")
    _check_eq(selection.selected_squad, alpha, "removing another squad keeps the selection")
    battle.remove_squad(&"alpha")
    _check_eq(selection.selected_squad, null, "removing the selected squad clears the selection")
    selection.free()


func test_info_panel_shows_selected_squad() -> void:
    var panel: SquadInfoPanel = SquadInfoPanel.new()
    root.add_child(panel)
    _check_eq(panel.name_label.text, SquadInfoPanel.EMPTY_TEXT, "empty state on start")
    _check(not panel.stats_grid.visible, "stats hidden when empty")
    var state := SquadState.new(load("res://data/squads/p2_raider_squad.tres"), Vector2(1.0, 1.0))
    var squad := state.data
    panel.show_squad(state)
    _check_eq(panel.name_label.text, squad.display_name, "name")
    _check_eq(panel.player_label.text, "Player 2", "affiliation")
    _check(panel.stats_grid.visible, "stats shown")
    _check_eq(panel.movement_value.text, String.num(squad.profile.movement).trim_suffix(".0"), "M")
    _check_eq(panel.quality_value.text, str(squad.profile.quality), "Q")
    _check_eq(panel.toughness_value.text, str(squad.profile.toughness), "T")
    _check_eq(panel.wounds_value.text, str(squad.profile.wounds), "W")
    _check_eq(panel.leadership_value.text, str(squad.profile.leadership), "Ld")
    panel.show_squad(null)
    _check_eq(panel.name_label.text, SquadInfoPanel.EMPTY_TEXT, "empty state after clearing")
    _check(not panel.player_label.visible and not panel.stats_grid.visible, "details hidden after clearing")
    panel.free()


func test_click_selection_in_main_scene() -> void:
    var main: Node = await _load_main()
    var layer: SquadLayer = main.get_node("GameBoard/Squads")
    var selection: SelectionManager = main.get_node("SelectionManager")
    var panel: SquadInfoPanel = main.hud.squad_info_panel
    var tm: TurnManager = main.get_node("TurnManager")
    var board: GameBoard = main.get_node("GameBoard")
    var p1_squad: SquadState = main.battle.get_squad(&"p1_line_squad")
    var p2_squad: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var p1_token := layer.get_token(&"p1_line_squad")
    var p2_token := layer.get_token(&"p2_raider_squad")
    var turn_state := [tm.current_phase, tm.turn_number, tm.priority_player, tm.state]

    _click(p1_token.global_position + Vector2(5.0, -5.0))
    _check_eq(selection.selected_squad, p1_squad, "click selects Line Squad's state")
    _check(p1_token.selected and not p2_token.selected, "only Line Squad shows selection")
    _check_eq(panel.name_label.text, p1_squad.data.display_name, "panel shows Line Squad")

    _click(p2_token.global_position)
    _check_eq(selection.selected_squad, p2_squad, "click transfers selection to Raider Squad's state")
    _check(p2_token.selected and not p1_token.selected, "only Raider Squad shows selection")
    _check_eq(panel.player_label.text, "Player 2", "panel shows Player 2")

    var empty_point := board.get_global_transform_with_canvas() * board.units_to_pixels(Vector2(24.0, 4.0))
    _check_eq(layer.token_at(layer.to_local(empty_point)), null, "test point is empty battlefield")
    _click(empty_point)
    _check_eq(selection.selected_squad, null, "clicking empty space clears selection")
    _check(not p1_token.selected and not p2_token.selected, "no squad shows selection")
    _check_eq(panel.name_label.text, SquadInfoPanel.EMPTY_TEXT, "panel shows empty state")

    _click(p1_token.global_position)
    main.battle.remove_squad(&"p1_line_squad")
    _check_eq(selection.selected_squad, null, "removing the selected squad clears selection in Main")
    _check_eq(panel.name_label.text, SquadInfoPanel.EMPTY_TEXT, "panel cleared after removal")

    _check_eq([tm.current_phase, tm.turn_number, tm.priority_player, tm.state], turn_state,
        "selection leaves turn state untouched")
    main.queue_free()
    await process_frame


## A MovementController bound to a fresh battle and a started TurnManager.
func _movement_fixture(squads: Array) -> Dictionary:
    var battle := BattleState.new()
    for state in squads:
        battle.add_squad(state)
    var tm := _new_turn_manager()
    var movement := MovementController.new()
    movement.bind(battle, tm, Vector2(48.0, 32.0))
    tm.start_game()
    return {"battle": battle, "tm": tm, "movement": movement}


func _free_fixture(fixture: Dictionary) -> void:
    fixture.tm.free()
    fixture.movement.free()


func _make_mover(m: float, position: Vector2) -> SquadState:
    # Temporary test fixture values, not game balance data.
    var state := _make_state(&"mover", P1, position)
    state.data.profile.movement = m
    return state


func test_movement_allowance_from_profile() -> void:
    var line: SquadData = load("res://data/squads/p1_line_squad.tres")
    _check_eq(MovementRules.allowance_for(line), line.profile.movement, "allowance is the profile's M")
    _check_eq(MovementRules.allowance_for(null), 0.0, "no data, no movement")
    var fixture := _movement_fixture([_make_mover(4.5, Vector2(10.0, 10.0))])
    var state: SquadState = fixture.battle.get_squad(&"mover")
    _check_eq(state.movement_allowance, 4.5, "allowance set from M at turn start")
    _check_eq(state.turn_start_position, Vector2(10.0, 10.0), "turn start position recorded")
    _check(not state.movement_complete, "movement not complete at turn start")
    _free_fixture(fixture)


func test_movement_distance_is_continuous() -> void:
    _check_eq(MovementRules.distance(Vector2(0.0, 0.0), Vector2(3.0, 4.0)), 5.0, "3-4-5 diagonal")
    _check(is_equal_approx(MovementRules.distance(Vector2(1.25, 2.5), Vector2(2.75, 4.5)), 2.5),
        "fractional off-grid distance")
    _check_eq(MovementRules.distance(Vector2(7.0, 7.0), Vector2(7.0, 7.0)), 0.0, "zero distance")


func test_valid_order_updates_authoritative_state() -> void:
    var fixture := _movement_fixture([_make_mover(6.0, Vector2(10.0, 10.0))])
    var state: SquadState = fixture.battle.get_squad(&"mover")
    var ordered := []
    fixture.movement.move_ordered.connect(func(s, from, to): ordered.append([s, from, to]))
    var result: MovementRules.Result = fixture.movement.order_move(state, Vector2(13.0, 14.0))
    _check_eq(result, MovementRules.Result.OK, "order accepted")
    _check_eq(state.board_position, Vector2(13.0, 14.0), "position updated")
    _check_eq(state.distance_moved, 5.0, "distance moved tracked")
    _check(is_equal_approx(state.get_remaining_movement(), 1.0), "remaining movement")
    _check(not state.movement_complete, "movement not yet complete")
    _check_eq(ordered, [[state, Vector2(10.0, 10.0), Vector2(13.0, 14.0)]], "move_ordered reported")
    _free_fixture(fixture)


func test_invalid_orders_leave_state_unchanged() -> void:
    var fixture := _movement_fixture([_make_mover(6.0, Vector2(2.0, 2.0))])
    var state: SquadState = fixture.battle.get_squad(&"mover")
    var rejected := []
    fixture.movement.move_rejected.connect(func(_s, _d, r): rejected.append(r))
    _check_eq(fixture.movement.order_move(state, Vector2(9.0, 2.0)), MovementRules.Result.OUT_OF_RANGE, "7 > 6 rejected")
    _check_eq(fixture.movement.order_move(state, Vector2(-1.0, 2.0)), MovementRules.Result.OFF_BOARD, "off-board rejected")
    _check_eq(fixture.movement.order_move(null, Vector2(3.0, 3.0)), MovementRules.Result.NO_SQUAD, "no squad rejected")
    _check_eq(rejected, [MovementRules.Result.OUT_OF_RANGE, MovementRules.Result.OFF_BOARD, MovementRules.Result.NO_SQUAD],
        "move_rejected reported")
    _check_eq(state.board_position, Vector2(2.0, 2.0), "position unchanged")
    _check_eq(state.turn_start_position, Vector2(2.0, 2.0), "turn start unchanged")
    _check_eq(state.distance_moved, 0.0, "nothing moved")
    _check(not state.movement_complete, "still free to move")
    _free_fixture(fixture)


func test_allowance_is_the_path_travelled_across_orders() -> void:
    var fixture := _movement_fixture([_make_mover(6.0, Vector2(10.0, 10.0))])
    var state: SquadState = fixture.battle.get_squad(&"mover")
    var movement: MovementController = fixture.movement
    _check_eq(movement.order_move(state, Vector2(14.0, 10.0)), MovementRules.Result.OK, "first order of 4")
    _check_eq(movement.order_move(state, Vector2(17.0, 10.0)), MovementRules.Result.OUT_OF_RANGE,
        "3 more is beyond the 2 left")
    _check_eq(state.board_position, Vector2(14.0, 10.0), "rejected order left position")
    _check_eq(movement.order_move(state, Vector2(10.0, 10.0)), MovementRules.Result.OUT_OF_RANGE,
        "returning to the turn-start position still costs the 4 walked back")
    _check_eq(movement.order_move(state, Vector2(14.0, 11.5)), MovementRules.Result.OK, "1.5 more: 5.5 travelled")
    _check(is_equal_approx(state.movement_used, 5.5), "movement used is the running total of every leg")
    _check_eq(movement.order_move(state, Vector2(14.5, 11.5)), MovementRules.Result.OK, "exactly the remaining 0.5 accepted")
    _check(state.movement_complete, "full allowance used completes movement")
    _check_eq(movement.order_move(state, Vector2(14.0, 11.5)), MovementRules.Result.MOVEMENT_COMPLETE,
        "no further orders once complete")
    _check_eq(state.board_position, Vector2(14.5, 11.5), "position held after exhaustion")
    _free_fixture(fixture)


func test_no_move_orders_outside_movement_phase() -> void:
    var fixture := _movement_fixture([_make_mover(6.0, Vector2(10.0, 10.0))])
    var state: SquadState = fixture.battle.get_squad(&"mover")
    var tm: TurnManager = fixture.tm
    for phase in [Phase.SHOOTING, Phase.CHARGE]:  # Morale passes by itself
        _play_phase(tm, 1, 1)
        _check_eq(tm.current_phase, phase, "advanced to %s" % TurnManager.phase_to_string(phase))
        _check_eq(fixture.movement.order_move(state, Vector2(11.0, 10.0)), MovementRules.Result.WRONG_PHASE,
            "rejected in %s" % TurnManager.phase_to_string(phase))
    _check_eq(state.board_position, Vector2(10.0, 10.0), "position unchanged")
    _free_fixture(fixture)


func test_movement_resets_at_new_turn() -> void:
    var fixture := _movement_fixture([_make_mover(6.0, Vector2(10.0, 10.0))])
    var state: SquadState = fixture.battle.get_squad(&"mover")
    var tm: TurnManager = fixture.tm
    fixture.movement.order_move(state, Vector2(16.0, 10.0))
    _check(state.movement_complete, "complete in turn 1")
    for i in 2:  # Movement, Shooting; Morale passes by itself
        _play_phase(tm, 1, 1)
    _check(state.movement_complete, "no reset during the same turn")
    _check_eq(state.turn_start_position, Vector2(10.0, 10.0), "turn start kept until turn ends")
    _play_phase(tm, 1, 1)
    _check_eq(tm.turn_number, 2, "turn 2 started")
    _check(not state.movement_complete, "movement available again")
    _check_eq(state.turn_start_position, Vector2(16.0, 10.0), "turn starts from current position")
    _check_eq(state.distance_moved, 0.0, "distance reset")
    _check_eq(state.movement_allowance, 6.0, "allowance re-derived from M")
    _check_eq(fixture.movement.order_move(state, Vector2(22.0, 10.0)), MovementRules.Result.OK, "can move again")
    _free_fixture(fixture)


func test_squad_added_mid_game_gets_movement() -> void:
    var fixture := _movement_fixture([])
    var late := _make_mover(5.0, Vector2(3.0, 3.0))
    fixture.battle.add_squad(late)
    _check_eq(late.movement_allowance, 5.0, "allowance set when added")
    _free_fixture(fixture)


func test_move_order_in_main_scene() -> void:
    var main: Node = await _load_main()
    var board: GameBoard = main.get_node("GameBoard")
    var layer: SquadLayer = main.get_node("GameBoard/Squads")
    var overlay: MovementOverlay = main.get_node("GameBoard/MovementOverlay")
    var panel: SquadInfoPanel = main.hud.squad_info_panel
    var selection: SelectionManager = main.get_node("SelectionManager")
    var tm: TurnManager = main.get_node("TurnManager")
    var squad: SquadState = main.battle.get_squad(&"p1_line_squad")
    var token := layer.get_token(&"p1_line_squad")
    var allowance := squad.data.profile.movement

    _right_click(board.get_global_transform_with_canvas() * board.units_to_pixels(Vector2(14.0, 16.0)))
    _check_eq(_notice(main), "Select a squad to move", "feedback with nothing selected")

    _click(token.global_position)
    _check_eq(selection.selected_squad, squad, "Line Squad selected")
    _right_click(board.get_global_transform_with_canvas() * board.units_to_pixels(squad.board_position + Vector2(1.0, 0.0)))
    _check_eq(_notice(main), "Activate Line Squad before moving it", "orders need an activation")
    var activation := main.get_node("ActivationController") as ActivationController
    _check_eq(activation.activate(squad), ActivationController.Result.OK, "Line Squad activated")
    var turn_state := [tm.current_phase, tm.turn_number, tm.priority_player, tm.state]
    var start := squad.board_position
    var destination := start + Vector2(3.0, 4.0)
    _right_click(board.get_global_transform_with_canvas() * board.units_to_pixels(destination))
    _check(squad.board_position.is_equal_approx(destination), "right-click moves the authoritative position")
    _check(is_equal_approx(squad.distance_moved, 5.0), "distance tracked")
    _check(token.is_moving(), "token animating toward the destination")
    _check(token.selected, "selection ring kept while moving")
    _check_eq(selection.selected_squad, squad, "still selected while moving")
    _check(_latest(main).contains(squad.data.display_name + " moving"), "order feedback shown")
    _check(panel.movement_label.text.begins_with("Moved 5.0 / "), "panel shows distance moved")
    _check_eq(panel.name_label.text, squad.data.display_name, "panel still shows the squad")
    for i in 120:
        await process_frame
        if not token.is_moving():
            break
    _check(not token.is_moving(), "token arrived")
    _check(token.position.is_equal_approx(board.units_to_pixels(destination)), "token at the authoritative position")

    var too_far := start + Vector2(allowance + 1.0, 0.0)
    _right_click(board.get_global_transform_with_canvas() * board.units_to_pixels(too_far))
    _check(squad.board_position.is_equal_approx(destination), "out-of-range order leaves position")
    _check(_notice(main).begins_with("Out of range"), "out-of-range feedback")
    _check(overlay.is_showing_rejection(), "rejected destination marked")

    _check_eq([tm.current_phase, tm.turn_number, tm.priority_player, tm.state], turn_state,
        "movement leaves turn state untouched")
    main.queue_free()
    await process_frame


## Activates and ends every squad that may activate until the current phase
## ends. Returns the squad ids in activation order.
func _complete_phase(activation: ActivationController, battle: BattleState, tm: TurnManager) -> Array:
    var phase := tm.current_phase
    var turn := tm.turn_number
    var order := []
    while tm.current_phase == phase and tm.turn_number == turn and order.size() <= battle.get_squads().size():
        var next: SquadState = null
        for state in battle.get_squads():
            if activation.can_activate(state) == ActivationController.Result.OK:
                next = state
                break
        if next == null:
            break
        activation.activate(next)
        order.append(next.squad_id)
        # Some activations end by themselves (e.g. a rally-only activation).
        if activation.is_active_squad(next):
            activation.end_activation()
    return order


## A started game with `p1` and `p2` squads per player and an ActivationController.
func _activation_fixture(p1: int, p2: int, first := P1) -> Dictionary:
    var battle := BattleState.new()
    for i in p1:
        battle.add_squad(_make_state(StringName("p1_%d" % i), P1, Vector2(5.0 + i, 5.0)))
    for i in p2:
        battle.add_squad(_make_state(StringName("p2_%d" % i), P2, Vector2(5.0 + i, 20.0)))
    for state in battle.get_squads():
        # Temporary test fixture value, not game balance data.
        state.data.profile.movement = 6.0
    var tm := _new_turn_manager(first)
    var activation := ActivationController.new()
    activation.bind(battle, tm)
    var movement := MovementController.new()
    movement.bind(battle, tm, Vector2(48.0, 32.0))
    movement.activation = activation
    tm.start_game()
    return {"battle": battle, "tm": tm, "activation": activation, "movement": movement}


func _free_activation_fixture(fixture: Dictionary) -> void:
    fixture.tm.free()
    fixture.activation.free()
    fixture.movement.free()


func test_activation_starts_movement_phase_with_squad_counts() -> void:
    var f := _activation_fixture(2, 3, P2)
    var tm: TurnManager = f.tm
    _check_eq(tm.state, TurnManager.State.IN_PHASE, "phase begun automatically")
    _check_eq(tm.get_remaining_activations(P1), 2, "Player 1 eligible squads")
    _check_eq(tm.get_remaining_activations(P2), 3, "Player 2 eligible squads")
    _check_eq(f.activation.get_active_player(), P2, "the winner of the roll acts first")
    _free_activation_fixture(f)


func test_players_alternate_squad_activations() -> void:
    var f := _activation_fixture(2, 2)
    var players := []
    var battle: BattleState = f.battle
    for id in _complete_phase(f.activation, battle, f.tm):
        players.append(battle.get_squad(id).get_player())
    _check_eq(players, [P1, P2, P1, P2], "activations alternate starting with Player 1")
    _free_activation_fixture(f)


func test_squad_ownership_enforced() -> void:
    var f := _activation_fixture(1, 1)
    var activation: ActivationController = f.activation
    var p1_squad: SquadState = f.battle.get_squad(&"p1_0")
    var p2_squad: SquadState = f.battle.get_squad(&"p2_0")
    _check_eq(activation.get_active_player(), P1, "Player 1 to activate")
    _check_eq(activation.activate(p2_squad), ActivationController.Result.WRONG_PLAYER, "opponent's squad refused")
    _check_eq(activation.active_squad, null, "nothing activated")
    _check_eq(activation.activate(p1_squad), ActivationController.Result.OK, "own squad accepted")
    _check_eq(activation.activate(p2_squad), ActivationController.Result.ACTIVATION_IN_PROGRESS,
        "no second activation while one is running")
    activation.end_activation()
    _check_eq(activation.get_active_player(), P2, "control passes to Player 2")
    _check_eq(activation.activate(p1_squad), ActivationController.Result.ALREADY_ACTIVATED, "Player 1's spent squad refused")
    _check_eq(activation.activate(p2_squad), ActivationController.Result.OK, "Player 2 activates")
    _free_activation_fixture(f)


func test_squad_cannot_activate_twice_in_a_phase() -> void:
    var f := _activation_fixture(2, 1)
    var activation: ActivationController = f.activation
    var first: SquadState = f.battle.get_squad(&"p1_0")
    activation.activate(first)
    activation.end_activation()
    activation.activate(f.battle.get_squad(&"p2_0"))
    activation.end_activation()
    _check_eq(activation.get_active_player(), P1, "Player 1 again")
    _check(activation.has_activated(first), "first squad marked activated")
    _check_eq(activation.activate(first), ActivationController.Result.ALREADY_ACTIVATED, "second activation refused")
    _check_eq(activation.activate(f.battle.get_squad(&"p1_1")), ActivationController.Result.OK,
        "the player's other squad may activate")
    _free_activation_fixture(f)


func test_all_squads_activate_and_phase_advances() -> void:
    var f := _activation_fixture(2, 2)
    var tm: TurnManager = f.tm
    var order := _complete_phase(f.activation, f.battle, tm)
    _check_eq(order.size(), 4, "every squad activated once")
    _check_eq(tm.current_phase, Phase.SHOOTING, "advanced to Shooting")
    _check_eq(tm.state, TurnManager.State.IN_PHASE, "Shooting begun automatically")
    _check_eq(f.activation.get_activated_squads(), [], "activation record cleared for the new phase")
    _free_activation_fixture(f)


func test_player_without_squads_does_not_block_opponent() -> void:
    var f := _activation_fixture(3, 1)
    var battle: BattleState = f.battle
    var players := []
    for id in _complete_phase(f.activation, battle, f.tm):
        players.append(battle.get_squad(id).get_player())
    _check_eq(players, [P1, P2, P1, P1], "Player 1 continues after Player 2 runs out")
    _check_eq(f.tm.current_phase, Phase.SHOOTING, "phase advanced")
    _free_activation_fixture(f)


func test_full_progression_through_all_phases() -> void:
    var f := _activation_fixture(1, 1)
    var tm: TurnManager = f.tm
    var phases := []
    tm.phase_started.connect(func(phase, _turn, _priority): phases.append(phase))
    for i in 2:
        _complete_phase(f.activation, f.battle, tm)
    _check_eq(phases, [Phase.SHOOTING, Phase.MORALE, Phase.CHARGE, Phase.ASSAULT, Phase.CONSOLIDATION, Phase.MOVEMENT],
        "Shooting, Morale and Charge (nothing eligible: pass at once), Assault, Consolidation (procedure), Movement")
    _check_eq(tm.turn_number, 2, "new turn")
    _check_eq(tm.current_phase, Phase.MOVEMENT, "back to Movement")
    _free_activation_fixture(f)


func test_new_turn_resets_activation_state() -> void:
    var f := _activation_fixture(1, 1)
    var activation: ActivationController = f.activation
    var squad: SquadState = f.battle.get_squad(&"p1_0")
    activation.activate(squad)
    activation.end_activation()
    _check(activation.has_activated(squad), "activated in turn 1 Movement")
    activation.activate(f.battle.get_squad(&"p2_0"))
    activation.end_activation()
    for i in 2:
        _complete_phase(activation, f.battle, f.tm)
    _check_eq(f.tm.turn_number, 2, "turn 2")
    _check(not activation.has_activated(squad), "squad may activate again")
    _check_eq(activation.can_activate(squad), ActivationController.Result.OK, "activation available")
    _free_activation_fixture(f)


func test_movement_resets_at_turn_boundary_not_between_phases() -> void:
    var f := _activation_fixture(1, 1)
    var activation: ActivationController = f.activation
    var movement: MovementController = f.movement
    var squad: SquadState = f.battle.get_squad(&"p1_0")
    _check_eq(movement.order_move(squad, squad.board_position + Vector2(1.0, 0.0)),
        MovementRules.Result.NOT_ACTIVATED, "move refused before activation")
    activation.activate(squad)
    var start := squad.board_position
    _check_eq(movement.order_move(squad, start + Vector2(3.0, 4.0)), MovementRules.Result.OK, "activated squad moves")
    activation.end_activation()
    _check_eq(movement.order_move(squad, start), MovementRules.Result.NOT_ACTIVATED, "no moves after its activation")
    _complete_phase(activation, f.battle, f.tm)
    _check_eq(f.tm.current_phase, Phase.SHOOTING, "in Shooting")
    _check_eq(squad.distance_moved, 5.0, "movement tracking kept between phases")
    _check_eq(squad.turn_start_position, start, "turn start kept between phases")
    _complete_phase(activation, f.battle, f.tm)
    _complete_phase(activation, f.battle, f.tm)
    _check_eq(f.tm.turn_number, 2, "turn 2")
    _check_eq(squad.distance_moved, 0.0, "movement reset at the new turn")
    _check_eq(squad.turn_start_position, start + Vector2(3.0, 4.0), "turn starts where the squad stands")
    _free_activation_fixture(f)


func test_removed_squads_update_activation() -> void:
    var f := _activation_fixture(2, 1)
    var activation: ActivationController = f.activation
    var tm: TurnManager = f.tm
    f.battle.remove_squad(&"p1_1")
    _check_eq(tm.get_remaining_activations(P1), 1, "waiting squad removed from the count")
    activation.activate(f.battle.get_squad(&"p1_0"))
    f.battle.remove_squad(&"p1_0")
    _check_eq(activation.active_squad, null, "removing the active squad ends its activation")
    _check_eq(activation.get_active_player(), P2, "play passes on")
    _free_activation_fixture(f)


func test_activation_panel_and_tokens_in_main_scene() -> void:
    var main: Node = await _load_main()
    var panel: ActivationPanel = main.hud.activation_panel
    var layer: SquadLayer = main.get_node("GameBoard/Squads")
    var selection: SelectionManager = main.get_node("SelectionManager")
    var activation: ActivationController = main.get_node("ActivationController")
    var p1_squad: SquadState = main.battle.get_squad(&"p1_line_squad")
    var p2_squad: SquadState = main.battle.get_squad(&"p2_raider_squad")
    _check_eq(main.hud.move_box.heading.text, "Player 1: move a squad", "entitled player shown")
    _check(panel.action_button.disabled, "nothing selected, nothing to activate")

    _click(layer.get_token(&"p2_raider_squad").global_position)
    _check_eq(selection.selected_squad, p2_squad, "opponent squad selectable for inspection")
    _check(panel.action_button.disabled, "cannot activate opponent's squad")
    _check(main.hud.move_box.instruction.text.begins_with("Raider Squad is not the active player's squad"), "reason shown")

    _click(layer.get_token(&"p1_line_squad").global_position)
    _check(not panel.action_button.disabled, "own squad can be activated")
    panel.action_button.pressed.emit()
    _check(activation.is_active_squad(p1_squad), "button activates the selected squad")
    _check_eq(main.hud.move_box.heading.text, "Player 1: move Line Squad", "active squad shown")
    _check_eq(layer.get_token(&"p1_line_squad").activation_display, SquadToken.ActivationDisplay.ACTIVE, "token marked active")
    _check_eq(panel.action_button.text, "End activation", "button offers to end the activation")

    panel.action_button.pressed.emit()
    _check_eq(activation.active_squad, null, "activation ended")
    _check_eq(main.hud.move_box.heading.text, "Player 2: move a squad", "control passed")
    _check(main.hud.army_strip.chip_of(p1_squad).acted, "the army strip dims the squad that has acted")
    _check_eq(layer.get_token(&"p1_line_squad").activation_display, SquadToken.ActivationDisplay.SPENT, "token marked spent")
    _check(main.hud.move_box.instruction.text.begins_with("Line Squad has already acted this phase"), "selected squad already spent")
    main.queue_free()
    await process_frame


## A weapon for tests. Temporary fixture values, not game balance data.
func _make_weapon(weapon_range: float, attacks: int) -> WeaponProfile:
    var weapon := WeaponProfile.new()
    weapon.weapon_name = "Gun %s" % weapon_range
    weapon.range = weapon_range
    weapon.attacks = attacks
    return weapon


## A squad whose models are given as [name, weapon or null, offset] entries,
## optionally followed by a melee weapon.
## Temporary fixture values, not game balance data.
func _make_shooter(squad_id: StringName, player: int, position: Vector2, models: Array,
        quality := 4, wounds := 1) -> SquadState:
    var squad := SquadData.new()
    squad.squad_id = squad_id
    squad.display_name = String(squad_id)
    squad.player = player
    squad.profile = UnitProfile.new()
    squad.profile.quality = quality
    squad.profile.movement = 6.0
    squad.profile.wounds = wounds
    for entry in models:
        var model := SquadModel.new()
        model.model_name = entry[0]
        model.weapon = entry[1]
        model.formation_offset = entry[2]
        if entry.size() > 3:
            model.melee_weapon = entry[3]
        squad.models.append(model)
    return SquadState.new(squad, position)


func test_placeholder_weapons_differ() -> void:
    var rifle: WeaponProfile = load("res://data/weapons/rifle.tres")
    var pistol: WeaponProfile = load("res://data/weapons/pistol.tres")
    var heavy: WeaponProfile = load("res://data/weapons/heavy_gun.tres")
    _check_eq([rifle.weapon_name, pistol.weapon_name, heavy.weapon_name], ["Rifle", "Pistol", "Heavy Gun"], "names")
    _check(rifle.range != pistol.range and heavy.range != rifle.range, "different ranges")
    _check(heavy.attacks != rifle.attacks, "different attack counts")
    var line: SquadData = load("res://data/squads/p1_line_squad.tres")
    _check_eq(line.models.size(), 4, "Line Squad lists its models")
    _check_eq(line.models[3].weapon, heavy, "models reference shared weapon profiles")


## Target bases for ShootingRules.evaluate_model: [position, radius] per point.
func _bases(points: Array, radius := 0.5) -> Array:
    return points.map(func(p: Vector2) -> Array: return [p, radius])


func test_model_eligibility_reasons() -> void:
    var los := LineOfSight.new()
    var targets := _bases([Vector2(20.0, 10.0)])
    var gun := _make_weapon(12.0, 1)
    var r := ShootingRules.evaluate_model("A", gun, Vector2(10.0, 10.0), 0.5, targets, los)
    _check_eq(r.eligibility, CombatResult.Eligibility.ELIGIBLE, "weapon, range and line of sight: can fire")
    _check_eq(r.distance, 9.0, "base-edge distance to target: 10 between centres less two 0.5 radii")
    r = ShootingRules.evaluate_model("B", gun, Vector2(5.0, 10.0), 0.5, targets, los)
    _check_eq(r.eligibility, CombatResult.Eligibility.OUT_OF_RANGE, "14 edge to edge > 12: out of range")
    r = ShootingRules.evaluate_model("C", null, Vector2(10.0, 10.0), 0.5, targets, los)
    _check_eq(r.eligibility, CombatResult.Eligibility.NO_RANGED_WEAPON, "no weapon")
    r = ShootingRules.evaluate_model("D", _make_weapon(0.0, 1), Vector2(10.0, 10.0), 0.5, targets, los)
    _check_eq(r.eligibility, CombatResult.Eligibility.NO_RANGED_WEAPON, "range 0 is not a ranged weapon")
    los.add_blocker(Rect2(14.0, 8.0, 2.0, 4.0))
    r = ShootingRules.evaluate_model("E", gun, Vector2(10.0, 10.0), 0.5, targets, los)
    _check_eq(r.eligibility, CombatResult.Eligibility.NO_LINE_OF_SIGHT, "blocked: no line of sight")


func test_range_boundaries() -> void:
    var gun := _make_weapon(12.0, 1)
    _check(ShootingRules.in_range(gun, 11.5), "within range")
    _check(ShootingRules.in_range(gun, 12.0), "exactly at maximum range")
    _check(not ShootingRules.in_range(gun, 12.01), "beyond maximum range")
    var los := LineOfSight.new()
    # Base edge to base edge: centres 13 apart, two 0.5 bases, 12 between them.
    _check_eq(ShootingRules.evaluate_model("A", gun, Vector2(1.0, 1.0), 0.5, _bases([Vector2(14.0, 1.0)]), los).eligibility,
        CombatResult.Eligibility.ELIGIBLE, "bases exactly 12 apart: in range")
    _check_eq(ShootingRules.evaluate_model("A", gun, Vector2(1.0, 1.0), 0.5, _bases([Vector2(14.01, 1.0)]), los).eligibility,
        CombatResult.Eligibility.OUT_OF_RANGE, "bases 12.01 apart: out of range")


func test_line_of_sight_query() -> void:
    var los := LineOfSight.new()
    _check(los.has_line_of_sight(Vector2(0.0, 0.0), Vector2(40.0, 30.0)), "clear with no blockers")
    los.add_blocker(Rect2(10.0, 4.0, 2.0, 2.0))
    _check(not los.has_line_of_sight(Vector2(0.0, 5.0), Vector2(20.0, 5.0)), "blocker on the line blocks")
    _check(los.has_line_of_sight(Vector2(0.0, 0.0), Vector2(20.0, 0.0)), "blocker off the line does not block")
    _check(los.has_line_of_sight(Vector2(11.0, 5.0), Vector2(20.0, 5.0)), "a model inside a blocker can see out")
    los.clear_blockers()
    _check(los.has_line_of_sight(Vector2(0.0, 5.0), Vector2(20.0, 5.0)), "clear again once removed")


func test_line_of_sight_to_any_target_model() -> void:
    var los := LineOfSight.new()
    los.add_blocker(Rect2(14.0, 9.0, 2.0, 2.0))
    var targets := _bases([Vector2(20.0, 10.0), Vector2(20.0, 14.0)])
    var r := ShootingRules.evaluate_model("A", _make_weapon(12.0, 1), Vector2(10.0, 10.0), 0.5, targets, los)
    _check_eq(r.eligibility, CombatResult.Eligibility.ELIGIBLE, "a visible target model in range is enough")


func test_hit_rolls_against_quality() -> void:
    _check(ShootingRules.is_hit(4, 4), "roll equal to Quality hits")
    _check(ShootingRules.is_hit(6, 4), "roll above Quality hits")
    _check(not ShootingRules.is_hit(3, 4), "roll below Quality misses")
    var dice := ScriptedDice.new([4, 3, 6])
    _check_eq(ShootingRules.roll_attacks(3, dice), [4, 3, 6], "one independent roll per attack")
    var seeded_a := DiceRoller.new(42)
    var seeded_b := DiceRoller.new(42)
    var a := []
    var b := []
    for i in 20:
        a.append(seeded_a.roll_d6())
        b.append(seeded_b.roll_d6())
    _check_eq(a, b, "seeded dice repeat")
    _check(a.all(func(v): return v >= 1 and v <= 6), "rolls are D6 values")


func test_resolve_per_model_and_totals() -> void:
    # Temporary fixture values, not game balance data.
    var firing := _make_shooter(&"shooters", P1, Vector2(10.0, 10.0), [
        ["Leader", _make_weapon(6.0, 1), Vector2.ZERO],
        ["Rifle", _make_weapon(24.0, 1), Vector2(0.0, 1.0)],
        ["Heavy", _make_weapon(24.0, 3), Vector2(0.0, -1.0)],
        ["Unarmed", null, Vector2(1.0, 0.0)],
    ], 4)
    var target := _make_shooter(&"target", P2, Vector2(30.0, 10.0), [["T", null, Vector2.ZERO]])
    var result := ShootingRules.resolve(firing, target, LineOfSight.new(), ScriptedDice.new([5, 2, 4, 6]))
    _check_eq(result.attacker_squad, firing, "firing squad")
    _check_eq(result.target_squad, target, "target squad")
    _check_eq(result.get_eligible_count(), 2, "rifle and heavy fire")
    _check_eq(result.get_ineligible_count(), 2, "leader out of range, unarmed model")
    _check_eq(result.model_results[0].eligibility, CombatResult.Eligibility.OUT_OF_RANGE, "leader reason")
    _check_eq(result.model_results[3].eligibility, CombatResult.Eligibility.NO_RANGED_WEAPON, "unarmed reason")
    _check_eq(result.model_results[1].rolls, [5], "rifle rolled once")
    _check_eq(result.model_results[2].rolls, [2, 4, 6], "heavy rolled three times")
    _check_eq(result.get_total_attacks(), 4, "total attacks")
    _check_eq(result.get_hits(), 3, "5, 4 and 6 hit on Quality 4")
    _check_eq(result.get_misses(), 1, "the 2 misses")


func test_zero_eligible_models_is_a_valid_result() -> void:
    var firing := _make_shooter(&"shooters", P1, Vector2(1.0, 1.0), [
        ["Pistol", _make_weapon(6.0, 1), Vector2.ZERO], ["Unarmed", null, Vector2(1.0, 0.0)]])
    var target := _make_shooter(&"target", P2, Vector2(40.0, 30.0), [["T", null, Vector2.ZERO]])
    var result := ShootingRules.resolve(firing, target, LineOfSight.new(), ScriptedDice.new([]))
    _check_eq(result.model_results.size(), 2, "both models reported")
    _check_eq([result.get_eligible_count(), result.get_total_attacks(), result.get_hits(), result.get_misses()],
        [0, 0, 0, 0], "zero shots")


## A started game with shooters for both players and all controllers bound.
func _shooting_fixture(extra_p1 := false) -> Dictionary:
    var battle := BattleState.new()
    var rifle := _make_weapon(24.0, 1)
    battle.add_squad(_make_shooter(&"p1_a", P1, Vector2(10.0, 10.0), [["Rifle", rifle, Vector2.ZERO]]))
    if extra_p1:
        battle.add_squad(_make_shooter(&"p1_b", P1, Vector2(10.0, 20.0), [["Rifle", rifle, Vector2.ZERO]]))
    battle.add_squad(_make_shooter(&"p2_a", P2, Vector2(30.0, 10.0), [["Rifle", rifle, Vector2.ZERO]]))
    var tm := _new_turn_manager()
    var activation := ActivationController.new()
    activation.bind(battle, tm)
    var shooting := ShootingController.new()
    shooting.bind(tm, activation, battle)
    # Rifles (S0) against T0 wound on 2+; neither squad has an armor save.
    shooting.dice = ScriptedDice.new([6, 6, 6, 6, 6, 6])
    tm.start_game()
    return {"battle": battle, "tm": tm, "activation": activation, "shooting": shooting}


func _free_shooting_fixture(f: Dictionary) -> void:
    f.tm.free()
    f.activation.free()
    f.shooting.free()


func test_shooting_only_in_shooting_phase() -> void:
    var f := _shooting_fixture()
    var p1: SquadState = f.battle.get_squad(&"p1_a")
    var p2: SquadState = f.battle.get_squad(&"p2_a")
    f.activation.activate(p1)
    _check_eq(f.shooting.order_shot(p1, p2), ShootingRules.OrderResult.WRONG_PHASE, "refused in Movement")
    _check(f.activation.is_active_squad(p1), "refused order does not spend the activation")
    f.activation.end_activation()
    _complete_phase(f.activation, f.battle, f.tm)
    _check_eq(f.tm.current_phase, Phase.SHOOTING, "now Shooting")
    _complete_phase(f.activation, f.battle, f.tm)
    _check_eq([f.tm.current_phase, f.tm.turn_number], [Phase.MOVEMENT, 2],
        "Shooting over: Morale, Charge, Assault and Consolidation have nothing to do; next round")
    f.activation.activate(f.battle.get_squad(&"p1_a"))
    _check_eq(f.shooting.order_shot(p1, p2), ShootingRules.OrderResult.WRONG_PHASE, "refused once Shooting is over")
    _check_eq(ShootingRules.validate_order(p1, p2, Phase.MORALE, true, f.battle), ShootingRules.OrderResult.WRONG_PHASE,
        "refused in Morale")
    _free_shooting_fixture(f)


## Advances `f` to the Shooting phase of turn 1.
func _to_shooting(f: Dictionary) -> void:
    _complete_phase(f.activation, f.battle, f.tm)


func test_cannot_target_own_squad() -> void:
    var f := _shooting_fixture(true)
    _to_shooting(f)
    var p1: SquadState = f.battle.get_squad(&"p1_a")
    f.activation.activate(p1)
    _check_eq(f.shooting.order_shot(p1, f.battle.get_squad(&"p1_b")), ShootingRules.OrderResult.OWN_SQUAD,
        "own squad refused")
    _check(f.activation.is_active_squad(p1), "activation not spent")
    _free_shooting_fixture(f)


func test_cannot_shoot_with_opponents_squad() -> void:
    var f := _shooting_fixture()
    _to_shooting(f)
    var p1: SquadState = f.battle.get_squad(&"p1_a")
    var p2: SquadState = f.battle.get_squad(&"p2_a")
    _check_eq(f.activation.get_active_player(), P1, "Player 1 to activate")
    _check_eq(f.activation.activate(p2), ActivationController.Result.WRONG_PLAYER, "cannot activate opponent's squad")
    _check_eq(f.shooting.order_shot(p2, p1), ShootingRules.OrderResult.NOT_ACTIVATED, "cannot shoot with it")
    _free_shooting_fixture(f)


func test_shooting_spends_activation_and_passes_control() -> void:
    var f := _shooting_fixture()
    _to_shooting(f)
    var p1: SquadState = f.battle.get_squad(&"p1_a")
    var p2: SquadState = f.battle.get_squad(&"p2_a")
    var results := []
    f.shooting.shot_resolved.connect(func(r): results.append(r))
    # Player 2's squad saves on 4+: hit 6, wound 6, save 4. Player 1's squad has
    # no save: hit 6, wound 6.
    p2.data.profile.armor_save = 4
    f.shooting.dice = ScriptedDice.new([6, 6, 4, 6, 6])
    f.activation.activate(p1)
    _check_eq(f.shooting.order_shot(p1, p2), ShootingRules.OrderResult.OK, "shot accepted")
    _check_eq(results.size(), 1, "result reported")
    _check_eq(results[0].get_hits(), 1, "rifle hit on a 6")
    _check_eq(results[0].get_saves(), 1, "wound saved")
    _check(f.activation.has_activated(p1), "activation spent")
    _check_eq(f.activation.active_squad, null, "no squad active")
    _check_eq(f.activation.get_active_player(), P2, "control passes to Player 2")
    _check_eq(f.shooting.order_shot(p1, p2), ShootingRules.OrderResult.NOT_ACTIVATED, "cannot shoot again")
    _check_eq(f.activation.activate(p1), ActivationController.Result.ALREADY_ACTIVATED, "cannot reactivate")
    f.activation.activate(p2)
    _check_eq(f.shooting.order_shot(p2, p1), ShootingRules.OrderResult.OK, "Player 2 shoots back")
    # Player 1's squad has one model: the wound has only one recipient, so it is
    # allocated without asking.
    _check(not f.shooting.is_allocation_pending(), "the forced wound needs no allocation choice")
    _check_eq(f.battle.get_squad(&"p1_a"), null, "Player 1's single model removed, squad destroyed")
    _check_eq(f.activation.active_squad, null, "Player 2's activation completed")
    _check_eq([f.tm.current_phase, f.tm.turn_number], [Phase.MOVEMENT, 2], "the phase advances once both have shot (to the next round)")
    _free_shooting_fixture(f)


func test_zero_eligible_shot_still_spends_activation() -> void:
    var f := _shooting_fixture()
    _to_shooting(f)
    var p1: SquadState = f.battle.get_squad(&"p1_a")
    var p2: SquadState = f.battle.get_squad(&"p2_a")
    p2.board_position = Vector2(45.0, 30.0)
    var results := []
    f.shooting.shot_resolved.connect(func(r): results.append(r))
    f.activation.activate(p1)
    _check_eq(f.shooting.order_shot(p1, p2), ShootingRules.OrderResult.OK, "order accepted")
    _check_eq(results[0].get_eligible_count(), 0, "no model in range")
    _check_eq(results[0].get_total_attacks(), 0, "no attacks")
    _check(f.activation.has_activated(p1), "activation spent anyway")
    _check_eq(f.activation.get_active_player(), P2, "control passes")
    _free_shooting_fixture(f)


func test_shooting_in_main_scene() -> void:
    var main: Node = await _load_main()
    var layer: SquadLayer = main.get_node("GameBoard/Squads")
    var activation: ActivationController = main.get_node("ActivationController")
    var shooting: ShootingController = main.get_node("ShootingController")
    var panel: ActivationPanel = main.hud.activation_panel
    var tm: TurnManager = main.get_node("TurnManager")
    # Hits: Trooper rifles 1, 1 (misses); Gunner heavy gun 4, 6, 3 (2 hits on Q4).
    # Wounds: heavy gun S5 vs T3 needs 3+: 5, 2 (1 wound). Save: 5+ with AP1 is 6+: 3 (fails).
    shooting.dice = ScriptedDice.new([1, 1, 4, 6, 3, 5, 2, 3])
    _complete_phase(activation, main.battle, tm)
    _check_eq(tm.current_phase, Phase.SHOOTING, "Shooting phase")
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider_token := layer.get_token(&"p2_raider_squad")
    _check_eq(layer.get_token(&"p1_line_squad").model_offsets.size(), 4, "token draws Line Squad's 4 models")

    _right_click(raider_token.global_position)
    _check_eq(_notice(main), "Activate a squad to shoot", "targeting needs an activated squad")
    _click(layer.get_token(&"p1_line_squad").global_position)
    panel.action_button.pressed.emit()
    _check(activation.is_active_squad(line), "Line Squad activated")
    _check(_prompt(main).begins_with("Right-click a ringed enemy squad to shoot it"), "targeting prompt shown")
    _right_click(layer.get_token(&"p1_line_squad").global_position)
    _check_eq(_notice(main), "Cannot shoot your own squad", "own squad refused")
    var allocation: AllocationPanel = main.hud.allocation_panel
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    _check(not allocation.visible, "allocation panel hidden before shooting")
    _right_click(raider_token.global_position)
    _check(allocation.visible, "defender asked to allocate the unsaved wound")
    _check_eq([main.hud.action_prompt.heading, _prompt(main)], ["Player 2: allocate 1 wound", "Line Squad's shooting on Raider Squad."], "allocation prompt")
    _check_eq(allocation.get_child_count(), 3, "one button per living Raider")
    _check(activation.is_active_squad(line), "shooter's activation held open")
    _check(panel.action_button.disabled, "cannot end the activation mid-allocation")
    _check(not panel.visible, "no activation while wounds wait")
    allocation.get_button(1).pressed.emit()
    _check(not allocation.visible, "allocation finished")
    _check(raider.get_model(1).removed, "the chosen Raider is the casualty")
    _check_eq(raider.get_model_count(), 2, "two Raiders left")
    _check_eq(raider_token.model_offsets.size(), 2, "token no longer draws the casualty")
    _check(_latest(main).begins_with("Line Squad shot Raider Squad"), "result shown")
    _check(_latest(main).contains("Wounds 1: 0 saved, 1 unsaved"), "wounds and saves summarised")
    _check(not "\n".join(main.hud.results.latest().lines).contains("Gunner:") and _latest(main).contains("Gunner: "),
        "the per-model lines are in the detail only")
    _check_eq(_sidebar_headers(_dice(main)), ["2 of 5, on 4+", "1 of 2, on 3+", "0 of 1, on 6+"],
        "the sidebar's tallies and roll targets")
    _check(_latest(main).contains("Casualties: Raider"), "casualty named")
    _check(_latest(main).contains("Raider Squad: 2 models left"), "models remaining")
    # The Sergeant's pistol (12) is out of range. Range is base edge to base
    # edge: the far Trooper stands 24.2 from the nearest Raider centre to
    # centre, but its bases are 23.2 apart, so its rifle (24) fires.
    _check(_latest(main).contains("Fired: 3  Unable: 1 (out of range)"), "per-model eligibility counted: %s" % _latest(main))
    _check(_latest(main).contains("Attacks 5: 2 hit, 3 miss"), "rolls 1, 1 (rifles), 4, 6, 3 (heavy gun) on Quality 4")
    _check(_recorded_dice(_dice(main).result)[0][0] == [1, 1, 4, 6, 3], "the dice sidebar has each roll")
    _check(activation.has_activated(line), "activation spent")
    _check_eq(main.hud.action_prompt.player, P2, "control passed")
    main.queue_free()
    await process_frame


## Board-edge shooting: the information panels beside the battlefield must not
## cover it or take its clicks. The squad info panel used to widen to fit its
## longest line ("Models 10/10, 10 W left") and, anchored right, grow left over
## the board's right edge, where it swallowed right-clicks on squads there.
func test_info_panel_leaves_board_edge_targets_clickable() -> void:
    # At the design size the column stands right beside the board (the headless
    # window is square).
    var window_size := root.size
    root.size = Vector2i(HUD.DESIGN_SIZE)
    await process_frame
    var main: Node = await _load_main()
    var layer: SquadLayer = main.get_node("GameBoard/Squads")
    var board: GameBoard = main.get_node("GameBoard")
    var activation: ActivationController = main.get_node("ActivationController")
    var tm: TurnManager = main.get_node("TurnManager")
    var panel: ActivationPanel = main.hud.activation_panel
    var info: Control = main.hud.squad_info_panel
    var feedback: Control = main.hud.results
    _complete_phase(activation, main.battle, tm)
    _check_eq(tm.current_phase, Phase.SHOOTING, "Shooting phase")
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    _click(layer.get_token(&"p1_line_squad").global_position)
    panel.action_button.pressed.emit()
    _check(activation.is_active_squad(line), "Line Squad activated")
    var board_rect := board.get_global_transform_with_canvas() * board.get_board_rect()
    # Whichever squad it shows, the panel stays in its column beside the board.
    for state in main.battle.get_squads():
        main.selection.select(state)
        await process_frame
        _check(not info.get_global_rect().intersects(board_rect),
            "info panel %s clear of the board %s showing %s" % [info.get_global_rect(), board_rect, state.squad_id])
        _check(not info.get_global_rect().intersects(feedback.get_global_rect()),
            "the results %s start below the info panel showing %s" % [feedback.get_global_rect(), state.squad_id])
    main.selection.select(line)
    await process_frame
    # A Raider pressed into the top-right corner, under where the panel spread.
    var models := raider.get_living_models()
    raider.place_models({models[0].model_id: Vector2(47.5, 0.5), models[1].model_id: Vector2(47.5, 2.0),
        models[2].model_id: Vector2(46.0, 0.5)})
    layer.get_token(&"p2_raider_squad").snap_to_target()
    await process_frame
    var clicked := []
    layer.squad_right_clicked.connect(func(state: SquadState, _point: Vector2): clicked.append(state))
    for model in models:
        clicked.clear()
        var at := board.get_global_transform_with_canvas() * board.units_to_pixels(raider.get_model_position(model))
        _right_click(at)
        _check_eq(clicked, [raider], "right-click on the Raider at %s reaches the battlefield" % raider.get_model_position(model))
    main.queue_free()
    root.size = window_size
    await process_frame


## Board-edge shooting rules: range (base edge to base edge), line of sight
## (centre to centre) and terrain judge squads at the board's edges and corners
## exactly as anywhere else, and the target preview (check_order,
## target_feedback) agrees with what resolve() then does. Each geometry is
## checked as given, mirrored left-right, mirrored top-bottom and rotated a half
## turn, and with shooter and target swapped.
func test_shooting_at_board_edges_and_corners() -> void:
    var can := ShootingRules.ShotOutlook.CAN_FIRE
    var out := ShootingRules.ShotOutlook.OUT_OF_RANGE
    var cannot := ShootingRules.ShotOutlook.CANNOT_FIRE
    # [case, shooter centre, target centre, weapon range, LOS blocker rect or null, expected].
    # Bases have radius 0.5, so base-edge distance is centre distance - 1.
    var cases := [
        ["target in a corner, in range", Vector2(10, 8), Vector2(0.5, 0.5), 12.0, null, can],
        ["target in a corner, out of range", Vector2(10, 8), Vector2(0.5, 0.5), 11.0, null, out],
        ["target on an edge, in range", Vector2(24, 10), Vector2(24, 0.5), 9.0, null, can],
        ["target on an edge, out of range", Vector2(24, 10), Vector2(24, 0.5), 8.0, null, out],
        ["shooter on an edge, at exactly its range", Vector2(0.5, 16), Vector2(20.5, 16), 19.0, null, can],
        ["shooter on an edge, just short", Vector2(0.5, 16), Vector2(20.5, 16), 18.99, null, out],
        ["both on the same edge, open", Vector2(4, 0.5), Vector2(24, 0.5), 24.0, null, can],
        ["both on the same edge, ruin between", Vector2(4, 0.5), Vector2(24, 0.5), 24.0, Rect2(13, 0, 2, 3), cannot],
        ["both on the same edge, ruin beside the line", Vector2(4, 0.5), Vector2(24, 0.5), 24.0, Rect2(13, 1.2, 2, 3), can],
        ["opposite edges, in range", Vector2(24, 0.5), Vector2(24, 31.5), 30.0, null, can],
        ["opposite edges, out of range", Vector2(24, 0.5), Vector2(24, 31.5), 24.0, null, out],
        ["opposite corners, in range", Vector2(0.5, 0.5), Vector2(47.5, 31.5), 60.0, null, can],
        ["opposite corners, ruin at the centre", Vector2(0.5, 0.5), Vector2(47.5, 31.5), 60.0, Rect2(22, 14, 4, 4), cannot],
    ]
    var feedback_for := {can: ShootingController.TargetFeedback.IN_RANGE,
        out: ShootingController.TargetFeedback.OUT_OF_RANGE, cannot: ShootingController.TargetFeedback.NONE}
    var eligibility_for := {can: CombatResult.Eligibility.ELIGIBLE,
        out: CombatResult.Eligibility.OUT_OF_RANGE, cannot: CombatResult.Eligibility.NO_LINE_OF_SIGHT}
    for c in cases:
        for mirror in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)]:
            for swapped in [false, true]:
                var a: Vector2 = _mirrored(c[1], mirror)
                var b: Vector2 = _mirrored(c[2], mirror)
                if swapped:
                    var t := a
                    a = b
                    b = t
                var label := "%s (mirror %s%s)" % [c[0], mirror, ", swapped" if swapped else ""]
                var gun := _make_weapon(c[3], 2)
                var firing := _make_shooter(&"p1_edge", P1, a, [["Gunner", gun, Vector2.ZERO]])
                var target := _make_shooter(&"p2_edge", P2, b, [["Mark", _make_weapon(c[3], 2), Vector2.ZERO]])
                var f := _battle_fixture([firing, target])
                var pieces := []
                if c[4] != null:
                    var r: Rect2 = c[4]
                    var p := _mirrored(r.position, mirror)
                    var q := _mirrored(r.end, mirror)
                    var poly := _rect_poly(minf(p.x, q.x), minf(p.y, q.y), maxf(p.x, q.x), maxf(p.y, q.y))
                    pieces.append(_piece(poly, poly))
                f.shooting.set_terrain(_terrain(pieces))
                var expected: ShootingRules.ShotOutlook = c[5]
                var los: LineOfSight = f.shooting.line_of_sight
                _check_eq(ShootingRules.shot_outlook(firing, target, los), expected, "%s: outlook" % label)
                _check_eq(f.shooting.target_feedback(firing, target), feedback_for[expected], "%s: indicator" % label)
                _check_eq(f.shooting.check_order(firing, target),
                    ShootingRules.OrderResult.NO_VISIBLE_TARGET if expected == cannot else ShootingRules.OrderResult.OK,
                    "%s: order check" % label)
                _check_eq(target in f.shooting.valid_targets(firing), expected != cannot, "%s: offered as a target" % label)
                var result := ShootingRules.resolve(firing, target, los, DiceRoller.new(1), f.shooting.terrain)
                _check_eq(result.model_results.size(), 1, "%s: one model judged" % label)
                if result.model_results.size() == 1:
                    _check_eq(result.model_results[0].eligibility, eligibility_for[expected], "%s: resolution agrees" % label)
                    _check_eq(result.model_results[0].rolls.size(), 2 if expected == can else 0, "%s: dice rolled only if it fires" % label)
                _free_battle_fixture(f)


## `p` reflected across the 48 x 32 board's vertical (mirror.x) and horizontal (mirror.y) centre lines.
func _mirrored(p: Vector2, mirror: Vector2i) -> Vector2:
    return Vector2(48.0 - p.x if mirror.x else p.x, 32.0 - p.y if mirror.y else p.y)


## Shoots with a Player 1 squad of `models` (as for _make_shooter) at (10, 10)
## at `target`, a Player 2 squad, through the controller's real order path in
## the Shooting phase, with `terrain_pieces` on the battlefield and `rolls` as
## the dice. Returns [order result, the CombatResult the HUD would report (the
## allocation request if wounds are pending, else the resolved shot), its
## report text].
func _shot_report(models: Array, target: SquadState, rolls: Array[int], terrain_pieces := [],
        sidebar: DiceView = null) -> Array:
    var battle := BattleState.new()
    var firing := _make_shooter(&"p1_s", P1, Vector2(10.0, 10.0), models)
    battle.add_squad(firing)
    battle.add_squad(target)
    var tm := _new_turn_manager()
    var activation := ActivationController.new()
    activation.bind(battle, tm)
    var shooting := ShootingController.new()
    shooting.bind(tm, activation, battle)
    shooting.set_terrain(_terrain(terrain_pieces))
    tm.start_game()
    _complete_phase(activation, battle, tm)
    _check_eq(tm.current_phase, Phase.SHOOTING, "Shooting phase")
    activation.activate(firing)
    shooting.dice = ScriptedDice.new(rolls)
    if sidebar:
        shooting.shot_rolled.connect(sidebar.show_result)
    var reported := []
    shooting.allocation_required.connect(func(r: CombatResult, _left: int) -> void: reported.append(r))
    shooting.shot_resolved.connect(func(r: CombatResult) -> void: reported.append(r))
    var order := shooting.order_shot(firing, target)
    var result: CombatResult = reported[0] if not reported.is_empty() else null
    var text := HUD.format_combat_result(result) if result else ""
    var unused: int = shooting.dice.rolls.size()
    tm.free()
    activation.free()
    shooting.free()
    return [order, result, text, unused]


## Checks that `result` judged its models with exactly `eligibility` (one entry
## per model, in order) and rolled `shots` attack dice in all.
func _check_resolution(result: CombatResult, eligibility: Array, shots: int, label: String) -> void:
    if result == null:
        _check(false, "%s: the shot was resolved" % label)
        return
    var judged := []
    for model in result.model_results:
        judged.append(model.eligibility)
    _check_eq(judged, eligibility, "%s: each model's eligibility" % label)
    _check_eq(result.get_total_attacks(), shots, "%s: attack dice rolled" % label)


func test_feedback_when_no_model_has_a_ranged_weapon() -> void:
    var target := _make_shooter(&"p2_t", P2, Vector2(20.0, 10.0), [["Mark", null, Vector2.ZERO]])
    var report := _shot_report([["Brawler", null, Vector2.ZERO, _make_melee(2)],
        ["Brawler", null, Vector2(1.0, 0.0), _make_melee(2)]], target, [])
    _check_eq(report[0], ShootingRules.OrderResult.OK, "the order is accepted and spends the activation")
    var none := CombatResult.Eligibility.NO_RANGED_WEAPON
    _check_resolution(report[1], [none, none], 0, "no ranged weapon")
    _check_eq(report[2], "\n".join(["p1_s targeted p2_t", "No shots fired — 2 no ranged weapon",
        "p2_t: 1 models left"]), "no ranged weapon: report")


func test_feedback_when_every_shot_is_out_of_range() -> void:
    var target := _make_shooter(&"p2_t", P2, Vector2(30.0, 10.0), [["Mark", null, Vector2.ZERO]])
    var report := _shot_report([["Pistol", _make_weapon(6.0, 1), Vector2.ZERO],
        ["Rifle", _make_weapon(12.0, 2), Vector2(0.0, 1.0)]], target, [])
    var out := CombatResult.Eligibility.OUT_OF_RANGE
    _check_resolution(report[1], [out, out], 0, "out of range")
    _check_eq(report[2], "\n".join(["p1_s targeted p2_t", "No shots fired — 2 out of range",
        "p2_t: 1 models left"]), "out of range: report")


## A wall between the shooters and the near target model; the far target model
## is in sight (so the squad may be targeted) but out of every weapon's range.
func _screened_target() -> SquadState:
    return _squad_at(&"p2_t", P2, [Vector2(20.0, 10.0), Vector2(10.0, 30.0)])


func _wall() -> TerrainPiece:
    var wall := _rect_poly(14.0, 5.0, 16.0, 15.0)
    return _piece(wall, wall)


func test_feedback_when_every_shot_is_blocked_by_line_of_sight() -> void:
    var report := _shot_report([["Rifle", _make_weapon(12.0, 1), Vector2.ZERO],
        ["Rifle", _make_weapon(12.0, 1), Vector2(0.0, -2.0)]], _screened_target(), [], [_wall()])
    _check_eq(report[0], ShootingRules.OrderResult.OK, "the squad is visible, so the order is accepted")
    var blocked := CombatResult.Eligibility.NO_LINE_OF_SIGHT
    _check_resolution(report[1], [blocked, blocked], 0, "line of sight")
    _check_eq(report[2], "\n".join(["p1_s targeted p2_t", "No shots fired — 2 no line of sight",
        "p2_t: 2 models left"]), "line of sight: report")


func test_feedback_summarises_mixed_reasons_for_not_firing() -> void:
    var report := _shot_report([["Rifle", _make_weapon(12.0, 1), Vector2.ZERO],
        ["Rifle", _make_weapon(12.0, 1), Vector2(0.0, -2.0)],
        ["Pistol", _make_weapon(3.0, 1), Vector2(-1.0, 0.0)],
        ["Brawler", null, Vector2(-1.0, -2.0), _make_melee(1)]], _screened_target(), [], [_wall()])
    var e := CombatResult.Eligibility
    _check_resolution(report[1], [e.NO_LINE_OF_SIGHT, e.NO_LINE_OF_SIGHT, e.OUT_OF_RANGE, e.NO_RANGED_WEAPON],
        0, "mixed")
    # Most common reason first; ties in the order the rules list them.
    _check_eq(report[2], "\n".join(["p1_s targeted p2_t",
        "No shots fired — 2 no line of sight, 1 no ranged weapon, 1 out of range",
        "p2_t: 2 models left"]), "mixed: one summary line, no per-model list")


func test_feedback_when_every_shot_misses() -> void:
    var target := _make_shooter(&"p2_t", P2, Vector2(20.0, 10.0), [["Mark", null, Vector2.ZERO]])
    # Quality 4: rolls of 1, 2, 3, 3 all miss. The pistol cannot reach.
    var report := _shot_report([["Rifle", _make_weapon(24.0, 2), Vector2.ZERO],
        ["Rifle", _make_weapon(24.0, 2), Vector2(0.0, 1.0)],
        ["Pistol", _make_weapon(3.0, 1), Vector2(-1.0, 0.0)]], target, [1, 2, 3, 3])
    var e := CombatResult.Eligibility
    _check_resolution(report[1], [e.ELIGIBLE, e.ELIGIBLE, e.OUT_OF_RANGE], 4, "all miss")
    if report[1]:
        _check_eq(report[1].get_hits(), 0, "all miss: no hits resolved")
    _check_eq(report[2], "\n".join(["p1_s shot p2_t", "No hits — 4 shots missed",
        "Target: None cover, armour none; hits on 4+", "Fired: 2  Unable: 1 (out of range)",
        "p2_t: 1 models left"]), "all miss: report")
    # One shot, one miss, nobody held back.
    report = _shot_report([["Rifle", _make_weapon(24.0, 1), Vector2.ZERO]],
        _make_shooter(&"p2_t", P2, Vector2(20.0, 10.0), [["Mark", null, Vector2.ZERO]]), [3])
    _check_resolution(report[1], [e.ELIGIBLE], 1, "single miss")
    _check_eq(report[2], "\n".join(["p1_s shot p2_t", "No hits — 1 shot missed",
        "Target: None cover, armour none; hits on 4+", "Fired: 1", "p2_t: 1 models left"]), "single miss: report")


## A shot that hits reports its totals; its dice and the numbers they needed
## are in the dice sidebar, so no model is listed.
func test_feedback_when_a_shot_hits() -> void:
    var target := _make_shooter(&"p2_t", P2, Vector2(20.0, 10.0), [["Mark", null, Vector2.ZERO]])
    # Hits 6 (hit), 1 (miss); wound 5 (S0 vs T0 wounds on 2+); no armour save.
    # The lone Mark takes the wound without a choice, so the shot resolves at once.
    var report := _shot_report([["Rifle", _make_weapon(24.0, 2), Vector2.ZERO],
        ["Pistol", _make_weapon(3.0, 1), Vector2(-1.0, 0.0)]], target, [6, 1, 5])
    var e := CombatResult.Eligibility
    _check_resolution(report[1], [e.ELIGIBLE, e.OUT_OF_RANGE], 2, "a hit")
    _check_eq(report[2], "\n".join(["p1_s shot p2_t", "Target: None cover, armour none; hits on 4+",
        "Fired: 1  Unable: 1 (out of range)", "Attacks 2: 1 hit, 1 miss", "Wounds 1: 0 saved, 1 unsaved",
        "Casualties: Mark", "p2_t destroyed"]), "a hit: totals only")


## The dice the sidebar shows once settled, per stage: [faces, success flags].
func _sidebar_dice(sidebar: DiceView) -> Array:
    sidebar.settle()
    var shown := []
    for i in 3:
        var row := sidebar.get_row(i)
        shown.append([row.drawn_faces().duplicate(), row.success.duplicate()])
    return shown


## Every roll `result` recorded, per stage, as [faces, success flags], model
## by model in order: what the sidebar must show.
func _recorded_dice(result: CombatResult) -> Array:
    var recorded := [[[], []], [[], []], [[], []]]
    for model in result.model_results:
        recorded[0][0].append_array(model.rolls)
        recorded[0][1].append_array(model.hit_success)
        recorded[1][0].append_array(model.wound_rolls)
        recorded[1][1].append_array(model.wound_success)
        recorded[2][0].append_array(model.save_rolls)
        recorded[2][1].append_array(model.save_success)
    return recorded


func _sidebar_headers(sidebar: DiceView) -> Array:
    sidebar.settle()
    return [sidebar.get_header(0).text, sidebar.get_header(1).text, sidebar.get_header(2).text]


## The sidebar shows exactly the dice the shot rolled, each with the outcome
## resolution recorded for it, and the stages roll in order (Hits, then
## Wounds, then Saves) before settling; no game die is used for the display.
func test_dice_sidebar_shows_the_recorded_dice() -> void:
    var target := _make_shooter(&"p2_t", P2, Vector2(20.0, 10.0),
        [["A", null, Vector2.ZERO], ["B", null, Vector2(0.0, 1.0)], ["C", null, Vector2(0.0, 2.0)]])
    target.data.profile.armor_save = 4
    var sidebar := DiceView.new()
    root.add_child(sidebar)
    var exhausted := ScriptedDice.exhausted_count
    # Quality 4. Hits: Rifle 6, 2, 4 (two hits); Carbine 5, 1 (one hit). The pistol
    # cannot reach. Wounds (2+): Rifle 3, 1 (one); its save (4+) 5 holds.
    # Carbine wound 6; its save 2 fails: one unsaved wound, the defender's choice.
    var rolls: Array[int] = [6, 2, 4, 5, 1, 3, 1, 5, 6, 2]
    var report := _shot_report([["Rifle", _make_weapon(24.0, 3), Vector2.ZERO],
        ["Carbine", _make_weapon(24.0, 2), Vector2(0.0, 1.0)],
        ["Pistol", _make_weapon(3.0, 1), Vector2(-1.0, 0.0)]], target, rolls, [], sidebar)
    var result: CombatResult = report[1]
    _check(result != null and sidebar.result == result, "the sidebar shows the shot")
    _check(sidebar.visible, "shown once a ranged attack is rolled")
    _check_eq([report[3], ScriptedDice.exhausted_count], [0, exhausted], "exactly the ten scripted dice were used")
    # Animation: the Hits dice roll first, then Wounds, then Saves; each settles on its actual faces.
    _check_eq(sidebar.get_row(0).show, DiceRow.Show.ROLLING, "the Hits dice roll first")
    _check_eq([sidebar.get_row(1).show, sidebar.get_row(2).show], [DiceRow.Show.WAITING, DiceRow.Show.WAITING],
        "Wounds and Saves wait")
    _check_eq(sidebar.get_header(0).text, " ", "no tally until the dice settle")
    _check(not sidebar.is_settled(), "still rolling")
    sidebar.advance(DiceView.ROLL_TIME)
    _check_eq(sidebar.get_row(0).drawn_faces(), [6, 2, 4, 5, 1], "the Hits dice settle on their rolls")
    _check_eq(sidebar.get_header(0).text, "3 of 5, on 4+", "with their tally")
    sidebar.advance(DiceView.STAGE_GAP - DiceView.ROLL_TIME)
    _check_eq([sidebar.get_row(0).show, sidebar.get_row(1).show, sidebar.get_row(2).show],
        [DiceRow.Show.SETTLED, DiceRow.Show.ROLLING, DiceRow.Show.WAITING], "the Hits stay while the Wounds roll")
    sidebar.advance(DiceView.STAGE_GAP)
    _check_eq(sidebar.get_row(2).show, DiceRow.Show.ROLLING, "then the Saves roll")
    sidebar.advance(DiceView.ROLL_TIME)
    _check(sidebar.is_settled(), "and everything settles")
    _check_eq(_sidebar_dice(sidebar), [[[6, 2, 4, 5, 1], [true, false, true, true, false]],
        [[3, 1, 6], [true, false, true]], [[5, 2], [true, false]]], "each stage's faces and outcomes")
    if result:
        _check_eq(_sidebar_dice(sidebar), _recorded_dice(result), "exactly the rolls and outcomes the result recorded")
        _check_eq([result.get_hits(), result.get_wounds(), result.get_saves()], [3, 2, 1],
            "the recorded totals agree")
    _check_eq(_sidebar_headers(sidebar), ["3 of 5, on 4+", "2 of 3, on 2+", "1 of 2, on 4+"], "stage tallies")
    _check_eq(report[0], ShootingRules.OrderResult.OK, "the shot itself resolved as usual")
    sidebar.queue_free()


## Stages without dice say why, and no dice are invented for them.
func test_dice_sidebar_empty_stages() -> void:
    var sidebar := DiceView.new()
    root.add_child(sidebar)
    var mark := func(armour: int) -> SquadState:
        var squad := _make_shooter(&"p2_t", P2, Vector2(20.0, 10.0), [["Mark", null, Vector2.ZERO]])
        squad.data.profile.armor_save = armour
        return squad
    # Every attack misses.
    var report := _shot_report([["Rifle", _make_weapon(24.0, 3), Vector2.ZERO]], mark.call(4), [1, 2, 3] as Array[int], [], sidebar)
    _check_eq(_sidebar_dice(sidebar), [[[1, 2, 3], [false, false, false]], [[], []], [[], []]],
        "no hits: the attack dice and nothing else")
    _check_eq(_sidebar_headers(sidebar), ["0 of 3, on 4+", "No rolls: no hits", "No rolls: no wounds"],
        "no hits: the empty stages say why")
    _check_eq(report[3], 0, "no hits: no dice left over")
    # A hit that fails to wound.
    report = _shot_report([["Rifle", _make_weapon(24.0, 1), Vector2.ZERO]], mark.call(4), [5, 1] as Array[int], [], sidebar)
    _check_eq(_sidebar_dice(sidebar), [[[5], [true]], [[1], [false]], [[], []]], "a hit, no wound: an empty save stage")
    _check_eq(_sidebar_headers(sidebar)[2], "No rolls: no wounds", "no wounds: no saves")
    # A wound with no save possible (no armour, no cover).
    report = _shot_report([["Rifle", _make_weapon(24.0, 1), Vector2.ZERO]], mark.call(0), [5, 4] as Array[int], [], sidebar)
    _check_eq(_sidebar_dice(sidebar), [[[5], [true]], [[4], [true]], [[], []]], "an unsavable wound rolls no save")
    _check_eq(_sidebar_headers(sidebar)[2], "None possible: 1 unsaved", "said so")
    _check_eq(report[3], 0, "unsavable: no dice left over")
    # No model can fire: the shot still resolves (and spends the activation) with no dice.
    report = _shot_report([["Pistol", _make_weapon(3.0, 1), Vector2.ZERO]], mark.call(4), [] as Array[int], [], sidebar)
    _check_eq(_sidebar_dice(sidebar), [[[], []], [[], []], [[], []]], "nothing fired: no dice at all")
    _check_eq(_sidebar_headers(sidebar), ["No attack dice: no model could fire", "No rolls: no hits",
        "No rolls: no wounds"], "nothing fired: each stage says why")
    sidebar.queue_free()


## In the main scene: a shot's saves show while the defender is still
## allocating and stay after, and the next ranged attack is a result of its own.
func test_shot_dice_in_main_scene() -> void:
    var main: Node = await _load_main()
    var layer: SquadLayer = main.get_node("GameBoard/Squads")
    var panel: ActivationPanel = main.hud.activation_panel
    var allocation: AllocationPanel = main.hud.allocation_panel
    var results: ResultsBox = main.hud.results
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    raider.board_position = Vector2(26.0, 16.0)
    layer.get_token(&"p2_raider_squad").snap_to_target()
    var at := func(squad: SquadState) -> Vector2:
        return main.game_board.get_global_transform_with_canvas() * main.game_board.units_to_pixels(squad.board_position)
    var exhausted := ScriptedDice.exhausted_count
    _check(results.get_dice().is_empty(), "no dice before any attack")
    var rolled := []
    main.shooting.shot_rolled.connect(func(r: CombatResult) -> void: rolled.append(r))
    # Line Squad: every die misses (rifles 1, 1; heavy gun 2, 3, 1; pistol 1).
    main.shooting.dice = ScriptedDice.new([1, 1, 2, 3, 1, 1])
    _complete_phase(main.activation, main.battle, main.turn_manager)
    _click(at.call(line))
    panel.action_button.pressed.emit()
    _right_click(at.call(raider))
    _check_eq(rolled.size(), 1, "Line Squad shot")
    _check(rolled.size() == 1 and _dice(main).result == rolled[0], "its dice are shown")
    _check_eq(main.shooting.dice.rolls.size(), 0, "every scripted die used, none extra")
    _check_eq(_sidebar_dice(_dice(main)).slice(1), [[[], []], [[], []]], "no hits: no wound or save dice")
    # Raiders (hit on 5+): Boss's pistol 6; carbines 6, 2 and 6, 6. Wounds (S3 v T3, 4+)
    # and saves (4+) model by model: Boss wound 4, save 2 fails; first carbine wound
    # 1; second carbine wounds 5, 3, save 4 holds. One unsaved wound to allocate.
    main.shooting.dice = ScriptedDice.new([6, 6, 2, 6, 6, 4, 2, 1, 5, 3, 4])
    _click(at.call(raider))
    panel.action_button.pressed.emit()
    _right_click(at.call(line))
    _check_eq(rolled.size(), 2, "the Raiders shot")
    _check_eq(main.shooting.dice.rolls.size(), 0, "every scripted die used, none extra")
    var shot: CombatResult = rolled.back()
    var dice := _dice(main)
    _check(dice.result == shot, "the new attack's dice are shown")
    _check(allocation.visible and main.casualties.is_pending(), "the defender is still to allocate")
    # Real time: the animation settles by itself within a second without any input.
    var frames := 0
    while not dice.is_settled() and frames < 240:
        await process_frame
        frames += 1
    _check(dice.is_settled() and results.is_settled(), "settled on its own (%d frames)" % frames)
    _check_eq(_sidebar_dice(dice), _recorded_dice(shot), "the Raiders' recorded dice, saves included, before allocation")
    _check_eq(_sidebar_dice(dice)[2], [[2, 4], [false, true]], "the saves: one failed, one held")
    _check_eq(_sidebar_headers(dice), ["4 of 5, on 5+", "2 of 4, on 4+", "1 of 2, on 4+"], "tallies")
    _check_eq(results.shown().lines[0], "1 wound to allocate.", "the outcome waits for the defender")
    var entry := results.shown()
    allocation.get_button(line.get_living_models()[1].model_id).pressed.emit()
    _check(not main.casualties.is_pending(), "allocated")
    _check(entry.lines[0].begins_with("1 model removed. Line Squad: "), "then says what came of it: %s" % entry.lines[0])
    _check_eq(Array(entry.attacks), [shot], "beside the same dice")
    _check_eq(ScriptedDice.exhausted_count, exhausted, "no scripted die ran out")
    main.queue_free()
    await process_frame


## Every strike of a close combat shows its own dice, with the hits as they were
## judged, and the engagement's result shows all of them.
func test_close_combat_dice() -> void:
    var main: Node = await _load_main()
    var results: ResultsBox = main.hud.results
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    raider.board_position = Vector2(21.0, 16.0)
    main.charge.dice = ScriptedDice.new([6])
    # As test_charge_in_main_scene: the Assault leaves an unsaved wound to allocate.
    main.engagement.dice = ScriptedDice.new([6, 4, 3, 1, 4, 1, 6, 6, 6, 6, 2, 4, 2, 5, 2])
    main.morale.dice = DiceRoller.new(1)
    for i in 2:
        _complete_phase(main.activation, main.battle, main.turn_manager)
    main.activation.activate(line)
    main._on_squad_right_clicked(raider, raider.board_position)
    main._on_squad_right_clicked(raider, raider.board_position)
    _check(main.charge.last_result.succeeded, "the charge went in")
    _check(main.casualties.is_pending(), "wounds wait for allocation")
    var strike: CombatResult = main.casualties.get_pending_result()
    _check_eq(Array(results.shown().attacks), [strike], "the strike being allocated is on show")
    for model in strike.model_results:
        _check_eq([model.hit_success.size(), model.hit_success.count(true)], [model.rolls.size(), model.hits],
            "%s's hits are recorded die by die" % model.model_name)
    _check_eq(_sidebar_dice(_dice(main)), _recorded_dice(strike), "with the dice it rolled")
    main.engagement.dice = DiceRoller.new(2)
    _allocate_all(main.casualties)
    var outcome: EngagementOutcome = main.engagement.outcomes.back()
    var last: ResultsBox.Entry
    for entry in results.entries:
        if entry.title.contains("close combat") or entry.title.begins_with("Close combat"):
            last = entry
    _check(last != null and last.attacks == outcome.results, "the engagement's result has every strike's dice")
    results.show_index(results.entries.find(last))
    _check_eq(results.get_dice().map(func(view: DiceView) -> CombatResult: return view.result), Array(outcome.results), "each shown")
    for view in results.get_dice():
        _check_eq(_sidebar_dice(view), _recorded_dice(view.result), "as recorded")
    for line_text in HUD.format_engagement_outcome(outcome).split("\n").slice(1):
        _check(last.text().contains(line_text), "the outcome says: %s" % line_text)
    main.queue_free()
    await process_frame


## The HUD's order feedback shows the summary after a real shot in the main scene.
func test_no_hit_feedback_in_main_scene() -> void:
    var main: Node = await _load_main()
    var layer: SquadLayer = main.get_node("GameBoard/Squads")
    var activation: ActivationController = main.get_node("ActivationController")
    var shooting: ShootingController = main.get_node("ShootingController")
    var panel: ActivationPanel = main.hud.activation_panel
    var tm: TurnManager = main.get_node("TurnManager")
    var resolved := []
    shooting.shot_resolved.connect(func(r: CombatResult) -> void: resolved.append(r))
    # Trooper rifles 1, 1; Gunner heavy gun 2, 3, 1: every roll misses on Quality 4.
    shooting.dice = ScriptedDice.new([1, 1, 2, 3, 1])
    _complete_phase(activation, main.battle, tm)
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    _click(layer.get_token(&"p1_line_squad").global_position)
    panel.action_button.pressed.emit()
    _right_click(layer.get_token(&"p2_raider_squad").global_position)
    _check_eq(resolved.size(), 1, "the shot was resolved")
    if resolved.size() == 1:
        var r: CombatResult = resolved[0]
        _check_eq([r.get_total_attacks(), r.get_hits(), r.get_eligible_count(), r.get_ineligible_count()], [5, 0, 3, 1],
            "five dice rolled, none hit; the Sergeant's pistol cannot reach")
    _check_eq(_latest(main).split("\nTrooper")[0].split("\nSergeant")[0], "\n".join(["Line Squad shot Raider Squad", "No models removed. Raider Squad: 3 models left.",
        "3 of 4 models fired (1 out of range)", "Line Squad shot Raider Squad", "No hits — 5 shots missed",
        "Target: None cover, armour 5+; hits on 4+", "Fired: 3  Unable: 1 (out of range)",
        "Raider Squad: 3 models left"]), "the HUD shows the summary")
    _check(activation.has_activated(line), "the activation is spent as before")
    main.queue_free()
    await process_frame


## Moves the pointer to `position` (viewport coordinates), as _click does for clicks.
func _hover(position: Vector2) -> void:
    var motion := InputEventMouseMotion.new()
    motion.position = position
    motion.global_position = position
    root.push_input(motion, true)


## The display flags a token draws from, for checking they survive a hover.
func _token_look(token: SquadToken) -> Array:
    return [token.selected, token.activation_display, token.morale_status, token.is_dimmed(),
        token.selection_highlights()]


## Hovering a wound-allocation option rings that model on the battlefield;
## another option moves the ring, leaving the options or finishing the
## allocation removes it, and nothing else about the tokens or the allocation
## changes. Driven by real pointer motion and clicks on the panel's buttons.
func test_allocation_option_hover_highlights_the_model() -> void:
    var main: Node = await _load_main()
    var layer: SquadLayer = main.get_node("GameBoard/Squads")
    var board: GameBoard = main.get_node("GameBoard")
    var activation: ActivationController = main.get_node("ActivationController")
    var shooting: ShootingController = main.get_node("ShootingController")
    var panel: ActivationPanel = main.hud.activation_panel
    var allocation: AllocationPanel = main.hud.allocation_panel
    var tm: TurnManager = main.get_node("TurnManager")
    # Rifles 1, 1 miss; heavy gun 4, 6 hit, 3 misses; wounds 5, 5; saves (6+) 3, 3 fail: two unsaved.
    shooting.dice = ScriptedDice.new([1, 1, 4, 6, 3, 5, 5, 3, 3])
    _complete_phase(activation, main.battle, tm)
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var raider_token := layer.get_token(&"p2_raider_squad")
    var line_token := layer.get_token(&"p1_line_squad")
    _click(line_token.global_position)
    panel.action_button.pressed.emit()
    _right_click(raider_token.global_position)
    _check(allocation.visible, "the defender is asked to allocate")
    _check_eq(allocation.get_child_count(), 3, "one option per living Raider")
    # A selected target too, so the hover ring must sit alongside the selection rings.
    raider_token.selected = true
    await process_frame
    var raider_before := _token_look(raider_token)
    var line_before := _token_look(line_token)
    var options_before := []
    for button in allocation.get_children():
        options_before.append([button.get_meta("model_id"), button.text, button.disabled])
    var ids: Array = options_before.map(func(o: Array) -> int: return o[0])
    var shown := func(token: SquadToken) -> int: return token.hovered_model_id

    _hover(allocation.get_button(ids[1]).get_global_rect().get_center())
    _check_eq(raider_token.hovered_model_id, ids[1], "hovering the second option rings that Raider")
    var ring := raider_token.hover_highlight()
    _check(not ring.is_empty(), "a hover ring is drawn")
    if not ring.is_empty():
        var ringed := board.pixels_to_units(raider_token.position + ring[0])
        var actual := raider.get_model_position(raider.get_model(ids[1]))
        _check(ringed.is_equal_approx(actual), "the ring is on that model: %s vs %s" % [ringed, actual])
    _check_eq(layer.get_tokens().map(shown).filter(func(id: int) -> bool: return id >= 0).size(), 1,
        "exactly one model ringed on the battlefield")
    _check_eq(_token_look(raider_token), raider_before, "the Raider token's own display is untouched")
    _check_eq(_token_look(line_token), line_before, "the shooter's token is untouched")

    _hover(allocation.get_button(ids[2]).get_global_rect().get_center())
    _check_eq(raider_token.hovered_model_id, ids[2], "the ring moves to the newly hovered option's model")

    _hover(board.get_global_transform_with_canvas() * board.units_to_pixels(Vector2(24.0, 2.0)))
    _check_eq(layer.get_tokens().map(shown), layer.get_tokens().map(func(_t): return -1),
        "leaving the options clears the ring")
    _check(raider_token.hover_highlight().is_empty(), "and nothing is drawn")
    _check_eq(_token_look(raider_token), raider_before, "the Raider token looks as it did before")

    var options_after := []
    for button in allocation.get_children():
        options_after.append([button.get_meta("model_id"), button.text, button.disabled])
    _check_eq(options_after, options_before, "hovering changed no option")
    _check_eq(main.casualties.get_wounds_left(), 2, "and allocated nothing")
    _check_eq(raider.get_model_count(), 3, "and removed no model")

    # Clicking a hovered option still allocates; the rebuilt options start unhovered.
    var first := allocation.get_button(ids[0]).get_global_rect().get_center()
    _hover(first)
    _check_eq(raider_token.hovered_model_id, ids[0], "hovering the first option rings it")
    _click(first)
    _check(raider.get_model(ids[0]).removed, "the click allocated the wound to that Raider")
    _check_eq(main.casualties.get_wounds_left(), 1, "one wound left")
    _check_eq(raider_token.hovered_model_id, -1, "the ring goes with the allocated option")
    _hover(allocation.get_button(ids[2]).get_global_rect().get_center() + Vector2(0.0, 1.0))
    await process_frame
    _hover(allocation.get_button(ids[2]).get_global_rect().get_center())
    _check_eq(raider_token.hovered_model_id, ids[2], "a remaining option can be hovered again")
    _click(allocation.get_button(ids[2]).get_global_rect().get_center())
    _check(not allocation.visible, "allocation finished")
    _check(raider.get_model(ids[2]).removed, "the second wound went to the clicked Raider")
    _check_eq(layer.get_tokens().map(shown), layer.get_tokens().map(func(_t): return -1),
        "finishing the allocation clears the ring")
    _check_eq(raider_token.selected, true, "the token's selection is as it was")
    main.queue_free()
    await process_frame


func test_wound_target_table() -> void:
    _check_eq(DamageRules.wound_target(6, 3), 2, "S double T: 2+")
    _check_eq(DamageRules.wound_target(8, 3), 2, "S more than double T: 2+")
    _check_eq(DamageRules.wound_target(5, 3), 3, "S greater than T: 3+")
    _check_eq(DamageRules.wound_target(4, 4), 4, "S equals T: 4+")
    _check_eq(DamageRules.wound_target(3, 4), 5, "S lower than T: 5+")
    _check_eq(DamageRules.wound_target(3, 5), 5, "S lower, but more than half T: 5+")
    _check_eq(DamageRules.wound_target(2, 4), 6, "S half T: 6+")
    _check_eq(DamageRules.wound_target(2, 5), 6, "S less than half T: 6+")


func test_wound_rolls() -> void:
    _check(DamageRules.is_wound(4, 4), "roll equal to target wounds")
    _check(DamageRules.is_wound(6, 3), "roll above target wounds")
    _check(not DamageRules.is_wound(3, 4), "roll below target fails")
    _check(not DamageRules.is_wound(1, 2), "natural 1 fails even against 2+")
    _check(DamageRules.is_wound(2, 2), "2 wounds on 2+")


func test_armor_save_targets_and_rolls() -> void:
    _check_eq(DamageRules.save_target(4, 0), 4, "unmodified 4+")
    _check_eq(DamageRules.save_target(4, 1), 5, "AP1 turns 4+ into 5+")
    _check_eq(DamageRules.save_target(5, 2), 7, "AP2 turns 5+ into 7+")
    _check_eq(DamageRules.save_target(0, 1), 0, "no armor save")
    _check(DamageRules.is_saved(4, 4), "4 saves on 4+")
    _check(not DamageRules.is_saved(3, 4), "3 fails a 4+ save")
    _check(DamageRules.is_saved(6, 6), "6 saves on 6+")
    _check(not DamageRules.can_be_saved(7), "7+ cannot be saved")
    _check(not DamageRules.is_saved(6, 7), "even a 6 fails a 7+ save")
    _check(not DamageRules.is_saved(1, 2), "natural 1 fails even a 2+ save")
    _check(not DamageRules.is_saved(6, 0), "no save, no saving")


func test_wounds_and_saves_resolution() -> void:
    var firing := _make_shooter(&"f", P1, Vector2(10.0, 10.0), [["Gun", _make_weapon(24.0, 4), Vector2.ZERO]])
    firing.data.models[0].weapon.strength = 4
    firing.data.models[0].weapon.armor_piercing = 1
    var target := _make_shooter(&"t", P2, Vector2(20.0, 10.0), [["T", null, Vector2.ZERO]])
    target.data.profile.toughness = 4
    target.data.profile.armor_save = 3
    var dice := ScriptedDice.new([6, 6, 6, 2, 4, 1, 5, 4, 3])
    var result := ShootingRules.resolve(firing, target, LineOfSight.new(), dice)
    _check_eq(result.get_hits(), 3, "hits 6, 6, 6; 2 misses on Q4")
    DamageRules.resolve_wounds_and_saves(result, dice)
    var model := result.model_results[0]
    _check_eq(model.wound_target, 4, "S4 vs T4: 4+")
    _check_eq(model.wound_rolls, [4, 1, 5], "one wound roll per hit")
    _check_eq(model.wounds, 2, "4 and 5 wound, natural 1 fails")
    _check_eq(model.save_target, 4, "3+ save with AP1: 4+")
    _check_eq(model.save_rolls, [4, 3], "one save roll per wound")
    _check_eq(model.saves, 1, "4 saves, 3 fails")
    _check_eq(result.get_unsaved_wounds(), 1, "one unsaved wound")
    _check(dice.rolls.is_empty(), "every scripted roll used")


func test_unsavable_wounds_roll_no_saves() -> void:
    var firing := _make_shooter(&"f", P1, Vector2(10.0, 10.0), [["Gun", _make_weapon(24.0, 1), Vector2.ZERO]])
    firing.data.models[0].weapon.strength = 3
    firing.data.models[0].weapon.armor_piercing = 3
    var target := _make_shooter(&"t", P2, Vector2(20.0, 10.0), [["T", null, Vector2.ZERO]])
    target.data.profile.toughness = 3
    target.data.profile.armor_save = 5
    var dice := ScriptedDice.new([6, 6])
    var result := ShootingRules.resolve(firing, target, LineOfSight.new(), dice)
    DamageRules.resolve_wounds_and_saves(result, dice)
    _check_eq(result.model_results[0].save_target, 8, "5+ with AP3 is 8+")
    _check_eq(result.model_results[0].save_rolls, [], "no save rolled when none can succeed")
    _check_eq(result.get_unsaved_wounds(), 1, "wound goes through")


func test_successful_saves_prevent_damage() -> void:
    var f := _shooting_fixture()
    _to_shooting(f)
    var p1: SquadState = f.battle.get_squad(&"p1_a")
    var p2: SquadState = f.battle.get_squad(&"p2_a")
    p2.data.profile.armor_save = 4
    f.shooting.dice = ScriptedDice.new([6, 6, 5])
    var results := []
    f.shooting.shot_resolved.connect(func(r): results.append(r))
    f.activation.activate(p1)
    f.shooting.order_shot(p1, p2)
    _check(not f.shooting.is_allocation_pending(), "saved wound needs no allocation")
    _check_eq(results[0].get_saves(), 1, "save made on a 5")
    _check_eq(p2.get_model(0).wounds_remaining, 1, "no damage taken")
    _check(not p2.lost_models_since_morale, "no loss recorded")
    _check(f.activation.has_activated(p1), "activation spent")
    _free_shooting_fixture(f)


func test_model_states_built_from_data() -> void:
    var line: SquadData = load("res://data/squads/p1_line_squad.tres")
    var state := SquadState.new(line, Vector2(12.0, 16.0))
    var models := state.get_models()
    _check_eq(models.size(), 4, "one model state per model")
    for i in models.size():
        _check_eq(models[i].model_id, i, "model %d id is its original index" % i)
        _check_eq(models[i].definition, line.models[i], "model %d references its definition" % i)
        _check_eq(models[i].wounds_remaining, line.profile.wounds, "model %d starts with the profile's W" % i)
        _check(not models[i].removed, "model %d alive" % i)
    _check_eq(state.get_leader(), models[0], "first model is the leader")
    _check_eq(state.get_model_position(models[1]), Vector2(12.0, 16.0) + line.models[1].formation_offset,
        "model position from the formation offset")
    print("        (the next error is expected)")
    models[2].model_id = 9
    _check_eq(models[2].model_id, 2, "model id cannot be reassigned")


func test_damage_tracking_leaves_resources_untouched() -> void:
    var squad := _make_shooter(&"s", P1, Vector2(5.0, 5.0), [["A", null, Vector2.ZERO], ["B", null, Vector2(1.0, 0.0)]],
        4, 2).data
    var first := SquadState.new(squad, Vector2(5.0, 5.0))
    var second := SquadState.new(squad, Vector2(5.0, 5.0))
    first.take_wound(1)
    _check_eq(first.get_model(1).wounds_remaining, 1, "damage tracked on the model state")
    _check_eq(second.get_model(1).wounds_remaining, 2, "another state built from the same data is unaffected")
    _check_eq(squad.profile.wounds, 2, "profile Wounds unchanged")
    _check_eq(squad.models.size(), 2, "data model list unchanged")
    _check_eq(squad.models[1].formation_offset, Vector2(1.0, 0.0), "definition unchanged")


func test_models_removed_at_zero_wounds() -> void:
    var state := _make_shooter(&"s", P1, Vector2(5.0, 5.0),
        [["A", null, Vector2.ZERO], ["B", null, Vector2(1.0, 0.0)], ["C", null, Vector2(2.0, 0.0)]], 4, 2)
    var changes := []
    state.models_changed.connect(func(s): changes.append(s.squad_id))
    _check(not state.take_wound(1), "first wound only damages")
    _check_eq(state.get_model(1).wounds_remaining, 1, "one wound left")
    _check(not state.lost_models_since_morale, "no model lost yet")
    _check(state.take_wound(1), "second wound removes the model")
    _check(state.get_model(1).removed, "model removed")
    _check_eq(state.get_model(1).wounds_remaining, 0, "no wounds left")
    _check_eq(state.get_model_count(), 2, "two living models")
    _check_eq(state.get_living_models().map(func(m): return m.model_id), [0, 2], "living models in original order")
    _check_eq(state.get_models().size(), 3, "removed models are kept, by id")
    _check(state.lost_models_since_morale, "loss recorded")
    _check_eq(changes.size(), 2, "models_changed emitted per wound")
    print("        (the next error is expected)")
    _check(not state.take_wound(1), "a removed model cannot take further wounds")


## A damage resolution against `target` with no wound allocated yet.
func _resolution_on(target: SquadState) -> CombatResult:
    var result := CombatResult.new()
    result.target_squad = target
    return result


func test_allocation_rules() -> void:
    var state := _make_shooter(&"s", P2, Vector2(5.0, 5.0), [["A", null, Vector2.ZERO], ["B", null, Vector2(1.0, 0.0)]])
    var result := _resolution_on(state)
    _check_eq(DamageRules.validate_allocation(result, 0, 2), DamageRules.AllocationResult.OK, "leader allowed")
    _check_eq(DamageRules.validate_allocation(result, 1, 2), DamageRules.AllocationResult.OK, "any living model allowed")
    _check_eq(DamageRules.validate_allocation(result, 5, 2), DamageRules.AllocationResult.UNKNOWN_MODEL, "unknown id")
    _check_eq(DamageRules.validate_allocation(result, 0, 0), DamageRules.AllocationResult.NO_PENDING_WOUNDS, "nothing to allocate")
    _check_eq(DamageRules.validate_allocation(null, 0, 1), DamageRules.AllocationResult.UNKNOWN_MODEL, "no resolution")
    state.take_wound(1)
    _check_eq(DamageRules.validate_allocation(result, 1, 1), DamageRules.AllocationResult.MODEL_REMOVED, "removed model refused")


## Shooter fixture whose target has `models` with `wounds` each, and a rifle
## that hits, wounds and goes unsaved on every roll of 6.
func _allocation_fixture(target_models: Array, wounds: int, attacks: int) -> Dictionary:
    var battle := BattleState.new()
    battle.add_squad(_make_shooter(&"p1_a", P1, Vector2(10.0, 10.0), [["Gun", _make_weapon(24.0, attacks), Vector2.ZERO]]))
    battle.add_squad(_make_shooter(&"p2_a", P2, Vector2(20.0, 10.0), target_models, 4, wounds))
    var tm := _new_turn_manager()
    var activation := ActivationController.new()
    activation.bind(battle, tm)
    var shooting := ShootingController.new()
    shooting.bind(tm, activation, battle)
    var rolls: Array[int] = []
    for i in attacks * 2:
        rolls.append(6)
    shooting.dice = ScriptedDice.new(rolls)
    tm.start_game()
    var f := {"battle": battle, "tm": tm, "activation": activation, "shooting": shooting}
    _to_shooting(f)
    activation.activate(battle.get_squad(&"p1_a"))
    return f


func test_defender_chooses_the_first_wound_then_finishes_that_model() -> void:
    var f := _allocation_fixture([["A", null, Vector2.ZERO], ["B", null, Vector2(1.0, 0.0)], ["C", null, Vector2(0.0, 1.0)]], 2, 4)
    var shooting: ShootingController = f.shooting
    var target: SquadState = f.battle.get_squad(&"p2_a")
    var prompts := []
    shooting.allocation_required.connect(func(_r, left): prompts.append(left))
    shooting.order_shot(f.battle.get_squad(&"p1_a"), target)
    _check_eq(prompts, [4], "four unsaved wounds to allocate")
    _check_eq(shooting.allocate_wound(2), DamageRules.AllocationResult.OK, "the defender chooses model C for the first wound")
    # C, wounded, must take the next wound: that is forced, so it follows at once.
    _check(target.get_model(2).removed, "C takes the second wound without a prompt and is removed")
    _check_eq(shooting.get_wounds_left(), 2, "two wounds left")
    _check_eq(shooting.allocate_wound(2), DamageRules.AllocationResult.MODEL_REMOVED, "removed C refused")
    _check_eq(shooting.allocator.get_eligible_model_ids(), [0, 1] as Array[int], "C destroyed: A or B")
    _check_eq(shooting.allocate_wound(1), DamageRules.AllocationResult.OK, "the defender chooses again (B)")
    _check_eq(prompts, [4, 2], "prompted only for the two real choices")
    _check(not shooting.is_allocation_pending(), "all allocated")
    _check_eq([target.get_model(0).wounds_remaining, target.get_model(1).removed, target.get_model(2).removed], [2, true, true],
        "4 wounds: two models destroyed, A untouched")
    _check_eq(f.activation.active_squad, null, "shooter's activation ended")
    _free_shooting_fixture(f)


func test_allocation_holds_the_activation() -> void:
    var f := _allocation_fixture([["A", null, Vector2.ZERO], ["B", null, Vector2(1.0, 0.0)]], 1, 1)
    var shooter: SquadState = f.battle.get_squad(&"p1_a")
    var target: SquadState = f.battle.get_squad(&"p2_a")
    f.shooting.order_shot(shooter, target)
    _check(f.activation.locked, "activation locked while the defender allocates")
    _check(not f.activation.end_activation(), "activation cannot be ended early")
    _check_eq(f.shooting.order_shot(shooter, target), ShootingRules.OrderResult.ALLOCATION_PENDING, "no second shot")
    f.shooting.allocate_wound(1)
    _check(not f.activation.locked, "unlocked after allocation")
    _check(f.activation.has_activated(shooter), "activation spent")
    _check_eq(f.activation.get_active_player(), P2, "control passes to the defender")
    _free_shooting_fixture(f)


func test_leader_succession_keeps_positions_and_movement() -> void:
    var state := _make_shooter(&"s", P1, Vector2(10.0, 10.0),
        [["Leader", null, Vector2.ZERO], ["Second", null, Vector2(2.0, 0.0)], ["Third", null, Vector2(0.0, 3.0)]])
    _check_eq(state.get_leader().get_model_name(), "Leader", "first model leads")
    state.begin_turn_movement(6.0)
    var moves := {}
    for model in state.get_living_models():
        moves[model.model_id] = [model.position + Vector2(3.0, 4.0), 5.0]
    state.apply_model_moves(moves, false)
    var second_world := state.get_model_position(state.get_model(1))
    var third_world := state.get_model_position(state.get_model(2))
    var moved := state.distance_moved
    state.take_wound(0)
    _check_eq(state.get_leader(), state.get_model(1), "next surviving model promoted")
    _check_eq(state.board_position, second_world, "anchor moves to the new leader")
    _check_eq(state.board_position, state.get_model(1).position, "the anchor is the new leader's own position")
    _check_eq(state.get_model_position(state.get_model(1)), second_world, "new leader has not moved")
    _check_eq(state.get_model_position(state.get_model(2)), third_world, "other survivor has not moved")
    _check(is_equal_approx(state.distance_moved, moved), "distance moved this turn unchanged")
    _check_eq(state.turn_start_position, Vector2(12.0, 10.0), "turn start is where the new leader began the turn")
    _check_eq(state.movement_allowance, 6.0, "allowance unchanged")
    _check_eq(state.get_leader_profile().movement, 6.0, "movement read from the leader's profile")
    state.take_wound(1)
    _check_eq(state.get_leader(), state.get_model(2), "succession continues in original order")
    _check_eq(state.board_position, third_world, "anchor follows again")
    state.take_wound(2)
    _check(state.is_destroyed(), "no models left: destroyed")
    _check_eq(state.get_leader(), null, "no leader promoted")
    _check_eq(state.board_position, third_world, "anchor left where the last model fell")


func test_new_leader_governs_movement() -> void:
    var f := _activation_fixture(1, 1)
    var battle: BattleState = f.battle
    battle.remove_squad(&"p1_0")
    var squad := _make_shooter(&"p1_mover", P1, Vector2(10.0, 10.0),
        [["Leader", null, Vector2.ZERO], ["Second", null, Vector2(2.0, 0.0)]])
    battle.add_squad(squad)
    squad.take_wound(0)
    for i in 4:
        if f.tm.turn_number == 1:
            _complete_phase(f.activation, battle, f.tm)
    _check_eq(f.tm.turn_number, 2, "turn 2 (after the squad's Morale activation)")
    _check_eq(squad.movement_allowance, squad.get_leader_profile().movement, "allowance from the new leader's M")
    _check_eq(squad.turn_start_position, Vector2(12.0, 10.0), "turn starts at the new leader's position")
    f.activation.activate(squad)
    _check_eq(f.movement.order_move(squad, Vector2(18.5, 10.0)), MovementRules.Result.OUT_OF_RANGE, "beyond M is refused")
    _check_eq(f.movement.order_move(squad, Vector2(18.0, 10.0)), MovementRules.Result.OK, "6 from the new leader is allowed")
    _free_activation_fixture(f)


func test_destroyed_squad_removed_through_battle() -> void:
    var f := _allocation_fixture([["A", null, Vector2.ZERO], ["B", null, Vector2(1.0, 0.0)]], 1, 3)
    var battle: BattleState = f.battle
    var tm: TurnManager = f.tm
    var shooter: SquadState = battle.get_squad(&"p1_a")
    var target: SquadState = battle.get_squad(&"p2_a")
    var removed := []
    battle.squad_removed.connect(func(s): removed.append(s))
    var results := []
    f.shooting.shot_resolved.connect(func(r): results.append(r))
    _check_eq(tm.get_remaining_activations(P2), 1, "defender's activation still waiting")
    f.shooting.order_shot(shooter, target)
    f.shooting.allocate_wound(0)
    f.shooting.allocate_wound(1)
    _check_eq(removed, [target], "removed through BattleState")
    _check_eq(battle.get_squad(&"p2_a"), null, "gone from the battle")
    _check_eq(results[0].wasted_wounds, 1, "third wound had no model left")
    _check(results[0].target_destroyed, "result reports the destruction")
    _check_eq(results[0].get_casualties(), PackedStringArray(["A", "B"]), "casualties in order")
    _check_eq(f.activation.active_squad, null, "shooter completed its activation")
    _check_eq([tm.current_phase, tm.turn_number], [Phase.MOVEMENT, 2], "defender's activation removed, so the phase ends (and the round)")
    _free_shooting_fixture(f)


func test_morale_eligibility_follows_losses() -> void:
    var battle := BattleState.new()
    var hurt := _make_shooter(&"p1_hurt", P1, Vector2(5.0, 5.0), [["A", null, Vector2.ZERO], ["B", null, Vector2(1.0, 0.0)]])
    var fresh := _make_shooter(&"p2_fresh", P2, Vector2(30.0, 5.0), [["C", null, Vector2.ZERO]])
    battle.add_squad(hurt)
    battle.add_squad(fresh)
    var tm := _new_turn_manager()
    var activation := ActivationController.new()
    activation.bind(battle, tm)
    tm.start_game()
    _check(not hurt.lost_models_since_morale, "no losses: no Morale test due")
    hurt.take_wound(1)
    _check(hurt.lost_models_since_morale, "lost a model: a Morale test is due")
    _check(not fresh.lost_models_since_morale, "untouched squad: none due")
    for squad in [hurt, fresh]:
        _check(not ActivationController.is_eligible(squad, Phase.MORALE), "but no squad activates in Morale (a procedure)")
    for i in 2:
        _complete_phase(activation, battle, tm)
    # No MoraleController here: Morale has no procedure, so it passes at once
    # and the flag stays until a test is taken.
    _check_eq([tm.current_phase, tm.turn_number], [Phase.MOVEMENT, 2], "Morale passes; nothing charges, so the round ends")
    _check(hurt.lost_models_since_morale, "the flag is only ever cleared by a Morale test")
    tm.free()
    activation.free()


func test_hud_shooting_report() -> void:
    var firing := _make_shooter(&"Shooters", P1, Vector2.ZERO, [])
    var target := _make_shooter(&"Targets", P2, Vector2.ZERO, [["T", null, Vector2.ZERO]])
    var result := CombatResult.new()
    result.attacker_squad = firing
    result.target_squad = target
    var gunner := CombatResult.ModelResult.new()
    gunner.model_name = "Gunner"
    gunner.eligibility = CombatResult.Eligibility.ELIGIBLE
    gunner.rolls = [5, 2]
    gunner.hits = 1
    gunner.wound_target = 3
    gunner.wound_rolls = [4]
    gunner.wounds = 1
    gunner.save_target = 7
    var idle := CombatResult.ModelResult.new()
    idle.model_name = "Pistol"
    idle.eligibility = CombatResult.Eligibility.OUT_OF_RANGE
    result.model_results = [gunner, idle]
    var allocation := CombatResult.Allocation.new()
    allocation.model_name = "T"
    allocation.removed = true
    result.allocations = [allocation]
    result.target_destroyed = true
    result.target_cover = TerrainPiece.Cover.HEAVY
    result.target_armor_save = 0
    result.hit_target = 5
    _check_eq(HUD.format_combat_result(result), "\n".join([
        "Shooters shot Targets",
        "Target: Heavy cover, armour none; hits on 5+",
        "Fired: 1  Unable: 1 (out of range)",
        "Attacks 2: 1 hit, 1 miss",
        "Wounds 1: 0 saved, 1 unsaved",
        "Casualties: T",
        "Targets destroyed",
    ]), "full report")


func test_target_destroyed_in_main_scene() -> void:
    var main: Node = await _load_main()
    var layer: SquadLayer = main.get_node("GameBoard/Squads")
    var activation: ActivationController = main.get_node("ActivationController")
    var shooting: ShootingController = main.get_node("ShootingController")
    var selection: SelectionManager = main.get_node("SelectionManager")
    var info: SquadInfoPanel = main.hud.squad_info_panel
    var allocation: AllocationPanel = main.hud.allocation_panel
    var tm: TurnManager = main.get_node("TurnManager")
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    _complete_phase(activation, main.battle, tm)
    raider.board_position = Vector2(24.0, 16.0)
    # All six attacks hit (6s). Per model, wounds then saves: Sergeant, both
    # Troopers: wound 6, save 2 (fails 5+); Gunner: wounds 6, 6, 6, saves 2, 2, 2
    # (fail 6+). Six unsaved wounds against three Raiders.
    shooting.dice = ScriptedDice.new([6, 6, 6, 6, 6, 6, 6, 2, 6, 2, 6, 2, 6, 6, 6, 2, 2, 2])
    _click(layer.get_token(&"p2_raider_squad").global_position)
    _check_eq(selection.selected_squad, raider, "Raider Squad selected for inspection")
    _check(info.models_label.text.begins_with("Models 3/3"), "panel shows models remaining")
    _check_eq(info.wounds_value.text, "1", "W column is the profile characteristic")
    _check_eq(info.save_value.text, "5+", "armor save shown")
    activation.activate(line)
    shooting.order_shot(line, raider)
    _check(allocation.visible, "allocation requested")
    allocation.get_button(0).pressed.emit()
    _check(info.models_label.text.begins_with("Models 2/3"), "panel follows casualties")
    _check_eq(raider.get_leader().model_id, 1, "Raider promoted to leader")
    _check(allocation.visible and allocation.get_button(2) != null, "two Raiders left: still a choice")
    allocation.get_button(1).pressed.emit()
    # One Raider left: the remaining wounds can only go to it, with no prompt.
    _check(not allocation.visible, "no panel for the last Raider")
    _check_eq(main.battle.get_squad(&"p2_raider_squad"), null, "Raider Squad destroyed")
    _check_eq(layer.get_token(&"p2_raider_squad"), null, "its token is gone")
    _check_eq(selection.selected_squad, null, "selection cleared")
    _check_eq(info.name_label.text, SquadInfoPanel.EMPTY_TEXT, "info panel cleared")
    _check(_said(main).contains("Raider Squad destroyed"), "destruction reported")
    _check_eq(activation.active_squad, null, "Line Squad's activation completed")
    _check_eq([tm.current_phase, tm.turn_number], [Phase.MOVEMENT, 2],
        "Player 2 has nothing left: Charge has no target and Assault no engagement, so the round ends")
    main.queue_free()
    await process_frame


## A started game with `squads` and every controller bound (activation,
## movement and shooting).
func _battle_fixture(squads: Array) -> Dictionary:
    var battle := BattleState.new()
    for state in squads:
        battle.add_squad(state)
    var tm := _new_turn_manager()
    var activation := ActivationController.new()
    activation.bind(battle, tm)
    var movement := MovementController.new()
    movement.bind(battle, tm, Vector2(48.0, 32.0))
    movement.activation = activation
    var shooting := ShootingController.new()
    shooting.bind(tm, activation, battle)
    tm.start_game()
    return {"battle": battle, "tm": tm, "activation": activation, "movement": movement, "shooting": shooting}


func _free_battle_fixture(f: Dictionary) -> void:
    f.tm.free()
    f.activation.free()
    f.movement.free()
    f.shooting.free()


func test_morale_flags_persist_until_each_squads_morale_activation() -> void:
    var hurt_p1 := _make_shooter(&"p1_a", P1, Vector2(5.0, 5.0), [["A", null, Vector2.ZERO], ["B", null, Vector2(1.0, 0.0)]])
    var hurt_p2 := _make_shooter(&"p2_b", P2, Vector2(30.0, 5.0), [["C", null, Vector2.ZERO], ["D", null, Vector2(1.0, 0.0)]])
    var fresh_p2 := _make_shooter(&"p2_c", P2, Vector2(30.0, 20.0), [["E", null, Vector2.ZERO]])
    var f := _battle_fixture([hurt_p1, hurt_p2, fresh_p2])
    var activation: ActivationController = f.activation
    var tm: TurnManager = f.tm
    hurt_p1.take_wound(1)
    _check(hurt_p1.lost_models_since_morale, "loss in the Movement phase sets the flag")
    _complete_phase(activation, f.battle, tm)
    _check_eq(tm.current_phase, Phase.SHOOTING, "in Shooting")
    _check(hurt_p1.lost_models_since_morale, "flag survives ending Movement activations, including its own")
    hurt_p2.take_wound(1)
    var shooting_order := _complete_phase(activation, f.battle, tm)
    _check_eq(shooting_order.size(), 3, "every squad activated in Shooting")
    _check(hurt_p1.lost_models_since_morale and hurt_p2.lost_models_since_morale,
        "both flags survive Shooting activations (the clearing is the Morale test's alone)")
    _check(not fresh_p2.lost_models_since_morale, "the unflagged squad stays unflagged")
    _free_battle_fixture(f)


func test_leader_succession_after_movement() -> void:
    var squad := _make_shooter(&"p1_m", P1, Vector2(10.0, 10.0),
        [["Leader", null, Vector2.ZERO], ["Second", null, Vector2(2.0, 0.0)], ["Third", null, Vector2(0.0, 3.0)]])
    var enemy := _make_shooter(&"p2_e", P2, Vector2(40.0, 25.0), [["E", null, Vector2.ZERO]])
    var f := _battle_fixture([squad, enemy])
    var movement: MovementController = f.movement
    f.activation.activate(squad)
    _check_eq(movement.order_move(squad, Vector2(13.0, 14.0)), MovementRules.Result.OK, "moved 5 of 6 this turn")
    var survivors_before := [squad.get_model_position(squad.get_model(1)), squad.get_model_position(squad.get_model(2))]
    var second_turn_start := Vector2(12.0, 10.0)
    squad.take_wound(0)
    _check_eq(squad.get_leader(), squad.get_model(1), "next model promoted")
    _check_eq(squad.board_position, survivors_before[0], "anchor at the new leader's current position")
    _check_eq([squad.get_model_position(squad.get_model(1)), squad.get_model_position(squad.get_model(2))],
        survivors_before, "survivors keep their world positions")
    _check_eq(squad.turn_start_position, second_turn_start, "turn start is where the new leader began this turn")
    _check(is_equal_approx(squad.distance_moved, 5.0), "distance moved still 5")
    _check(is_equal_approx(squad.get_remaining_movement(), 1.0), "1 movement left")
    _check(not squad.movement_complete, "movement not complete")
    _check_eq(squad.movement_allowance, 6.0, "allowance unchanged")
    var new_leader_at := squad.board_position
    _check_eq(movement.order_move(squad, new_leader_at + Vector2(1.1, 0.0)), MovementRules.Result.OUT_OF_RANGE,
        "1.1 more is beyond the new leader's remaining 1")
    _check_eq(movement.order_move(squad, new_leader_at + Vector2(1.0, 0.0)), MovementRules.Result.OK,
        "exactly its remaining 1 is allowed")
    _check(squad.movement_complete, "full allowance now used")
    f.activation.end_activation()
    for i in 4:
        if f.tm.turn_number == 1:
            _complete_phase(f.activation, f.battle, f.tm)
    _check_eq(f.tm.turn_number, 2, "turn 2")
    _check_eq(squad.turn_start_position, squad.board_position, "next turn starts from the new leader")
    _check_eq(squad.distance_moved, 0.0, "distance reset")
    _free_battle_fixture(f)


func test_destroyed_target_discards_unallocated_wounds() -> void:
    var gun := _make_weapon(30.0, 4)
    var shooter := _make_shooter(&"p1_s", P1, Vector2(10.0, 10.0), [["Gun", gun, Vector2.ZERO]])
    var spare := _make_shooter(&"p1_spare", P1, Vector2(5.0, 30.0), [["S", null, Vector2.ZERO]])
    var target := _make_shooter(&"p2_t", P2, Vector2(20.0, 10.0), [["A", null, Vector2.ZERO], ["B", null, Vector2(1.0, 0.0)]])
    var other := _make_shooter(&"p2_o", P2, Vector2(40.0, 30.0), [["O", null, Vector2.ZERO]])
    var f := _battle_fixture([shooter, spare, target, other])
    var shooting: ShootingController = f.shooting
    var activation: ActivationController = f.activation
    var tm: TurnManager = f.tm
    # Four hits and four wounds (S0 vs T0 needs 2+); no armor saves.
    shooting.dice = ScriptedDice.new([6, 6, 6, 6, 6, 6, 6, 6])
    var resolved := []
    shooting.shot_resolved.connect(func(r): resolved.append(r))
    _complete_phase(activation, f.battle, tm)
    _check_eq(tm.current_phase, Phase.SHOOTING, "in Shooting")
    _check_eq(activation.activate(shooter), ActivationController.Result.OK, "Player 1 activates the shooter")
    _check_eq(shooting.order_shot(shooter, target), ShootingRules.OrderResult.OK, "shot accepted")
    _check_eq(shooting.get_wounds_left(), 4, "4 unsaved wounds against 2 models")
    shooting.allocate_wound(0)
    # B is then the only model left: its wound is forced and allocated at once.
    _check(not shooting.is_allocation_pending(), "allocation ends when the last model falls")
    _check_eq(resolved[0].allocations.map(func(a): return a.model_id) if resolved.size() == 1 else [], [0, 1],
        "A chosen, then B automatically")
    _check_eq(shooting.get_wounds_left(), 0, "no wounds left pending")
    _check_eq(resolved.size(), 1, "result reported once")
    _check_eq(resolved[0].wasted_wounds, 2, "remaining 2 wounds discarded")
    _check(resolved[0].target_destroyed, "result reports the destruction")
    _check_eq(f.battle.get_squad(&"p2_t"), null, "target removed through BattleState")
    _check(not activation.locked, "lock released")
    _check_eq(activation.active_squad, null, "shooter's activation ended")
    _check(activation.has_activated(shooter), "shooter recorded as activated this phase")
    _check_eq(tm.current_phase, Phase.SHOOTING, "phase continues: Player 2 still has a squad")
    _check_eq(activation.get_active_player(), P2, "control passes to Player 2")
    _check_eq(tm.get_remaining_activations(P2), 1, "only the destroyed squad's activation was removed")
    _check_eq(shooting.allocate_wound(1), DamageRules.AllocationResult.NO_PENDING_WOUNDS, "no further allocation")
    _check_eq(activation.activate(other), ActivationController.Result.OK, "Player 2 activates")
    _check(shooting.order_shot(other, shooter) == ShootingRules.OrderResult.OK, "next shooter can shoot normally")
    _free_battle_fixture(f)


## A melee weapon for tests. Temporary fixture values, not game balance data.
func _make_melee(attacks: int, strength := 3, armor_piercing := 0) -> WeaponProfile:
    var weapon := WeaponProfile.new()
    weapon.weapon_name = "Blade %d" % strength
    weapon.attacks = attacks
    weapon.strength = strength
    weapon.armor_piercing = armor_piercing
    return weapon



## One squad's melee strike against `target`, with eligibility snapshotted as
## the Assault procedure does (contact, or support from a squad-mate in contact).
func _melee_strike(attacker: SquadState, target: SquadState, dice: DiceRoller) -> CombatResult:
    return AssaultRules.resolve_strike(attacker, target, AssaultRules.engagement_eligible(attacker, [target]), dice)


func test_placeholder_melee_weapons() -> void:
    var blade: WeaponProfile = load("res://data/weapons/combat_blade.tres")
    var chain: WeaponProfile = load("res://data/weapons/chainblade.tres")
    _check_eq([blade.weapon_name, blade.attacks, blade.strength, blade.armor_piercing], ["Combat Blade", 1, 3, 0], "Combat Blade")
    _check_eq([chain.weapon_name, chain.attacks, chain.strength, chain.armor_piercing], ["Chainblade", 2, 4, 1], "Chainblade")
    var line: SquadData = load("res://data/squads/p1_line_squad.tres")
    _check_eq(line.models.map(func(m): return m.melee_weapon), [chain, blade, blade, null],
        "Sergeant: Chainblade, Troopers: Combat Blade, Gunner: none")
    _check_eq(line.models[1].weapon.weapon_name, "Rifle", "ranged weapons unchanged")
    var raiders: SquadData = load("res://data/squads/p2_raider_squad.tres")
    _check_eq(raiders.models.map(func(m): return m.melee_weapon), [chain, blade, blade],
        "Raider Boss: Chainblade, Raiders: Combat Blade")
    var state := SquadState.new(line, Vector2(12.0, 16.0))
    _check_eq(state.get_model(0).get_melee_weapon(), chain, "ModelState exposes the melee weapon")



func test_engagement_uses_model_positions_not_anchors() -> void:
    var blade := _make_melee(1)
    # The forward model touches the target; the leader, 3 behind, neither
    # touches it nor is close enough to support.
    var attacker := _make_shooter(&"a", P1, Vector2(10.0, 10.0),
        [["Leader", null, Vector2.ZERO, blade], ["Forward", null, Vector2(3.0, 0.0), blade]])
    var target := _make_shooter(&"t", P2, Vector2(14.0, 10.0), [["T", null, Vector2.ZERO]])
    var result := _melee_strike(attacker, target, ScriptedDice.new([6]))
    _check_eq(result.model_results[0].eligibility, CombatResult.Eligibility.NOT_ENGAGED, "leader 2 from its squad-mate: not engaged")
    _check_eq(result.model_results[1].eligibility, CombatResult.Eligibility.ELIGIBLE, "forward model in contact: engaged")
    # Target models, not the target anchor: a forward target model 6 from its
    # anchor engages the attacker.
    var spread := _make_shooter(&"s", P2, Vector2(20.0, 10.0),
        [["Back", null, Vector2.ZERO], ["Front", null, Vector2(-6.0, 0.0)]])
    result = _melee_strike(attacker, spread, ScriptedDice.new([6]))
    _check_eq(result.model_results[1].eligibility, CombatResult.Eligibility.ELIGIBLE,
        "in contact with the target's forward model, though its anchor is 7 away")


func test_removed_models_neither_attack_nor_engage() -> void:
    var blade := _make_melee(1)
    # Fallen touches the target's front model; Leader supports it from 1.0.
    var attacker := _make_shooter(&"a", P1, Vector2(10.0, 10.0),
        [["Leader", null, Vector2.ZERO, blade], ["Fallen", null, Vector2(2.0, 0.0), blade]])
    var target := _make_shooter(&"t", P2, Vector2(15.0, 10.0),
        [["Back", null, Vector2.ZERO], ["Front", null, Vector2(-2.0, 0.0)]])
    var result := _melee_strike(attacker, target, ScriptedDice.new([6, 6]))
    _check_eq(result.get_eligible_count(), 2, "Fallen in contact, Leader in support")
    attacker.take_wound(1)
    result = _melee_strike(attacker, target, ScriptedDice.new([]))
    _check_eq(result.model_results.size(), 1, "removed attacker contributes no result")
    _check_eq(result.model_results[0].model_name, "Leader", "only the living leader is evaluated")
    _check_eq(result.model_results[0].eligibility, CombatResult.Eligibility.NOT_ENGAGED,
        "and it loses its support once the model in contact is gone")
    target.take_wound(1)
    attacker.board_position = Vector2(13.0, 10.0)
    result = _melee_strike(attacker, target, ScriptedDice.new([]))
    _check_eq(result.model_results[0].eligibility, CombatResult.Eligibility.NOT_ENGAGED,
        "a removed target model engages nobody, even where it stood")


func test_models_without_melee_weapons_or_out_of_reach() -> void:
    var attacker := _make_shooter(&"a", P1, Vector2(10.0, 10.0), [
        ["Unarmed", _make_weapon(24.0, 1), Vector2.ZERO],
        ["Zero", null, Vector2(0.0, 1.0), _make_melee(0)],
        ["Far", null, Vector2(-3.0, 0.0), _make_melee(1)],
        ["Fighter", null, Vector2(0.0, -1.0), _make_melee(1)],
    ])
    var target := _make_shooter(&"t", P2, Vector2(11.0, 9.0), [["T", null, Vector2.ZERO]])
    var result := _melee_strike(attacker, target, ScriptedDice.new([5]))
    _check_eq(result.model_results.map(func(r): return r.eligibility), [
        CombatResult.Eligibility.NO_MELEE_WEAPON, CombatResult.Eligibility.NO_MELEE_WEAPON,
        CombatResult.Eligibility.NOT_ENGAGED, CombatResult.Eligibility.ELIGIBLE],
        "ranged-only and 0-attack models have no melee weapon; the far model neither touches nor supports")
    _check_eq(result.get_eligible_count(), 1, "the ineligible models do not stop the fighter")
    _check_eq(result.get_total_attacks(), 1, "only the fighter attacks")
    _check_eq(result.attack_type, CombatResult.AttackType.MELEE, "result marked as melee")


func test_multiple_attackers_and_attacks() -> void:
    var attacker := _make_shooter(&"a", P1, Vector2(10.0, 10.0), [
        ["Two", null, Vector2.ZERO, _make_melee(2)],
        ["Three", null, Vector2(0.0, 1.0), _make_melee(3)],
        ["One", null, Vector2(0.0, -1.0), _make_melee(1)],
    ], 4)
    var target := _make_shooter(&"t", P2, Vector2(11.0, 10.0), [["T", null, Vector2.ZERO]])
    var result := _melee_strike(attacker, target, ScriptedDice.new([4, 3, 6, 1, 5, 2]))
    _check_eq(result.get_eligible_count(), 3, "three engaged attackers")
    _check_eq(result.model_results.map(func(r): return r.rolls), [[4, 3], [6, 1, 5], [2]],
        "each model rolls its weapon's attacks independently")
    _check_eq(result.model_results.map(func(r): return r.hits), [1, 2, 0], "hits per model on Quality 4")
    _check_eq([result.get_total_attacks(), result.get_hits(), result.get_misses()], [6, 3, 3], "totals")


func test_melee_hits_use_existing_quality_rule() -> void:
    var target := _make_shooter(&"t", P2, Vector2(11.0, 10.0), [["T", null, Vector2.ZERO]])
    var q4 := _make_shooter(&"q4", P1, Vector2(10.0, 10.0), [["A", null, Vector2.ZERO, _make_melee(4)]], 4)
    var result := _melee_strike(q4, target, ScriptedDice.new([4, 3, 6, 1]))
    _check_eq(result.model_results[0].hits, 2, "4 and 6 hit Quality 4; 3 and 1 miss")
    var q1 := _make_shooter(&"q1", P1, Vector2(10.0, 10.0), [["A", null, Vector2.ZERO, _make_melee(1)]], 1)
    result = _melee_strike(q1, target, ScriptedDice.new([1]))
    _check_eq(result.model_results[0].hits, 1, "established rule kept: no automatic natural-1 miss on hits")


func test_melee_wounds_across_strength_toughness() -> void:
    var attacker := _make_shooter(&"a", P1, Vector2(10.0, 10.0), [
        ["S6", null, Vector2.ZERO, _make_melee(1, 6)],
        ["S4", null, Vector2(0.0, 0.5), _make_melee(1, 4)],
        ["S3", null, Vector2(0.0, -0.5), _make_melee(1, 3)],
        ["S2", null, Vector2(0.0, 1.0), _make_melee(1, 2)],
        ["S1", null, Vector2(0.0, -1.0), _make_melee(1, 1)],
    ])
    var target := _make_shooter(&"t", P2, Vector2(11.0, 10.0), [["T", null, Vector2.ZERO]])
    target.data.profile.toughness = 3
    var dice := ScriptedDice.new([6, 6, 6, 6, 6, 2, 3, 3, 5, 1])
    var result := _melee_strike(attacker, target, dice)
    DamageRules.resolve_wounds_and_saves(result, dice)
    _check_eq(result.model_results.map(func(r): return r.wound_target), [2, 3, 4, 5, 6],
        "S6, S4, S3, S2, S1 against T3: 2+, 3+, 4+, 5+, 6+")
    _check_eq(result.model_results.map(func(r): return r.wounds), [1, 1, 0, 1, 0],
        "rolls 2, 3, 3, 5, 1: wound, wound, fail, wound, natural 1 fails")
    _check(dice.rolls.is_empty(), "every scripted roll used")


func test_melee_saves_and_ap() -> void:
    var attacker := _make_shooter(&"a", P1, Vector2(10.0, 10.0), [["Chain", null, Vector2.ZERO, _make_melee(2, 4, 1)]])
    var target := _make_shooter(&"t", P2, Vector2(11.0, 10.0), [["T", null, Vector2.ZERO]])
    target.data.profile.toughness = 4
    target.data.profile.armor_save = 4
    var dice := ScriptedDice.new([6, 6, 4, 4, 5, 4])
    var result := _melee_strike(attacker, target, dice)
    DamageRules.resolve_wounds_and_saves(result, dice)
    var model := result.model_results[0]
    _check_eq(model.save_target, 5, "4+ save against AP1 is 5+")
    _check_eq(model.save_rolls, [5, 4], "one save roll per wound")
    _check_eq([model.saves, result.get_unsaved_wounds()], [1, 1], "5 saves, 4 fails")



func test_melee_casualties_and_leader_succession() -> void:
    var attacker := _make_shooter(&"p1_a", P1, Vector2(10.0, 10.0), [["A", null, Vector2.ZERO, _make_melee(1)]])
    var target := _make_shooter(&"p2_t", P2, Vector2(11.0, 10.0),
        [["Leader", null, Vector2.ZERO], ["Second", null, Vector2(1.0, 1.0)]])
    target.data.profile.leadership = 12
    var strike_rolls: Array[int] = [6, 6]
    var f := _engagement_fixture([attacker, target], strike_rolls)
    var second_world := target.get_model_position(target.get_model(1))
    _finish_charge_phase(f)
    f.allocator.allocate_wound(0)
    _check(target.get_model(0).removed, "leader killed in melee")
    _check_eq(target.get_leader(), target.get_model(1), "next model promoted")
    _check_eq(target.board_position, second_world, "anchor moved to the new leader")
    _check_eq(target.get_model_position(target.get_model(1)), second_world, "new leader has not moved")
    _check(not target.lost_models_since_morale, "melee casualties do not set the ordinary Morale loss flag")
    _free_engagement_fixture(f)


func test_melee_destruction_discards_excess_wounds() -> void:
    var attacker := _make_shooter(&"p1_a", P1, Vector2(10.0, 10.0), [["A", null, Vector2.ZERO, _make_melee(3)]])
    var target := _make_shooter(&"p2_t", P2, Vector2(11.0, 10.0), [["X", null, Vector2.ZERO]])
    var strike_rolls: Array[int] = [6, 6, 6, 6, 6, 6]
    var f := _engagement_fixture([attacker, target], strike_rolls)
    var removed := []
    f.battle.squad_removed.connect(func(s): removed.append(s.squad_id))
    var rolled: Array[CombatResult] = []
    f.engagement.strikes_rolled.connect(func(_e, rs): rolled.append_array(rs))
    var prompts := []
    f.allocator.allocation_required.connect(func(_r, left): prompts.append(left))
    _finish_charge_phase(f)
    var strike: CombatResult = rolled[0] if rolled.size() > 0 else null
    _check_eq(strike.get_unsaved_wounds(), 3, "three unsaved wounds against one model")
    # One model: every wound is forced, so none is asked for.
    _check(prompts.is_empty() and not f.allocator.is_pending(), "allocated automatically; over when the last model falls")
    _check_eq(strike.allocations.size(), 1, "one wound allocated, to X")
    _check_eq(strike.wasted_wounds, 2, "two excess wounds discarded")
    _check(strike.target_destroyed, "target destroyed")
    _check_eq(removed, [&"p2_t"], "removed through BattleState")
    _check_eq(f.log.resolved[0].reason, EngagementOutcome.Reason.SIDE_DESTROYED, "and Player 1 wins the engagement outright")
    _free_engagement_fixture(f)


func test_shared_allocator_reports_by_attack_type() -> void:
    var main: Node = await _load_main()
    var shooting: ShootingController = main.get_node("ShootingController")
    _check(shooting.allocator == main.casualties, "Main shares one allocator between shooting and the engagement procedure")
    var shots := []
    shooting.shot_resolved.connect(func(r): shots.append(r.attack_type))
    var queued := []
    main.casualties.queue_resolved.connect(func(rs): queued.append(rs.map(func(r): return r.attack_type)))
    var ranged := CombatResult.new()
    ranged.attacker_squad = main.battle.get_squad(&"p1_line_squad")
    ranged.target_squad = main.battle.get_squad(&"p2_raider_squad")
    var melee := CombatResult.new()
    melee.attack_type = CombatResult.AttackType.MELEE
    melee.attacker_squad = ranged.attacker_squad
    melee.target_squad = ranged.target_squad
    var activation: ActivationController = main.get_node("ActivationController")
    activation.activate(ranged.attacker_squad)
    main.casualties.begin(ranged)
    var strikes: Array[CombatResult] = [melee]
    main.casualties.enqueue(strikes)
    _check_eq(shots, [CombatResult.AttackType.RANGED], "shot_resolved only for ranged results")
    _check_eq(queued, [[CombatResult.AttackType.MELEE]], "melee strikes resolve through the queue")
    main.queue_free()
    await process_frame


func test_hud_assault_report() -> void:
    var attacker := _make_shooter(&"Attackers", P1, Vector2.ZERO, [])
    var target := _make_shooter(&"Defenders", P2, Vector2.ZERO, [["T", null, Vector2.ZERO], ["U", null, Vector2.ZERO]])
    var result := CombatResult.new()
    result.attack_type = CombatResult.AttackType.MELEE
    result.attacker_squad = attacker
    result.target_squad = target
    var fighter := CombatResult.ModelResult.new()
    fighter.model_name = "Sergeant"
    fighter.eligibility = CombatResult.Eligibility.ELIGIBLE
    fighter.rolls = [6, 2]
    fighter.hits = 1
    fighter.wound_target = 3
    fighter.wound_rolls = [5]
    fighter.wounds = 1
    fighter.save_target = 6
    fighter.save_rolls = [6]
    fighter.saves = 1
    var unarmed := CombatResult.ModelResult.new()
    unarmed.model_name = "Gunner"
    unarmed.eligibility = CombatResult.Eligibility.NO_MELEE_WEAPON
    var far := CombatResult.ModelResult.new()
    far.model_name = "Trooper"
    far.eligibility = CombatResult.Eligibility.NOT_ENGAGED
    result.model_results = [fighter, unarmed, far]
    result.models_remaining = 2
    result.target_armor_save = 5
    result.hit_target = 4
    _check_eq(HUD.format_combat_result(result), "\n".join([
        "Attackers assaulted Defenders",
        "Target: armour 5+; hits on 4+",
        "Fought: 1  Unable: 2",
        "Attacks 2: 1 hit, 1 miss",
        "Wounds 1: 1 saved, 0 unsaved",
        "Sergeant: 1/2 hit, 1 wnd (3+), 1 saved (6+)",
        "Gunner: no melee weapon",
        "Trooper: not engaged",
        "Casualties: none",
        "Defenders: 2 models left",
    ]), "assault report")


## A started game with every controller bound, including morale with scripted
## dice. Squads are [SquadState] built by _make_shooter; Leadership 7.
func _morale_fixture(squads: Array, morale_rolls: Array[int] = [], first := P1) -> Dictionary:
    var battle := BattleState.new()
    for state in squads:
        state.data.profile.leadership = 7
        battle.add_squad(state)
    var tm := _new_turn_manager(first)
    var activation := ActivationController.new()
    activation.bind(battle, tm)
    var movement := MovementController.new()
    movement.bind(battle, tm, Vector2(48.0, 32.0))
    movement.activation = activation
    var allocator := CasualtyAllocator.new()
    allocator.bind(activation, battle)
    var shooting := ShootingController.new()
    shooting.bind(tm, activation, battle, allocator)
    var morale := MoraleController.new()
    morale.bind(battle, tm, activation, Vector2(48.0, 32.0))
    morale.dice = ScriptedDice.new(morale_rolls)
    tm.register_procedure(TurnManager.Phase.MORALE, morale.resolve_morale_phase)
    tm.start_game()
    return {"battle": battle, "tm": tm, "activation": activation, "movement": movement,
        "shooting": shooting, "morale": morale}


func _free_morale_fixture(f: Dictionary) -> void:
    for key in ["tm", "activation", "movement", "shooting", "morale"]:
        f[key].free()


## Plays phases (activating and ending every squad) until `phase` of `turn`.
func _advance_to(f: Dictionary, phase: TurnManager.Phase, turn: int) -> void:
    for i in 12:
        if f.tm.turn_number == turn and f.tm.current_phase == phase:
            return
        _complete_phase(f.activation, f.battle, f.tm)


func _squad(squad_id: StringName, player: int, position: Vector2, model_count: int, weapon: WeaponProfile = null,
        melee: WeaponProfile = null) -> SquadState:
    var models := []
    for i in model_count:
        models.append(["M%d" % i, weapon, Vector2(0.0, float(i)), melee])
    return _make_shooter(squad_id, player, position, models)


func test_morale_2d6_boundaries() -> void:
    _check(MoraleRules.passes(7, 7), "total equal to Leadership passes")
    _check(MoraleRules.passes(2, 7), "low total passes")
    _check(not MoraleRules.passes(8, 7), "total above Leadership fails")
    var dice := ScriptedDice.new([3, 4])
    _check_eq(MoraleRules.roll_2d6(dice), [3, 4], "2D6 is two D6 rolls")
    var squad := _squad(&"s", P1, Vector2(10.0, 10.0), 2)
    squad.data.profile.leadership = 7
    var f := _morale_fixture([squad], [4, 3])
    var result: MoraleResult = f.morale.resolve_assault_loss(squad)
    _check_eq([result.dice, result.total, result.leadership, result.passed], [[4, 3], 7, 7, true], "7 vs Ld 7 passes")
    f.morale.dice = ScriptedDice.new([4, 4])
    result = f.morale.resolve_assault_loss(squad)
    _check_eq([result.total, result.passed], [8, false], "8 vs Ld 7 fails")
    _free_morale_fixture(f)


func test_below_half_strength_modifier() -> void:
    var four := _squad(&"four", P1, Vector2(10.0, 10.0), 4)
    four.data.profile.leadership = 7
    _check_eq(four.get_starting_model_count(), 4, "starting strength")
    four.take_wound(3)
    _check(not four.is_below_half_strength(), "3 of 4 is not below half")
    four.take_wound(2)
    _check(not four.is_below_half_strength(), "exactly half (2 of 4) does not qualify")
    _check_eq(MoraleRules.effective_leadership(four), 7, "no modifier at exactly half")
    four.take_wound(1)
    _check(four.is_below_half_strength(), "1 of 4 is below half")
    _check_eq(MoraleRules.effective_leadership(four), 6, "-1 Leadership below half")
    var three := _squad(&"three", P1, Vector2(10.0, 10.0), 3)
    three.take_wound(2)
    _check(not three.is_below_half_strength(), "2 of 3 is not below half")
    three.take_wound(1)
    _check(three.is_below_half_strength(), "1 of 3 is below half")
    var f := _morale_fixture([four], [4, 3])
    var result: MoraleResult = f.morale.resolve_assault_loss(four)
    _check(result.below_half and result.base_leadership == 7 and result.leadership == 6, "result records the modifier")
    _check(not result.passed, "7 fails against Ld 6")
    _free_morale_fixture(f)


func test_ordinary_morale_phase() -> void:
    var hurt := _squad(&"p1_hurt", P1, Vector2(10.0, 10.0), 4)
    var lucky := _squad(&"p2_lucky", P2, Vector2(30.0, 10.0), 3)
    var fresh := _squad(&"p2_fresh", P2, Vector2(30.0, 20.0), 1)
    # p2_lucky rolls 3+4=7 (passes Ld 7); p1_hurt rolls 6+5=11 (fails).
    var f := _morale_fixture([hurt, lucky, fresh], [3, 4, 6, 5], P2)
    hurt.take_wound(3)
    hurt.take_wound(2)
    hurt.take_wound(1)
    lucky.take_wound(2)
    var tested := []
    f.morale.morale_tested.connect(func(r): tested.append(r.squad.squad_id))
    _advance_to(f, Phase.SHOOTING, 1)
    _check_eq(f.tm.priority_player, P2, "Player 2 won the roll")
    _complete_phase(f.activation, f.battle, f.tm)  # Morale follows by itself
    _check_eq(lucky.morale_status, SquadState.MoraleStatus.STEADY, "pass: no status change")
    _check(not lucky.lost_models_since_morale, "loss flag cleared")
    _check_eq(hurt.morale_status, SquadState.MoraleStatus.SHAKEN, "fail: Shaken")
    _check(not hurt.lost_models_since_morale, "loss flag cleared")
    _check_eq(tested, [&"p2_lucky", &"p1_hurt"], "one test each, despite three casualties")
    _check(f.morale.dice.rolls.is_empty(), "exactly two dice per test")
    _check_eq([f.tm.current_phase, f.tm.turn_number], [Phase.MOVEMENT, 2], "the Morale phase ends; nothing charges, so the round ends")
    _free_morale_fixture(f)


func test_broken_squad_skips_ordinary_test() -> void:
    var broken := _squad(&"p1_b", P1, Vector2(10.0, 10.0), 3)
    var other := _squad(&"p2_o", P2, Vector2(30.0, 10.0), 1)
    var f := _morale_fixture([broken, other], [])
    broken.morale_status = SquadState.MoraleStatus.BROKEN
    broken.rally_attempted_this_turn = true
    broken.take_wound(2)
    var phase_results := []
    f.morale.morale_phase_resolved.connect(func(rs): phase_results.append(rs.size()))
    _advance_to(f, Phase.MOVEMENT, 2)
    _check_eq(phase_results, [0], "the Morale phase ran with no test")
    _check_eq(broken.morale_status, SquadState.MoraleStatus.BROKEN, "still Broken; no ordinary test")
    _check(not broken.lost_models_since_morale, "loss flag still cleared")
    _check_eq([f.tm.current_phase, f.tm.turn_number], [Phase.MOVEMENT, 2], "nothing charges, so the round ends")
    _free_morale_fixture(f)


func test_no_eligible_squads_skip_morale() -> void:
    var a := _squad(&"p1_a", P1, Vector2(10.0, 10.0), 1)
    var b := _squad(&"p2_b", P2, Vector2(30.0, 10.0), 1)
    var f := _morale_fixture([a, b], [])
    _advance_to(f, Phase.MOVEMENT, 2)
    _check_eq(f.tm.turn_number, 2, "Morale passed straight to turn 2")
    _free_morale_fixture(f)


func test_shaken_halves_movement() -> void:
    var shaken := _squad(&"p1_s", P1, Vector2(10.0, 10.0), 1)
    var steady := _squad(&"p2_t", P2, Vector2(30.0, 10.0), 1)
    var f := _morale_fixture([shaken, steady], [])
    shaken.morale_status = SquadState.MoraleStatus.SHAKEN
    _advance_to(f, Phase.MOVEMENT, 2)
    _check_eq(shaken.movement_allowance, 3.0, "Shaken: half of M 6")
    _check_eq(steady.movement_allowance, 6.0, "Steady: full M")
    _check_eq(MoraleRules.movement_factor(shaken), 0.5, "shared movement factor")
    f.activation.activate(shaken)
    _check_eq(f.movement.order_move(shaken, Vector2(13.5, 10.0)), MovementRules.Result.OUT_OF_RANGE, "3.5 refused")
    _check_eq(f.movement.order_move(shaken, Vector2(13.0, 10.0)), MovementRules.Result.OK, "3 allowed")
    _free_morale_fixture(f)


func test_shaken_hit_penalty_in_shooting_and_assault() -> void:
    var gun := _make_weapon(24.0, 4)
    var blade := _make_melee(4)
    var attacker := _make_shooter(&"a", P1, Vector2(10.0, 10.0), [["A", gun, Vector2.ZERO, blade]], 4)
    var target := _make_shooter(&"t", P2, Vector2(11.0, 10.0), [["T", null, Vector2.ZERO]])
    _check_eq(MoraleRules.hit_target(attacker), 4, "Steady: Quality 4")
    var shot := ShootingRules.resolve(attacker, target, LineOfSight.new(), ScriptedDice.new([3, 4, 5, 6]))
    var melee := _melee_strike(attacker, target, ScriptedDice.new([3, 4, 5, 6]))
    _check_eq([shot.get_hits(), melee.get_hits()], [3, 3], "Steady: 4, 5, 6 hit in both")
    attacker.morale_status = SquadState.MoraleStatus.SHAKEN
    _check_eq(MoraleRules.hit_target(attacker), 5, "Shaken: -1 to hit means 5+")
    shot = ShootingRules.resolve(attacker, target, LineOfSight.new(), ScriptedDice.new([3, 4, 5, 6]))
    melee = _melee_strike(attacker, target, ScriptedDice.new([3, 4, 5, 6]))
    _check_eq([shot.get_hits(), melee.get_hits()], [2, 2], "Shaken: only 5 and 6 hit in both")
    attacker.data.profile.quality = 6
    _check_eq(MoraleRules.hit_target(attacker), 7, "Shaken Quality 6 needs 7+")
    shot = ShootingRules.resolve(attacker, target, LineOfSight.new(), ScriptedDice.new([6, 6, 6, 6]))
    _check_eq(shot.get_hits(), 0, "no automatic hit on a 6")
    _check(ShootingRules.is_hit(4, 4) and not ShootingRules.is_hit(3, 4), "underlying hit rule unchanged")


func test_shaken_regroup() -> void:
    var gun := _make_weapon(30.0, 1)
    var shaken := _squad(&"p1_s", P1, Vector2(10.0, 10.0), 2, gun, _make_melee(1))
    var enemy := _squad(&"p2_e", P2, Vector2(11.0, 13.0), 1)
    var other := _squad(&"p1_o", P1, Vector2(5.0, 25.0), 1)
    var f := _morale_fixture([shaken, enemy, other], [])
    var morale: MoraleController = f.morale
    shaken.morale_status = SquadState.MoraleStatus.SHAKEN
    _advance_to(f, Phase.MOVEMENT, 2)
    _check_eq(morale.regroup(shaken), MoraleController.RegroupResult.NOT_ACTIVATED, "must be activated")
    f.activation.activate(other)
    f.activation.end_activation()
    f.activation.activate(enemy)
    _check_eq(morale.regroup(enemy), MoraleController.RegroupResult.NOT_SHAKEN, "only Shaken squads")
    f.activation.end_activation()
    f.activation.activate(shaken)
    var events := []
    morale.regrouped.connect(func(s): events.append(s.squad_id))
    _check_eq(morale.regroup(shaken), MoraleController.RegroupResult.OK, "regroups")
    _check_eq(events, [&"p1_s"], "regroup reported")
    _check_eq(shaken.morale_status, SquadState.MoraleStatus.STEADY, "Shaken removed")
    _check(shaken.morale_restricted_this_turn, "restricted for the turn")
    _check_eq(shaken.movement_allowance, 3.0, "half movement")
    _check_eq(f.movement.order_move(shaken, Vector2(10.0, 7.0)), MovementRules.Result.OK, "moves 3")
    f.activation.end_activation()
    _check_eq(f.tm.current_phase, Phase.SHOOTING, "Shooting phase")
    _check_eq(f.activation.activate(shaken), ActivationController.Result.OK, "Player 1 activates it first")
    _check_eq(f.shooting.order_shot(shaken, enemy), ShootingRules.OrderResult.MORALE_RESTRICTED, "cannot shoot")
    _check(f.activation.is_active_squad(shaken), "refusal leaves the activation open")
    _check_eq(morale.regroup(shaken), MoraleController.RegroupResult.WRONG_PHASE, "regroup only in Movement")
    _check_eq(ChargeRules.validate(shaken, enemy, Phase.CHARGE, true, f.battle.get_squads(), null),
        ChargeRules.Result.MORALE_RESTRICTED, "cannot charge this turn")
    f.activation.end_activation()
    _advance_to(f, Phase.MOVEMENT, 3)
    _check(not shaken.morale_restricted_this_turn, "restriction lifted next turn")
    _check_eq(shaken.movement_allowance, 6.0, "full movement next turn")
    _free_morale_fixture(f)


func test_shaken_without_regrouping_keeps_penalties() -> void:
    var gun := _make_weapon(30.0, 1)
    var shaken := _squad(&"p1_s", P1, Vector2(10.0, 10.0), 1, gun)
    var enemy := _squad(&"p2_e", P2, Vector2(20.0, 10.0), 1)
    var f := _morale_fixture([shaken, enemy], [])
    shaken.morale_status = SquadState.MoraleStatus.SHAKEN
    _advance_to(f, Phase.SHOOTING, 2)
    f.shooting.dice = ScriptedDice.new([4])
    var results := []
    f.shooting.shot_resolved.connect(func(r): results.append(r))
    f.activation.activate(shaken)
    _check_eq(f.shooting.order_shot(shaken, enemy), ShootingRules.OrderResult.OK, "Shaken squad may still shoot")
    _check_eq(results[0].get_hits(), 0, "a 4 misses at the Shaken 5+")
    _check_eq(shaken.morale_status, SquadState.MoraleStatus.SHAKEN, "still Shaken")
    _advance_to(f, Phase.MOVEMENT, 3)
    _check_eq(shaken.movement_allowance, 3.0, "still halved next turn")
    _free_morale_fixture(f)


func test_broken_overrides_shaken() -> void:
    var squad := _squad(&"p1_s", P1, Vector2(24.0, 16.0), 2)
    var f := _morale_fixture([squad], [6, 6])
    squad.morale_status = SquadState.MoraleStatus.SHAKEN
    var result: MoraleResult = f.morale.resolve_assault_loss(squad)
    _check_eq([result.status_before, result.status_after], [SquadState.MoraleStatus.SHAKEN, SquadState.MoraleStatus.BROKEN],
        "Shaken squad that fails becomes Broken")
    _check_eq(squad.morale_status, SquadState.MoraleStatus.BROKEN, "single status: Broken, not both")
    _check_eq(MoraleRules.movement_factor(squad), 1.0, "Shaken movement penalty no longer applies")
    _free_morale_fixture(f)


func test_broken_rally_once_per_turn() -> void:
    var broken := _squad(&"p1_b", P1, Vector2(24.0, 16.0), 1)
    var enemy := _squad(&"p2_e", P2, Vector2(40.0, 16.0), 1)
    var f := _morale_fixture([broken, enemy], [6, 6])
    broken.morale_status = SquadState.MoraleStatus.BROKEN
    var rallies := []
    f.morale.morale_tested.connect(func(r): rallies.append(r.kind))
    f.activation.activate(broken)
    _check_eq(rallies, [MoraleResult.Kind.RALLY], "rally test at the first activation")
    _check(broken.rally_attempted_this_turn, "attempt recorded")
    _advance_to(f, Phase.SHOOTING, 1)
    f.activation.activate(broken)
    _check_eq(rallies.size(), 1, "no second rally attempt this turn")
    _free_morale_fixture(f)


func test_successful_rally() -> void:
    var gun := _make_weapon(30.0, 1)
    var broken := _squad(&"p1_b", P1, Vector2(24.0, 16.0), 1, gun, _make_melee(1))
    var enemy := _squad(&"p2_e", P2, Vector2(25.0, 16.0), 1)
    var f := _morale_fixture([broken, enemy], [3, 4])
    broken.morale_status = SquadState.MoraleStatus.BROKEN
    f.activation.activate(broken)
    _check_eq(broken.morale_status, SquadState.MoraleStatus.STEADY, "3+4=7 rallies: Broken removed")
    _check(f.activation.is_active_squad(broken), "activation stays open to move")
    _check_eq(broken.movement_allowance, 3.0, "half movement")
    _check_eq(f.movement.order_move(broken, Vector2(24.0, 19.5)), MovementRules.Result.OUT_OF_RANGE, "3.5 refused")
    _check_eq(f.movement.order_move(broken, Vector2(24.0, 19.0)), MovementRules.Result.OK, "3 allowed")
    f.activation.end_activation()
    _advance_to(f, Phase.SHOOTING, 1)
    f.activation.activate(broken)
    _check_eq(f.shooting.order_shot(broken, enemy), ShootingRules.OrderResult.MORALE_RESTRICTED, "no shooting this turn")
    _check_eq(ChargeRules.validate(broken, enemy, Phase.CHARGE, true, f.battle.get_squads(), null),
        ChargeRules.Result.MORALE_RESTRICTED, "no charge this turn")
    f.activation.end_activation()
    _free_morale_fixture(f)


func test_failed_rally_falls_back_full_movement() -> void:
    var broken := _squad(&"p1_b", P1, Vector2(10.0, 12.0), 1, _make_weapon(30.0, 1))
    var enemy := _squad(&"p2_e", P2, Vector2(40.0, 16.0), 1)
    var f := _morale_fixture([broken, enemy], [6, 5])
    broken.morale_status = SquadState.MoraleStatus.SHAKEN
    broken.morale_status = SquadState.MoraleStatus.BROKEN
    var results := []
    f.morale.morale_tested.connect(func(r): results.append(r))
    f.activation.activate(broken)
    var result: MoraleResult = results[0]
    _check(not result.passed, "6+5=11 fails")
    _check_eq(broken.morale_status, SquadState.MoraleStatus.BROKEN, "remains Broken")
    _check_eq(result.fallback_edge, MoraleRules.Edge.WEST, "west edge is nearest (10 away)")
    _check_eq(broken.board_position, Vector2(4.0, 12.0), "fell back its full M of 6, even though it had been Shaken")
    _check(broken.movement_complete, "no further voluntary movement")
    _check_eq(f.activation.active_squad, null, "activation ended")
    _check(broken.morale_restricted_this_turn, "no shooting or charging this turn")
    _advance_to(f, Phase.SHOOTING, 1)
    f.activation.activate(broken)
    _check_eq(f.shooting.order_shot(broken, enemy), ShootingRules.OrderResult.MORALE_RESTRICTED, "cannot shoot")
    f.activation.end_activation()
    f.morale.dice = ScriptedDice.new([2, 2])
    _advance_to(f, Phase.MOVEMENT, 2)
    f.activation.activate(broken)
    _check_eq(broken.morale_status, SquadState.MoraleStatus.STEADY, "rallies at the first activation next turn")
    _free_morale_fixture(f)


func test_fallback_edge_selection() -> void:
    var board := Vector2(48.0, 32.0)
    _check_eq(MoraleRules.nearest_edge(Vector2(10.0, 16.0), board), MoraleRules.Edge.WEST, "west nearest")
    _check_eq(MoraleRules.nearest_edge(Vector2(40.0, 16.0), board), MoraleRules.Edge.EAST, "east nearest")
    _check_eq(MoraleRules.nearest_edge(Vector2(24.0, 3.0), board), MoraleRules.Edge.NORTH, "north nearest")
    _check_eq(MoraleRules.nearest_edge(Vector2(24.0, 30.0), board), MoraleRules.Edge.SOUTH, "south nearest")
    _check_eq(MoraleRules.nearest_edge(Vector2(5.0, 5.0), board), MoraleRules.Edge.WEST, "west/north tie: west")
    _check_eq(MoraleRules.nearest_edge(Vector2(43.0, 27.0), board), MoraleRules.Edge.EAST, "east/south tie: east")
    _check_eq(MoraleRules.nearest_edge(Vector2(24.0, 16.0), board), MoraleRules.Edge.NORTH, "north/south tie: north")
    _check_eq(MoraleRules.nearest_edge(Vector2(16.0, 16.0), Vector2(32.0, 32.0)), MoraleRules.Edge.WEST, "four-way tie: west")
    _check_eq(MoraleRules.fallback_destination(Vector2(24.0, 30.0), board, 6.0), Vector2(24.0, 36.0), "south, beyond the edge")
    _check(MoraleRules.is_off_board(Vector2(24.0, 36.0), board), "beyond the edge is off the battlefield")
    _check(not MoraleRules.is_off_board(Vector2(0.0, 12.0), board), "on the edge is still on the battlefield")


func test_fallback_off_battlefield_removes_squad() -> void:
    var broken := _squad(&"p1_b", P1, Vector2(3.0, 12.0), 2)
    var spare := _squad(&"p1_s", P1, Vector2(24.0, 12.0), 1)
    var enemy := _squad(&"p2_e", P2, Vector2(40.0, 16.0), 1)
    var edge := _squad(&"p2_x", P2, Vector2(6.0, 16.0), 1)
    var f := _morale_fixture([broken, spare, enemy, edge], [6, 6, 6, 6])
    broken.morale_status = SquadState.MoraleStatus.BROKEN
    var removed := []
    f.battle.squad_removed.connect(func(s): removed.append(s.squad_id))
    var results := []
    f.morale.morale_tested.connect(func(r): results.append(r))
    f.activation.activate(broken)
    _check(results[0].removed, "fell back off the west edge")
    _check_eq(removed, [&"p1_b"], "removed through BattleState")
    _check(broken.is_destroyed(), "its models count as casualties")
    _check_eq(f.activation.active_squad, null, "activation ended by the removal")
    _check_eq(f.activation.get_active_player(), P2, "play passes on normally")
    _check_eq(f.tm.get_remaining_activations(P1), 1, "spent activation, not a second removal")
    # A fall-back that ends exactly on the edge stays on the battlefield, its
    # whole base still on the board.
    edge.morale_status = SquadState.MoraleStatus.BROKEN
    f.activation.activate(edge)
    _check(edge.board_position.distance_to(Vector2(0.5, 16.0)) < 0.0001,
        "6 towards the west edge: the base stops touching it: %s" % edge.board_position)
    _check(f.battle.get_squad(&"p2_x") != null, "still on the battlefield")
    _free_morale_fixture(f)


func test_broken_squad_cannot_charge_or_shoot() -> void:
    var broken := _squad(&"p1_b", P1, Vector2(24.0, 16.0), 1, null, _make_melee(1))
    var enemy := _squad(&"p2_e", P2, Vector2(27.0, 16.0), 1)
    broken.morale_status = SquadState.MoraleStatus.BROKEN
    _check(not MoraleRules.may_attack(broken), "Broken squads may not attack")
    _check_eq(ChargeRules.validate(broken, enemy, Phase.CHARGE, true, [broken, enemy], null), ChargeRules.Result.MORALE_RESTRICTED,
        "a charge is refused for a Broken squad")
    _check_eq(ShootingRules.validate_order(broken, enemy, Phase.SHOOTING, true, BattleState.new()), ShootingRules.OrderResult.MORALE_RESTRICTED,
        "shooting refused for a Broken squad")


func test_resolve_assault_loss() -> void:
    var loser := _squad(&"p1_l", P1, Vector2(30.0, 10.0), 1)
    var near_edge := _squad(&"p1_n", P1, Vector2(30.0, 27.0), 1)
    var f := _morale_fixture([loser, near_edge], [2, 3, 5, 5, 6, 6])
    var result: MoraleResult = f.morale.resolve_assault_loss(loser)
    _check(result.passed and result.kind == MoraleResult.Kind.ASSAULT_LOSS, "5 passes")
    _check_eq(loser.morale_status, SquadState.MoraleStatus.STEADY, "pass: not Broken")
    _check(not result.fell_back and loser.board_position == Vector2(30.0, 10.0), "pass: no fall-back")
    result = f.morale.resolve_assault_loss(loser)
    _check_eq(loser.morale_status, SquadState.MoraleStatus.BROKEN, "fail: Broken")
    _check(not result.fell_back and loser.board_position == Vector2(30.0, 10.0),
        "the failed test does not fall back: that happens at Consolidation")
    _check(loser.rally_attempted_this_turn and loser.morale_restricted_this_turn,
        "broken mid-turn: no rally until next turn, no attacking this turn")
    # The Consolidation phase's fall-back (fall_back), with no further test.
    result = f.morale.fall_back(loser)
    _check_eq(result.kind, MoraleResult.Kind.FALL_BACK, "a fall-back, not a test")
    _check_eq(result.fallback_edge, MoraleRules.Edge.NORTH, "north edge is nearest (10 away)")
    _check_eq(loser.board_position, Vector2(30.0, 4.0), "fell back its full M of 6")
    _check(not result.removed and f.battle.get_squad(&"p1_l") != null, "still on the battlefield")
    result = f.morale.resolve_assault_loss(near_edge)
    _check(not result.passed and not result.fell_back, "12 fails; no fall-back yet")
    result = f.morale.fall_back(near_edge)
    _check_eq(result.fallback_edge, MoraleRules.Edge.SOUTH, "south edge is nearest (5 away)")
    _check(result.removed, "a 6 fall-back from 5 away leaves the battlefield")
    _check_eq(f.battle.get_squad(&"p1_n"), null, "removed through BattleState")
    _free_morale_fixture(f)


func test_rallied_squad_can_still_be_charged_and_fight() -> void:
    var rallied := _squad(&"p1_r", P1, Vector2(24.0, 16.0), 1, null, _make_melee(1))
    var enemy := _squad(&"p2_e", P2, Vector2(28.0, 16.0), 1, null, _make_melee(1))
    rallied.morale_restricted_this_turn = true
    _check_eq(ChargeRules.validate(enemy, rallied, Phase.CHARGE, true, [rallied, enemy], null), ChargeRules.Result.OK,
        "an enemy may still charge the rallied squad")
    _check_eq(ChargeRules.validate(rallied, enemy, Phase.CHARGE, true, [rallied, enemy], null), ChargeRules.Result.MORALE_RESTRICTED,
        "but it may not charge")
    enemy.board_position = Vector2(25.0, 16.0)
    var counter := _melee_strike(rallied, enemy, ScriptedDice.new([6]))
    _check_eq(counter.get_hits(), 1, "and it still fights once engaged")


func test_allocator_handles_attacker_removed_during_resolution() -> void:
    var battle := BattleState.new()
    var attacker := _squad(&"p1_a", P1, Vector2(10.0, 10.0), 1)
    var target := _squad(&"p2_t", P2, Vector2(20.0, 10.0), 1)
    battle.add_squad(attacker)
    battle.add_squad(target)
    var tm := _new_turn_manager()
    var activation := CountingActivation.new()
    activation.bind(battle, tm)
    var allocator := CasualtyAllocator.new()
    allocator.bind(activation, battle)
    tm.start_game()
    activation.activate(attacker)
    allocator.resolved.connect(func(_r): battle.remove_squad(&"p1_a"))
    var result := CombatResult.new()
    result.attacker_squad = attacker
    result.target_squad = target
    allocator.begin(result)
    _check_eq(activation.end_calls, 1, "the activation is ended exactly once")
    _check_eq(activation.active_squad, null, "no squad left active")
    _check_eq(activation.get_active_player(), P2, "play passes on")
    tm.free()
    activation.free()


func test_steady_squads_unaffected_by_morale() -> void:
    var steady := _make_shooter(&"s", P1, Vector2(10.0, 10.0), [["A", null, Vector2.ZERO]], 4)
    _check_eq(steady.morale_status, SquadState.MoraleStatus.STEADY, "squads start Steady")
    _check_eq(MoraleRules.hit_target(steady), 4, "hit target is Quality")
    _check_eq(MoraleRules.movement_factor(steady), 1.0, "full movement")
    _check(MoraleRules.may_attack(steady), "may shoot and assault")
    var a := _squad(&"p1_a", P1, Vector2(10.0, 10.0), 1)
    var b := _squad(&"p2_b", P2, Vector2(30.0, 10.0), 1)
    var f := _morale_fixture([a, b], [])
    _advance_to(f, Phase.MOVEMENT, 2)
    _check_eq([a.movement_allowance, b.movement_allowance], [6.0, 6.0], "full allowance each turn")
    _check(f.morale.dice.rolls.is_empty(), "no morale dice rolled for Steady squads without losses")
    _free_morale_fixture(f)


func test_hud_morale_report() -> void:
    var squad := _squad(&"Line", P1, Vector2(30.0, 30.0), 1)
    var result := MoraleResult.new()
    result.squad = squad
    result.kind = MoraleResult.Kind.RALLY
    result.dice = [6, 5]
    result.total = 11
    result.base_leadership = 7
    result.leadership = 6
    result.below_half = true
    result.fell_back = true
    result.fallback_edge = MoraleRules.Edge.SOUTH
    result.fallback_from = Vector2(30.0, 28.0)
    result.fallback_to = Vector2(30.0, 34.0)
    result.removed = true
    _check_eq(HUD.format_morale_result(result), "\n".join([
        "Line rally test: 6+5=11 vs Ld 6 (7, -1 below half)",
        "Failed: still Broken, no shooting or charging this turn",
        "Fell back off the south edge: removed",
    ]), "rally failure report")
    result.kind = MoraleResult.Kind.ORDINARY
    result.passed = true
    result.below_half = false
    result.leadership = 7
    result.total = 7
    result.dice = [3, 4]
    result.fell_back = false
    _check_eq(HUD.format_morale_result(result), "Line morale test: 3+4=7 vs Ld 7\nPassed", "ordinary pass report")
    squad.morale_status = SquadState.MoraleStatus.SHAKEN
    _check_eq(SquadInfoPanel.status_text(squad), "Shaken", "status text")
    squad.morale_restricted_this_turn = true
    _check_eq(SquadInfoPanel.status_text(squad), "Shaken (no shooting/charging)", "restriction shown")


func test_morale_ui_in_main_scene() -> void:
    var main: Node = await _load_main()
    var layer: SquadLayer = main.get_node("GameBoard/Squads")
    var activation: ActivationController = main.get_node("ActivationController")
    var panel: ActivationPanel = main.hud.activation_panel
    var info: SquadInfoPanel = main.hud.squad_info_panel
    var selection: SelectionManager = main.get_node("SelectionManager")
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    main.morale.dice = ScriptedDice.new([6, 6])
    line.morale_status = SquadState.MoraleStatus.SHAKEN
    _check_eq(layer.get_token(&"p1_line_squad").morale_status, SquadState.MoraleStatus.SHAKEN, "token shows Shaken")
    _click(layer.get_token(&"p1_line_squad").global_position)
    _check_eq(info.status_label.text, "Status: Shaken", "info panel shows Shaken")
    _check(not panel.regroup_button.visible, "no Regroup before activating")
    panel.action_button.pressed.emit()
    _check(panel.regroup_button.visible, "Regroup offered to the active Shaken squad")
    panel.regroup_button.pressed.emit()
    _check_eq(line.morale_status, SquadState.MoraleStatus.STEADY, "regrouped")
    _check(not panel.regroup_button.visible, "Regroup no longer offered")
    _check_eq(info.status_label.text, "Status: Steady (no shooting/charging)", "restriction shown")
    _check(_latest(main).contains("Line Squad regroups"), "regroup reported")
    panel.action_button.pressed.emit()
    # Raider Squad, Broken near the east edge, fails its rally and falls off the board.
    raider.board_position = Vector2(44.0, 16.0)
    raider.morale_status = SquadState.MoraleStatus.BROKEN
    _check_eq(layer.get_token(&"p2_raider_squad").morale_status, SquadState.MoraleStatus.BROKEN, "token shows Broken")
    _click(layer.get_token(&"p2_raider_squad").global_position)
    _check_eq(selection.selected_squad, raider, "Raider Squad selected")
    panel.action_button.pressed.emit()
    _check_eq(main.battle.get_squad(&"p2_raider_squad"), null, "fell back off the battlefield")
    _check_eq(layer.get_token(&"p2_raider_squad"), null, "token removed")
    _check_eq(selection.selected_squad, null, "selection cleared")
    _check(_said(main).contains("Fell back off the east edge: removed"), "fall-back reported")
    _check_eq(activation.active_squad, null, "no activation left open")
    main.queue_free()
    await process_frame


## A rectangle polygon from (x0, y0) to (x1, y1), in board units.
func _rect_poly(x0: float, y0: float, x1: float, y1: float) -> PackedVector2Array:
    return PackedVector2Array([Vector2(x0, y0), Vector2(x1, y0), Vector2(x1, y1), Vector2(x0, y1)])


## A terrain piece for tests. Temporary fixture data.
func _piece(footprint := PackedVector2Array(), blocker := PackedVector2Array(),
        cover := TerrainPiece.Cover.NONE, difficult := false, impassable_area := PackedVector2Array()) -> TerrainPiece:
    var piece := TerrainPiece.new()
    piece.footprint = footprint
    piece.los_blocker = blocker
    piece.cover = cover
    piece.difficult = difficult
    piece.impassable_area = impassable_area
    return piece


## A TerrainMap with each piece placed at the origin (polygons in board coordinates).
func _terrain(pieces: Array) -> TerrainMap:
    var terrain := TerrainMap.new()
    for piece in pieces:
        terrain.add(piece)
    return terrain


## A squad whose models stand at `points` (the first is the leader/anchor).
func _squad_at(squad_id: StringName, player: int, points: Array, wounds := 1) -> SquadState:
    var models := []
    for i in points.size():
        models.append(["M%d" % i, _make_weapon(30.0, 1), points[i] - points[0], _make_melee(1)])
    var state := _make_shooter(squad_id, player, points[0], models, 4, wounds)
    state.data.profile.movement = 6.0
    return state


## A Movement-phase battle of `squads` on terrain, each squad's movement set to
## `move` (activation not enforced). Free with _free_fixture.
func _terrain_move_fixture(squads: Array, terrain: TerrainMap = null, move := 6.0) -> Dictionary:
    for squad in squads:
        squad.data.profile.movement = move
    var f := _movement_fixture(squads)
    f.movement.terrain = terrain
    return f


func _covers(state: SquadState, terrain: TerrainMap) -> Array:
    return state.get_living_models().map(func(m): return TerrainRules.model_cover(state, m, terrain))


func test_footprint_point_membership() -> void:
    var square := _rect_poly(0.0, 0.0, 4.0, 4.0)
    _check(TerrainGeometry.contains_point(square, Vector2(2.0, 2.0)), "inside")
    _check(not TerrainGeometry.contains_point(square, Vector2(5.0, 2.0)), "outside")
    _check(TerrainGeometry.contains_point(square, Vector2(4.0, 2.0)), "exactly on an edge counts as inside")
    _check(TerrainGeometry.contains_point(square, Vector2(4.0, 4.0)), "exactly on a vertex counts as inside")
    _check(not TerrainGeometry.contains_point(square, Vector2(4.01, 2.0)), "just beyond the edge is outside")
    var concave := PackedVector2Array([Vector2(0, 0), Vector2(4, 0), Vector2(4, 1), Vector2(1, 1), Vector2(1, 4), Vector2(0, 4)])
    _check(TerrainGeometry.contains_point(concave, Vector2(0.5, 3.0)), "concave: in the upright arm")
    _check(TerrainGeometry.contains_point(concave, Vector2(3.0, 0.5)), "concave: in the base arm")
    _check(not TerrainGeometry.contains_point(concave, Vector2(3.0, 3.0)), "concave: the notch is outside")


func test_rotated_translated_terrain() -> void:
    var terrain := TerrainMap.new()
    var piece := _piece(_rect_poly(-2.0, -1.0, 2.0, 1.0), _rect_poly(-2.0, -0.2, 2.0, 0.2), TerrainPiece.Cover.LIGHT)
    terrain.add(piece, Vector2(10.0, 10.0), deg_to_rad(90.0))
    _check_eq(terrain.pieces_at(Vector2(10.0, 11.5)), [piece], "rotated 90 degrees: now 4 tall")
    _check_eq(terrain.pieces_at(Vector2(11.5, 10.0)), [], "and 2 wide")
    _check_eq(terrain.cover_at(Vector2(10.0, 8.0)), TerrainPiece.Cover.LIGHT, "on the rotated edge")
    _check(terrain.is_segment_blocked(Vector2(5.0, 10.0), Vector2(15.0, 10.0)), "rotated blocker obstructs across it")
    _check(not terrain.is_segment_blocked(Vector2(9.5, 5.0), Vector2(9.5, 15.0)), "but not alongside it")
    var setup := TerrainSetup.new()
    setup.piece = piece
    setup.position = Vector2(30.0, 5.0)
    setup.rotation_degrees = 90.0
    var from_setup := TerrainMap.new([setup])
    _check_eq(from_setup.pieces_at(Vector2(30.0, 6.5)), [piece], "TerrainSetup placement and rotation")


func test_touching_footprints_boundary_cover() -> void:
    var light := _piece(_rect_poly(0.0, 0.0, 4.0, 6.0), PackedVector2Array(), TerrainPiece.Cover.LIGHT)
    var heavy := _piece(_rect_poly(4.0, 0.0, 10.0, 6.0), PackedVector2Array(), TerrainPiece.Cover.HEAVY)
    var terrain := _terrain([light, heavy])
    _check(terrain.is_valid(), "touching footprints are legal")
    _check_eq(terrain.pieces_at(Vector2(2.0, 3.0)), [light], "a single footprint contains an interior point")
    _check_eq(terrain.cover_at(Vector2(2.0, 3.0)), TerrainPiece.Cover.LIGHT, "light interior")
    _check_eq(terrain.cover_at(Vector2(7.0, 3.0)), TerrainPiece.Cover.HEAVY, "heavy interior")
    _check_eq(terrain.pieces_at(Vector2(4.0, 3.0)), [light, heavy], "a shared edge lies in both footprints")
    _check_eq(terrain.cover_at(Vector2(4.0, 3.0)), TerrainPiece.Cover.LIGHT,
        "boundary convention: the less protective cover on a shared edge")
    _check_eq(terrain.cover_at(Vector2(4.0, 6.0)), TerrainPiece.Cover.LIGHT, "... and on a shared vertex")
    _check_eq(terrain.cover_at(Vector2(12.0, 3.0)), TerrainPiece.Cover.NONE, "outside both")


## Builds a TerrainMap from setups of `pieces` at `positions` with `rotations` (degrees).
func _setups(pieces: Array, positions: Array, rotations: Array = []) -> Array[TerrainSetup]:
    var setups: Array[TerrainSetup] = []
    for i in pieces.size():
        var setup := TerrainSetup.new()
        setup.piece = pieces[i]
        setup.position = positions[i]
        setup.rotation_degrees = rotations[i] if i < rotations.size() else 0.0
        setups.append(setup)
    return setups


func test_footprint_overlap_validation() -> void:
    var square := _piece(_rect_poly(-2.0, -2.0, 2.0, 2.0))
    square.terrain_name = "Square"
    var small := _piece(_rect_poly(-0.5, -0.5, 0.5, 0.5))
    small.terrain_name = "Small"
    var wall := _piece(PackedVector2Array(), _rect_poly(-3.0, -0.2, 3.0, 0.2))
    print("        (the next 7 errors are expected)")
    var cases := [
        ["two disjoint footprints", [square, square], [Vector2(5, 5), Vector2(15, 5)], [], true],
        ["touching at an edge", [square, square], [Vector2(5, 5), Vector2(9, 5)], [], true],
        ["touching at a vertex", [square, square], [Vector2(5, 5), Vector2(9, 9)], [], true],
        ["partial overlap", [square, square], [Vector2(5, 5), Vector2(7, 6)], [], false],
        ["one contained in another", [square, small], [Vector2(5, 5), Vector2(5.5, 5.5)], [], false],
        ["identical footprints", [square, square], [Vector2(5, 5), Vector2(5, 5)], [], false],
        ["overlap after translation", [square, square], [Vector2(5, 5), Vector2(8.9, 5)], [], false],
        ["overlap after rotation", [square, square], [Vector2(5, 5), Vector2(9.5, 5)], [0.0, 45.0], false],
        ["rotation back to touching", [square, square], [Vector2(5, 5), Vector2(9, 5)], [0.0, 90.0], true],
        ["LoS geometry may overlap footprints", [square, wall], [Vector2(5, 5), Vector2(5, 5)], [], true],
    ]
    for c in cases:
        var map := TerrainMap.new(_setups(c[1], c[2], c[3]))
        _check_eq(map.is_valid(), c[4], c[0])
        _check_eq(map.get_placed().size(), c[1].size() if c[4] else 0,
            "%s: %s" % [c[0], "all pieces placed" if c[4] else "configuration rejected whole"])
    var rejected := TerrainMap.new(_setups([square, small], [Vector2(5, 5), Vector2(5.5, 5.5)]))
    _check_eq(rejected.errors.size(), 1, "one error per overlapping pair")
    _check(rejected.errors[0].contains("setup #0 'Square' at (5.0, 5.0)") and rejected.errors[0].contains("setup #1 'Small' at (5.5, 5.5)"),
        "the error names both conflicting pieces and where they stand: %s" % rejected.errors[0])
    var incremental := _terrain([_piece(_rect_poly(0.0, 0.0, 4.0, 4.0))])
    _check(not incremental.add(_piece(_rect_poly(3.0, 3.0, 6.0, 6.0))), "add() refuses an overlapping piece")
    _check_eq(incremental.get_placed().size(), 1, "the map is unchanged")
    _check(incremental.add(_piece(_rect_poly(4.0, 0.0, 6.0, 4.0))), "add() accepts a touching piece")


func test_footprint_overlap_tolerance_after_rotation() -> void:
    var square := _rect_poly(-2.0, -2.0, 2.0, 2.0)
    var flush_rejected := 0
    var vertex_rejected := 0
    var overlap_missed := 0
    var cases := 0
    for i in 72:
        var degrees := float(i) * 5.0 + 0.37
        var rotation := deg_to_rad(degrees)
        for origin in [Vector2(20.0, 15.0), Vector2(3.7, 28.1), Vector2(41.3, 2.9)]:
            cases += 1
            var a := TerrainGeometry.transform_polygon(square, origin, rotation)
            var flush := TerrainGeometry.transform_polygon(square, origin + Vector2(4.0, 1.3).rotated(rotation), rotation)
            var corner := TerrainGeometry.transform_polygon(square, origin + Vector2(4.0, 4.0).rotated(rotation), rotation)
            var edge_overlap := TerrainGeometry.transform_polygon(square, origin + Vector2(3.99, 1.3).rotated(rotation), rotation)
            var corner_overlap := TerrainGeometry.transform_polygon(square, origin + Vector2(3.99, 3.99).rotated(rotation), rotation)
            if TerrainGeometry.polygons_overlap(a, flush) or TerrainGeometry.polygons_overlap(flush, a):
                flush_rejected += 1
            if TerrainGeometry.polygons_overlap(a, corner) or TerrainGeometry.polygons_overlap(corner, a):
                vertex_rejected += 1
            if not TerrainGeometry.polygons_overlap(a, edge_overlap) or not TerrainGeometry.polygons_overlap(corner_overlap, a):
                overlap_missed += 1
    _check_eq(flush_rejected, 0, "rotated footprints placed flush are never rejected (%d placements)" % cases)
    _check_eq(vertex_rejected, 0, "rotated footprints touching at a vertex are never rejected")
    _check_eq(overlap_missed, 0, "a rotated 0.01 overlap, along an edge or at a corner, is always rejected")
    var placed := TerrainMap.new(_setups([_piece(square), _piece(square)],
        [Vector2(20.0, 15.0), Vector2(20.0, 15.0) + Vector2(4.0, 0.0).rotated(deg_to_rad(37.0))], [37.0, 37.0]))
    _check(placed.is_valid(), "a flush rotated pair is a valid terrain configuration")
    _check_eq(placed.get_placed().size(), 2, "... and both pieces are placed")
    var square_a := _rect_poly(0.0, 0.0, 4.0, 4.0)
    _check(not TerrainGeometry.polygons_overlap(square_a, _rect_poly(3.99999, 0.0, 8.0, 4.0)),
        "an overlap at float-rounding depth counts as touching")
    _check(TerrainGeometry.polygons_overlap(square_a, _rect_poly(3.9995, 0.0, 8.0, 4.0)),
        "an overlap shallower than the 0.001 boundary tolerance is still an overlap")
    var l_shape := PackedVector2Array([Vector2(0, 0), Vector2(4, 0), Vector2(4, 1), Vector2(1, 1), Vector2(1, 4), Vector2(0, 4)])
    _check(not TerrainGeometry.polygons_overlap(l_shape, _rect_poly(1.0, 1.0, 4.0, 4.0)), "concave: a square filling the notch touches")
    _check(TerrainGeometry.polygons_overlap(l_shape, _rect_poly(0.9, 1.0, 4.0, 4.0)), "concave: a square pushed into the arm overlaps")
    var u_shape := PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 6), Vector2(8, 6), Vector2(8, 2),
        Vector2(2, 2), Vector2(2, 6), Vector2(0, 6)])
    _check(TerrainGeometry.polygons_overlap(u_shape, _rect_poly(-1.0, 4.0, 11.0, 5.0)), "concave: a bar across both arms of a U overlaps")
    _check(not TerrainGeometry.polygons_overlap(u_shape, _rect_poly(2.0, 2.0, 8.0, 6.0)), "concave: a block filling the U's gap touches")
    var strip := _rect_poly(2.0, 5.0, 8.0, 5.0015)
    _check(TerrainGeometry.polygons_overlap(_rect_poly(0.0, 0.0, 10.0, 10.0), strip)
        and TerrainGeometry.polygons_overlap(strip, _rect_poly(0.0, 0.0, 10.0, 10.0)),
        "a strip too narrow to survive shrinking is still caught inside a larger footprint")

func test_narrow_footprint_overlap() -> void:
    var cross_rejected := []
    var touch_accepted := []
    for width in [0.0015, 0.0005, 0.0002]:
        for degrees in [0.0, 33.0, 71.0]:
            var centre := Vector2(20.3, 15.7)
            var along := TerrainGeometry.transform_polygon(_rect_poly(-2.0, -width / 2.0, 2.0, width / 2.0), centre, deg_to_rad(degrees))
            var across := TerrainGeometry.transform_polygon(_rect_poly(-width / 2.0, -2.0, width / 2.0, 2.0), centre, deg_to_rad(degrees + 40.0))
            var beside := TerrainGeometry.transform_polygon(_rect_poly(-2.0, width / 2.0, 2.0, width * 1.5), centre, deg_to_rad(degrees))
            var end_on := TerrainGeometry.transform_polygon(_rect_poly(2.0, -width / 2.0, 6.0, width / 2.0), centre, deg_to_rad(degrees))
            cross_rejected.append(TerrainGeometry.polygons_overlap(along, across) and TerrainGeometry.polygons_overlap(across, along))
            touch_accepted.append(not TerrainGeometry.polygons_overlap(along, beside) and not TerrainGeometry.polygons_overlap(along, end_on))
    _check(not cross_rejected.has(false), "two narrow footprints crossing are rejected at every width and angle: %s" % [cross_rejected])
    _check(not touch_accepted.has(false), "narrow footprints side by side or end to end only touch: %s" % [touch_accepted])
    var wide := _rect_poly(0.0, 0.0, 4.0, 4.0)
    _check(TerrainGeometry.polygons_overlap(wide, _rect_poly(-1.0, 2.0, 5.0, 2.0005)), "a narrow footprint crossing a wide one is rejected")
    _check(TerrainGeometry.polygons_overlap(_rect_poly(1.0, 2.0, 3.0, 2.0005), wide)
        and TerrainGeometry.polygons_overlap(wide, _rect_poly(1.0, 2.0, 3.0, 2.0005)),
        "a narrow footprint inside a wide one is rejected")
    _check(not TerrainGeometry.polygons_overlap(wide, _rect_poly(4.0, 1.0, 6.0, 1.0005)), "a narrow footprint touching a wide one is accepted")
    _check(not TerrainGeometry.polygons_overlap(_rect_poly(-1.0, 4.0, 5.0, 4.0005), wide), "a narrow footprint along a wide one's edge is accepted")
    print("        (the next error is expected)")
    var crossing := TerrainMap.new(_setups([_piece(_rect_poly(-2.0, -0.0005, 2.0, 0.0005)), _piece(_rect_poly(-2.0, -0.0005, 2.0, 0.0005))],
        [Vector2(20.0, 15.0), Vector2(20.0, 15.0)], [0.0, 90.0]))
    _check(not crossing.is_valid() and crossing.get_placed().is_empty(), "a configuration with crossing narrow footprints is rejected whole")

func test_footprint_membership_per_model() -> void:
    var terrain := _terrain([_piece(_rect_poly(0.0, 0.0, 10.0, 10.0), PackedVector2Array(), TerrainPiece.Cover.LIGHT)])
    var squad := _squad_at(&"s", P1, [Vector2(8.0, 5.0), Vector2(11.0, 5.0), Vector2(9.0, 6.0)])
    _check_eq(_covers(squad, terrain), [TerrainPiece.Cover.LIGHT, TerrainPiece.Cover.NONE, TerrainPiece.Cover.LIGHT],
        "each model by its own position")
    squad.board_position = Vector2(20.0, 5.0)
    _check_eq(_covers(squad, terrain), [TerrainPiece.Cover.NONE, TerrainPiece.Cover.NONE, TerrainPiece.Cover.NONE],
        "membership follows movement")
    squad.board_position = Vector2(8.0, 5.0)
    squad.take_wound(2)
    _check_eq(TerrainRules.cover_counts(squad, terrain), [1, 1, 0], "removed model ignored")


func test_terrain_properties_are_independent() -> void:
    var bare := _piece(_rect_poly(0.0, 0.0, 4.0, 4.0))
    var light_open := _piece(_rect_poly(10.0, 0.0, 14.0, 4.0), PackedVector2Array(), TerrainPiece.Cover.LIGHT)
    var wall := _piece(PackedVector2Array(), _rect_poly(20.0, 0.0, 21.0, 4.0))
    var mud := _piece(_rect_poly(30.0, 0.0, 34.0, 4.0), PackedVector2Array(), TerrainPiece.Cover.NONE, true)
    var rock := _piece(PackedVector2Array(), PackedVector2Array(), TerrainPiece.Cover.NONE, false, _rect_poly(40.0, 0.0, 41.0, 4.0))
    var odd := _piece(PackedVector2Array(), PackedVector2Array(), TerrainPiece.Cover.HEAVY, true)
    var terrain := _terrain([bare, light_open, wall, mud, rock, odd])
    _check_eq(terrain.pieces_at(Vector2(2.0, 2.0)), [bare], "footprint without cover still contains models")
    _check_eq(terrain.cover_at(Vector2(2.0, 2.0)), TerrainPiece.Cover.NONE, "... and gives no cover")
    _check_eq(terrain.cover_at(Vector2(12.0, 2.0)), TerrainPiece.Cover.LIGHT, "cover without LoS obstruction")
    _check(not terrain.is_segment_blocked(Vector2(8.0, 2.0), Vector2(16.0, 2.0)), "light cover does not block LoS")
    _check_eq(terrain.movement_cost(Vector2(8.0, 2.0), Vector2(16.0, 2.0)), 8.0, "cover without difficult movement")
    _check(terrain.is_segment_blocked(Vector2(18.0, 2.0), Vector2(23.0, 2.0)), "LoS blocker without footprint")
    _check_eq(terrain.cover_at(Vector2(20.5, 2.0)), TerrainPiece.Cover.NONE, "... gives no cover")
    _check(not terrain.crosses_impassable(Vector2(18.0, 2.0), Vector2(23.0, 2.0)), "... and is passable")
    _check_eq(terrain.movement_cost(Vector2(28.0, 2.0), Vector2(36.0, 2.0)), 12.0, "difficult terrain without cover")
    _check_eq(terrain.cover_at(Vector2(32.0, 2.0)), TerrainPiece.Cover.NONE, "... gives no cover")
    _check(not terrain.is_segment_blocked(Vector2(28.0, 2.0), Vector2(36.0, 2.0)), "... nor blocks LoS")
    _check(terrain.crosses_impassable(Vector2(38.0, 2.0), Vector2(43.0, 2.0)), "impassable area without footprint or cover")
    _check(not terrain.is_segment_blocked(Vector2(38.0, 2.0), Vector2(43.0, 2.0)), "... and without LoS geometry")
    _check(not terrain.crosses_impassable(Vector2(28.0, 2.0), Vector2(36.0, 2.0)), "difficult is not impassable")
    _check_eq(terrain.cover_at(Vector2(0.0, 30.0)), TerrainPiece.Cover.NONE, "cover needs a footprint")


func test_squad_cover_majority() -> void:
    var terrain := _terrain([
        _piece(_rect_poly(0.0, 0.0, 10.0, 10.0), PackedVector2Array(), TerrainPiece.Cover.LIGHT),
        _piece(_rect_poly(20.0, 0.0, 30.0, 10.0), PackedVector2Array(), TerrainPiece.Cover.HEAVY),
    ])
    var light := Vector2(5.0, 5.0)
    var heavy := Vector2(25.0, 5.0)
    var open := Vector2(15.0, 5.0)
    var cases := [
        [[light, light, light, open, open], TerrainPiece.Cover.LIGHT, "3 light, 2 none"],
        [[heavy, heavy, heavy, light, light, light, light], TerrainPiece.Cover.LIGHT, "3 heavy, 4 light"],
        [[heavy, heavy, heavy, heavy, light, light, open], TerrainPiece.Cover.HEAVY, "4 heavy, 2 light, 1 none"],
        [[heavy, heavy, light, light, open], TerrainPiece.Cover.LIGHT, "2 heavy, 2 light, 1 none: tie to light"],
        [[light, light, open, open], TerrainPiece.Cover.NONE, "2 light, 2 none: tie to none"],
        [[open, open, light], TerrainPiece.Cover.NONE, "majority none"],
    ]
    for c in cases:
        var points: Array = c[0]
        var offsets := []
        for i in points.size():
            offsets.append(["M%d" % i, null, points[i] - points[0]])
        var squad := _make_shooter(&"s", P1, points[0], offsets)
        _check_eq(TerrainRules.squad_cover(squad, terrain), c[1], c[2])


func test_squad_cover_changes_with_casualties() -> void:
    var terrain := _terrain([
        _piece(_rect_poly(0.0, 0.0, 10.0, 10.0), PackedVector2Array(), TerrainPiece.Cover.LIGHT),
        _piece(_rect_poly(20.0, 0.0, 30.0, 10.0), PackedVector2Array(), TerrainPiece.Cover.HEAVY),
    ])
    var squad := _squad_at(&"s", P1, [Vector2(25.0, 5.0), Vector2(26.0, 5.0), Vector2(27.0, 5.0), Vector2(5.0, 5.0), Vector2(6.0, 5.0)])
    _check_eq(TerrainRules.squad_cover(squad, terrain), TerrainPiece.Cover.HEAVY, "3 heavy, 2 light")
    squad.take_wound(1)
    squad.take_wound(2)
    _check_eq(TerrainRules.squad_cover(squad, terrain), TerrainPiece.Cover.LIGHT, "1 heavy, 2 light after casualties")
    _check_eq(TerrainRules.squad_cover(squad, null), TerrainPiece.Cover.NONE, "no terrain, no cover")


func test_majority_armor_save() -> void:
    var squad := _make_shooter(&"s", P1, Vector2(5.0, 5.0), [["A", null, Vector2.ZERO], ["B", null, Vector2(1, 0)],
        ["C", null, Vector2(2, 0)], ["D", null, Vector2(3, 0)]])
    squad.data.profile.armor_save = 4
    _check_eq(TerrainRules.majority_armor_save(squad), 4, "uniform squad uses its profile")
    var mixed := SquadData.new()
    mixed.squad_id = &"m"
    mixed.player = P1
    mixed.profile = UnitProfile.new()
    mixed.profile.armor_save = 4
    mixed.profile.wounds = 1
    for override in [-1, -1, 5, 5, 6]:
        var model := SquadModel.new()
        model.model_name = "M"
        model.armor_save_override = override
        mixed.models.append(model)
    var state := SquadState.new(mixed, Vector2(5.0, 5.0))
    _check_eq(TerrainRules.majority_armor_save(state), 5, "4, 4, 5, 5, 6: tie between 4+ and 5+ goes to the worse 5+")
    state.take_wound(2)
    _check_eq(TerrainRules.majority_armor_save(state), 4, "after a 5+ model falls: 4, 4, 5, 6 -> 4+")
    state.take_wound(0)
    state.take_wound(1)
    _check_eq(TerrainRules.majority_armor_save(state), 6, "5, 6 tie -> worse 6+")
    var none := SquadData.new()
    none.profile = UnitProfile.new()
    none.profile.armor_save = 6
    none.profile.wounds = 1
    for override in [0, -1]:
        var model := SquadModel.new()
        model.armor_save_override = override
        none.models.append(model)
    _check_eq(TerrainRules.majority_armor_save(SquadState.new(none)), 0, "6+ and no save tie -> no save is worst")
    state.take_wound(3)
    state.take_wound(4)
    _check(state.is_destroyed(), "empty squad")
    _check_eq(TerrainRules.majority_armor_save(state), 4, "empty squad falls back to its profile safely")
    _check_eq(TerrainRules.squad_cover(state, _terrain([])), TerrainPiece.Cover.NONE, "empty squad cover is NONE safely")


func _check_cost(actual: float, expected: float, message: String) -> void:
    if not is_equal_approx(actual, expected):
        _failures.append("%s: expected %s, got %s" % [message, expected, actual])


func test_difficult_terrain_movement_cost() -> void:
    var terrain := _terrain([_piece(_rect_poly(10.0, 0.0, 14.0, 10.0), PackedVector2Array(), TerrainPiece.Cover.NONE, true)])
    _check_cost(terrain.movement_cost(Vector2(0.0, 5.0), Vector2(6.0, 5.0)), 6.0, "entirely outside")
    _check_cost(terrain.movement_cost(Vector2(12.0, 5.0), Vector2(18.0, 5.0)), 8.0, "begins inside: 2 inside doubled + 4")
    _check_cost(terrain.movement_cost(Vector2(6.0, 5.0), Vector2(12.0, 5.0)), 8.0, "ends inside: 4 + 2 doubled")
    _check_cost(terrain.movement_cost(Vector2(8.0, 5.0), Vector2(16.0, 5.0)), 12.0, "crosses: 4 outside + 4 inside doubled")
    _check_cost(terrain.movement_cost(Vector2(5.0, 10.0), Vector2(15.0, 10.0)), 10.0, "along the edge is not inside")
    var two := _terrain([
        _piece(_rect_poly(10.0, 0.0, 14.0, 10.0), PackedVector2Array(), TerrainPiece.Cover.NONE, true),
        _piece(_rect_poly(20.0, 0.0, 22.0, 10.0), PackedVector2Array(), TerrainPiece.Cover.NONE, true),
        _piece(_rect_poly(14.0, 0.0, 16.0, 10.0), PackedVector2Array(), TerrainPiece.Cover.NONE, true),
    ])
    _check(two.is_valid(), "three non-overlapping difficult pieces")
    _check_cost(two.movement_cost(Vector2(8.0, 5.0), Vector2(24.0, 5.0)), 24.0,
        "touching pieces 10-14 and 14-16 joined, plus 20-22: 16 + 6 + 2")


func test_squad_movement_through_difficult_terrain() -> void:
    var terrain := _terrain([
        _piece(_rect_poly(10.0, 0.0, 14.0, 8.0), PackedVector2Array(), TerrainPiece.Cover.NONE, true),
        _piece(_rect_poly(8.0, 12.0, 10.0, 20.0), PackedVector2Array(), TerrainPiece.Cover.NONE, true),
    ])
    var squad := _squad_at(&"s", P1, [Vector2(6.0, 5.0), Vector2(6.0, 15.0)])
    var f := _terrain_move_fixture([squad], terrain)
    _check_cost(MovementRules.leader_cost(squad, Vector2(11.5, 5.0), terrain), 7.0, "leader: 4 + 1.5 doubled = 7")
    _check_eq(f.movement.order_move(squad, Vector2(11.5, 5.0)), MovementRules.Result.OUT_OF_RANGE, "7 > 6: refused")
    var deficit_before := _deficit_of(squad)
    _check_eq(f.movement.order_move(squad, Vector2(11.0, 5.0)), MovementRules.Result.OK, "leader: 4 + 1 doubled = 6")
    var leader := squad.get_model(0)
    var rear := squad.get_model(1)
    _check(rear.position.distance_to(Vector2(10.0, 15.0)) < 0.001,
        "the rear model pays 2 + 2 doubled through its own mud and stops with 6 spent: %s" % rear.position)
    _check_cost(rear.movement_used, 6.0, "each model pays from its own budget")
    # The squad starts 9 beyond the cohesion gap; the slowed rear model holds
    # the leader back so the gap never grows (cohesion enforcement).
    _check(leader.position.x < 11.0 and leader.position.x > 10.0, "the leader is held level with the slowed rear: %s" % leader.position)
    _check_cost(leader.movement_used, MovementRules.leader_cost(squad, leader.position, terrain) * 0.0 \
        + terrain.movement_cost(Vector2(6.0, 5.0), leader.position), "the leader pays only for the path it travelled")
    _check(_deficit_of(squad) <= deficit_before + 0.001, "the squad is no further out of cohesion than it began")
    _check(f.movement.last_plan.cohesion_limited, "the plan says cohesion held it back")
    _check(not squad.movement_complete, "the leader has allowance left: movement not complete")
    _free_fixture(f)
    # A squad in cohesion crossing the same mud side by side: both pay double,
    # both arrive, and the leader's allowance is spent.
    var pair := _squad_at(&"pair", P1, [Vector2(6.0, 5.0), Vector2(6.0, 6.2)])
    var g := _terrain_move_fixture([pair], terrain)
    _check(CohesionRules.is_coherent(pair), "the pair starts in cohesion")
    _check_eq(g.movement.order_move(pair, Vector2(11.0, 5.0)), MovementRules.Result.OK, "4 + 1 doubled = 6")
    _check_eq(pair.get_model(0).position, Vector2(11.0, 5.0), "the leader reaches its destination")
    _check(pair.get_model(1).position.distance_to(Vector2(11.0, 6.2)) < 0.001, "and its partner its slot")
    _check_cost(pair.get_model(0).movement_used, 6.0, "the leader paid 6")
    _check_cost(pair.get_model(1).movement_used, 6.0, "and so did its partner, from its own budget")
    _check(pair.movement_complete and CohesionRules.is_coherent(pair), "movement complete, still in cohesion")
    _free_fixture(g)


func test_difficult_terrain_with_shaken_allowance() -> void:
    var terrain := _terrain([_piece(_rect_poly(10.0, 0.0, 20.0, 10.0), PackedVector2Array(), TerrainPiece.Cover.NONE, true)])
    var squad := _squad_at(&"s", P1, [Vector2(9.0, 5.0)])
    squad.morale_status = SquadState.MoraleStatus.SHAKEN
    var tm := _new_turn_manager()
    var battle := BattleState.new()
    battle.add_squad(squad)
    var movement := MovementController.new()
    movement.bind(battle, tm, Vector2(48.0, 32.0))
    movement.terrain = terrain
    tm.start_game()
    _check_eq(squad.movement_allowance, 3.0, "Shaken halves M 6 first")
    _check_eq(movement.order_move(squad, Vector2(11.5, 5.0)), MovementRules.Result.OUT_OF_RANGE,
        "1 + 1.5 doubled = 4 > 3")
    _check_eq(movement.order_move(squad, Vector2(11.0, 5.0)), MovementRules.Result.OK, "1 + 1 doubled = 3: not halved twice")
    _check_cost(squad.movement_used, 3.0, "cost recorded")
    _check(squad.movement_complete, "full allowance used")
    tm.free()
    movement.free()


func test_impassable_terrain_blocks_bases() -> void:
    var shape := _rect_poly(10.0, 14.0, 11.0, 20.0)
    var wall := _piece(PackedVector2Array(), shape, TerrainPiece.Cover.NONE, false, shape)
    var terrain := _terrain([wall])
    _check(terrain.is_segment_blocked(Vector2(6.0, 15.0), Vector2(14.0, 15.0)), "a wall with matching polygons blocks sight")
    var squad := _squad_at(&"s", P1, [Vector2(6.0, 5.0), Vector2(6.0, 15.0)])
    var f := _terrain_move_fixture([squad], terrain, 10.0)
    _check_eq(f.movement.order_move(squad, Vector2(14.0, 5.0)), MovementRules.Result.OK,
        "the leader's path is clear; its follower's crosses the wall")
    _check(squad.get_model(1).position.distance_to(Vector2(9.5, 15.0)) < 0.001,
        "the follower stops with its base in contact with the wall, not through it: %s" % squad.get_model(1).position)
    _check(absf(squad.get_model(0).position.x - 9.5) < 0.01,
        "cohesion: the leader may not pull further away from its blocked follower: %s" % squad.get_model(0).position)
    _check(_deficit_of(squad) <= 9.0 + 0.0001, "the gap (9 beyond cohesion at the start) has not grown")
    _check_eq(f.movement.last_plan.fell_short, [squad.get_model(0), squad.get_model(1)], "both are reported short")
    _check(f.movement.last_plan.cohesion_limited, "held back by cohesion")
    _check(not terrain.crosses_impassable(Vector2(8.0, 16.0), Vector2(12.0, 12.0)), "grazing a corner only is not crossing")
    _check(not terrain.crosses_impassable(Vector2(10.0, 12.0), Vector2(10.0, 22.0)), "running along an edge is not crossing")
    var edge_squad := _squad_at(&"e", P1, [Vector2(6.0, 17.0)])
    var g := _terrain_move_fixture([edge_squad], terrain)
    _check_eq(g.movement.order_move(edge_squad, Vector2(9.6, 17.0)), MovementRules.Result.IMPASSABLE,
        "a leader whose base would overlap the wall is refused")
    _check_eq(g.movement.order_move(edge_squad, Vector2(14.0, 17.0)), MovementRules.Result.IMPASSABLE,
        "a leader path through the wall is refused")
    _check_eq(g.movement.order_move(edge_squad, Vector2(9.5, 17.0)), MovementRules.Result.OK,
        "a move ending with the base in contact with the wall is legal")
    _check_eq(edge_squad.board_position, Vector2(9.5, 17.0), "the leader stands in contact")
    _free_fixture(f)
    _free_fixture(g)


func test_impassable_geometry_is_independent() -> void:
    var los_only := _piece(PackedVector2Array(), _rect_poly(10.0, 0.0, 11.0, 30.0))
    var ruin := _piece(_rect_poly(20.0, 0.0, 24.0, 30.0), _rect_poly(20.0, 0.0, 24.0, 30.0), TerrainPiece.Cover.HEAVY, true)
    var barricade := _piece(PackedVector2Array(), PackedVector2Array(), TerrainPiece.Cover.NONE, false, _rect_poly(30.0, 0.0, 31.0, 30.0))
    var split := _piece(PackedVector2Array(), _rect_poly(40.0, 0.0, 42.0, 30.0), TerrainPiece.Cover.NONE, false,
        _rect_poly(40.0, 0.0, 42.0, 10.0))
    var terrain := _terrain([los_only, ruin, barricade, split])
    _check(terrain.is_segment_blocked(Vector2(8.0, 5.0), Vector2(13.0, 5.0)), "LoS blocker blocks sight...")
    _check(not terrain.crosses_impassable(Vector2(8.0, 5.0), Vector2(13.0, 5.0)), "... but not movement without impassable geometry")
    _check(not terrain.crosses_impassable(Vector2(18.0, 5.0), Vector2(26.0, 5.0)),
        "a footprint (even one blocking LoS) without impassable geometry is traversable")
    _check(terrain.crosses_impassable(Vector2(28.0, 5.0), Vector2(33.0, 5.0)), "impassable area without LoS geometry blocks movement")
    _check(not terrain.is_segment_blocked(Vector2(28.0, 5.0), Vector2(33.0, 5.0)), "... but not sight")
    _check(terrain.crosses_impassable(Vector2(38.0, 5.0), Vector2(44.0, 5.0)), "impassable part of a split piece")
    _check(not terrain.crosses_impassable(Vector2(38.0, 20.0), Vector2(44.0, 20.0)),
        "impassable area differs from the LoS polygon: passable where only sight is blocked")
    _check(terrain.is_segment_blocked(Vector2(38.0, 20.0), Vector2(44.0, 20.0)), "... though sight is still blocked there")
    var squad := _squad_at(&"s", P1, [Vector2(6.0, 5.0)])
    squad.begin_turn_movement(10.0)
    _check_eq(MovementRules.validate(squad, Vector2(14.0, 5.0), Phase.MOVEMENT, Vector2(48.0, 32.0), true, terrain),
        MovementRules.Result.OK, "a squad may move through a LoS-only wall")


func test_multiple_orders_pay_the_path_travelled() -> void:
    var terrain := _terrain([_piece(_rect_poly(10.0, 0.0, 14.0, 10.0), PackedVector2Array(), TerrainPiece.Cover.NONE, true)])
    var squad := _squad_at(&"s", P1, [Vector2(8.0, 5.0)])
    var f := _terrain_move_fixture([squad], terrain)
    _check_eq(f.movement.order_move(squad, Vector2(11.0, 5.0)), MovementRules.Result.OK, "2 + 1 doubled = 4")
    _check_cost(squad.movement_used, 4.0, "cost recorded")
    _check_eq(f.movement.order_move(squad, Vector2(8.0, 5.0)), MovementRules.Result.OUT_OF_RANGE,
        "walking back costs 1 doubled + 2 = 4 more, though the turn-start position is 0 away")
    _check_eq(f.movement.order_move(squad, Vector2(11.0, 6.0)), MovementRules.Result.OK, "1 more inside the mud, doubled")
    _check_cost(squad.movement_used, 6.0, "a running total of every leg: 4 + 2")
    _check(squad.movement_complete, "allowance spent")
    _free_fixture(f)


func test_fallback_ignores_difficult_terrain_but_not_impassable() -> void:
    var broken := _squad(&"p1_b", P1, Vector2(10.0, 12.0), 1)
    var enemy := _squad(&"p2_e", P2, Vector2(40.0, 16.0), 1)
    var f := _morale_fixture([broken, enemy], [6, 6])
    f.morale.terrain = _terrain([_piece(_rect_poly(5.0, 0.0, 9.0, 30.0), PackedVector2Array(), TerrainPiece.Cover.NONE, true)])
    broken.morale_status = SquadState.MoraleStatus.BROKEN
    f.activation.activate(broken)
    _check_eq(broken.board_position, Vector2(4.0, 12.0), "full 6 west through difficult terrain, unslowed")
    _free_morale_fixture(f)
    var walled := _squad(&"p1_w", P1, Vector2(10.0, 12.0), 1)
    var other := _squad(&"p2_o", P2, Vector2(40.0, 16.0), 1)
    var g := _morale_fixture([walled, other], [6, 6])
    g.morale.terrain = _terrain([
        _piece(_rect_poly(5.0, 0.0, 9.0, 30.0), PackedVector2Array(), TerrainPiece.Cover.NONE, true),
        _piece(PackedVector2Array(), PackedVector2Array(), TerrainPiece.Cover.NONE, false, _rect_poly(6.0, 0.0, 6.5, 30.0)),
    ])
    walled.morale_status = SquadState.MoraleStatus.BROKEN
    g.activation.activate(walled)
    _check(walled.board_position.distance_to(Vector2(7.0, 12.0)) < 0.001,
        "an impassable wall stops the fall-back with the base in contact: %s" % walled.board_position)
    _check(g.battle.get_squad(&"p1_w") != null, "the squad stays on the battlefield")
    _check(walled.movement_complete, "its movement is complete")
    _free_morale_fixture(g)


func test_fallback_respects_models_and_board_edge() -> void:
    var broken := _squad_at(&"p1_b", P1, [Vector2(8.0, 12.0), Vector2(3.0, 15.0), Vector2(10.0, 12.0)])
    var enemy := _squad_at(&"p2_e", P2, [Vector2(5.0, 12.0)])
    var f := _morale_fixture([broken, enemy], [6, 6])
    broken.morale_status = SquadState.MoraleStatus.BROKEN
    f.activation.activate(broken)
    var leader := broken.get_model(0)
    var ahead := broken.get_model(1)
    var behind := broken.get_model(2)
    _check(f.battle.get_squad(&"p1_b") != null, "an enemy blocks the leader's way off: the squad is not removed")
    _check(leader.position.distance_to(Vector2(6.0, 12.0)) < 0.001, "the leader stops in contact with the enemy: %s" % leader.position)
    _check(ahead.position.distance_to(Vector2(0.5, 15.0)) < 0.001, "a model reaching the edge first stops at it: %s" % ahead.position)
    _check(behind.position.distance_to(Vector2(7.0, 12.0)) < 0.001, "the model behind stops in contact with its leader: %s" % behind.position)
    _check(_no_overlaps([broken, enemy]), "fall-back never overlaps bases")
    _free_morale_fixture(f)
    var runner := _squad_at(&"p1_r", P1, [Vector2(4.0, 12.0), Vector2(1.0, 15.0)])
    var far := _squad_at(&"p2_f", P2, [Vector2(40.0, 16.0)])
    var g := _morale_fixture([runner, far], [6, 6])
    runner.morale_status = SquadState.MoraleStatus.BROKEN
    g.activation.activate(runner)
    _check(g.battle.get_squad(&"p1_r") == null, "a clear path off the edge for the leader removes the whole squad")
    _free_morale_fixture(g)
    var trapped := _squad_at(&"p1_t", P1, [Vector2(10.0, 12.0)])
    var cage := _squad_at(&"p2_c", P2, [Vector2(9.0, 12.0), Vector2(11.0, 12.0), Vector2(10.0, 11.0), Vector2(10.0, 13.0)])
    var h := _morale_fixture([trapped, cage], [6, 6])
    trapped.morale_status = SquadState.MoraleStatus.BROKEN
    h.activation.activate(trapped)
    _check_eq(trapped.board_position, Vector2(10.0, 12.0), "a completely blocked model stays where it is")
    _check(h.battle.get_squad(&"p1_t") != null and trapped.get_model_count() == 1, "with no further penalty")
    _free_morale_fixture(h)


func test_line_of_sight_geometry_rules() -> void:
    var los := LineOfSight.new(_terrain([_piece(PackedVector2Array(), _rect_poly(10.0, 0.0, 14.0, 4.0))]))
    _check(los.has_line_of_sight(Vector2(0.0, 10.0), Vector2(20.0, 10.0)), "clear segment")
    _check(not los.has_line_of_sight(Vector2(0.0, 2.0), Vector2(20.0, 2.0)), "crossing the blocker")
    _check(los.has_line_of_sight(Vector2(12.0, 6.0), Vector2(16.0, 2.0)), "touching only a vertex")
    _check(los.has_line_of_sight(Vector2(8.0, 4.0), Vector2(16.0, 4.0)), "running along an edge")
    _check(los.has_line_of_sight(Vector2(12.0, 2.0), Vector2(20.0, 2.0)), "origin inside sees out")
    _check(los.has_line_of_sight(Vector2(0.0, 2.0), Vector2(12.0, 2.0)), "target inside can be seen")
    _check(los.has_line_of_sight(Vector2(11.0, 1.0), Vector2(13.0, 3.0)), "both inside the same blocker")
    _check(not los.has_line_of_sight(Vector2(0.0, 2.0), Vector2(20.0, 2.0)), "target beyond is hidden")
    var overlapping := LineOfSight.new(_terrain([
        _piece(PackedVector2Array(), _rect_poly(10.0, 0.0, 14.0, 4.0)),
        _piece(PackedVector2Array(), _rect_poly(12.0, 0.0, 16.0, 4.0)),
    ]))
    _check(not overlapping.has_line_of_sight(Vector2(11.0, 2.0), Vector2(20.0, 2.0)),
        "inside one blocker, looking through an overlapping second one")
    _check(overlapping.has_line_of_sight(Vector2(13.0, 2.0), Vector2(20.0, 2.0)), "inside both: sees out")
    var u_shape := PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 6), Vector2(8, 6), Vector2(8, 2),
        Vector2(2, 2), Vector2(2, 6), Vector2(0, 6)])
    var concave := LineOfSight.new(_terrain([_piece(PackedVector2Array(), u_shape)]))
    _check(not concave.has_line_of_sight(Vector2(1.0, 4.0), Vector2(12.0, 4.0)),
        "inside one arm of a U, the other arm still blocks")
    _check(concave.has_line_of_sight(Vector2(1.0, 4.0), Vector2(5.0, 4.0)), "inside one arm, seeing into the gap")


func test_line_of_sight_blocker_boundary_endpoints() -> void:
    var los := LineOfSight.new(_terrain([_piece(PackedVector2Array(), _rect_poly(10.0, 0.0, 11.0, 10.0))]))
    _check(not los.has_line_of_sight(Vector2(9.0, 5.0), Vector2(20.0, 5.0)), "shooter clear of the wall: blocked")
    _check(not los.has_line_of_sight(Vector2(10.0, 5.0), Vector2(20.0, 5.0)), "shooter exactly on the near boundary: blocked")
    _check(not los.has_line_of_sight(Vector2(9.9995, 5.0), Vector2(20.0, 5.0)), "shooter 0.0005 outside the boundary: blocked")
    _check(not los.has_line_of_sight(Vector2(0.0, 5.0), Vector2(11.0, 5.0)), "target exactly on the far boundary: hidden")
    _check(not los.has_line_of_sight(Vector2(0.0, 5.0), Vector2(11.0005, 5.0)), "target hugging the far side: hidden")
    _check(not los.has_line_of_sight(Vector2(10.0, 5.0), Vector2(11.0, 5.0)), "models on opposite faces: hidden")
    _check(los.has_line_of_sight(Vector2(10.5, 5.0), Vector2(20.0, 5.0)), "shooter strictly inside sees out")
    _check(los.has_line_of_sight(Vector2(0.0, 5.0), Vector2(10.5, 5.0)), "target strictly inside can be seen")
    _check(los.has_line_of_sight(Vector2(10.5, 2.0), Vector2(10.5, 8.0)), "both strictly inside the same blocker")
    _check(los.has_line_of_sight(Vector2(10.0, 12.0), Vector2(10.0, 20.0)), "on the boundary, looking away from the wall")
    var nested := LineOfSight.new(_terrain([
        _piece(PackedVector2Array(), _rect_poly(10.0, 0.0, 20.0, 10.0)),
        _piece(PackedVector2Array(), _rect_poly(14.0, 0.0, 15.0, 10.0)),
    ]))
    _check(nested.has_line_of_sight(Vector2(11.0, 5.0), Vector2(13.0, 5.0)), "both inside the same blocker, nothing between")
    _check(not nested.has_line_of_sight(Vector2(11.0, 5.0), Vector2(18.0, 5.0)),
        "both inside the same blocker, a second blocker between them still blocks")
    var walls := LineOfSight.new(_terrain([
        _piece(PackedVector2Array(), _rect_poly(10.0, 0.0, 11.0, 10.0)),
        _piece(PackedVector2Array(), _rect_poly(14.0, 0.0, 15.0, 10.0)),
    ]))
    _check(not walls.has_line_of_sight(Vector2(10.5, 5.0), Vector2(20.0, 5.0)),
        "inside one wall, a separate second wall still blocks")

func test_partially_visible_target_squad() -> void:
    var los := LineOfSight.new(_terrain([_piece(PackedVector2Array(), _rect_poly(14.0, 0.0, 16.0, 6.0))]))
    var firing := _squad_at(&"f", P1, [Vector2(10.0, 5.0), Vector2(10.0, 15.0)])
    var target := _squad_at(&"t", P2, [Vector2(20.0, 5.0), Vector2(20.0, 15.0)])
    _check(ShootingRules.has_visible_target(firing, target, los), "the squad is a valid target")
    var result := ShootingRules.resolve(firing, target, los, ScriptedDice.new([6, 6]))
    _check_eq(result.model_results.map(func(r): return r.eligibility),
        [CombatResult.Eligibility.ELIGIBLE, CombatResult.Eligibility.ELIGIBLE],
        "each firer sees at least one target model (the rear one, across the open)")
    var walled := LineOfSight.new(_terrain([_piece(PackedVector2Array(), _rect_poly(14.0, 0.0, 16.0, 30.0))]))
    _check(not ShootingRules.has_visible_target(firing, target, walled), "fully hidden squad")
    var half := LineOfSight.new(_terrain([_piece(PackedVector2Array(), _rect_poly(12.0, -10.0, 14.0, 4.0))]))
    var shooters := _squad_at(&"s", P1, [Vector2(10.0, 0.0), Vector2(10.0, 20.0)])
    var targets := _squad_at(&"u", P2, [Vector2(16.0, 0.0)])
    var partial := ShootingRules.resolve(shooters, targets, half, ScriptedDice.new([6]))
    _check_eq(partial.model_results.map(func(r): return r.eligibility),
        [CombatResult.Eligibility.NO_LINE_OF_SIGHT, CombatResult.Eligibility.ELIGIBLE],
        "a firer that cannot see adds no attacks; the other still fires")


func test_no_visible_target_refused_without_spending_activation() -> void:
    var firing := _squad_at(&"p1_f", P1, [Vector2(10.0, 5.0)])
    var target := _squad_at(&"p2_t", P2, [Vector2(20.0, 5.0), Vector2(20.0, 7.0)])
    var f := _morale_fixture([firing, target], [])
    var terrain := _terrain([_piece(PackedVector2Array(), _rect_poly(14.0, 0.0, 16.0, 30.0))])
    f.shooting.set_terrain(terrain)
    _advance_to(f, Phase.SHOOTING, 1)
    f.activation.activate(firing)
    var rejected := []
    f.shooting.shot_rejected.connect(func(_f, _t, r): rejected.append(r))
    _check_eq(f.shooting.order_shot(firing, target), ShootingRules.OrderResult.NO_VISIBLE_TARGET, "refused")
    _check_eq(rejected, [ShootingRules.OrderResult.NO_VISIBLE_TARGET], "reason reported")
    _check(f.activation.is_active_squad(firing), "activation not spent")
    f.shooting.set_terrain(_terrain([]))
    f.shooting.dice = ScriptedDice.new([6, 6])
    _check_eq(f.shooting.order_shot(firing, target), ShootingRules.OrderResult.OK, "visible: allowed")
    _free_morale_fixture(f)


func test_visible_but_out_of_range_spends_activation() -> void:
    var firing := _squad_at(&"p1_f", P1, [Vector2(2.0, 5.0)])
    var target := _squad_at(&"p2_t", P2, [Vector2(45.0, 5.0)])
    var f := _morale_fixture([firing, target], [])
    f.shooting.set_terrain(_terrain([_piece(PackedVector2Array(), _rect_poly(20.0, 10.0, 22.0, 30.0))]))
    _advance_to(f, Phase.SHOOTING, 1)
    f.activation.activate(firing)
    f.shooting.dice = ScriptedDice.new([])
    var results := []
    f.shooting.shot_resolved.connect(func(r): results.append(r))
    _check(ShootingRules.has_visible_target(firing, target, f.shooting.line_of_sight), "target visible past the blocker")
    _check_eq(f.shooting.order_shot(firing, target), ShootingRules.OrderResult.OK, "visible: order accepted")
    _check_eq(results[0].model_results[0].eligibility, CombatResult.Eligibility.OUT_OF_RANGE, "43 away, rifle range 30")
    _check_eq(results[0].get_total_attacks(), 0, "zero attacks")
    _check(f.activation.has_activated(firing), "activation spent")
    _check_eq(f.activation.get_active_player(), P2, "control passes")
    _free_morale_fixture(f)


func test_unseen_models_can_take_allocated_wounds() -> void:
    var firing := _squad_at(&"p1_f", P1, [Vector2(10.0, 0.0)])
    var target := _squad_at(&"p2_t", P2, [Vector2(20.0, 0.0), Vector2(20.0, 20.0)])
    var f := _morale_fixture([firing, target], [])
    f.shooting.set_terrain(_terrain([_piece(PackedVector2Array(), _rect_poly(14.0, 5.0, 16.0, 30.0))]))
    _advance_to(f, Phase.SHOOTING, 1)
    f.activation.activate(firing)
    f.shooting.dice = ScriptedDice.new([6, 6])
    f.shooting.order_shot(firing, target)
    _check_eq(f.shooting.get_wounds_left(), 1, "one unsaved wound")
    _check_eq(f.shooting.allocate_wound(1), DamageRules.AllocationResult.OK, "allocated to the hidden rear model")
    _check(target.get_model(1).removed, "the hidden model is the casualty")
    _free_morale_fixture(f)


func test_cover_save_targets() -> void:
    _check_eq(DamageRules.save_target(4, 0, 0), 4, "no cover")
    _check_eq(DamageRules.save_target(4, 0, 1), 3, "light or heavy cover: +1 to the save")
    _check_eq(DamageRules.save_target(4, 1, 1), 4, "AP1 and cover cancel")
    _check_eq(DamageRules.save_target(0, 0, 0), 0, "no armour, no cover: no save")
    _check_eq(DamageRules.save_target(0, 0, 1), 6, "cover gives 6+ to a squad without armour")
    _check_eq(DamageRules.save_target(0, 1, 1), 7, "... but AP1 removes it")
    _check(not DamageRules.can_be_saved(7), "worse than 6+ is impossible")
    _check_eq(DamageRules.save_target(2, 0, 1), 2, "best save capped at 2+")
    _check_eq(DamageRules.save_target(3, 0, 1), 2, "3+ in cover is 2+")
    _check(not DamageRules.is_saved(1, 2), "natural 1 fails even on 2+")


func test_cover_modifiers_in_combat() -> void:
    var terrain := _terrain([
        _piece(_rect_poly(18.0, 0.0, 22.0, 4.0), PackedVector2Array(), TerrainPiece.Cover.LIGHT),
        _piece(_rect_poly(18.0, 10.0, 22.0, 14.0), PackedVector2Array(), TerrainPiece.Cover.HEAVY),
    ])
    var los := LineOfSight.new(terrain)
    var firing := _squad_at(&"f", P1, [Vector2(10.0, 7.0)])
    var open := _squad_at(&"o", P2, [Vector2(20.0, 7.0)])
    var light := _squad_at(&"l", P2, [Vector2(20.0, 2.0)])
    var heavy := _squad_at(&"h", P2, [Vector2(20.0, 12.0)])
    for squad in [open, light, heavy]:
        squad.data.profile.armor_save = 4
    var r := ShootingRules.resolve(firing, open, los, ScriptedDice.new([4]), terrain)
    _check_eq([r.target_cover, r.hit_target, r.get_hits()], [TerrainPiece.Cover.NONE, 4, 1], "open: hits on 4+")
    DamageRules.resolve_wounds_and_saves(r, ScriptedDice.new([6, 4]))
    _check_eq(r.model_results[0].save_target, 4, "open: 4+ save")
    r = ShootingRules.resolve(firing, light, los, ScriptedDice.new([4]), terrain)
    _check_eq([r.target_cover, r.hit_target, r.get_hits()], [TerrainPiece.Cover.LIGHT, 4, 1], "light: no hit penalty")
    DamageRules.resolve_wounds_and_saves(r, ScriptedDice.new([6, 3]))
    _check_eq([r.model_results[0].save_target, r.get_saves()], [3, 1], "light: 3+ save, 3 saves")
    r = ShootingRules.resolve(firing, heavy, los, ScriptedDice.new([4]), terrain)
    _check_eq([r.target_cover, r.hit_target, r.get_hits()], [TerrainPiece.Cover.HEAVY, 5, 0], "heavy: -1 to hit, 4 misses")
    firing.morale_status = SquadState.MoraleStatus.SHAKEN
    r = ShootingRules.resolve(firing, heavy, los, ScriptedDice.new([6]), terrain)
    _check_eq([r.hit_target, r.get_hits()], [6, 1], "Shaken and heavy cover stack: 6+")
    firing.data.profile.quality = 5
    r = ShootingRules.resolve(firing, heavy, los, ScriptedDice.new([6]), terrain)
    _check_eq([r.hit_target, r.get_hits()], [7, 0], "Quality 5 + Shaken + heavy = 7+: cannot hit")
    firing.morale_status = SquadState.MoraleStatus.STEADY
    firing.data.profile.quality = 4
    var brawler := _squad_at(&"b", P1, [Vector2(19.0, 12.0)])
    var melee := _melee_strike(brawler, heavy, ScriptedDice.new([4]))
    _check_eq([melee.target_cover, melee.hit_target, melee.get_hits()], [TerrainPiece.Cover.NONE, 4, 1],
        "cover does not count in close combat: 4 hits a squad in ruins")
    DamageRules.resolve_wounds_and_saves(melee, ScriptedDice.new([6, 4]))
    _check_eq(melee.model_results[0].save_target, 4, "nor does it help the save")
    _check_eq(CombatModifiers.hit_target(firing, TerrainPiece.Cover.HEAVY, null), 5, "shared hit modifier")


func test_saves_before_allocation_in_cover() -> void:
    var firing := _squad_at(&"p1_f", P1, [Vector2(10.0, 5.0)])
    firing.data.models[0].weapon.attacks = 3
    var target := _squad_at(&"p2_t", P2, [Vector2(20.0, 5.0), Vector2(20.0, 6.0), Vector2(20.0, 7.0)])
    target.data.profile.armor_save = 5
    var f := _morale_fixture([firing, target], [])
    f.shooting.set_terrain(_terrain([_piece(_rect_poly(18.0, 0.0, 22.0, 10.0), PackedVector2Array(), TerrainPiece.Cover.LIGHT)]))
    _advance_to(f, Phase.SHOOTING, 1)
    f.activation.activate(firing)
    # Three hits, three wounds; saves at 4+ (5+ with light cover): 4 saves, 3 and 1 fail.
    f.shooting.dice = ScriptedDice.new([6, 6, 6, 6, 6, 6, 4, 3, 1])
    var prompts := []
    f.shooting.allocation_required.connect(func(r, left): prompts.append([r.get_wounds(), r.get_saves(), left]))
    f.shooting.order_shot(firing, target)
    _check_eq(prompts, [[3, 1, 2]], "saves rolled before allocation; only 2 unsaved wounds to allocate")
    _free_morale_fixture(f)


func test_terrain_in_main_scene() -> void:
    var main: Node = await _load_main()
    var layer: TerrainLayer = main.get_node("GameBoard/TerrainLayer")
    var terrain: TerrainMap = main.terrain
    _check(layer != null and layer.get_index() < main.get_node("GameBoard/MovementOverlay").get_index(),
        "terrain layer drawn beneath the overlay and tokens")
    var placed := terrain.get_placed()
    _check(terrain.is_valid(), "the default terrain has no overlapping footprints: %s" % terrain.errors)
    _check_eq(placed.size(), 5, "five placed pieces")
    var kinds := {}
    for p in placed:
        var piece: TerrainPiece = p.piece
        if piece.cover == TerrainPiece.Cover.LIGHT and not piece.footprint.is_empty():
            kinds["light"] = true
        if piece.cover == TerrainPiece.Cover.HEAVY and not piece.footprint.is_empty():
            kinds["heavy"] = true
        if piece.difficult and not piece.footprint.is_empty():
            kinds["difficult"] = true
        if piece.footprint.is_empty() and not piece.los_blocker.is_empty():
            kinds["blocker_only"] = true
        if not piece.footprint.is_empty() and not piece.los_blocker.is_empty():
            kinds["footprint_and_blocker"] = true
    _check_eq(kinds.size(), 5, "light, heavy, difficult, blocker-only, and footprint-plus-blocker terrain present")
    var walls := placed.filter(func(p): return p.piece.terrain_name == "Wall")
    _check(walls.size() == 1 and walls[0].impassable_area == walls[0].los_blocker,
        "the Wall's impassable area matches its LoS geometry")
    _check_eq(placed.filter(func(p): return not p.impassable_area.is_empty()).size(), 1, "only the Wall is impassable")
    for squad in main.battle.get_squads():
        for model in squad.get_living_models():
            _check_eq(terrain.pieces_at(squad.get_model_position(model)), [], "%s starts clear of terrain" % squad.squad_id)
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    _check(main.shooting.line_of_sight.has_line_of_sight(line.board_position, raider.board_position),
        "the starting squads can see each other")
    var info: SquadInfoPanel = main.hud.squad_info_panel
    _click(main.get_node("GameBoard/Squads").get_token(&"p1_line_squad").global_position)
    _check_eq(info.cover_label.text, "Cover: None, Sv 4+", "info panel shows cover and armour")
    line.board_position = Vector2(12.0, 6.0)
    _check_eq(info.cover_label.text, "Cover: Light, Sv 4+", "updates when the squad stands in the scrubland")
    main.queue_free()
    await process_frame


func test_shooting_mixed_terrain_in_main_scene() -> void:
    var main: Node = await _load_main()
    var layer: SquadLayer = main.get_node("GameBoard/Squads")
    var activation: ActivationController = main.get_node("ActivationController")
    var allocation: AllocationPanel = main.hud.allocation_panel
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    # Raider Boss and one Raider in the crater (heavy), the other Raider outside.
    raider.board_position = Vector2(10.5, 26.5)
    _check_eq(TerrainRules.cover_counts(raider, main.terrain), [1, 0, 2], "2 heavy, 1 none")
    _complete_phase(activation, main.battle, main.turn_manager)
    # Hits on 5+ (Q4 + heavy): Sergeant 5; Troopers 4, 6; Gunner 6, 6, 1.
    # Wounds: Sergeant (S3 vs T3, 4+) 4; Trooper 3; Gunner (S5, 3+) 3, 2.
    # Saves: armour 5+ with cover 4+: Sergeant 5 saves; Gunner (AP1, 5+) 2 fails.
    main.shooting.dice = ScriptedDice.new([5, 4, 6, 6, 6, 1, 4, 5, 3, 3, 2, 2])
    _click(layer.get_token(&"p1_line_squad").global_position)
    main.hud.activation_panel.action_button.pressed.emit()
    _right_click(layer.get_token(&"p2_raider_squad").global_position)
    _check(_latest(main).contains("Target: Heavy cover, armour 5+; hits on 5+"), "cover and armour reported")
    _check(_latest(main).contains("Attacks 6: 4 hit, 2 miss"), "heavy cover hit penalty")
    _check(_latest(main).contains("Wounds 2: 1 saved, 1 unsaved"), "saves include the cover bonus")
    _check_eq(_sidebar_headers(_dice(main)).slice(1), ["2 of 4, on 4+/3+", "1 of 2, on 4+/5+"],
        "wound targets by Strength; save 4+ in cover, 5+ against the Gunner's AP1")
    _check_eq(main.hud.action_prompt.heading, "Player 2: allocate 1 wound", "only unsaved wounds allocated")
    allocation.get_button(2).pressed.emit()
    _check(raider.get_model(2).removed, "defender chose the Raider outside cover")
    _check_eq(TerrainRules.squad_cover(raider, main.terrain), TerrainPiece.Cover.HEAVY, "cover recalculated: 2 heavy")
    main.queue_free()
    await process_frame


func test_assault_against_squad_in_cover() -> void:
    var attacker := _squad_at(&"p1_a", P1, [Vector2(8.0, 5.0), Vector2(8.0, 6.0)])
    var target := _squad_at(&"p2_t", P2, [Vector2(9.0, 5.0), Vector2(9.0, 6.0)])
    target.data.profile.armor_save = 5
    target.data.profile.leadership = 12  # holds, rather than falling back off the board
    # Hits on 4+, although the target stands in heavy cover: 4, 3. Wound (S3 vs
    # T0, 2+): 6. Save 5+: 4 fails. The defenders strike back: 1, 1 miss.
    var strike_rolls: Array[int] = [4, 3, 6, 4, 1, 1]
    var f := _engagement_fixture([attacker, target], strike_rolls)
    var ruins := _terrain([_piece(_rect_poly(8.6, 0.0, 14.0, 10.0), PackedVector2Array(), TerrainPiece.Cover.HEAVY)])
    _check_eq(TerrainRules.squad_cover(target, ruins), TerrainPiece.Cover.HEAVY, "the target stands in heavy cover")
    _finish_charge_phase(f)
    var pending: CombatResult = f.allocator.get_pending_result()
    _check_eq([pending.target_cover, pending.hit_target, pending.get_hits()], [TerrainPiece.Cover.NONE, 4, 1],
        "which does not count in close combat")
    _check_eq(pending.model_results[0].save_target, 5, "nor for the save")
    f.allocator.allocate_wound(1)
    _check_eq(f.log.resolved.size(), 1, "the engagement completes after allocation")
    _check(not target.lost_models_since_morale, "melee casualties leave the ordinary Morale loss flag unset")
    _free_engagement_fixture(f)


func test_unit_profile_resource() -> void:
    var profile := UnitProfile.new()
    # Temporary test fixture values, not game balance data.
    profile.movement = 6.5
    profile.quality = 4
    profile.toughness = 3
    profile.wounds = 2
    profile.leadership = 7
    profile.armor_save = 4
    _check(profile is Resource, "UnitProfile is a Resource")
    _check_eq(profile.movement, 6.5, "movement")
    _check_eq(profile.quality, 4, "quality")
    _check_eq(profile.toughness, 3, "toughness")
    _check_eq(profile.wounds, 2, "wounds")
    _check_eq(profile.leadership, 7, "leadership")
    _check_eq(profile.armor_save, 4, "armor_save")
    _check_exported(profile, {
        "movement": TYPE_FLOAT, "quality": TYPE_INT, "toughness": TYPE_INT,
        "wounds": TYPE_INT, "leadership": TYPE_INT, "armor_save": TYPE_INT,
    })


func test_weapon_profile_resource() -> void:
    var weapon := WeaponProfile.new()
    # Temporary test fixture values, not game balance data.
    weapon.weapon_name = "Test Gun"
    weapon.range = 15.5
    weapon.attacks = 2
    weapon.strength = 5
    weapon.armor_piercing = 1
    _check(weapon is Resource, "WeaponProfile is a Resource")
    _check_eq(weapon.weapon_name, "Test Gun", "name")
    _check_eq(weapon.range, 15.5, "range")
    _check_eq(weapon.attacks, 2, "attacks")
    _check_eq(weapon.strength, 5, "strength")
    _check_eq(weapon.armor_piercing, 1, "armor_piercing")
    _check_eq([weapon.damage, weapon.rolls_damage], [1, false], "Damage 1, not rolled, unless it says otherwise")
    _check_exported(weapon, {"weapon_name": TYPE_STRING, "range": TYPE_FLOAT, "attacks": TYPE_INT,
        "strength": TYPE_INT, "armor_piercing": TYPE_INT, "damage": TYPE_INT, "rolls_damage": TYPE_BOOL, "is_heavy": TYPE_BOOL,
        "is_rending": TYPE_BOOL, "is_mark": TYPE_BOOL})


func _check_exported(object: Object, expected: Dictionary) -> void:
    var found := {}
    for prop in object.get_property_list():
        if prop["usage"] & PROPERTY_USAGE_EDITOR and prop["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE:
            found[prop["name"]] = prop["type"]
    _check_eq(found, expected, "exported properties of %s" % object.get_script().get_global_name())


func test_main_scene_wiring() -> void:
    var main: Node = _legacy_main()
    root.add_child(main)
    await process_frame
    _check(main.get_node_or_null("GameBoard") is GameBoard, "Main has GameBoard")
    _check(main.get_node_or_null("TurnManager") is TurnManager, "Main has TurnManager")
    _check(main.get_node_or_null("HUD") is HUD, "Main has HUD")
    var banner: PhaseBanner = main.hud.phase_banner
    var said := func() -> Array: return [banner.round_label.text, banner.current_phase, banner.first_label.text]
    _check_eq(said.call(), ["Round 1 of 5", Phase.MOVEMENT, "Player 1 acts first"], "banner text")
    var tm := main.get_node("TurnManager") as TurnManager
    var activation := main.get_node("ActivationController") as ActivationController
    for i in 3:
        _complete_phase(activation, main.battle, tm)
    _check_eq(said.call(), ["Round 2 of 5", Phase.MOVEMENT, "Player 1 acts first"],
        "banner text after a full turn: Movement, Shooting and Charge (each squad holds); Assault and Consolidation are procedures")
    main.queue_free()
    await process_frame


# --- Task 2.2: model bases and placement ---

func test_model_base_contact_and_overlap() -> void:
    var line: SquadData = load("res://data/squads/p1_line_squad.tres")
    _check_eq(line.models[0].base_radius, 0.5, "models default to a 0.5 base radius")
    var squad := _squad_at(&"s", P1, [Vector2(10.0, 10.0)])
    _check_eq(squad.get_leader().get_base_radius(), 0.5, "ModelState reads its base radius")
    var touching_rejected := 0
    var overlap_missed := 0
    for i in 24:
        var direction := Vector2.RIGHT.rotated(deg_to_rad(15.0 * i + 0.37))
        var a := Vector2(20.3, 15.7)
        if ModelPlacement.bases_overlap(a, 0.5, a + direction * 1.0, 0.5):
            touching_rejected += 1
        if not ModelPlacement.bases_overlap(a, 0.5, a + direction * 0.99, 0.5):
            overlap_missed += 1
    _check_eq(touching_rejected, 0, "bases exactly in contact never overlap, at any angle")
    _check_eq(overlap_missed, 0, "bases 0.01 inside contact always overlap")
    _check(not ModelPlacement.bases_overlap(Vector2.ZERO, 0.5, Vector2(1.25, 0.0), 0.75), "different radii in contact")
    _check(ModelPlacement.bases_overlap(Vector2.ZERO, 0.5, Vector2(1.2, 0.0), 0.75), "different radii overlapping")
    _check(ModelPlacement.path_hits_base(Vector2(0.0, 0.0), Vector2(10.0, 0.0), 0.5, Vector2(5.0, 0.5), 0.5),
        "a path through another base is blocked")
    _check(not ModelPlacement.path_hits_base(Vector2(0.0, 0.0), Vector2(10.0, 0.0), 0.5, Vector2(5.0, 1.0), 0.5),
        "a path grazing another base in contact is clear")
    _check(not ModelPlacement.path_hits_base(Vector2(0.0, 0.0), Vector2(3.9, 0.0), 0.5, Vector2(5.0, 0.0), 0.5),
        "a path stopping short of another base is clear")


func test_model_base_on_board() -> void:
    var board := Vector2(48.0, 32.0)
    _check(ModelPlacement.base_on_board(Vector2(0.5, 0.5), 0.5, board), "base touching two edges is on the board")
    _check(ModelPlacement.base_on_board(Vector2(47.5, 31.5), 0.5, board), "far corner, touching")
    _check(not ModelPlacement.base_on_board(Vector2(0.4, 10.0), 0.5, board), "base hanging over the left edge")
    _check(not ModelPlacement.base_on_board(Vector2(10.0, 31.6), 0.5, board), "base hanging over the bottom edge")


func test_model_base_against_impassable_terrain() -> void:
    var wall := _rect_poly(10.0, 0.0, 10.6, 20.0)
    var terrain := _terrain([_piece(PackedVector2Array(), PackedVector2Array(), TerrainPiece.Cover.NONE, false, wall)])
    _check(not terrain.base_crosses_impassable(Vector2(9.5, 5.0), Vector2(9.5, 5.0), 0.5), "base touching the wall is legal")
    _check(terrain.base_crosses_impassable(Vector2(9.6, 5.0), Vector2(9.6, 5.0), 0.5), "base overlapping the wall is not")
    _check(terrain.base_crosses_impassable(Vector2(10.3, 5.0), Vector2(10.3, 5.0), 0.5), "base centred in the wall is not")
    _check(terrain.base_crosses_impassable(Vector2(5.0, 5.0), Vector2(15.0, 5.0), 0.5), "a path cannot tunnel through a thin wall")
    _check(not terrain.base_crosses_impassable(Vector2(5.0, 5.0), Vector2(9.5, 5.0), 0.5), "a path ending in contact is legal")
    _check(not terrain.base_crosses_impassable(Vector2(5.0, 20.5), Vector2(15.0, 20.5), 0.5), "a path sliding past the wall's end in contact")
    _check(terrain.base_crosses_impassable(Vector2(5.0, 20.4), Vector2(15.0, 20.4), 0.5),
        "a path clipping the wall's end with the base (centre clear) is blocked")
    _check(not terrain.crosses_impassable(Vector2(5.0, 20.4), Vector2(15.0, 20.4)), "... although the centre path alone is clear")
    var rotated := TerrainMap.new()
    rotated.add(_piece(PackedVector2Array(), PackedVector2Array(), TerrainPiece.Cover.NONE, false, _rect_poly(-3.0, -0.3, 3.0, 0.3)),
        Vector2(24.0, 16.0), deg_to_rad(30.0))
    var normal := Vector2(0.0, 1.0).rotated(deg_to_rad(30.0))
    _check(not rotated.base_crosses_impassable(Vector2(24.0, 16.0) + normal * 0.8, Vector2(24.0, 16.0) + normal * 0.8, 0.5),
        "rotated wall: base in contact with its face")
    _check(rotated.base_crosses_impassable(Vector2(24.0, 16.0) + normal * 0.79, Vector2(24.0, 16.0) + normal * 0.79, 0.5),
        "rotated wall: base 0.01 into its face")


func test_layout_validation() -> void:
    var board := Vector2(48.0, 32.0)
    var friendly := _squad_at(&"a", P1, [Vector2(10.0, 10.0), Vector2(11.0, 10.0)])
    _check(ModelPlacement.layout_errors([friendly], board).is_empty(), "friendly models in contact are legal")
    var cramped := _squad_at(&"b", P1, [Vector2(10.0, 10.0), Vector2(10.9, 10.0)])
    var errors := ModelPlacement.layout_errors([cramped], board)
    _check_eq(errors.size(), 1, "two overlapping friendly models: one error")
    _check(errors[0].contains("b M0 (#0)") and errors[0].contains("b M1 (#1)"), "the error names both models: %s" % errors[0])
    var mine := _squad_at(&"p1", P1, [Vector2(20.0, 10.0)])
    var theirs := _squad_at(&"p2", P2, [Vector2(20.5, 10.0)])
    _check_eq(ModelPlacement.find_overlaps([mine, theirs]).size(), 1, "opposing models overlapping are found")
    theirs.board_position = Vector2(21.0, 10.0)
    _check(ModelPlacement.find_overlaps([mine, theirs]).is_empty(), "opposing models in contact are legal")
    var edge := _squad_at(&"e", P1, [Vector2(0.3, 10.0)])
    _check_eq(ModelPlacement.layout_errors([edge], board).size(), 1, "a base off the board edge is an error")
    var terrain := _terrain([_piece(PackedVector2Array(), PackedVector2Array(), TerrainPiece.Cover.NONE, false, _rect_poly(30.0, 0.0, 31.0, 20.0))])
    var stuck := _squad_at(&"t", P1, [Vector2(30.2, 10.0)])
    _check_eq(ModelPlacement.layout_errors([stuck], board, terrain).size(), 1, "a base on impassable terrain is an error")
    var casualty := _squad_at(&"c", P1, [Vector2(10.0, 10.0), Vector2(10.5, 10.0)])
    casualty.take_wound(1)
    _check(ModelPlacement.layout_errors([casualty], board).is_empty(), "a removed model occupies no space")


func test_invalid_starting_layout_rejected_in_main() -> void:
    var main: Node = _legacy_main()
    var setups: Array[SquadSetup] = []
    for position in [Vector2(12.0, 16.0), Vector2(12.5, 16.0)]:
        var setup := SquadSetup.new()
        setup.squad = load("res://data/squads/p1_line_squad.tres") if setups.is_empty() else load("res://data/squads/p2_raider_squad.tres")
        setup.start_position = position
        setups.append(setup)
    main.scenario.squad_setups = setups
    print("        (the next 2 errors are expected)")
    root.add_child(main)
    await process_frame
    _check(not main.layout_errors.is_empty(), "the overlapping layout is reported: %s" % [main.layout_errors])
    _check(main.battle.get_squads().is_empty(), "no squad is placed from an invalid layout")
    _check_eq(main.turn_manager.turn_number, 0, "the game does not start")
    _check(_notice(main).begins_with("Invalid starting layout"), "the HUD says why")
    main.queue_free()
    await process_frame


func test_default_starting_layout_is_valid() -> void:
    var main: Node = await _load_main()
    _check(main.layout_errors.is_empty(), "the main scene's squads are legally placed: %s" % [main.layout_errors])
    _check_eq(main.battle.get_squads().size(), 2, "both squads placed")
    _check(ModelPlacement.find_overlaps(main.battle.get_squads()).is_empty(), "no overlapping bases")
    main.queue_free()
    await process_frame


# --- Task 2.2: leader-directed movement and collision ---

## Squad `squad_id` of `player` with one model per point (first is the
## leader); each model's formation slot is its offset from the leader.
func _formation(squad_id: StringName, player: int, points: Array) -> SquadState:
    return _squad_at(squad_id, player, points)


func _no_overlaps(squads: Array) -> bool:
    var typed: Array[SquadState] = []
    typed.assign(squads)
    return ModelPlacement.find_overlaps(typed).is_empty()


## Orders `state` to `destination`; a move refused only for ending near an
## enemy is applied as planned all the same (_contact_move). For tests of how
## SquadMover resolves moves among enemy models. Returns order_move's result.
func _move_or_contact(f: Dictionary, state: SquadState, destination: Vector2) -> MovementRules.Result:
    var result: MovementRules.Result = f.movement.order_move(state, destination)
    if result == MovementRules.Result.TOO_CLOSE_TO_ENEMY:
        _contact_move(f, state, destination)
    return result


## For tests of how models stop against enemy models (SquadMover). No ordinary
## move may end within MovementRules.ENEMY_GAP of an enemy, so such contact
## only comes from charges and consolidation. Checks that order_move refuses
## the move to `destination` for that reason alone (TOO_CLOSE_TO_ENEMY is only
## given once every other check has passed), then applies the very plan
## order_move would otherwise have applied, as it would have. Returns the plan.
func _contact_move(f: Dictionary, state: SquadState, destination: Vector2) -> SquadMover.Plan:
    _check_eq(f.movement.order_move(state, destination), MovementRules.Result.TOO_CLOSE_TO_ENEMY,
        "the order to %s is refused only for ending near an enemy" % destination)
    var plan := SquadMover.plan_move(state, destination, f.battle.get_squads(), f.movement.terrain, f.movement.board_size)
    var leader := state.get_leader()
    state.apply_model_moves(plan.moves,
        state.movement_allowance - leader.movement_used - plan.cost_of(leader) <= MovementRules.EPSILON)
    return plan


func test_friendly_models_cannot_overlap() -> void:
    var mover := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(10.0, 12.0)])
    var friend := _formation(&"p1_b", P1, [Vector2(14.0, 12.0)])
    var f := _terrain_move_fixture([mover, friend])
    _check_eq(f.movement.order_move(mover, Vector2(14.0, 12.0)), MovementRules.Result.ENDS_ON_FRIEND,
        "a leader cannot be ordered onto a friendly model of another squad")
    _check_eq(f.movement.order_move(mover, Vector2(14.0, 10.0)), MovementRules.Result.OK,
        "the leader's own path is clear")
    var follower := mover.get_model(1)
    _check(follower.position.distance_to(Vector2(13.0, 12.0)) < 0.001,
        "the follower's slot is occupied by a friend: it stops in base contact: %s" % follower.position)
    _check(_no_overlaps([mover, friend]), "no bases overlap")
    _check_eq(friend.board_position, Vector2(14.0, 12.0), "the friendly model is not pushed")
    _check(CohesionRules.is_coherent(mover), "the squad ends in cohesion")
    _check(mover.get_leader().position.x < 14.0, "so the leader stops short of its destination: %s" % mover.get_leader().position)
    _check_eq(f.movement.last_plan.fell_short, [mover.get_leader(), follower], "both are reported short")
    _free_fixture(f)


func test_opposing_models_cannot_overlap() -> void:
    var mover := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(10.0, 12.0)])
    var enemy := _formation(&"p2_e", P2, [Vector2(14.0, 12.0), Vector2(18.0, 12.0)])
    var f := _terrain_move_fixture([mover, enemy])
    _check_eq(f.movement.order_move(mover, Vector2(14.3, 12.4)), MovementRules.Result.BLOCKED_BY_MODEL,
        "a leader cannot be ordered onto an enemy model")
    _check_eq(mover.board_position, Vector2(10.0, 10.0), "a refused order moves nothing")
    _contact_move(f, mover, Vector2(14.0, 10.0))  # the leader's path is clear
    _check(mover.get_model(1).position.distance_to(Vector2(13.0, 12.0)) < 0.001, "the follower stops in contact with the enemy")
    _check(_no_overlaps([mover, enemy]), "no bases overlap")
    _free_fixture(f)


func test_models_moving_toward_one_another_stop_in_contact() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var b := _formation(&"p2_b", P2, [Vector2(16.0, 10.0)])
    var f := _terrain_move_fixture([a, b])
    _check_eq(f.movement.order_move(a, Vector2(15.01, 10.0)), MovementRules.Result.BLOCKED_BY_MODEL, "0.01 into the enemy: refused")
    _check_eq(f.movement.order_move(a, Vector2(13.0, 10.0)), MovementRules.Result.OK, "first leg toward the enemy")
    _contact_move(f, b, Vector2(14.0, 10.0))  # the enemy closes to exact contact
    _check(is_equal_approx(a.board_position.distance_to(b.board_position), 1.0), "centres exactly one base apart")
    _check(_no_overlaps([a, b]), "contact is not overlap")
    _check_eq(f.movement.order_move(a, Vector2(13.5, 10.0)), MovementRules.Result.BLOCKED_BY_MODEL,
        "pushing further into a model in contact is refused")
    _check_eq(f.movement.order_move(a, Vector2(13.0, 12.0)), MovementRules.Result.OK, "moving away from contact is free")
    _free_fixture(f)


func test_edge_to_edge_contact_at_any_angle() -> void:
    var refused := 0
    var accepted_overlap := 0
    for i in 16:
        var direction := Vector2.RIGHT.rotated(deg_to_rad(22.5 * i + 0.37))
        var a := _formation(&"p1_a", P1, [Vector2(20.0, 16.0) - direction * 3.0])
        var b := _formation(&"p2_b", P2, [Vector2(20.0, 16.0)])
        var f := _terrain_move_fixture([a, b])
        # Exact contact is not an overlap: only the enemy-gap rule refuses it.
        if f.movement.order_move(a, Vector2(20.0, 16.0) - direction * 1.0) != MovementRules.Result.TOO_CLOSE_TO_ENEMY:
            refused += 1
        if f.movement.order_move(a, Vector2(20.0, 16.0) - direction * 0.99) != MovementRules.Result.BLOCKED_BY_MODEL:
            accepted_overlap += 1
        _free_fixture(f)
    _check_eq(refused, 0, "exact base contact is never taken for an overlap, from every direction")
    _check_eq(accepted_overlap, 0, "moving 0.01 past contact is refused as an overlap from every direction")


func test_models_cannot_pass_through_models() -> void:
    var mover := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(10.0, 13.0)])
    var line := []
    for y in [9.0, 10.0, 11.0, 12.0, 13.0, 14.0]:
        line.append(Vector2(14.0, y))
    var enemy := _formation(&"p2_e", P2, line)
    var f := _terrain_move_fixture([mover, enemy])
    _check_eq(f.movement.order_move(mover, Vector2(16.0, 10.0)), MovementRules.Result.BLOCKED_BY_MODEL,
        "the leader cannot pass through an enemy to a clear point beyond it")
    var plan := _contact_move(f, mover, Vector2(13.5, 7.5))  # the leader goes around the end
    var follower := mover.get_model(1)
    _check(follower.position.x < 14.0 - 0.5, "the follower, whose slot lies inside the enemy line, stays on the near side: %s" % follower.position)
    _check(not plan.reached[1], "and is reported short")
    _check(_no_overlaps([mover, enemy]), "no bases overlap")
    _free_fixture(f)


func test_movement_around_an_occupied_position() -> void:
    var mover := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var enemy := _formation(&"p2_e", P2, [Vector2(13.0, 10.0)])
    var f := _terrain_move_fixture([mover, enemy], null, 7.0)
    _check_eq(f.movement.order_move(mover, Vector2(16.0, 10.0)), MovementRules.Result.BLOCKED_BY_MODEL, "straight through is refused")
    _check_eq(f.movement.order_move(mover, Vector2(13.0, 11.0)), MovementRules.Result.BLOCKED_BY_MODEL,
        "a leg ending in contact but clipping the base on the way is refused")
    _contact_move(f, mover, Vector2(13.0, 11.2))  # first leg: alongside
    _check_eq(f.movement.order_move(mover, Vector2(16.0, 10.0)), MovementRules.Result.OK,
        "second leg: past it (starting near the enemy does not stop a move that ends clear)")
    _check(absf(mover.movement_used - sqrt(10.44) * 2.0) < 0.001, "the detour costs both legs: %.3f" % mover.movement_used)
    _check(_no_overlaps([mover, enemy]), "no bases overlap")
    var squad := _formation(&"p1_s", P1, [Vector2(10.0, 20.0), Vector2(10.0, 22.0)])
    var post := _formation(&"p2_p", P2, [Vector2(13.0, 22.6)])
    var g := _terrain_move_fixture([squad, post], null, 7.0)
    _check_eq(g.movement.order_move(squad, Vector2(16.0, 20.0)), MovementRules.Result.OK, "the leader passes above the post")
    _check(squad.get_model(1).position.distance_to(Vector2(16.0, 22.0)) < 0.001,
        "the follower, blocked off-centre, slides around the post and reaches its slot: %s" % squad.get_model(1).position)
    _check(_no_overlaps([squad, post]), "no bases overlap")
    _free_fixture(f)
    _free_fixture(g)


func test_own_models_never_overlap_mid_move() -> void:
    var squad := _formation(&"p1_column", P1, [Vector2(10.0, 10.0), Vector2(11.0, 10.0), Vector2(12.0, 10.0), Vector2(10.0, 11.0)])
    var enemy := _formation(&"p2_e", P2, [Vector2(30.0, 30.0)])
    var worst := [INF]
    var observer := func(positions: Dictionary) -> void:
        var ids := positions.keys()
        for i in ids.size():
            for j in range(i + 1, ids.size()):
                worst[0] = minf(worst[0], positions[ids[i]].distance_to(positions[ids[j]]))
    for destination in [Vector2(16.0, 10.0), Vector2(6.0, 10.0), Vector2(10.0, 15.0), Vector2(13.0, 6.0)]:
        squad.board_position = Vector2(10.0, 10.0)
        squad.begin_turn_movement(6.0)
        SquadMover.plan_move(squad, destination, [squad, enemy], null, Vector2(48.0, 32.0), observer)
    _check(worst[0] >= 1.0 - ModelPlacement.CONTACT_TOLERANCE,
        "models in contact moving forward, backward and sideways never overlap at any intermediate step: closest %.6f" % worst[0])
    squad.board_position = Vector2(10.0, 10.0)
    squad.begin_turn_movement(6.0)
    var first := SquadMover.plan_move(squad, Vector2(6.0, 10.0), [squad, enemy], null, Vector2(48.0, 32.0))
    var second := SquadMover.plan_move(squad, Vector2(6.0, 10.0), [squad, enemy], null, Vector2(48.0, 32.0))
    _check_eq(first.moves, second.moves, "resolution is deterministic")


func test_casualty_frees_occupied_space() -> void:
    var mover := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var enemy := _formation(&"p2_e", P2, [Vector2(14.0, 10.0), Vector2(20.0, 10.0)])
    var f := _terrain_move_fixture([mover, enemy])
    _check_eq(f.movement.order_move(mover, Vector2(14.0, 10.0)), MovementRules.Result.BLOCKED_BY_MODEL, "occupied")
    enemy.take_wound(0)
    _check_eq(f.movement.order_move(mover, Vector2(14.0, 10.0)), MovementRules.Result.OK, "the casualty's space is free at once")
    _check_eq(enemy.get_living_models().size(), 1, "the rest of the enemy squad stays")
    _check(_no_overlaps([mover, enemy]), "no overlaps")
    _free_fixture(f)


func test_leader_succession_with_individual_positions() -> void:
    var squad := _formation(&"p1_s", P1, [Vector2(10.0, 10.0), Vector2(12.0, 10.0), Vector2(10.0, 12.0)])
    var f := _terrain_move_fixture([squad])
    _check_eq(f.movement.order_move(squad, Vector2(13.0, 10.0)), MovementRules.Result.OK, "move 3")
    var before := squad.get_living_models().map(func(m): return [m.position, m.turn_start_position, m.movement_used])
    squad.take_wound(0)
    var after := squad.get_living_models().map(func(m): return [m.position, m.turn_start_position, m.movement_used])
    _check_eq(after, before.slice(1), "survivors keep position, turn start and movement used exactly")
    _check_eq(squad.board_position, squad.get_model(1).position, "the anchor is the new leader")
    _check(_no_overlaps([squad]), "succession creates no overlap")
    _check_eq(f.movement.order_move(squad, Vector2(17.0, 10.0)), MovementRules.Result.OK, "the new leader leads")
    _check(squad.get_model(2).position.distance_to(Vector2(15.0, 12.0)) < 0.001,
        "the follower's slot is rebased on the new leader's slot (-2, +2): %s" % squad.get_model(2).position)
    _free_fixture(f)


func test_follower_cannot_reach_its_slot() -> void:
    var squad := _formation(&"p1_s", P1, [Vector2(10.0, 10.0), Vector2(10.0, 12.0)])
    var f := _terrain_move_fixture([squad])
    squad.get_model(1).position = Vector2(4.0, 12.0)  # straggling 6 behind its slot
    _check_eq(f.movement.order_move(squad, Vector2(14.0, 10.0)), MovementRules.Result.OK, "the leader moves 4")
    var straggler := squad.get_model(1)
    _check(straggler.position.distance_to(Vector2(10.0, 12.0)) < 0.001,
        "the straggler spends its full 6 and stops short of its slot at (14, 12): %s" % straggler.position)
    _check_cost(straggler.movement_used, 6.0, "never more than its allowance")
    _check(_no_overlaps([squad]), "it stops at a legal position")
    var boxed := _formation(&"p1_b", P1, [Vector2(30.0, 10.0), Vector2(30.0, 20.0)])
    var walls := [_formation(&"p2_w", P2, [Vector2(29.0, 20.0), Vector2(31.0, 20.0), Vector2(30.0, 19.0), Vector2(30.0, 21.0)])]
    var g := _terrain_move_fixture([boxed, walls[0]])
    _contact_move(g, boxed, Vector2(34.0, 10.0))  # the leader moves
    _check_eq(boxed.get_model(1).position, Vector2(30.0, 20.0), "a follower boxed in on all sides does not move")
    _check(_no_overlaps([boxed, walls[0]]), "no overlaps")
    _free_fixture(f)
    _free_fixture(g)


# --- Movement: ending clear of the enemy ---

## A one-model squad at (10, 10) and an enemy at (20, 10), both with bases of
## radius 0.5: a leader sent to (20 - 1 - gap, 10) ends `gap` from the enemy.
func _gap_order(gap: float) -> MovementRules.Result:
    var mover := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var enemy := _formation(&"p2_e", P2, [Vector2(20.0, 10.0)])
    var f := _terrain_move_fixture([mover, enemy], null, 12.0)
    var result: MovementRules.Result = f.movement.order_move(mover, Vector2(19.0 - gap, 10.0))
    if result != MovementRules.Result.OK:
        _check_eq(mover.board_position, Vector2(10.0, 10.0), "a refused move (gap %s) moves nothing" % gap)
    _free_fixture(f)
    return result


func test_move_must_end_more_than_1_from_the_enemy() -> void:
    _check_eq(MovementRules.ENEMY_GAP, 1.0, "the gap is 1, edge to edge")
    _check_eq(_gap_order(0.5), MovementRules.Result.TOO_CLOSE_TO_ENEMY, "ending 0.5 away is refused")
    _check_eq(_gap_order(0.99), MovementRules.Result.TOO_CLOSE_TO_ENEMY, "ending 0.99 away is refused")
    _check_eq(_gap_order(1.0), MovementRules.Result.TOO_CLOSE_TO_ENEMY, "ending exactly 1 away is refused: it must be more")
    _check_eq(_gap_order(1.0005), MovementRules.Result.TOO_CLOSE_TO_ENEMY,
        "ending 1.0005 away is still within the rounding tolerance (EPSILON 0.001)")
    _check_eq(_gap_order(1.01), MovementRules.Result.OK, "ending 1.01 away is allowed")
    _check_eq(_gap_order(3.0), MovementRules.Result.OK, "ending further away is allowed")
    _check(MovementRules.near_enemy(_formation(&"p1_x", P1, [Vector2.ZERO]), Vector2(10.0, 10.0), 0.5,
        [_formation(&"p2_y", P2, [Vector2(10.0, 12.0)])]), "near_enemy: 1 edge to edge is near")
    # The edge-to-edge distance counts, whatever the base sizes.
    var big := _formation(&"p2_big", P2, [Vector2(20.0, 10.0)])
    big.data.models[0].base_radius = 1.5
    var mover := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var f := _terrain_move_fixture([mover, big], null, 12.0)
    _check_eq(f.movement.order_move(mover, Vector2(17.5, 10.0)), MovementRules.Result.TOO_CLOSE_TO_ENEMY,
        "a centre 2.5 from a large base (1.5 radius) is 0.5 from its edge: refused")
    _check_eq(f.movement.order_move(mover, Vector2(16.5, 10.0)), MovementRules.Result.OK, "1.5 from its edge is allowed")
    _free_fixture(f)
    # Friendly models of other squads are not affected.
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var friend := _formation(&"p1_f", P1, [Vector2(20.0, 10.0)])
    var g := _terrain_move_fixture([a, friend], null, 12.0)
    _check_eq(g.movement.order_move(a, Vector2(18.5, 10.0)), MovementRules.Result.OK, "a friendly model may be approached")
    _free_fixture(g)


func test_a_move_may_pass_near_the_enemy_if_it_ends_clear() -> void:
    var mover := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var enemy := _formation(&"p2_e", P2, [Vector2(13.0, 11.2)])
    var f := _terrain_move_fixture([mover, enemy])
    var closest := [INF]
    var preview: MovementController.MovePreview = f.movement.preview_move(mover, Vector2(16.0, 10.0))
    for point in preview.paths[0]:
        closest[0] = minf(closest[0], point.distance_to(enemy.board_position) - 1.0)
    _check(closest[0] < 1.0, "the path passes within 1 of the enemy: %.3f" % closest[0])
    _check_eq(f.movement.order_move(mover, Vector2(16.0, 10.0)), MovementRules.Result.OK, "but ends more than 1 away: allowed")
    _check_eq(mover.board_position, Vector2(16.0, 10.0), "and it goes there")
    _free_fixture(f)


func test_every_model_must_end_clear_not_only_the_leader() -> void:
    var squad := _formation(&"p1_s", P1, [Vector2(10.0, 10.0), Vector2(10.0, 12.0)])
    var enemy := _formation(&"p2_e", P2, [Vector2(14.0, 13.5)])
    var f := _terrain_move_fixture([squad, enemy])
    var others: Array = f.battle.get_squads()
    _check_eq(MovementRules.validate(squad, Vector2(14.0, 10.0), Phase.MOVEMENT, Vector2(48.0, 32.0), true, null, others),
        MovementRules.Result.OK, "the leader's own destination is 2.5 clear")
    var rejected := []
    f.movement.move_rejected.connect(func(_s, _d, result): rejected.append(result))
    _check_eq(f.movement.check_move(squad, Vector2(14.0, 10.0)), MovementRules.Result.TOO_CLOSE_TO_ENEMY,
        "check_move plans the move: the follower would end 0.5 from the enemy")
    var preview: MovementController.MovePreview = f.movement.preview_move(squad, Vector2(14.0, 10.0))
    _check_eq(preview.result, MovementRules.Result.TOO_CLOSE_TO_ENEMY, "the preview says so")
    _check_eq(preview.too_close.keys(), [1], "and names the follower")
    _check(preview.too_close[1].distance_to(Vector2(14.0, 12.0)) < 0.001, "where it would end: %s" % preview.too_close[1])
    _check(preview.plan == null and preview.paths.is_empty(), "with no plan to draw as a move")
    _check(rejected.is_empty(), "checking and previewing report nothing")
    _check_eq(f.movement.order_move(squad, Vector2(14.0, 10.0)), MovementRules.Result.TOO_CLOSE_TO_ENEMY, "the order is refused")
    _check_eq(rejected, [MovementRules.Result.TOO_CLOSE_TO_ENEMY], "and reported")
    _check_eq(squad.get_living_models().map(func(m): return m.position), [Vector2(10.0, 10.0), Vector2(10.0, 12.0)],
        "nothing moved")
    _check(is_equal_approx(squad.get_remaining_movement(), 6.0), "nor spent movement")
    _check_eq(f.movement.check_move(squad, Vector2(12.0, 10.0)), MovementRules.Result.OK, "a shorter move ends clear")
    _check_eq(f.movement.order_move(squad, Vector2(12.0, 10.0)), MovementRules.Result.OK, "and is allowed")
    _free_fixture(f)


func test_a_squad_near_the_enemy_may_stay_or_move_clear() -> void:
    var squad := _formation(&"p1_s", P1, [Vector2(10.0, 10.0)])
    var enemy := _formation(&"p2_e", P2, [Vector2(11.5, 10.0)])
    var f := _restricted_fixture([squad, enemy])
    _check(not EngagementRules.squads_in_contact(squad, enemy), "0.5 apart: near the enemy, not in contact")
    _check_eq(f.activation.activate(squad), ActivationController.Result.OK, "it may activate")
    _check(f.movement.can_order_move(squad), "and may be ordered to move")
    _check_eq(f.movement.order_move(squad, Vector2(10.0, 10.5)), MovementRules.Result.TOO_CLOSE_TO_ENEMY,
        "a move that still ends within 1 is refused")
    _check_eq(f.movement.order_move(squad, Vector2(9.5, 10.0)), MovementRules.Result.TOO_CLOSE_TO_ENEMY,
        "so is one that ends exactly 1 away")
    _check_eq(squad.board_position, Vector2(10.0, 10.0), "it has not moved")
    _check(f.activation.end_activation(), "staying where it is is always allowed")
    _free_restricted_fixture(f)
    var again := _formation(&"p1_s", P1, [Vector2(10.0, 10.0)])
    var g := _terrain_move_fixture([again, _formation(&"p2_e", P2, [Vector2(11.5, 10.0)])])
    _check_eq(g.movement.order_move(again, Vector2(9.4, 10.0)), MovementRules.Result.OK, "a move ending 1.1 away is allowed")
    _free_fixture(g)


func test_charges_and_consolidation_still_reach_contact() -> void:
    var mover := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var enemy := _formation(&"p2_x", P2, [Vector2(14.0, 10.0)])
    var f := _terrain_move_fixture([mover, enemy])
    _check_eq(f.movement.order_move(mover, Vector2(13.0, 10.0)), MovementRules.Result.TOO_CLOSE_TO_ENEMY,
        "an ordinary move may not end in contact")
    _free_fixture(f)
    var charger := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var target := _formation(&"p2_x", P2, [Vector2(14.0, 10.0)])
    var c := _charge_fixture([charger, target], [1])
    _activate_squad(c, charger)
    _check_eq(c.charge.declare_charge(charger, target), ChargeRules.Result.OK, "a charge may")
    _check(c.charge.last_result.succeeded and EngagementRules.squads_in_contact(charger, target), "and reaches base contact")
    _free_charge_fixture(c)
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(13.0, 10.0)])
    var setup := _consolidation_setup([a, x], {&"p1_a": &"p2_x"})
    setup[0].consolidate([setup[3]])
    _check(EngagementRules.squads_in_contact(a, x), "so may consolidation")
    _free_consolidation_setup(setup)


# --- Task 2.2: cohesion (report only) ---

func test_cohesion_connected_chain() -> void:
    var chain := _formation(&"p1_c", P1, [Vector2(10.0, 10.0), Vector2(12.0, 10.0), Vector2(14.0, 10.0), Vector2(16.0, 10.0)])
    _check(CohesionRules.is_coherent(chain), "bases exactly 1.0 apart edge to edge form a chain")
    _check(chain.get_model(3).position.distance_to(chain.board_position) > 3.0,
        "the far end is 6 from the leader: a chain, not a distance from the leader")
    var gap := _formation(&"p1_g", P1, [Vector2(10.0, 10.0), Vector2(12.01, 10.0), Vector2(14.01, 10.0)])
    _check(not CohesionRules.is_coherent(gap), "a 1.01 gap breaks the chain")
    _check_eq(CohesionRules.out_of_cohesion(gap), [gap.get_model(1), gap.get_model(2)], "the models cut off from the leader")
    _check_eq(CohesionRules.describe(gap), "Out of cohesion: 2 models", "described")
    _check(CohesionRules.is_coherent(_formation(&"p1_one", P1, [Vector2(5.0, 5.0)])), "a lone model is always in cohesion")
    chain.take_wound(1)
    _check(not CohesionRules.is_coherent(chain), "a casualty in the middle of the chain splits it")
    _check_eq(CohesionRules.out_of_cohesion(chain), [chain.get_model(2), chain.get_model(3)], "the far side is out")
    _check(ModelPlacement.find_overlaps([chain]).is_empty(), "out of cohesion is not overlap")


func test_cohesion_is_enforced_when_a_model_is_blocked() -> void:
    var wall := _rect_poly(12.0, 13.0, 13.0, 30.0)
    var terrain := _terrain([_piece(PackedVector2Array(), PackedVector2Array(), TerrainPiece.Cover.NONE, false, wall)])
    var squad := _formation(&"p1_s", P1, [Vector2(10.0, 10.0), Vector2(10.0, 12.0), Vector2(10.0, 14.0)])
    var f := _terrain_move_fixture([squad], terrain)
    _check(CohesionRules.is_coherent(squad), "starts in cohesion")
    _check_eq(f.movement.order_move(squad, Vector2(16.0, 10.0)), MovementRules.Result.OK, "the move is allowed")
    var rear := squad.get_model(2)
    _check(rear.position.distance_to(Vector2(11.5, 14.0)) < 0.001, "the rear model is stopped by the wall: %s" % rear.position)
    # Cohesion is now enforced: the others stop short rather than leave it
    # behind; nothing is teleported, pushed through the wall or overlapped.
    _check(CohesionRules.is_coherent(squad), "the squad ends in cohesion")
    _check(squad.get_leader().position.x < 16.0, "so the leader stops short: %s" % squad.get_leader().position)
    _check(f.movement.last_plan.cohesion_limited, "and the plan says cohesion held it back")
    _check(_no_overlaps([squad]), "no bases overlap")
    _check(not squad.movement_complete, "allowance remains: movement not complete")
    _free_fixture(f)


func test_cohesion_shown_in_info_panel_and_feedback() -> void:
    var main: Node = await _load_main()
    var panel: SquadInfoPanel = main.hud.squad_info_panel
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    main.selection.select(line)
    _check_eq(panel.cohesion_label.text, "Cohesion: OK", "the starting formation is in cohesion")
    line.get_model(3).position += Vector2(0.0, -3.0)
    line.position_changed.emit(line)
    _check_eq(panel.cohesion_label.text, "Out of cohesion: 1 model", "the panel follows positions")
    main.queue_free()
    await process_frame


# --- Task 2.2: tokens follow individual positions ---

func test_tokens_draw_individual_models() -> void:
    var main: Node = await _load_main()
    var layer: SquadLayer = main.squad_layer
    var board: GameBoard = main.game_board
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var token := layer.get_token(&"p1_line_squad")
    _check_eq(token.model_radii.size(), 4, "one base per living model")
    _check_eq(token.model_radii[0], 0.5 * board.pixels_per_unit, "bases drawn at their true size")
    var follower := line.get_model(3)
    _check_eq(layer.token_at(board.units_to_pixels(follower.position)), token, "clicking a follower's base hits its squad")
    _check_eq(layer.token_at(board.units_to_pixels(follower.position) + Vector2(14.0, 0.0)), null,
        "just beyond the base is empty space")
    main.activation.activate(line)
    _check_eq(main.movement.order_move(line, Vector2(15.0, 16.0)), MovementRules.Result.OK, "move the squad 3 east")
    _check(token.is_moving(), "every model glides")
    token.advance(100.0)
    var drawn := []
    for i in token.model_offsets.size():
        drawn.append(token.position + token.model_offsets[i])
    var authoritative := line.get_living_models().map(func(m): return board.units_to_pixels(m.position))
    _check_eq(drawn, authoritative, "each model ends drawn at its own authoritative position")
    _check(not token.is_moving(), "and stops")
    main.queue_free()
    await process_frame


## A glide's last step is worked out in board pixels, where a small offset from
## the leader is lost to rounding; the glide must end all the same, as the
## computer waits for it.
func test_every_glide_ends() -> void:
    var rng := RandomNumberGenerator.new()
    rng.seed = 5
    var unfinished := 0
    for i in 500:
        var token := SquadToken.new()
        var start := Vector2(rng.randf_range(100.0, 1100.0), rng.randf_range(50.0, 650.0))
        token.position = start
        token.target_position = start
        token.model_offsets = [Vector2.ZERO, Vector2(20.0, 0.0)] as Array[Vector2]
        token.target_position = start + Vector2(rng.randf_range(-100.0, 100.0), rng.randf_range(-100.0, 100.0))
        token.model_offsets = [Vector2.ZERO, Vector2(rng.randf_range(-1.0, 1.0), rng.randf_range(-60.0, 60.0))] as Array[Vector2]
        for frame in 120:  # two seconds: more than any of these takes
            token.advance(1.0 / 60.0)
        if token.is_moving():
            unfinished += 1
        token.free()
    _check_eq(unfinished, 0, "every glide ends")


# --- Task 2.2 follow-up: contact precision ---

func test_contact_tolerance_is_only_float_rounding() -> void:
    var tol := ModelPlacement.CONTACT_TOLERANCE
    _check(tol <= 0.00001, "the contact tolerance is float32-rounding sized, not a rules allowance")
    _check(not ModelPlacement.bases_overlap(Vector2(10.0, 10.0), 0.5, Vector2(11.0, 10.0), 0.5), "exact contact is legal")
    var rounded_contacts_rejected := 0
    for i in 3600:
        var direction := Vector2.RIGHT.rotated(deg_to_rad(0.1 * i + 0.013))
        var a := Vector2(3.7 + fmod(i * 1.3, 40.0), 2.1 + fmod(i * 0.7, 28.0))
        if ModelPlacement.bases_overlap(a, 0.5, a + direction, 0.5):
            rounded_contacts_rejected += 1
    _check_eq(rounded_contacts_rejected, 0, "3600 exact contacts at awkward angles and positions stay legal despite float32 rounding")
    _check(ModelPlacement.bases_overlap(Vector2(10.0, 10.0), 0.5, Vector2(10.9999, 10.0), 0.5), "a 0.0001 overlap is an overlap")
    _check(ModelPlacement.bases_overlap(Vector2(10.0, 10.0), 0.5, Vector2(10.99997, 10.0), 0.5), "a 0.00003 overlap is an overlap")
    _check(ModelPlacement.bases_overlap(Vector2(10.0, 10.0), 0.5, Vector2(10.99, 10.0), 0.5), "a 0.01 overlap is an overlap")
    _check(not ModelPlacement.bases_overlap(Vector2(10.0, 10.0), 0.5, Vector2(11.0001, 10.0), 0.5), "a 0.0001 gap is legal")
    var squads: Array[SquadState] = [_formation(&"p1_a", P1, [Vector2(10.0, 10.0)]), _formation(&"p2_b", P2, [Vector2(10.9995, 10.0)])]
    _check_eq(ModelPlacement.find_overlaps(squads).size(), 1, "layout validation catches a 0.0005 overlap")
    var a := _formation(&"p1_m", P1, [Vector2(10.0, 20.0)])
    var b := _formation(&"p2_e", P2, [Vector2(14.0, 20.0)])
    var f := _terrain_move_fixture([a, b])
    _check_eq(f.movement.order_move(a, Vector2(13.0005, 20.0)), MovementRules.Result.BLOCKED_BY_MODEL,
        "an order 0.0005 into another base is refused (order validation and collision agree)")
    _check_eq(f.movement.order_move(a, Vector2(13.01, 20.0)), MovementRules.Result.BLOCKED_BY_MODEL, "an order 0.01 into it too")
    _contact_move(f, a, Vector2(12.9999, 20.0))  # leaving a 0.0001 gap is no overlap
    _check(a.board_position.distance_to(b.board_position) >= 1.0, "and leaves a real gap")
    _contact_move(f, a, Vector2(13.0, 20.0))  # closing the gap to exact contact is no overlap either
    _check_eq(a.board_position.distance_to(b.board_position), 1.0, "the bases are in exact contact")
    _free_fixture(f)


func test_approach_stops_at_exact_contact_from_every_angle() -> void:
    var board := Vector2(48.0, 32.0)
    var below_contact := 0
    var short_of_contact := 0
    var intermediate_overlaps := 0
    for i in 36:
        var direction := Vector2.RIGHT.rotated(deg_to_rad(10.0 * i + 0.37))
        var post := _formation(&"p2_post", P2, [Vector2(24.3, 16.1)])
        var runner := _formation(&"p1_run", P1, [Vector2(24.3, 16.1) - direction * 3.3])
        runner.begin_turn_movement(6.0)
        var observer := func(positions: Dictionary) -> void:
            for id in positions:
                if ModelPlacement.bases_overlap(positions[id], 0.5, post.board_position, 0.5):
                    intermediate_overlaps += 1
        var plan := SquadMover.plan_shift(runner, direction, 5.0, [runner, post], null, board, observer)
        var gap := plan.position_of(runner.get_leader()).distance_to(post.board_position) - 1.0
        if gap < 0.0:
            below_contact += 1
        if gap > 0.0001:
            short_of_contact += 1
    _check_eq(intermediate_overlaps, 0, "no intermediate position overlaps, from 36 angles")
    _check_eq(below_contact, 0, "a blocked model never stops inside exact computed contact, not even by rounding")
    _check_eq(short_of_contact, 0, "it stops in contact, within 0.0001")


func test_repeated_movement_toward_contact() -> void:
    var squad := _formation(&"p1_s", P1, [Vector2(10.0, 10.0), Vector2(10.0, 12.0)])
    var enemy := _formation(&"p2_e", P2, [Vector2(15.0, 12.0)])
    var f := _terrain_move_fixture([squad, enemy], null, 12.0)
    var closest := INF
    for i in 12:
        if i < 5:
            _check_eq(f.movement.order_move(squad, Vector2(10.5 + 0.5 * i, 10.0)), MovementRules.Result.OK, "short leg %d" % i)
        else:  # from leg 5 the follower ends within 1 of the enemy
            _contact_move(f, squad, Vector2(10.5 + 0.5 * i, 10.0))
        closest = minf(closest, squad.get_model(1).position.distance_to(enemy.board_position))
        _check(ModelPlacement.find_overlaps([squad, enemy]).is_empty(), "no overlap after leg %d" % i)
    _check(closest >= 1.0, "pushing a follower into an enemy over 12 legs never goes inside exact contact: %.7f" % closest)
    _check(closest < 1.0001, "it does reach contact")
    _free_fixture(f)


# --- Task 2.2 follow-up: deterministic ordering ---

## Two equivalent battles: the second stores its models and squads in reverse.
func _mirrored_battles(points: Array, enemy_points: Array) -> Array:
    var result := []
    for reverse in [false, true]:
        var squad := _formation(&"p1_s", P1, points)
        var enemy := _formation(&"p2_e", P2, enemy_points)
        if reverse:
            squad._models.reverse()
            enemy._models.reverse()
            result.append(_terrain_move_fixture([enemy, squad]))
        else:
            result.append(_terrain_move_fixture([squad, enemy]))
    return result


func _model_results(squad: SquadState) -> Array:
    return squad.get_living_models().map(func(m): return [m.model_id, m.position, m.movement_used])


func test_movement_independent_of_storage_order() -> void:
    var points := [Vector2(10.0, 10.0), Vector2(9.0, 11.0), Vector2(11.0, 11.0), Vector2(10.0, 12.0), Vector2(12.0, 11.0)]
    var enemy_points := [Vector2(15.0, 12.6), Vector2(16.0, 10.0)]
    var battles := _mirrored_battles(points, enemy_points)
    var squads := battles.map(func(f): return f.battle.get_squad(&"p1_s"))
    _check_eq(squads[0].get_leader().model_id, squads[1].get_leader().model_id, "the leader does not depend on storage order")
    _check_eq(squads[1].get_models().map(func(m): return m.model_id), [0, 1, 2, 3, 4], "models are reported in id order")
    for destination in [Vector2(14.0, 10.0), Vector2(14.0, 7.0), Vector2(12.0, 6.5)]:
        for i in 2:
            _move_or_contact(battles[i], squads[i], destination)
        _check_eq(_model_results(squads[0]), _model_results(squads[1]),
            "same positions and costs whatever order models and squads are stored in (to %s)" % destination)
    for f in battles:
        _check(_no_overlaps(f.battle.get_squads()), "no overlaps")
        _free_fixture(f)


func test_repeated_command_gives_identical_result() -> void:
    var results := []
    for run in 3:
        var squad := _formation(&"p1_s", P1, [Vector2(10.0, 10.0), Vector2(9.0, 11.0), Vector2(11.0, 11.0), Vector2(10.0, 12.0)])
        var post := _formation(&"p2_p", P2, [Vector2(13.0, 11.4)])
        var f := _terrain_move_fixture([squad, post])
        _move_or_contact(f, squad, Vector2(15.0, 9.0))
        results.append(_model_results(squad))
        _free_fixture(f)
    _check(results[0] == results[1] and results[1] == results[2], "the same command three times: identical positions and costs")


func test_tied_models_ordered_by_id() -> void:
    # Three models abreast, perpendicular to travel: equal projections.
    var squad := _formation(&"p1_s", P1, [Vector2(10.0, 10.0), Vector2(10.0, 11.0), Vector2(10.0, 9.0)])
    var gap_post := _formation(&"p2_p", P2, [Vector2(12.5, 10.5)])
    var battles := []
    for reverse in [false, true]:
        var s := _formation(&"p1_s", P1, [Vector2(10.0, 10.0), Vector2(10.0, 11.0), Vector2(10.0, 9.0)])
        var p := _formation(&"p2_p", P2, [Vector2(12.5, 10.5)])
        if reverse:
            s._models.reverse()
        var f := _terrain_move_fixture([s, p])
        f.movement.order_move(s, Vector2(10.0, 13.0))
        battles.append([f, s])
    _check_eq(_model_results(battles[0][1]), _model_results(battles[1][1]), "ties in travel order resolve the same way")
    for b in battles:
        _check(_no_overlaps(b[0].battle.get_squads()), "no overlaps")
        _free_fixture(b[0])


func test_no_model_moves_into_space_still_occupied() -> void:
    # A follower directly ahead in contact moves first, so the leader behind it
    # never steps into its space.
    var squad := _formation(&"p1_s", P1, [Vector2(10.0, 10.0), Vector2(11.0, 10.0)])
    var worst := [INF]
    var observer := func(positions: Dictionary) -> void:
        worst[0] = minf(worst[0], positions[0].distance_to(positions[1]))
    squad.begin_turn_movement(6.0)
    SquadMover.plan_move(squad, Vector2(16.0, 10.0), [squad], null, Vector2(48.0, 32.0), observer)
    _check(worst[0] >= 1.0 - ModelPlacement.CONTACT_TOLERANCE, "the leader never enters the follower's space mid-move: %.6f" % worst[0])
    # A follower that cannot move stays an obstacle: the leader, ordered onto
    # its place, stops in contact rather than assuming it will make way.
    var pinned := _formation(&"p1_t", P1, [Vector2(13.0, 20.0), Vector2(10.0, 20.0)])
    var enemy := _formation(&"p2_e", P2, [Vector2(9.0, 20.0)])
    var f := _terrain_move_fixture([pinned, enemy])
    # Own followers do not block an order: only the enemy-gap rule refuses it.
    var plan := _contact_move(f, pinned, Vector2(10.0, 20.0))
    _check_eq(pinned.get_model(1).position, Vector2(10.0, 20.0), "the follower, blocked by the enemy, cannot move")
    _check(pinned.get_model(0).position.distance_to(Vector2(11.0, 20.0)) < 0.0001,
        "the leader stops in contact behind it: %s" % pinned.get_model(0).position)
    _check(not plan.leader_reached, "and is reported short")
    _check(_no_overlaps([pinned, enemy]), "no overlaps")
    _free_fixture(f)


# --- Task 2.2 follow-up: fall-back edge cases ---

func _fall_back_once(squads: Array, broken: SquadState, terrain: TerrainMap = null) -> Dictionary:
    var f := _morale_fixture(squads, [6, 6])
    f.morale.terrain = terrain
    broken.morale_status = SquadState.MoraleStatus.BROKEN
    var results := []
    f.morale.morale_tested.connect(func(r): results.append(r))
    f.activation.activate(broken)
    f["results"] = results
    return f


func test_fallback_leader_blocked_by_impassable_is_not_removed() -> void:
    var broken := _squad_at(&"p1_b", P1, [Vector2(4.0, 12.0), Vector2(4.0, 14.0)])
    var enemy := _squad_at(&"p2_e", P2, [Vector2(40.0, 16.0)])
    var wall := _terrain([_piece(PackedVector2Array(), PackedVector2Array(), TerrainPiece.Cover.NONE, false, _rect_poly(1.5, 11.0, 2.0, 13.0))])
    var f := _fall_back_once([broken, enemy], broken, wall)
    _check(f.battle.get_squad(&"p1_b") != null, "a wall between the leader and the edge keeps the squad on the battlefield")
    _check(not f.results[0].removed, "not reported removed")
    _check(broken.get_model(0).position.distance_to(Vector2(2.5, 12.0)) < 0.0001, "the leader stops in contact with the wall: %s" % broken.get_model(0).position)
    _check(broken.get_model(1).position.distance_to(Vector2(0.5, 14.0)) < 0.0001, "the follower, clear of it, stops at the edge")
    _check(ModelPlacement.layout_errors([broken, enemy], Vector2(48.0, 32.0), wall).is_empty(), "a valid layout")
    _free_morale_fixture(f)


func test_fallback_leader_cannot_pass_through_own_follower_at_the_edge() -> void:
    var broken := _squad_at(&"p1_b", P1, [Vector2(3.0, 12.0), Vector2(1.0, 12.0)])
    var enemy := _squad_at(&"p2_e", P2, [Vector2(40.0, 16.0)])
    var f := _fall_back_once([broken, enemy], broken)
    _check(f.battle.get_squad(&"p1_b") != null, "the follower stops at the edge in the leader's way: the leader cannot leave")
    _check(broken.get_model(1).position.distance_to(Vector2(0.5, 12.0)) < 0.0001, "follower at the edge")
    _check(broken.get_model(0).position.distance_to(Vector2(1.5, 12.0)) < 0.0001, "leader in contact behind it, on the board")
    _check(_no_overlaps([broken, enemy]), "no overlaps")
    _free_morale_fixture(f)


func test_fallback_follower_reaching_edge_does_not_remove_squad() -> void:
    var broken := _squad_at(&"p1_b", P1, [Vector2(10.0, 12.0), Vector2(3.0, 15.0)])
    var enemy := _squad_at(&"p2_e", P2, [Vector2(40.0, 16.0)])
    var f := _fall_back_once([broken, enemy], broken)
    _check(f.battle.get_squad(&"p1_b") != null, "a follower reaching the edge does not remove the squad")
    _check_eq(broken.get_model_count(), 2, "nobody is removed")
    _check(broken.get_model(0).position.distance_to(Vector2(4.0, 12.0)) < 0.0001, "the leader moves its full 6")
    _check(broken.get_model(1).position.distance_to(Vector2(0.5, 15.0)) < 0.0001, "the follower stops at the edge")
    _free_morale_fixture(f)


func test_fallback_blocked_squad_state_and_accounting() -> void:
    var trapped := _squad_at(&"p1_t", P1, [Vector2(10.0, 12.0), Vector2(14.0, 12.0)])
    var cage := _squad_at(&"p2_c", P2, [Vector2(9.0, 12.0), Vector2(10.0, 11.0), Vector2(10.0, 13.0), Vector2(11.0, 12.0)])
    var f := _fall_back_once([trapped, cage], trapped)
    _check_eq(trapped.get_model(0).position, Vector2(10.0, 12.0), "the caged leader stays where it is")
    _check(trapped.get_model(1).position.distance_to(Vector2(12.0, 12.0)) < 0.0001,
        "its follower moves until it meets the cage: %s" % trapped.get_model(1).position)
    _check_eq(trapped.get_model(0).movement_used, 0.0, "the blocked leader spent nothing")
    _check(absf(trapped.get_model(1).movement_used - 2.0) < 0.0001, "the follower is charged the 2 it moved")
    _check(trapped.movement_complete, "movement is complete after falling back")
    _check_eq(f.activation.active_squad, null, "the activation ended")
    _check(trapped in f.activation.get_activated_squads(), "and counts as spent")
    _check(f.results[0].fell_back and not f.results[0].removed, "reported as a fall-back, not a removal")
    _check(_no_overlaps([trapped, cage]), "a valid state: no overlaps")
    _free_morale_fixture(f)


func test_fallback_is_deterministic() -> void:
    var outcomes := []
    for reverse in [false, true]:
        var broken := _squad_at(&"p1_b", P1, [Vector2(6.0, 12.0), Vector2(5.0, 13.0), Vector2(5.0, 11.0), Vector2(7.0, 12.0)])
        var block := _squad_at(&"p2_k", P2, [Vector2(2.0, 12.4), Vector2(2.0, 10.6)])
        if reverse:
            broken._models.reverse()
            block._models.reverse()
        var f := _fall_back_once([block, broken] if reverse else [broken, block], broken)
        outcomes.append(_model_results(broken))
        _check(_no_overlaps([broken, block]), "no overlaps")
        _free_morale_fixture(f)
    _check_eq(outcomes[0], outcomes[1], "fall-back gives the same positions and costs whatever the storage order")


# --- Task 2.3: six-phase round and procedure phases ---

func test_six_phase_round_names_and_kinds() -> void:
    _check_eq(TurnManager.Phase.values().map(func(p): return TurnManager.phase_to_string(p)),
        ["Movement", "Shooting", "Morale", "Charge", "Assault", "Consolidation"], "six phases in order")
    _check_eq(TurnManager.LAST_PHASE, Phase.CONSOLIDATION, "the round ends after Consolidation")
    _check(TurnManager.is_procedure_phase(Phase.MORALE), "Morale is a procedure phase")
    _check(TurnManager.is_procedure_phase(Phase.ASSAULT), "Assault is a procedure phase")
    _check(TurnManager.is_procedure_phase(Phase.CONSOLIDATION), "Consolidation is a procedure phase")
    var tm := _new_turn_manager()
    _check(tm.is_procedure(Phase.ASSAULT), "Assault is a procedure phase whether or not a procedure is registered")
    tm.free()
    for phase in [Phase.MOVEMENT, Phase.SHOOTING, Phase.CHARGE]:
        _check(not TurnManager.is_procedure_phase(phase), "%s is activation-driven" % TurnManager.phase_to_string(phase))


func test_procedure_phase_waits_for_its_procedure() -> void:
    var tm := _new_game()
    var calls := []
    tm.register_procedure(Phase.CONSOLIDATION, func(): calls.append(tm.current_phase))
    for i in 3:
        _play_phase(tm, 1, 1)
    _check_eq(calls, [Phase.CONSOLIDATION], "the registered procedure starts when Consolidation begins")
    _check_eq(tm.current_phase, Phase.CONSOLIDATION, "and the phase waits for it")
    _check_eq(tm.state, TurnManager.State.PROCEDURE_IN_PROGRESS, "procedure in progress")
    _check_eq(tm.active_player, TurnManager.NO_PLAYER, "no player activates in a procedure phase")
    print("        (the next 4 errors are expected)")
    _check(not tm.begin_phase(1, 1), "begin_phase cannot start or end a procedure phase")
    _check_eq(tm.start_activation(), TurnManager.NO_PLAYER, "no activation can start")
    _check(not tm.end_activation(), "no activation can end it")
    _check(not tm.complete_procedure_phase(Phase.ASSAULT), "completing a different phase is refused")
    _check_eq(tm.current_phase, Phase.CONSOLIDATION, "still in Consolidation")
    _check(tm.complete_procedure_phase(Phase.CONSOLIDATION), "the procedure completes its own phase")
    _check_eq([tm.current_phase, tm.turn_number], [Phase.MOVEMENT, 2], "the round ends after Consolidation")
    print("        (the next error is expected)")
    _check(not tm.complete_procedure_phase(Phase.CONSOLIDATION), "a procedure phase cannot be completed twice")
    tm.free()


func test_procedure_may_complete_synchronously() -> void:
    var tm := _new_game()
    tm.register_procedure(Phase.CONSOLIDATION, func(): tm.complete_procedure_phase(Phase.CONSOLIDATION))
    var started := []
    tm.phase_started.connect(func(phase, _t, _p): started.append(phase))
    for i in 3:
        _play_phase(tm, 1, 1)
    _check(Phase.CONSOLIDATION in started, "Consolidation started")
    _check_eq([tm.current_phase, tm.turn_number], [Phase.MOVEMENT, 2], "a procedure finishing at once ends the round")
    print("        (the next error is expected)")
    tm.register_procedure(Phase.MOVEMENT, func(): pass)
    tm.free()


func test_no_squad_activates_in_a_procedure_phase() -> void:
    var f := _activation_fixture(1, 1)
    var held := [false]
    f.tm.register_procedure(Phase.CONSOLIDATION, func(): held[0] = true)
    for i in 3:
        _complete_phase(f.activation, f.battle, f.tm)
    _check(held[0] and f.tm.current_phase == Phase.CONSOLIDATION, "Consolidation is being held by its procedure")
    for state in f.battle.get_squads():
        _check_eq(f.activation.can_activate(state), ActivationController.Result.NOT_IN_PHASE,
            "%s cannot activate in a procedure phase" % state.squad_id)
    var removed: SquadState = f.battle.get_squads()[0]
    _check(f.battle.remove_squad(removed.squad_id), "a squad can be removed during a procedure phase")
    _check_eq(f.tm.state, TurnManager.State.PROCEDURE_IN_PROGRESS, "without disturbing the procedure")
    f.tm.complete_procedure_phase(Phase.CONSOLIDATION)
    _check_eq([f.tm.current_phase, f.tm.turn_number], [Phase.MOVEMENT, 2], "then the next round begins")
    _check_eq(f.tm.get_remaining_activations(removed.get_player()), 0, "the removed squad's player has nothing to activate")
    _free_activation_fixture(f)


# --- Task 2.3 stage 2: morale timing, may_charge, Regroup ---

func test_melee_casualties_do_not_set_morale_flag() -> void:
    var direct := _squad(&"p2_d", P2, Vector2(30.0, 10.0), 3)
    direct.take_wound(0, false)
    _check(not direct.lost_models_since_morale, "take_wound(..., false): no ordinary-test flag")
    direct.take_wound(1)
    _check(direct.lost_models_since_morale, "take_wound defaults to counting for Morale")
    # Through the shared allocator: shooting counts, melee does not.
    for melee in [false, true]:
        var target := _squad(&"p2_t", P2, Vector2(30.0, 20.0), 3)
        var battle := BattleState.new()
        battle.add_squad(target)
        var allocator := CasualtyAllocator.new()
        var tm := _new_turn_manager()
        var activation := ActivationController.new()
        activation.bind(battle, tm)
        allocator.bind(activation, battle)
        var result := CombatResult.new()
        result.attack_type = CombatResult.AttackType.MELEE if melee else CombatResult.AttackType.RANGED
        result.target_squad = target
        var model_result := CombatResult.ModelResult.new()
        model_result.wounds = 1
        model_result.weapon = _make_melee(1)
        model_result.damages = [1]
        result.model_results.append(model_result)
        allocator.begin(result)
        allocator.allocate_wound(0)
        _check_eq(target.get_model_count(), 2, "the casualty is applied (%s)" % ("melee" if melee else "shooting"))
        _check_eq(target.lost_models_since_morale, not melee,
            "%s casualty %s the ordinary Morale flag" % ["melee" if melee else "shooting", "leaves unset" if melee else "sets"])
        _check(not ActivationController.is_eligible(target, Phase.MORALE), "Morale is never an activation")
        tm.free()
        activation.free()


func test_shaken_after_shooting_then_broken_after_assault_loss() -> void:
    var squad := _squad(&"p1_s", P1, Vector2(10.0, 10.0), 4)
    var enemy := _squad(&"p2_e", P2, Vector2(30.0, 10.0), 1)
    # Morale test: 6+5 = 11 fails Ld 7; assault-loss test: 6+6 = 12 fails.
    var f := _morale_fixture([squad, enemy], [6, 5, 6, 6])
    squad.take_wound(0)  # a shooting casualty
    _advance_to(f, Phase.CHARGE, 1)  # the Morale phase tests it on the way
    _check_eq(squad.morale_status, SquadState.MoraleStatus.SHAKEN, "ordinary Morale test after shooting: Shaken")
    _check(not squad.lost_models_since_morale, "that test used up the loss")
    squad.take_wound(1, false)  # a melee casualty later in the round
    var result: MoraleResult = f.morale.resolve_assault_loss(squad)
    _check_eq(result.kind, MoraleResult.Kind.ASSAULT_LOSS, "a separate assault-loss test")
    _check_eq(squad.morale_status, SquadState.MoraleStatus.BROKEN, "failed: Broken in the same round")
    _check(not squad.lost_models_since_morale, "the melee casualty sets up no further ordinary test")
    _check(f.morale.dice.rolls.is_empty(), "exactly two tests were rolled")
    _free_morale_fixture(f)


func test_may_charge_rule() -> void:
    var squad := _squad(&"p1_s", P1, Vector2(10.0, 10.0), 2)
    _check(MoraleRules.may_charge(squad), "a Steady, unrestricted squad may charge")
    squad.morale_status = SquadState.MoraleStatus.SHAKEN
    _check(not MoraleRules.may_charge(squad), "Shaken: no charge")
    _check(MoraleRules.may_attack(squad), "although a Shaken squad may still shoot or fight")
    squad.morale_status = SquadState.MoraleStatus.BROKEN
    _check(not MoraleRules.may_charge(squad), "Broken: no charge")
    squad.morale_status = SquadState.MoraleStatus.STEADY
    squad.morale_restricted_this_turn = true
    _check(not MoraleRules.may_charge(squad), "Steady but restricted (regrouped or rallied this turn): no charge")
    var other := _squad(&"p2_o", P2, Vector2(30.0, 10.0), 1)
    var f := _morale_fixture([squad, other], [])
    f.tm.turn_started.emit(2)
    _check(MoraleRules.may_charge(squad), "the restriction lifts at the next round")
    _free_morale_fixture(f)


func test_regroup_keeps_its_behaviour_under_its_new_name() -> void:
    var probe := MoraleController.new()
    _check(probe.has_method("regroup"), "MoraleController.regroup exists")
    _check(not probe.has_method("consolidate"), "the old consolidate action is gone")
    probe.free()
    var shaken := _squad(&"p1_s", P1, Vector2(10.0, 10.0), 2)
    var enemy := _squad(&"p2_e", P2, Vector2(30.0, 10.0), 1)
    shaken.morale_status = SquadState.MoraleStatus.SHAKEN
    var f := _morale_fixture([shaken, enemy], [])
    f.activation.activate(shaken)
    _check_eq(f.morale.regroup(shaken), MoraleController.RegroupResult.OK, "a Shaken squad regroups in Movement")
    _check_eq(shaken.morale_status, SquadState.MoraleStatus.STEADY, "Shaken clears")
    _check_eq(shaken.movement_allowance, 3.0, "half movement, as before")
    _check(shaken.morale_restricted_this_turn and not MoraleRules.may_attack(shaken), "no shooting or initiating an assault this turn")
    _check(not MoraleRules.may_charge(shaken), "nor charging")
    _free_morale_fixture(f)
    var main: Node = await _load_main()
    _check_eq(main.hud.activation_panel.regroup_button.text, "Regroup", "the button reads Regroup")
    main.queue_free()
    await process_frame


# --- Task 2.3 stage 3: contact, engagement grouping, round-long tracker ---

func test_base_contact_threshold() -> void:
    _check(ModelPlacement.in_base_contact(Vector2(10.0, 10.0), 0.5, Vector2(11.0, 10.0), 0.5), "exact contact")
    _check(ModelPlacement.in_base_contact(Vector2(10.0, 10.0), 0.5, Vector2(11.001, 10.0), 0.5), "a 0.001 gap is still contact")
    _check(not ModelPlacement.in_base_contact(Vector2(10.0, 10.0), 0.5, Vector2(11.0012, 10.0), 0.5), "a 0.0012 gap is not")
    _check(ModelPlacement.ENGAGEMENT_CONTACT > ModelPlacement.CONTACT_TOLERANCE * 10.0,
        "the contact threshold is a separate rules value, not the float-rounding overlap tolerance")
    var missed := 0
    for i in 36:
        var direction := Vector2.RIGHT.rotated(deg_to_rad(10.0 * i + 0.37))
        if not ModelPlacement.in_base_contact(Vector2(20.3, 15.7), 0.5, Vector2(20.3, 15.7) + direction, 0.5):
            missed += 1
    _check_eq(missed, 0, "exact contact registers at every angle despite rounding")
    _check(ModelPlacement.in_base_contact(Vector2.ZERO, 0.5, Vector2(1.25, 0.0), 0.75), "different base sizes")
    # Contact reached by movement registers.
    var runner := _formation(&"p1_r", P1, [Vector2(10.0, 10.0)])
    var post := _formation(&"p2_p", P2, [Vector2(14.3, 10.7)])
    var f := _terrain_move_fixture([runner, post])
    var contact := post.board_position + (runner.board_position - post.board_position).normalized() * 1.0
    _contact_move(f, runner, contact)
    _check(EngagementRules.squads_in_contact(runner, post), "movement-made contact counts as base contact")
    _free_fixture(f)


func test_contact_pairs_and_friendly_contact() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(11.0, 10.0)])
    var c := _formation(&"p1_c", P1, [Vector2(12.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(10.0, 11.0)])
    var pairs := EngagementRules.contact_pairs([x, c, a])
    _check_eq(pairs.map(func(p): return [p[0].squad_id, p[1].model_id, p[2].squad_id, p[3].model_id]),
        [[&"p1_a", 0, &"p2_x", 0]], "only enemy contacts are listed, in a fixed order")
    _check(not EngagementRules.squads_in_contact(a, c), "friendly squads touching are not in contact for engagements")
    _check(EngagementRules.model_in_enemy_contact(a, a.get_model(0), [a, c, x]), "a model touching an enemy")
    _check(not EngagementRules.model_in_enemy_contact(a, a.get_model(1), [a, c, x]),
        "a model touching only friends (and 0.41 from the enemy) is not")


func test_engagement_groups_are_connected_contact() -> void:
    # Chain A-X-B (P1 A,B; P2 X), a separate pair C-Y, and D/Z only near each other.
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(11.0, 10.0)])
    var b := _formation(&"p1_b", P1, [Vector2(12.0, 10.0)])
    var c := _formation(&"p1_c", P1, [Vector2(10.0, 20.0)])
    var y := _formation(&"p2_y", P2, [Vector2(11.0, 20.0)])
    var d := _formation(&"p1_d", P1, [Vector2(30.0, 10.0)])
    var z := _formation(&"p2_z", P2, [Vector2(31.5, 10.0)])
    var friend := _formation(&"p1_f", P1, [Vector2(10.0, 21.0)])
    var groups := EngagementRules.group([z, y, x, friend, d, c, b, a])
    _check_eq(groups.map(func(g): return g.squads.map(func(s): return s.squad_id)),
        [[&"p1_a", &"p1_b", &"p2_x"], [&"p1_c", &"p2_y"]], "connected chains; proximity alone engages nobody")
    _check(friend not in groups[1].squads, "a friendly squad touching C is not drawn into C's engagement")
    var reversed := EngagementRules.group([a, b, c, d, friend, x, y, z])
    _check_eq(reversed.map(func(g): return g.squads.map(func(s): return s.squad_id)),
        groups.map(func(g): return g.squads.map(func(s): return s.squad_id)), "grouping does not depend on input order")


func test_tracker_charges_merges_and_locked_targets() -> void:
    var tracker := EngagementTracker.new()
    var first := tracker.record_charge(&"p1_a", &"p2_x")
    _check(first != null and first.origin == EngagementTracker.Origin.CHARGE, "a successful charge creates a charging engagement")
    _check_eq(first.members, [&"p2_x", &"p1_a"], "charger and target are both committed")
    _check_eq([tracker.charge_target_of(&"p1_a"), tracker.attack_target_of(&"p1_a")], [&"p2_x", &"p2_x"],
        "the charger's declared target is recorded and locks its attack target")
    _check_eq(tracker.attack_target_of(&"p2_x"), &"", "the defender's attack target is declared later, separately")
    var second := tracker.record_charge(&"p1_b", &"p2_x")
    _check(second == first and first.has_member(&"p1_b"), "a second charge on the same target joins that engagement")
    var other := tracker.record_charge(&"p2_y", &"p1_c")
    _check(other != first and other.charge_order == 3, "a separate charge makes a separate engagement, third in charge order")
    print("        (the next 3 errors are expected)")
    _check(tracker.record_charge(&"p1_a", &"p2_z") == null, "a committed squad cannot charge again this round")
    _check(not tracker.set_attack_target(&"p1_a", &"p1_b"), "a charger cannot be retargeted, even within its engagement")
    _check(not tracker.set_attack_target(&"p2_x", &"p1_c"), "a target outside the squad's engagement is refused")
    _check(tracker.set_attack_target(&"p2_x", &"p1_b"), "a defender may declare any enemy in its engagement")
    var bridge := tracker.commit([&"p1_c", &"p2_x"])
    _check(bridge == first and tracker.get_engagements().size() == 1, "an explicit commit spanning two engagements merges them")
    _check_eq(bridge.charge_order, 1, "the merged engagement keeps the earliest charge order")
    _check(bridge.has_member(&"p2_y") and bridge.has_member(&"p1_c"), "every member of both is in it")
    _check_eq(tracker.attack_target_of(&"p2_y"), &"p1_c", "a merge keeps locked targets")
    var ongoing := EngagementTracker.new()
    var held := ongoing.commit([&"p1_a", &"p2_x"])
    _check_eq(held.origin, EngagementTracker.Origin.ONGOING, "an engagement from earlier contact is ongoing")
    ongoing.record_charge(&"p1_b", &"p2_x")
    _check_eq([held.origin, held.charge_order], [EngagementTracker.Origin.CHARGE, 1],
        "charging into an ongoing engagement joins it and makes it a charging engagement")


func test_tracker_commitment_is_independent_of_contact() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(11.0, 10.0)])
    var b := _formation(&"p1_b", P1, [Vector2(20.0, 10.0)])
    var y := _formation(&"p2_y", P2, [Vector2(21.0, 10.0)])
    var tracker := EngagementTracker.new()
    var e1 := tracker.commit([&"p1_a", &"p2_x"])
    tracker.commit([&"p1_b", &"p2_y"])
    a.board_position = Vector2(5.0, 5.0)
    var groups := EngagementRules.group([a, b, x, y], tracker)
    _check_eq(groups.map(func(g): return g.squads.map(func(s): return s.squad_id)), [[&"p1_a", &"p2_x"], [&"p1_b", &"p2_y"]],
        "A stays grouped with X after moving out of contact: commitment, not geometry")
    _check(tracker.engagement_of(&"p1_a") == e1, "and its commitment is unchanged")
    # Contact between two committed engagements does not merge them.
    y.board_position = Vector2(12.0, 10.0)
    _check(EngagementRules.squads_in_contact(x, y) == false and EngagementRules.squads_in_contact(y, x) == false,
        "(X and Y are both P2: no enemy contact)")
    b.board_position = Vector2(11.0, 11.0)
    _check(EngagementRules.squads_in_contact(b, x), "B now touches X, from the other engagement")
    groups = EngagementRules.group([a, b, x, y], tracker)
    _check_eq(groups.size(), 2, "contact across two committed engagements does not merge them by itself")
    _check_eq(tracker.get_engagements().size(), 2, "the tracker is untouched by grouping")
    # An uncommitted squad bridging both is proposed as one group spanning both.
    var c := _formation(&"p1_c", P1, [Vector2(30.0, 10.0)])
    var bridge_tracker := EngagementTracker.new()
    var bx := _formation(&"p2_bx", P2, [Vector2(31.0, 10.0)])
    var by := _formation(&"p2_by", P2, [Vector2(30.0, 11.0)])
    var p := _formation(&"p1_p", P1, [Vector2(32.0, 10.0)])
    var q := _formation(&"p1_q", P1, [Vector2(30.0, 12.0)])
    bridge_tracker.commit([&"p1_p", &"p2_bx"])
    bridge_tracker.commit([&"p1_q", &"p2_by"])
    var proposed := EngagementRules.group([c, bx, by, p, q], bridge_tracker)
    _check_eq(proposed.size(), 1, "an uncommitted squad touching both proposes one combined group")
    _check_eq(proposed[0].engagements, [1, 2], "naming both engagements it would merge")
    _check_eq(bridge_tracker.get_engagements().size(), 2, "still only a proposal: nothing merged until committed")


func test_destroyed_and_resolved_squads_in_the_record() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(11.0, 10.0)])
    var c := _formation(&"p1_c", P1, [Vector2(12.0, 10.0)])
    var w := _formation(&"p2_w", P2, [Vector2(9.0, 10.0)])
    var battle := BattleState.new()
    for s in [a, x, c, w]:
        battle.add_squad(s)
    var tracker := EngagementTracker.new()
    var engagement := tracker.commit([&"p1_a", &"p2_x"])
    x.take_wound(0, false)
    battle.remove_squad(&"p2_x")
    _check(tracker.engagement_of(&"p2_x") == engagement and engagement.has_member(&"p2_x"),
        "a destroyed squad stays recorded as committed for the round")
    tracker.mark_resolved(engagement)
    var groups := EngagementRules.group(battle.get_squads(), tracker)
    _check(groups.is_empty(), "squads of a resolved engagement take no further part this round, though W touches A")
    print("        (the next error is expected)")
    _check(tracker.commit([&"p1_c", &"p1_a"]) == null, "nobody can be committed into a resolved engagement")
    var tm := _new_turn_manager()
    tracker.bind(tm)
    tm.start_game()
    _check(tracker.get_engagements().is_empty() and not tracker.is_committed(&"p1_a") and not tracker.is_committed(&"p2_x"),
        "the record resets when a round starts")
    _check_eq(tracker.round_number, 1, "for the new round")
    var next_round := EngagementRules.group(battle.get_squads(), tracker)
    _check_eq(next_round.map(func(g): return g.squads.map(func(s): return s.squad_id)), [[&"p1_a", &"p2_w"]],
        "next round, A and W's contact is an ongoing engagement; friendly C does not join it")
    tm.free()


func test_main_owns_a_round_long_tracker() -> void:
    var main: Node = await _load_main()
    _check(main.engagements is EngagementTracker, "Main owns the engagement tracker")
    _check_eq(main.engagements.round_number, 1, "bound to the turn manager: reset for round 1")
    main.queue_free()
    await process_frame


# --- Task 2.3 stage 4: Charge phase ---

## A battle advanced to the Charge phase, with a ChargeController whose dice
## are scripted. Free with _free_charge_fixture.
func _charge_fixture(squads: Array, rolls: Array[int] = [], terrain: TerrainMap = null, before_start := Callable()) -> Dictionary:
    var battle := BattleState.new()
    for squad in squads:
        battle.add_squad(squad)
    var tm := _new_turn_manager()
    var activation := ActivationController.new()
    activation.bind(battle, tm)
    var tracker := EngagementTracker.new()
    tracker.bind(tm)
    activation.engagements = tracker  # as in Main: commitment restricts activation
    var charge := ChargeController.new()
    charge.bind(tm, activation, battle, tracker, Vector2(48.0, 32.0))
    charge.terrain = terrain
    charge.dice = ScriptedDice.new(rolls)
    var movement := MovementController.new()
    movement.bind(battle, tm, Vector2(48.0, 32.0))
    movement.activation = activation
    movement.terrain = terrain
    var f := {"battle": battle, "tm": tm, "activation": activation, "tracker": tracker, "charge": charge, "movement": movement}
    if before_start.is_valid():
        before_start.call(f)
    tm.start_game()
    _complete_phase(activation, battle, tm)
    _complete_phase(activation, battle, tm)
    return f


func _free_charge_fixture(f: Dictionary) -> void:
    for key in ["tm", "activation", "charge", "movement"]:
        f[key].free()


## Activates `squad` in the current phase, first letting squads of the player
## whose turn it is hold (activate and end) until `squad`'s player may act.
func _activate_squad(f: Dictionary, squad: SquadState) -> bool:
    for i in 12:
        if f.activation.can_activate(squad) == ActivationController.Result.OK:
            f.activation.activate(squad)
            return true
        var other: SquadState = null
        for state in f.battle.get_squads():
            if state != squad and f.activation.can_activate(state) == ActivationController.Result.OK:
                other = state
                break
        if other == null:
            return false
        f.activation.activate(other)
        f.activation.end_activation()
    return false


func test_charge_eligibility() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 5.0)])
    var shaken := _formation(&"p1_s", P1, [Vector2(10.0, 10.0)])
    var regrouped := _formation(&"p1_r", P1, [Vector2(10.0, 15.0)])
    var engaged := _formation(&"p1_e", P1, [Vector2(10.0, 25.0)])
    var x := _formation(&"p2_x", P2, [Vector2(30.0, 5.0)])
    var y := _formation(&"p2_y", P2, [Vector2(11.0, 25.0)])
    shaken.morale_status = SquadState.MoraleStatus.SHAKEN
    regrouped.morale_restricted_this_turn = true
    var f := _charge_fixture([a, shaken, regrouped, engaged, x, y])
    _check_eq(f.tm.current_phase, Phase.CHARGE, "in the Charge phase")
    _check_eq([f.tm.get_remaining_activations(P1), f.tm.get_remaining_activations(P2)], [1, 1],
        "only A and X may declare: Shaken, restricted and already-engaged squads may not")
    for squad in [shaken, regrouped, engaged, y]:
        _check(not f.activation.is_squad_eligible(squad, Phase.CHARGE), "%s cannot charge" % squad.squad_id)
    var broken := _formation(&"p1_b", P1, [Vector2(40.0, 30.0)])
    broken.morale_status = SquadState.MoraleStatus.BROKEN
    _check(not ChargeRules.can_declare_any(broken, f.battle.get_squads(), f.tracker), "a Broken squad cannot charge")
    _check(ChargeRules.can_declare_any(a, f.battle.get_squads(), f.tracker), "a Steady, unengaged squad can")
    _free_charge_fixture(f)


func test_charge_phase_alternates_activations() -> void:
    var squads := [_formation(&"p1_a", P1, [Vector2(5.0, 5.0)]), _formation(&"p1_b", P1, [Vector2(5.0, 9.0)]),
        _formation(&"p2_x", P2, [Vector2(40.0, 5.0)]), _formation(&"p2_y", P2, [Vector2(40.0, 9.0)])]
    var f := _charge_fixture(squads)
    var order := []
    for i in 4:
        order.append(f.activation.get_active_player())
        var next: SquadState = null
        for state in f.battle.get_squads():
            if f.activation.can_activate(state) == ActivationController.Result.OK:
                next = state
                break
        f.activation.activate(next)
        f.activation.end_activation()
    _check_eq(order, [P1, P2, P1, P2], "players alternate Charge activations, priority first")
    _check_eq([f.tm.current_phase, f.tm.turn_number], [Phase.MOVEMENT, 2],
        "the phase ends once every eligible squad has activated (Assault and Consolidation have nothing to do)")
    _free_charge_fixture(f)


func test_charge_declaration_checks() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var friend := _formation(&"p1_f", P1, [Vector2(10.0, 20.0)])
    var near := _formation(&"p2_n", P2, [Vector2(23.0, 10.0)])
    var far := _formation(&"p2_far", P2, [Vector2(23.01, 20.0)])
    var f := _charge_fixture([a, friend, near, far], [6])
    _check_eq(f.charge.declare_charge(a, near), ChargeRules.Result.NOT_ACTIVATED, "only the activated squad may declare")
    _activate_squad(f, a)
    _check_eq(f.charge.declare_charge(a, friend), ChargeRules.Result.OWN_SQUAD, "not a friendly squad")
    _check_eq(f.charge.declare_charge(a, null), ChargeRules.Result.NO_TARGET, "a target is required")
    _check_eq(f.charge.declare_charge(a, far), ChargeRules.Result.OUT_OF_RANGE,
        "beyond M + 6 (12.01 edge to edge from every model) is refused")
    _check(f.activation.is_active_squad(a) and f.charge.dice.rolls.size() == 1,
        "refused declarations neither spend the activation nor roll")
    _check_eq(a.board_position, Vector2(10.0, 10.0), "nor move anything")
    _check_eq(f.charge.declare_charge(a, near), ChargeRules.Result.OK, "exactly M + 6 away may be declared")
    _check(f.charge.last_result.succeeded, "and a 6 reaches it exactly")
    _check(f.activation.has_activated(a) and not f.activation.is_active_squad(a), "an accepted declaration spends the activation")
    _free_charge_fixture(f)


func test_charge_roll_distance_and_fresh_allowance() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(10.0, 12.0)])
    var x := _formation(&"p2_x", P2, [Vector2(22.0, 10.0)])
    var battle_rolls: Array[int] = [3]
    var f := _charge_fixture([a, x], battle_rolls)
    a.get_model(0).movement_used = 6.0
    a.get_model(1).movement_used = 6.0
    a.movement_complete = true
    var starts := a.get_living_models().map(func(m): return m.position)
    _activate_squad(f, a)
    _check_eq(f.charge.declare_charge(a, x), ChargeRules.Result.OK, "declared")
    var result: ChargeResult = f.charge.last_result
    _check_eq([result.roll, result.distance], [3, 9.0], "one D6 for the squad: M 6 + 3 = 9")
    _check(f.charge.dice.rolls.is_empty(), "exactly one die rolled")
    var leader_moved: float = a.get_model(0).position.distance_to(starts[0])
    _check(absf(leader_moved - 9.0) < 0.001, "the unobstructed leader moves its full 9 despite a spent Movement allowance: %.4f" % leader_moved)
    for model in a.get_living_models():
        var moved: float = model.position.distance_to(starts[model.model_id])
        _check(moved <= 9.0 + 0.001, "model %d moves no further than 9: %.4f" % [model.model_id, moved])
        _check_eq(model.movement_used, 6.0, "and the charge did not touch its Movement accounting")
    _check(not result.succeeded, "11 away (within the M + 6 limit) but a roll of 3: the charge fails")
    _check(not f.tracker.is_committed(&"p1_a") and not f.tracker.is_committed(&"p2_x"), "a failed charge commits nobody")
    _check(f.activation.has_activated(a), "but still spends the activation")
    _free_charge_fixture(f)


func test_successful_charge_commits_and_locks_target() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(10.0, 12.0)])
    var x := _formation(&"p2_x", P2, [Vector2(19.0, 10.0), Vector2(19.0, 11.0)])
    var spare := _formation(&"p2_s", P2, [Vector2(40.0, 30.0)])
    var spare2 := _formation(&"p2_t", P2, [Vector2(44.0, 30.0)])
    var f := _charge_fixture([a, spare, x, spare2], [4])
    _check(_activate_squad(f, a), "A activates")
    var p2_waiting: int = f.tm.get_remaining_activations(P2)
    _check_eq(f.charge.declare_charge(a, x), ChargeRules.Result.OK, "declared")
    var result: ChargeResult = f.charge.last_result
    _check(result.succeeded and result.models_in_contact >= 1, "contact with the declared target: success")
    _check(EngagementRules.squads_in_contact(a, x), "the squads are in base contact")
    var engagement: EngagementTracker.Engagement = f.tracker.engagement_of(&"p1_a")
    _check(engagement != null and engagement == f.tracker.engagement_of(&"p2_x"), "charger and target committed to one engagement")
    _check_eq(engagement.origin, EngagementTracker.Origin.CHARGE, "a charging engagement")
    _check_eq([f.tracker.charge_target_of(&"p1_a"), f.tracker.attack_target_of(&"p1_a")], [&"p2_x", &"p2_x"], "target locked")
    _check_eq(f.tm.get_remaining_activations(P2), p2_waiting - 1, "the charged squad loses its waiting Charge activation")
    _check_eq(f.activation.can_activate(x), ActivationController.Result.ENGAGED, "and cannot declare a charge of its own: it is engaged")
    _check(_no_overlaps(f.battle.get_squads()), "no overlaps")
    _free_charge_fixture(f)


func test_charge_models_head_for_their_fixed_nearest_target_model() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 8.0), Vector2(10.0, 14.0)])
    var x := _formation(&"p2_x", P2, [Vector2(16.0, 8.0), Vector2(16.0, 14.0)])
    _check_eq(ChargeRules.nearest_target_model(a.get_model(0), x), x.get_model(0), "upper model's nearest is X0")
    _check_eq(ChargeRules.nearest_target_model(a.get_model(1), x), x.get_model(1), "lower model's nearest is X1")
    var tie := _formation(&"p2_t", P2, [Vector2(13.0, 5.0), Vector2(13.0, 11.0)])
    _check_eq(ChargeRules.nearest_target_model(a.get_model(0), tie), tie.get_model(0), "an exact tie goes to the lower model_id")
    var f := _charge_fixture([a, x], [6])
    _activate_squad(f, a)
    f.charge.declare_charge(a, x)
    _check(ModelPlacement.models_in_contact(a.get_model(0), x.get_model(0)), "A0 ends on X0")
    _check(ModelPlacement.models_in_contact(a.get_model(1), x.get_model(1)), "A1 ends on X1")
    _free_charge_fixture(f)


func test_charge_difficult_terrain_doubles() -> void:
    var mud := _terrain([_piece(_rect_poly(12.0, 0.0, 16.0, 30.0), PackedVector2Array(), TerrainPiece.Cover.NONE, true)])
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(20.0, 10.0)])
    var f := _charge_fixture([a, x], [3], mud)
    _activate_squad(f, a)
    f.charge.declare_charge(a, x)
    _check(not f.charge.last_result.succeeded, "9 would reach contact in the open, but 4 of mud costs 8")
    _check(a.board_position.distance_to(Vector2(15.5, 10.0)) < 0.001,
        "2 to the mud, then 3.5 inside it for the remaining 7: %s" % a.board_position)
    _free_charge_fixture(f)


func test_charge_respects_impassable_terrain_board_and_collision() -> void:
    var wall := _terrain([_piece(PackedVector2Array(), PackedVector2Array(), TerrainPiece.Cover.NONE, false, _rect_poly(14.0, 0.0, 14.5, 30.0))])
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(10.0, 11.0)])
    var x := _formation(&"p2_x", P2, [Vector2(18.0, 10.0)])
    var f := _charge_fixture([a, x], [6], wall)
    _activate_squad(f, a)
    f.charge.declare_charge(a, x)
    _check(not f.charge.last_result.succeeded, "a full-height wall blocks the charge")
    _check(ModelPlacement.layout_errors(f.battle.get_squads(), Vector2(48.0, 32.0), wall).is_empty(),
        "no base overlaps the wall, another base, or the board edge")
    _check(a.get_model(0).position.x <= 13.5 + 0.0001, "the charger stops at the wall: %s" % a.get_model(0).position)
    _free_charge_fixture(f)
    var edge := _formation(&"p1_e", P1, [Vector2(1.0, 30.0), Vector2(3.0, 30.0)])
    var target := _formation(&"p2_t", P2, [Vector2(1.0, 20.0)])
    var g := _charge_fixture([edge, target], [6])
    _activate_squad(g, edge)
    g.charge.declare_charge(edge, target)
    for model in edge.get_living_models():
        _check(ModelPlacement.base_on_board(model.position, 0.5, Vector2(48.0, 32.0)), "every base stays on the board")
    _check(_no_overlaps(g.battle.get_squads()), "charging models crowding one target never overlap")
    _free_charge_fixture(g)


func test_charge_never_touches_a_non_target_enemy() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var screen := _formation(&"p2_z", P2, [Vector2(14.0, 10.3)])
    var x := _formation(&"p2_x", P2, [Vector2(18.0, 10.0)])
    var worst := [INF]
    var observer := func(positions: Dictionary) -> void:
        worst[0] = minf(worst[0], positions[0].distance_to(screen.board_position) - 1.0)
    SquadMover.plan_charge(a, x, 12.0, [a, screen, x], null, Vector2(48.0, 32.0), observer)
    _check(worst[0] > ModelPlacement.ENGAGEMENT_CONTACT + ModelPlacement.CONTACT_TOLERANCE,
        "at no step does the charger come within contact range of the screening enemy: closest gap %.5f" % worst[0])
    var f := _charge_fixture([a, screen, x], [6])
    _activate_squad(f, a)
    f.charge.declare_charge(a, x)
    _check(not EngagementRules.squads_in_contact(a, screen), "the charge ends without touching the screen")
    _check(not f.tracker.is_committed(&"p2_z"), "and the screen is not drawn into any engagement")
    _check(f.charge.last_result.succeeded, "the charger slides past it and still reaches its target")
    _free_charge_fixture(f)
    # A non-target squad already in another engagement is never merged in.
    var b := _formation(&"p1_b", P1, [Vector2(10.0, 20.0)])
    var busy := _formation(&"p2_busy", P2, [Vector2(16.0, 20.0)])
    var holder := _formation(&"p1_h", P1, [Vector2(17.0, 20.0)])
    var t := _formation(&"p2_t", P2, [Vector2(16.0, 22.5)])
    var g := _charge_fixture([b, busy, holder, t, _formation(&"p1_zz", P1, [Vector2(1.0, 31.0)]),
        _formation(&"p2_zz", P2, [Vector2(47.0, 31.0)])], [6])  # reserves keep the Charge phase open
    var before: int = g.tracker.get_engagements().size()
    _activate_squad(g, b)
    g.charge.declare_charge(b, t)
    _check(not EngagementRules.squads_in_contact(b, busy), "the charger keeps clear of the other engagement's squad")
    _check(g.tracker.engagement_of(&"p2_busy") == null or not g.tracker.engagement_of(&"p2_busy").has_member(&"p1_b"),
        "and no engagement is merged by incidental contact")
    _check_eq(g.tracker.get_engagements().size(), before + (1 if g.charge.last_result.succeeded else 0), "only the declared charge commits")
    _free_charge_fixture(g)


func test_charge_into_an_existing_engagement_joins_it() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var b := _formation(&"p1_b", P1, [Vector2(10.0, 14.0)])
    var x := _formation(&"p2_x", P2, [Vector2(16.0, 12.0), Vector2(16.0, 11.0)])
    var y := _formation(&"p2_y", P2, [Vector2(40.0, 30.0)])
    var f := _charge_fixture([a, b, x, y, _formation(&"p1_zz", P1, [Vector2(1.0, 31.0)])], [6, 6])  # a reserve keeps the phase open
    _activate_squad(f, a)
    f.charge.declare_charge(a, x)
    var engagement: EngagementTracker.Engagement = f.tracker.engagement_of(&"p2_x")
    _check(engagement != null, "A's charge engages X")
    _activate_squad(f, b)
    _check_eq(f.charge.declare_charge(b, x), ChargeRules.Result.OK, "B may charge X, already in an engagement")
    _check(f.charge.last_result.succeeded, "B reaches X")
    _check(f.tracker.engagement_of(&"p1_b") == engagement and engagement.members.size() == 3, "B joins the same engagement")
    _check_eq(engagement.charge_order, 1, "which keeps its original charge order")
    _check_eq(f.tracker.attack_target_of(&"p1_b"), &"p2_x", "B is locked to X")
    _free_charge_fixture(f)


func test_engaged_squads_cannot_charge() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(16.0, 10.0)])
    var other := _formation(&"p2_o", P2, [Vector2(20.0, 20.0)])
    var f := _charge_fixture([a, x, other], [6])
    _activate_squad(f, a)
    f.charge.declare_charge(a, x)
    _check(f.tracker.is_committed(&"p1_a"), "A charged")
    _check_eq(ChargeRules.validate(a, other, Phase.CHARGE, true, f.battle.get_squads(), f.tracker),
        ChargeRules.Result.ALREADY_ENGAGED, "a committed squad cannot declare another charge this round")
    var in_contact := _formation(&"p1_c", P1, [Vector2(30.0, 5.0)])
    var touching := _formation(&"p2_t", P2, [Vector2(31.0, 5.0)])
    _check_eq(ChargeRules.validate(in_contact, other, Phase.CHARGE, true, [in_contact, touching, other], f.tracker),
        ChargeRules.Result.ALREADY_ENGAGED, "a squad already in base contact (an ongoing engagement) cannot charge")
    _free_charge_fixture(f)


func test_charge_is_deterministic() -> void:
    var outcomes := []
    for reverse in [false, true]:
        var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(9.0, 11.0), Vector2(11.0, 11.0), Vector2(10.0, 12.0)])
        var x := _formation(&"p2_x", P2, [Vector2(17.0, 11.0), Vector2(17.0, 12.0)])
        var z := _formation(&"p2_z", P2, [Vector2(14.0, 13.5)])
        if reverse:
            a._models.reverse()
            x._models.reverse()
        var f := _charge_fixture([z, x, a] if reverse else [a, x, z], [5])
        _activate_squad(f, a)
        f.charge.declare_charge(a, x)
        outcomes.append([a.get_living_models().map(func(m): return [m.model_id, m.position]), f.charge.last_result.succeeded])
        _check(_no_overlaps(f.battle.get_squads()), "no overlaps")
        _free_charge_fixture(f)
    _check_eq(outcomes[0], outcomes[1], "the same charge gives the same result whatever the storage order")


func test_charge_in_main_scene() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    raider.board_position = Vector2(21.0, 16.0)
    main.charge.dice = ScriptedDice.new([6])
    # Every dice source is scripted. The Assault strikes leave an unsaved wound
    # for Player 1 to allocate, so the procedure waits for that input. With
    # random strike dice the round could instead finish in the same call and
    # the next round re-fight the engagement (see the test after this one).
    main.engagement.dice = ScriptedDice.new([6, 4, 3, 1, 4, 1, 6, 6, 6, 6, 2, 4, 2, 5, 2])
    main.morale.dice = ScriptedDice.new([])
    main.shooting.dice = ScriptedDice.new([])
    for i in 2:
        _complete_phase(main.activation, main.battle, main.turn_manager)
    _check_eq(main.turn_manager.current_phase, Phase.CHARGE, "Charge phase")
    main.activation.activate(line)
    main._on_squad_right_clicked(main.battle.get_squad(&"p1_line_squad"), Vector2.ZERO)
    _check_eq(_notice(main), "Cannot charge your own squad", "own squad refused with feedback")
    var reports := []
    main.charge.charge_resolved.connect(func(r): reports.append(HUD.format_charge_result(r)))
    var started := []
    main.engagement.engagement_started.connect(func(_e, squads): started.append(squads.map(func(s): return s.squad_id)))
    # Refinement 4.6: the first right-click previews, the second confirms.
    main._on_squad_right_clicked(raider, raider.board_position)
    main._on_squad_right_clicked(raider, raider.board_position)
    _check(not reports.is_empty() and reports[0].begins_with("Line Squad charges Raider Squad\nRolled 6: up to 12"),
        "the HUD's charge report: %s" % [reports])
    _check(main.charge.last_result.succeeded and reports[0].contains("engaged"), "a successful charge")
    _check_eq(started, [[&"p1_line_squad", &"p2_raider_squad"]],
        "the charged Raiders lose their activation, so the Assault procedure starts at once with the charge's engagement")
    _check_eq([main.turn_manager.turn_number, main.turn_manager.current_phase], [1, Phase.ASSAULT],
        "still round 1's Assault")
    _check(main.casualties.is_pending(), "waiting for Player 1 to allocate the Raiders' unsaved wounds")
    main.queue_free()
    await process_frame


## Regression for the formerly intermittent failure of test_charge_in_main_scene.
## If round 1's Assault leaves no unsaved wound (nothing waits for input) and
## the losing squad passes its assault-loss test, both squads stay in contact.
## Round 1 then ends in the same call, and round 2 begins at once (TurnManager
## allows one new round per synchronous chain). Both players' only squads are
## engaged, so round 2's activation phases have nothing to do and its Assault
## fights the ongoing engagement again. That is correct play, not a duplicate:
## two engagement_started events, one per round.
func test_charge_without_assault_casualties_fights_again_next_round() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    raider.board_position = Vector2(21.0, 16.0)
    main.charge.dice = ScriptedDice.new([6])
    # Round 1: seven strike rolls, no unsaved wound on either side. Round 2:
    # thirteen strike rolls, leaving unsaved wounds to allocate.
    main.engagement.dice = ScriptedDice.new([2, 3, 1, 3, 3, 3, 1, 3, 6, 1, 5, 5, 6, 3, 4, 6, 1, 3, 6, 2])
    # Round 1's assault-loss test: 1 + 4 = 5, passed.
    main.morale.dice = ScriptedDice.new([1, 4])
    main.shooting.dice = ScriptedDice.new([])
    for i in 2:
        _complete_phase(main.activation, main.battle, main.turn_manager)
    main.activation.activate(line)
    var started := []
    var unsaved_by_round := {}
    var loss_tests := []
    main.engagement.engagement_started.connect(func(_e, squads):
        started.append([main.turn_manager.turn_number, squads.map(func(s): return s.squad_id)]))
    main.engagement.strikes_rolled.connect(func(_e, results: Array[CombatResult]):
        var turn: int = main.turn_manager.turn_number
        for r in results:
            unsaved_by_round[turn] = unsaved_by_round.get(turn, 0) + r.get_unsaved_wounds())
    main.engagement.engagement_resolved.connect(func(outcome: EngagementOutcome):
        for t in outcome.loss_tests:
            loss_tests.append([main.turn_manager.turn_number, t.squad.squad_id, t.passed]))
    # Refinement 4.6: the first right-click previews, the second confirms.
    main._on_squad_right_clicked(raider, raider.board_position)
    main._on_squad_right_clicked(raider, raider.board_position)
    _check(main.charge.last_result.succeeded, "the charge succeeds")
    _check_eq(unsaved_by_round.get(1, -1), 0, "round 1: no unsaved wound, so nothing waits for allocation")
    _check_eq(loss_tests.size(), 1, "round 1's loser takes one assault-loss test")
    _check(not loss_tests.is_empty() and loss_tests[0][0] == 1 and loss_tests[0][2], "and passes it: %s" % [loss_tests])
    _check(EngagementRules.squads_in_contact(line, raider), "so the squads stay in contact")
    _check_eq(started, [[1, [&"p1_line_squad", &"p2_raider_squad"]], [2, [&"p1_line_squad", &"p2_raider_squad"]]],
        "the engagement is fought in round 1, then again as an ongoing engagement in round 2")
    _check_eq([main.turn_manager.turn_number, main.turn_manager.current_phase], [2, Phase.ASSAULT],
        "round 2's Assault, and no further round chained in the same call")
    _check(unsaved_by_round.get(2, 0) > 0 and main.casualties.is_pending(), "round 2 waits for wound allocation")
    main.queue_free()
    await process_frame


# --- Task 2.3 stage 5: casualty allocation queue ---

## A rolled melee strike by `attacker` on `target` with `unsaved` unsaved
## wounds (its dice are irrelevant to allocation).
func _strike(attacker: SquadState, target: SquadState, unsaved: int) -> CombatResult:
    var result := CombatResult.new()
    result.attack_type = CombatResult.AttackType.MELEE
    result.attacker_squad = attacker
    result.target_squad = target
    var model := CombatResult.ModelResult.new()
    model.model_name = "striker"
    model.eligibility = CombatResult.Eligibility.ELIGIBLE
    model.hits = unsaved
    model.wounds = unsaved
    model.weapon = _make_melee(unsaved)
    model.damages.resize(unsaved)
    model.damages.fill(1)
    result.model_results.append(model)
    return result


## A battle in an activation phase with a CountingActivation and an allocator.
func _queue_fixture(squads: Array) -> Dictionary:
    var battle := BattleState.new()
    for squad in squads:
        battle.add_squad(squad)
    var tm := _new_turn_manager()
    var activation := CountingActivation.new()
    activation.bind(battle, tm)
    var allocator := CasualtyAllocator.new()
    allocator.bind(activation, battle)
    tm.start_game()
    var log := {"prompts": [], "strikes": [], "queues": [], "resolved": []}
    allocator.allocation_required.connect(func(r, left): log.prompts.append([r.describe_strike(), r.get_allocating_player(), left]))
    allocator.strike_allocated.connect(func(r): log.strikes.append(r.strike_index))
    allocator.queue_resolved.connect(func(rs): log.queues.append(rs.size()))
    allocator.resolved.connect(func(r): log.resolved.append(r))
    return {"battle": battle, "tm": tm, "activation": activation, "allocator": allocator, "log": log}


func _free_queue_fixture(f: Dictionary) -> void:
    f.tm.free()
    f.activation.free()


func test_allocation_queue_runs_each_strike_by_its_defender() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(11.0, 10.0), Vector2(12.0, 10.0)])
    var b := _formation(&"p1_b", P1, [Vector2(10.0, 14.0)])
    var x := _formation(&"p2_x", P2, [Vector2(10.0, 11.0), Vector2(11.0, 11.0), Vector2(12.0, 11.0)])
    var y := _formation(&"p2_y", P2, [Vector2(10.0, 15.0)])
    var f := _queue_fixture([a, b, x, y])
    f.activation.activate(a)
    var strikes: Array[CombatResult] = [_strike(a, x, 2), _strike(x, a, 1), _strike(b, y, 0), _strike(y, a, 1)]
    _check(f.allocator.enqueue(strikes), "the queue starts")
    _check_eq([a.get_model_count(), x.get_model_count()], [3, 3], "no casualty is applied until the defender allocates it")
    _check_eq(f.log.prompts, [["p1_a's strike on p2_x (1 of 4)", P2, 2]],
        "the first prompt: Player 2 allocates the 2 wounds from A's strike on X")
    f.allocator.allocate_wound(0)
    f.allocator.allocate_wound(1)
    _check_eq(x.get_model_count(), 1, "X's two casualties applied")
    _check_eq(f.log.prompts.back(), ["p2_x's strike on p1_a (2 of 4)", P1, 1], "next, Player 1 allocates X's strike on A")
    f.allocator.allocate_wound(2)
    _check_eq(f.log.prompts.back(), ["p2_y's strike on p1_a (4 of 4)", P1, 1],
        "B's strike on Y had no unsaved wounds: no prompt, straight on to Y's strike")
    f.allocator.allocate_wound(1)
    _check_eq(f.log.strikes, [1, 2, 3, 4], "every strike is finished, in order")
    _check_eq(f.log.queues, [4], "the queue resolves once, with all four strikes")
    _check(f.log.resolved.is_empty(), "queue mode never emits the single-attack resolved signal")
    _check(not f.allocator.is_pending(), "nothing left pending")
    _check(f.activation.is_active_squad(a) and f.activation.end_calls == 0 and not f.activation.locked,
        "the queue neither locks nor ends any activation")
    _check(not a.lost_models_since_morale and not x.lost_models_since_morale, "melee casualties: no ordinary Morale flag")
    _check_eq([strikes[0].models_remaining, strikes[1].models_remaining, strikes[3].models_remaining], [1, 2, 1],
        "each strike records its target's survivors when it was allocated")
    _free_queue_fixture(f)


func test_allocation_queue_handles_destroyed_targets() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(11.0, 10.0)])
    var b := _formation(&"p1_b", P1, [Vector2(12.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(11.0, 11.0)])
    var f := _queue_fixture([a, b, x])
    var removed := []
    f.battle.squad_removed.connect(func(s): removed.append(s.squad_id))
    var strikes: Array[CombatResult] = [_strike(a, x, 2), _strike(b, x, 1), _strike(x, a, 1)]
    f.allocator.enqueue(strikes)
    # X has one model, so A's strike on it needs no choice.
    _check(x.is_destroyed(), "X falls to the first wound of A's strike, allocated automatically")
    _check_eq([strikes[0].wasted_wounds, strikes[0].target_destroyed], [1, true], "A's second wound is wasted")
    _check_eq(strikes[1].wasted_wounds, 1, "B's strike on the destroyed X is skipped: its wound is wasted")
    _check_eq(f.log.prompts.back(), ["p2_x's strike on p1_a (3 of 3)", P1, 1],
        "X's own strike, rolled before it fell, still has to be allocated")
    _check(removed.is_empty() and f.battle.get_squad(&"p2_x") == x, "a destroyed squad stays in the battle until the queue ends")
    _check_eq(f.allocator.allocate_wound(1), DamageRules.AllocationResult.OK, "Player 1 allocates it")
    _check_eq(removed, [&"p2_x"], "then the destroyed squad is removed, once")
    _check_eq(f.log.queues, [3], "and the queue resolves")
    _free_queue_fixture(f)


func test_allocation_queue_guards() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(11.0, 10.0), Vector2(12.0, 10.0)])
    var f := _queue_fixture([a, x])
    var empty: Array[CombatResult] = []
    _check(f.allocator.enqueue(empty) and f.log.queues == [0], "an empty queue resolves at once")
    var quiet: Array[CombatResult] = [_strike(a, x, 0), _strike(x, a, 0)]
    f.allocator.enqueue(quiet)
    _check(f.log.prompts.is_empty() and f.log.queues == [0, 2], "strikes with nothing to allocate finish without prompts")
    var pending: Array[CombatResult] = [_strike(a, x, 1)]
    f.allocator.enqueue(pending)
    _check(f.allocator.is_pending() and f.allocator.is_queue_active(), "a strike awaits allocation")
    print("        (the next error is expected)")
    _check(not f.allocator.enqueue(quiet), "a second queue is refused while one is pending")
    var shooting := ShootingController.new()
    shooting.bind(f.tm, f.activation, f.battle, f.allocator)
    _check_eq(shooting.order_shot(a, x), ShootingRules.OrderResult.ALLOCATION_PENDING, "no shooting while a queue is pending")
    _check_eq(f.allocator.allocate_wound(7), DamageRules.AllocationResult.UNKNOWN_MODEL, "invalid allocations are refused as before")
    f.allocator.allocate_wound(0)
    _check(not f.allocator.is_pending(), "done")
    shooting.free()
    _free_queue_fixture(f)


func test_allocation_panel_identifies_the_strike() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var strikes: Array[CombatResult] = [_strike(line, raider, 1), _strike(raider, line, 2)]
    main.casualties.enqueue(strikes)
    var panel: AllocationPanel = main.hud.allocation_panel
    _check(panel.visible, "the allocation panel opens")
    var asked := func() -> Array: return [main.hud.move_box.heading.text, main.hud.move_box.instruction.text]
    _check_eq(asked.call(), ["Player 2: allocate 1 wound", "Line Squad's strike (1 of 2) on Raider Squad."],
        "it names the allocating player, the attacker, the target and the strike")
    panel.get_button(raider.get_living_models()[0].model_id).pressed.emit()
    _check_eq(asked.call(), ["Player 1: allocate 2 wounds", "Raider Squad's strike (2 of 2) on Line Squad."],
        "then the other player allocates the next strike")
    panel.get_button(line.get_living_models()[1].model_id).pressed.emit()
    panel.get_button(line.get_living_models()[1].model_id).pressed.emit()
    _check(not panel.visible, "closed once the queue is done")
    _check_eq(main.turn_manager.current_phase, Phase.MOVEMENT, "no activation or phase was ended by the queue")
    main.queue_free()
    await process_frame


# --- Task 2.3 stage 6: Assault procedure, declarations, simultaneous strikes ---

## A battle with charge and engagement controllers bound, advanced to the
## Charge phase. Strike dice are `strike_rolls` (scripted) or a seeded roller.
func _engagement_fixture(squads: Array, strike_rolls: Array[int] = [], seeded := false, morale_rolls: Array[int] = [],
        with_consolidation := false) -> Dictionary:
    var log := {"started": [], "asked": [], "rolled": [], "fought": [], "prompts": [], "resolved": []}
    var bind_engagement := func(f: Dictionary) -> void:
        var allocator := CasualtyAllocator.new()
        allocator.bind(f.activation, f.battle)
        var engagement := EngagementController.new()
        engagement.bind(f.tm, f.battle, f.tracker, allocator)
        engagement.dice = DiceRoller.new(11) if seeded else ScriptedDice.new(strike_rolls)
        f["allocator"] = allocator
        f["engagement"] = engagement
        var morale := MoraleController.new()
        morale.bind(f.battle, f.tm, f.activation, Vector2(48.0, 32.0))
        morale.dice = ScriptedDice.new(morale_rolls) if not morale_rolls.is_empty() else DiceRoller.new(5)
        engagement.morale = morale
        f["morale"] = morale
        engagement.engagement_resolved.connect(func(o): log.resolved.append(o))
        if with_consolidation:
            var consolidation := ConsolidationController.new()
            consolidation.bind(f.tm, f.battle, f.tracker, engagement, Vector2(48.0, 32.0))
            f["consolidation"] = consolidation
        engagement.engagement_started.connect(func(e, sq): log.started.append(sq.map(func(s): return s.squad_id)))
        engagement.target_declaration_required.connect(func(sq, _o): log.asked.append(sq.squad_id))
        engagement.strikes_rolled.connect(func(_e, rs): log.rolled.append(rs.map(func(r): return [r.attacker_squad.squad_id, r.target_squad.squad_id])))
        engagement.engagement_fought.connect(func(e, _rs): log.fought.append(e.id))
        allocator.allocation_required.connect(func(r, left): log.prompts.append([r.describe_strike(), r.get_allocating_player(), left]))
    # A far-off reserve per player keeps the Charge phase open (each can still
    # declare) until the test ends it, so set-up happens before Assault.
    var all := squads.duplicate()
    all.append(_formation(&"p1_zz_reserve", P1, [Vector2(1.0, 31.0)]))
    all.append(_formation(&"p2_zz_reserve", P2, [Vector2(47.0, 31.0)]))
    var f := _charge_fixture(all, [], null, bind_engagement)
    f["log"] = log
    return f


func _free_engagement_fixture(f: Dictionary) -> void:
    f.engagement.free()
    f.morale.free()
    if f.has("consolidation"):
        f.consolidation.free()
    _free_charge_fixture(f)


## Ends every remaining Charge activation (each squad holds).
func _finish_charge_phase(f: Dictionary) -> void:
    if f.tm.current_phase == Phase.CHARGE:
        _complete_phase(f.activation, f.battle, f.tm)


## Allocates every pending wound to the first living model, until nothing is
## pending (strikes of later engagements included).
func _drain_allocations(f: Dictionary) -> void:
    for i in 200:
        if not f.allocator.is_pending():
            return
        var target: SquadState = f.allocator.get_pending_result().target_squad
        f.allocator.allocate_wound(target.get_living_models()[0].model_id)



func test_engagement_discovery_and_resolution_order() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 5.0)])
    var x := _formation(&"p2_x", P2, [Vector2(11.0, 5.0)])
    var b := _formation(&"p1_b", P1, [Vector2(10.0, 12.0)])
    var y := _formation(&"p2_y", P2, [Vector2(11.0, 12.0)])
    var c := _formation(&"p1_c", P1, [Vector2(30.0, 5.0)])
    var z := _formation(&"p2_z", P2, [Vector2(31.0, 5.0)])
    var d := _formation(&"p1_d", P1, [Vector2(30.0, 20.0)])
    var w := _formation(&"p2_w", P2, [Vector2(31.0, 20.0)])
    var f := _engagement_fixture([a, x, b, y, c, z, d, w], [], true)
    # Successful charges, in this order: B into Y, then A into X.
    f.tracker.record_charge(&"p1_b", &"p2_y")
    f.tracker.record_charge(&"p1_a", &"p2_x")
    var order: Array = f.engagement.discover_engagements().map(func(e): return e.members.duplicate())
    _check_eq(order.size(), 4, "two charging and two ongoing engagements")
    _check_eq(order.slice(0, 2), [[&"p2_y", &"p1_b"], [&"p2_x", &"p1_a"]], "charging engagements first, in charge order")
    _check_eq(order.slice(2), [[&"p1_c", &"p2_z"], [&"p1_d", &"p2_w"]], "then ongoing ones, by first squad in turn order")
    _check(f.tracker.is_committed(&"p1_c") and f.tracker.engagement_of(&"p2_z").origin == EngagementTracker.Origin.ONGOING,
        "ongoing contact is committed explicitly when the Assault phase discovers it")
    _free_engagement_fixture(f)


func test_assault_fights_engagements_in_order_and_completes_the_phase() -> void:
    # Two models a side in the first engagement, so its strikes need the
    # defenders' choices (one-model targets would be allocated automatically).
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 5.0), Vector2(10.0, 6.0)])
    var x := _formation(&"p2_x", P2, [Vector2(11.0, 5.0), Vector2(11.0, 6.0)])
    var c := _formation(&"p1_c", P1, [Vector2(30.0, 5.0)])
    var z := _formation(&"p2_z", P2, [Vector2(31.0, 5.0)])
    var sixes: Array[int] = [6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6]
    var f := _engagement_fixture([a, x, c, z], sixes)
    _check_eq(f.tm.current_phase, Phase.CHARGE, "set-up in the Charge phase")
    _finish_charge_phase(f)
    _check_eq(f.tm.current_phase, Phase.ASSAULT, "the Assault procedure is running")
    _check_eq(f.tm.state, TurnManager.State.PROCEDURE_IN_PROGRESS, "as a procedure phase")
    _check_eq(f.log.started, [[&"p1_a", &"p2_x"]], "the first engagement started; the second waits")
    _check(f.allocator.is_pending(), "its strikes await allocation")
    for squad in [a, x, c, z]:
        _check_eq(f.activation.can_activate(squad), ActivationController.Result.NOT_IN_PHASE, "no squad activates meanwhile")
    print("        (the next error is expected)")
    _check(not f.tm.complete_procedure_phase(Phase.CHARGE), "nothing else can end the phase early")
    _check_eq(f.tm.current_phase, Phase.ASSAULT, "still in Assault")
    _drain_allocations(f)
    _check_eq(f.log.started, [[&"p1_a", &"p2_x"], [&"p1_c", &"p2_z"]], "both engagements fought, one after the other")
    _check_eq(f.log.fought.size(), 2, "each finished once")
    _check_eq([f.tm.current_phase, f.tm.turn_number], [Phase.MOVEMENT, 2], "then Assault completes and the round ends")
    _free_engagement_fixture(f)


func test_target_declarations_before_any_strike() -> void:
    # A, B (P1) and X, Y (P2) all in mutual contact: one ongoing engagement in
    # which every squad has two possible targets.
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var b := _formation(&"p1_b", P1, [Vector2(11.0, 11.0)])
    var x := _formation(&"p2_x", P2, [Vector2(11.0, 10.0)])
    var y := _formation(&"p2_y", P2, [Vector2(10.0, 11.0)])
    var f := _engagement_fixture([a, b, x, y], [], true)
    _finish_charge_phase(f)
    _check_eq(f.log.asked, [&"p1_a"], "Player 1 (priority) declares first")
    _check(f.log.rolled.is_empty() and not f.allocator.is_pending(), "nothing is rolled while declarations are awaited")
    _check(not f.engagement.declare_target(x, a), "only the squad whose turn it is may declare")
    _check(not f.engagement.declare_target(a, b), "a friendly squad is not a valid target")
    _check(f.engagement.declare_target(a, y), "A declares Y")
    _check_eq(f.tracker.attack_target_of(&"p1_a"), &"p2_y", "A's target is recorded")
    _check_eq(f.log.asked, [&"p1_a", &"p2_x"], "then Player 2")
    f.engagement.declare_target(x, b)
    f.engagement.declare_target(b, x)
    _check(f.log.rolled.is_empty(), "still nothing rolled before the last declaration")
    f.engagement.declare_target(y, a)
    _check_eq(f.log.asked, [&"p1_a", &"p2_x", &"p1_b", &"p2_y"], "players alternated, squads in squad_id order")
    _check_eq(f.log.rolled, [[[&"p1_a", &"p2_y"], [&"p2_x", &"p1_b"], [&"p1_b", &"p2_x"], [&"p2_y", &"p1_a"]]],
        "every strike rolled once all four declared, each at its declared target, in turn order")
    _drain_allocations(f)
    _free_engagement_fixture(f)


func test_locked_and_automatic_targets() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var b := _formation(&"p1_b", P1, [Vector2(11.0, 11.0)])
    var x := _formation(&"p2_x", P2, [Vector2(11.0, 10.0)])
    var y := _formation(&"p2_y", P2, [Vector2(10.0, 11.0)])
    var lone := _formation(&"p1_l", P1, [Vector2(30.0, 10.0)])
    var foe := _formation(&"p2_f", P2, [Vector2(31.0, 10.0)])
    var f := _engagement_fixture([a, b, x, y, lone, foe], [], true)
    f.tracker.record_charge(&"p1_a", &"p2_x")
    _finish_charge_phase(f)
    _check(&"p1_a" not in f.log.asked, "a charger is never asked: it keeps its charge target")
    _check_eq(f.tracker.attack_target_of(&"p1_a"), &"p2_x", "locked to X")
    _check(not f.engagement.declare_target(a, y), "and cannot be retargeted")
    _check_eq(f.log.asked, [&"p2_x"], "the others declare, starting with X")
    f.engagement.declare_target(x, a)
    f.engagement.declare_target(b, y)
    f.engagement.declare_target(y, b)
    _check(&"p1_l" not in f.log.asked and &"p2_f" not in f.log.asked, "squads with one possible target are never asked")
    _check(f.log.rolled.size() >= 1 and [&"p1_l", &"p2_f"] not in f.log.rolled[0], "(the lone pair fights in its own engagement)")
    var lone_pair: Array = f.log.rolled.filter(func(r): return [&"p1_l", &"p2_f"] in r)
    _check(lone_pair.size() <= 1, "fought at most once")
    _drain_allocations(f)
    var all_strikes := []
    for r in f.log.rolled:
        all_strikes.append_array(r)
    _check([&"p1_l", &"p2_f"] in all_strikes and [&"p2_f", &"p1_l"] in all_strikes,
        "each was assigned its only possible target automatically: %s" % [all_strikes])
    _free_engagement_fixture(f)


func test_engagement_attack_eligibility() -> void:
    # P1 squad: m0 in contact; m1 0.9 from m0 (support); m2 1.1 from m0 (too
    # far); m3 in contact but without a melee weapon.
    var squad := _formation(&"p1_s", P1, [Vector2(10.0, 10.0), Vector2(10.0, 8.1), Vector2(7.9, 10.0), Vector2(11.0, 11.0)])
    squad.get_model(3).definition.melee_weapon = null
    var enemy := _formation(&"p2_e", P2, [Vector2(11.0, 10.0)])
    var eligible := AssaultRules.engagement_eligible(squad, [enemy])
    _check_eq(eligible.map(func(m): return m.model_id), [0, 1], "contact, and support within 1.0 edge to edge")
    _check_eq(AssaultRules.engagement_eligibility(squad.get_model(2), eligible), CombatResult.Eligibility.NOT_ENGAGED, "1.1 away: no support")
    _check_eq(AssaultRules.engagement_eligibility(squad.get_model(3), eligible), CombatResult.Eligibility.NO_MELEE_WEAPON, "no melee weapon")
    squad.morale_status = SquadState.MoraleStatus.BROKEN
    _check_eq(AssaultRules.engagement_eligible(squad, [enemy]).map(func(m): return m.model_id), [0],
        "a Broken squad fights only with models in contact: no support")
    squad.morale_status = SquadState.MoraleStatus.STEADY
    # Support comes only from the model's own squad.
    var helper := _formation(&"p1_h", P1, [Vector2(12.0, 10.0)])
    var near_helper := _formation(&"p1_n", P1, [Vector2(12.0, 11.9)])
    _check_eq(AssaultRules.engagement_eligible(helper, [enemy]).size(), 1, "the other squad's model touches the enemy")
    _check(AssaultRules.engagement_eligible(near_helper, [enemy]).is_empty(),
        "being within 1.0 of another friendly squad's model in contact gives no support")
    squad.take_wound(0, false)
    _check_eq(AssaultRules.engagement_eligible(squad, [enemy]).map(func(m): return m.model_id), [],
        "dead models neither fight nor give support")


func test_simultaneous_strikes() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(11.0, 10.0)])
    # A: hit 6, wound 6; X: hit 6, wound 6 (no armour, no cover: no saves).
    var rolls: Array[int] = [6, 6, 6, 6]
    var f := _engagement_fixture([a, x], rolls)
    var rolled: Array[CombatResult] = []
    var alive_when_rolled := []
    f.engagement.strikes_rolled.connect(func(_e, rs):
        rolled.append_array(rs)
        alive_when_rolled.append([a.get_model_count(), x.get_model_count()]))
    _finish_charge_phase(f)
    _check(f.engagement.dice.rolls.is_empty(), "every hit and wound roll is made before allocation begins")
    _check_eq(alive_when_rolled, [[1, 1]], "and no casualty had been applied when both strikes were rolled")
    # One model a side: each wound is forced, so neither player is asked.
    _check(f.log.prompts.is_empty(), "both strikes allocated automatically")
    _check(x.is_destroyed(), "X falls")
    _check(a.is_destroyed(), "and A falls too: X was eligible when the exchange began, so it still strikes")
    _check_eq(rolled.map(func(r): return [r.describe_strike(), r.allocations.size()]),
        [["p1_a's strike on p2_x (1 of 2)", 1], ["p2_x's strike on p1_a (2 of 2)", 1]], "each strike allocated in order")
    _free_engagement_fixture(f)


func test_engagement_strikes_keep_existing_combat_rules() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(11.0, 10.0)])
    a.morale_status = SquadState.MoraleStatus.SHAKEN
    var f := _engagement_fixture([a, x], [], true)
    var rolled := []
    f.engagement.strikes_rolled.connect(func(_e, rs): rolled.append_array(rs))
    _finish_charge_phase(f)
    _check_eq(rolled[0].hit_target, a.data.profile.quality + 1, "a Shaken squad keeps its +1 hit penalty")
    _check_eq(rolled[1].hit_target, x.data.profile.quality, "a Steady one does not")
    _check(rolled[0].target_cover == TerrainPiece.Cover.NONE and rolled[0].attack_type == CombatResult.AttackType.MELEE,
        "cover and attack type recorded as for any melee strike")
    _drain_allocations(f)
    _check(not a.lost_models_since_morale and not x.lost_models_since_morale, "melee casualties: no ordinary Morale flag")
    _free_engagement_fixture(f)


func test_engagement_in_main_scene() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    raider.board_position = Vector2(19.0, 16.0)
    main.charge.dice = ScriptedDice.new([6])
    main.engagement.dice = DiceRoller.new(4)
    var fought := []
    main.engagement.engagement_fought.connect(func(e, rs): fought.append([e.members.duplicate(), rs.size()]))
    var rolled := []
    main.engagement.strikes_rolled.connect(func(_e, rs): rolled.append(HUD.format_strikes(rs)))
    for i in 2:
        _complete_phase(main.activation, main.battle, main.turn_manager)
    main.activation.activate(line)
    # Refinement 4.6: the first right-click previews, the second confirms.
    main._on_squad_right_clicked(raider, raider.board_position)
    main._on_squad_right_clicked(raider, raider.board_position)
    _check(main.charge.last_result.succeeded, "the Line Squad charges home")
    _check_eq(main.turn_manager.current_phase, Phase.ASSAULT, "the Assault procedure runs")
    _check(not rolled.is_empty() and rolled[0].begins_with("Strikes (all rolled before casualties):"), "the HUD lists the rolled strikes")
    var panel: AllocationPanel = main.hud.allocation_panel
    var guard := 0
    while main.casualties.is_pending() and main.turn_manager.turn_number == 1 and guard < 20:
        guard += 1
        _check(panel.visible and _prompt(main).contains(" strike ("), "each allocation names its strike: %s" % _prompt(main))
        var target: SquadState = main.casualties.get_pending_result().target_squad
        panel.get_button(target.get_living_models()[0].model_id).pressed.emit()
    _check(fought.size() >= 1, "the round's engagement was fought")
    _check_eq(fought[0][0], [&"p2_raider_squad", &"p1_line_squad"], "between the charger and its target")
    _check_eq(fought[0][1], 2, "two strikes: one each way")
    _check(main.turn_manager.turn_number >= 2, "the Assault phase completes and the round ends")
    _check(not main.hud.target_panel.visible, "no declaration left open")
    main.queue_free()
    await process_frame


# --- Task 2.3 stage 7: combat scoring and assault morale ---

## A melee strike by `attacker` on `target` whose allocations remove the
## models `removed_ids` of `target` (applied for real) and wound `hurt_ids`.
func _scored_strike(attacker: SquadState, target: SquadState, removed_ids: Array, hurt_ids: Array = []) -> CombatResult:
    var result := _strike(attacker, target, removed_ids.size() + hurt_ids.size())
    for model_id in removed_ids:
        var allocation := CombatResult.Allocation.new()
        allocation.model_id = model_id
        while not target.get_model(model_id).removed:
            target.take_wound(model_id, false)
        allocation.removed = true
        result.allocations.append(allocation)
    for model_id in hurt_ids:
        var allocation := CombatResult.Allocation.new()
        allocation.model_id = model_id
        allocation.removed = target.take_wound(model_id, false)
        result.allocations.append(allocation)
    return result


func test_outnumbering_bonus_thresholds() -> void:
    _check_eq(CombatScoring.outnumbering_bonus(3, 3), 0, "equal numbers: no bonus")
    _check_eq(CombatScoring.outnumbering_bonus(2, 5), 0, "fewer: no bonus")
    _check_eq(CombatScoring.outnumbering_bonus(5, 3), 1, "more: +1")
    _check_eq(CombatScoring.outnumbering_bonus(6, 3), 2, "exactly twice as many: +2")
    _check_eq(CombatScoring.outnumbering_bonus(7, 3), 2, "more than twice: +2, not +3 (the bonuses are exclusive)")
    _check_eq(CombatScoring.outnumbering_bonus(5, 4), 1, "one more: +1")


func test_scoring_counts_models_lost_not_wounds() -> void:
    var a := _squad_at(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(9.0, 10.0)])
    var x := _squad_at(&"p2_x", P2, [Vector2(11.0, 10.0), Vector2(12.0, 10.0), Vector2(13.0, 10.0)], 2)
    # Three unsaved wounds on two-wound Raiders: one model lost, one hurt.
    var strike := _scored_strike(a, x, [0], [1])
    var outcome := CombatScoring.score(null, [a, x], [strike])
    _check_eq(outcome.models_lost[P2], 1, "three wounds, but one model lost")
    _check_eq(outcome.survivors, {P1: 2, P2: 2}, "survivors after casualties")
    _check_eq(outcome.scores, {P1: 1, P2: 0}, "Player 1 scores the one model, no outnumbering at 2 v 2")
    _check_eq([outcome.winner, outcome.reason], [P1, EngagementOutcome.Reason.SCORE], "Player 1 wins on score")
    _check_eq(outcome.testing, [x], "the loser's surviving squad tests")


func test_scoring_is_side_wide_across_squads() -> void:
    var a := _squad_at(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(9.0, 10.0), Vector2(8.0, 10.0)])
    var b := _squad_at(&"p1_b", P1, [Vector2(10.0, 12.0), Vector2(9.0, 12.0)])
    var x := _squad_at(&"p2_x", P2, [Vector2(11.0, 10.0), Vector2(12.0, 10.0)])
    var y := _squad_at(&"p2_y", P2, [Vector2(11.0, 12.0), Vector2(12.0, 12.0)])
    var z := _squad_at(&"p2_z", P2, [Vector2(14.0, 14.0)])
    # A kills one of X; B targets Y and kills one; X kills one of A; Z was
    # targeted by nobody, lost nothing and struck nothing.
    var strikes := [_scored_strike(a, x, [0]), _scored_strike(b, y, [0]), _scored_strike(x, a, [0]), _strike(y, b, 0)]
    var outcome := CombatScoring.score(null, [a, b, x, y, z], strikes)
    _check_eq(outcome.models_lost, {P1: 1, P2: 2}, "losses summed across each side's squads")
    _check_eq(outcome.survivors, {P1: 4, P2: 3}, "survivors summed across each side")
    _check_eq(outcome.outnumbering, {P1: 1, P2: 0}, "Player 1 outnumbers 4 to 3: +1")
    _check_eq(outcome.scores, {P1: 3, P2: 1}, "Player 1: 2 + 1; Player 2: 1")
    _check_eq(outcome.winner, P1, "one side-wide result")
    _check_eq(outcome.testing, [x, y, z], "every surviving losing squad tests, in squad_id order, even untouched Z")


func test_destroyed_sides_and_squads() -> void:
    var a := _squad_at(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var x := _squad_at(&"p2_x", P2, [Vector2(11.0, 10.0), Vector2(12.0, 10.0), Vector2(13.0, 10.0)])
    # X loses two models but destroys A: Player 1 is wiped out, so Player 2
    # wins whatever the score would have said.
    var outcome := CombatScoring.score(null, [a, x], [_scored_strike(a, x, [0, 1]), _scored_strike(x, a, [0])])
    _check_eq(outcome.scores[P1], 2, "(Player 1 would score 2)")
    _check_eq([outcome.winner, outcome.reason], [P2, EngagementOutcome.Reason.SIDE_DESTROYED], "a destroyed side loses automatically")
    _check(outcome.testing.is_empty(), "a destroyed squad never tests")
    var b := _squad_at(&"p1_b", P1, [Vector2(10.0, 20.0)])
    var y := _squad_at(&"p2_y", P2, [Vector2(11.0, 20.0)])
    var both := CombatScoring.score(null, [b, y], [_scored_strike(b, y, [0]), _scored_strike(y, b, [0])])
    _check_eq([both.winner, both.reason], [TurnManager.NO_PLAYER, EngagementOutcome.Reason.BOTH_DESTROYED], "both destroyed: a draw")
    _check(both.testing.is_empty(), "with no tests")
    var c := _squad_at(&"p1_c", P1, [Vector2(10.0, 25.0), Vector2(9.0, 25.0), Vector2(8.0, 25.0)])
    var gone := _squad_at(&"p2_gone", P2, [Vector2(11.0, 25.0)])
    var held := _squad_at(&"p2_held", P2, [Vector2(11.0, 26.0)])
    var partial := CombatScoring.score(null, [c, gone, held], [_scored_strike(c, gone, [0])])
    _check_eq(partial.winner, P1, "Player 1 wins")
    _check_eq(partial.testing, [held], "of the losing side, only the surviving squad tests; the destroyed one does not")


func test_drawn_engagement_tests_nobody() -> void:
    var a := _squad_at(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(9.0, 10.0)])
    var x := _squad_at(&"p2_x", P2, [Vector2(11.0, 10.0), Vector2(12.0, 10.0)])
    var outcome := CombatScoring.score(null, [a, x], [_scored_strike(a, x, [0]), _scored_strike(x, a, [0])])
    _check_eq(outcome.scores, {P1: 1, P2: 1}, "1 v 1, equal survivors")
    _check(outcome.is_draw() and outcome.testing.is_empty(), "a draw: no assault-loss test")
    var quiet := CombatScoring.score(null, [_squad_at(&"p1_q", P1, [Vector2(1.0, 1.0), Vector2(2.0, 1.0), Vector2(3.0, 1.0), Vector2(4.0, 1.0)]),
        _squad_at(&"p2_q", P2, [Vector2(5.0, 1.0), Vector2(6.0, 1.0)])], [])
    _check_eq([quiet.winner, quiet.scores[P1]], [P1, 2], "with no casualties at all, outnumbering alone decides")


## A (P1, two models) against X (P2, two models, Ld 7). A kills one Raider; X
## misses. Strike dice: A hits 6, 1; A wounds 6; X hits 1, 1.
func _loss_test_battle(morale_rolls: Array[int]) -> Dictionary:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(9.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(11.0, 10.0), Vector2(12.0, 10.0)])
    x.data.profile.leadership = 7
    var strike_rolls: Array[int] = [6, 1, 6, 1, 1]
    var f := _engagement_fixture([a, x], strike_rolls, false, morale_rolls)
    f["a"] = a
    f["x"] = x
    return f


func test_losing_squad_fails_its_assault_loss_test() -> void:
    var f := _loss_test_battle([6, 6])
    var resolved_when_fought := []
    f.engagement.engagement_fought.connect(func(e, _rs): resolved_when_fought.append(e.resolved))
    _finish_charge_phase(f)
    _drain_allocations(f)
    var outcome: EngagementOutcome = f.log.resolved[0]
    _check_eq([outcome.winner, outcome.scores], [P1, {P1: 3, P2: 0}], "Player 1 wins: 1 model + 2 for 2 v 1")
    _check_eq(resolved_when_fought, [false], "the engagement is not resolved while it is still being scored")
    _check(outcome.engagement.resolved, "it is marked resolved once scoring and tests are done")
    _check_eq(outcome.loss_tests.size(), 1, "the loser tested")
    var x: SquadState = f.x
    _check(not outcome.loss_tests[0].passed and x.morale_status == SquadState.MoraleStatus.BROKEN, "12 fails Ld 7: Broken")
    _check(not outcome.loss_tests[0].fell_back and x.get_living_models().all(func(m): return m.position.y == 10.0),
        "it does not fall back during Assault (that happens at Consolidation): %s" % x.board_position)
    _check(f.morale.dice.rolls.is_empty(), "the winner took no test")
    _free_engagement_fixture(f)


func test_losing_squad_that_passes_holds() -> void:
    var f := _loss_test_battle([1, 1])
    _finish_charge_phase(f)
    _drain_allocations(f)
    var x: SquadState = f.x
    var before := x.board_position
    _check(f.log.resolved[0].loss_tests[0].passed, "2 passes Ld 7")
    _check_eq(x.morale_status, SquadState.MoraleStatus.STEADY, "it holds: status unchanged")
    _check_eq(x.board_position, before, "and position unchanged")
    _free_engagement_fixture(f)


func test_shaken_and_broken_losers_keep_existing_rules() -> void:
    var f := _loss_test_battle([6, 6])
    var x: SquadState = f.x
    x.morale_status = SquadState.MoraleStatus.SHAKEN
    _finish_charge_phase(f)
    _drain_allocations(f)
    _check_eq(x.morale_status, SquadState.MoraleStatus.BROKEN, "a Shaken loser that fails becomes Broken, as before")
    _free_engagement_fixture(f)
    var g := _loss_test_battle([6, 6])
    var y: SquadState = g.x
    y.morale_status = SquadState.MoraleStatus.BROKEN
    y.rally_attempted_this_turn = true
    _finish_charge_phase(g)
    _drain_allocations(g)
    var outcome: EngagementOutcome = g.log.resolved[0]
    _check_eq(outcome.loser(), P2, "the Broken squad's side loses")
    _check(outcome.testing.is_empty() and outcome.loss_tests.is_empty(), "an already Broken loser takes no assault-loss test")
    _check_eq(y.morale_status, SquadState.MoraleStatus.BROKEN, "it stays Broken (it falls back at Consolidation)")
    _check_eq(g.morale.dice.rolls.size(), 2, "no morale dice were rolled")
    _free_engagement_fixture(g)


func test_resolution_order_survives_merges() -> void:
    # Charges: B into Y (order 1), then A into X (order 2). C/W are an ongoing
    # engagement committed earlier. Uncommitted Q touches both A and C, so
    # discovery merges A/X with C/W.
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 5.0)])
    var x := _formation(&"p2_x", P2, [Vector2(10.0, 4.0)])
    var c := _formation(&"p1_c", P1, [Vector2(12.0, 5.0)])
    var w := _formation(&"p2_w", P2, [Vector2(12.0, 4.0)])
    var q := _formation(&"p2_q", P2, [Vector2(11.0, 5.0)])
    var b := _formation(&"p1_b", P1, [Vector2(30.0, 20.0)])
    var y := _formation(&"p2_y", P2, [Vector2(31.0, 20.0)])
    var d := _formation(&"p1_d", P1, [Vector2(20.0, 28.0)])
    var v := _formation(&"p2_v", P2, [Vector2(21.0, 28.0)])
    var f := _engagement_fixture([a, x, c, w, q, b, y, d, v], [], true)
    f.tracker.record_charge(&"p1_b", &"p2_y")
    var e_ax: EngagementTracker.Engagement = f.tracker.record_charge(&"p1_a", &"p2_x")
    f.tracker.commit([&"p1_c", &"p2_w"])
    var order: Array = f.engagement.discover_engagements()
    _check_eq(order.map(func(e): return e.charge_order), [1, 2, -1], "charge order kept through the merge, then ongoing")
    _check(order[1] == e_ax, "the merge keeps the earlier engagement's identity")
    for member in [&"p1_a", &"p2_x", &"p1_c", &"p2_w", &"p2_q"]:
        _check(order[1].has_member(member), "%s is in the merged engagement" % member)
    _check_eq(order[1].origin, EngagementTracker.Origin.CHARGE, "which is still a charging engagement")
    _check_eq(order[2].members, [&"p1_d", &"p2_v"], "the separate ongoing engagement comes last")
    _free_engagement_fixture(f)


func test_engagement_outcome_report() -> void:
    var a := _squad_at(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(9.0, 10.0), Vector2(8.0, 10.0)])
    var x := _squad_at(&"p2_x", P2, [Vector2(11.0, 10.0), Vector2(12.0, 10.0)])
    var outcome := CombatScoring.score(null, [a, x], [_scored_strike(a, x, [0])])
    _check_eq(HUD.format_engagement_outcome(outcome),
        "Engagement result:\nPlayer 1: 1 enemy lost +2 outnumbering = 3 (3 left)\nPlayer 2: 0 enemy lost = 0 (1 left)\nPlayer 1 wins",
        "losses, outnumbering, score and winner per side")


# --- Task 2.3 stage 8: Consolidation ---

## A ConsolidationController over `squads` with a tracker in which they are
## committed to one resolved engagement, with attack targets `targets`
## (squad_id -> squad_id). Returns [controller, battle, tracker, outcome].
func _consolidation_setup(squads: Array, targets: Dictionary, terrain: TerrainMap = null) -> Array:
    var battle := BattleState.new()
    for squad in squads:
        battle.add_squad(squad)
    var tracker := EngagementTracker.new()
    var engagement := tracker.commit(squads.map(func(sq): return sq.squad_id))
    for squad_id in targets:
        tracker.set_attack_target(squad_id, targets[squad_id])
    tracker.mark_resolved(engagement)
    var tm := _new_turn_manager()
    var controller := ConsolidationController.new()
    controller.bind(tm, battle, tracker, null, Vector2(48.0, 32.0))
    controller.terrain = terrain
    var outcome := CombatScoring.score(engagement, squads, [])
    return [controller, battle, tracker, outcome, tm]


func _free_consolidation_setup(setup: Array) -> void:
    setup[0].free()
    setup[4].free()


func test_consolidation_moves_toward_declared_target() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(10.0, 11.0)])
    var x := _formation(&"p2_x", P2, [Vector2(11.0, 10.0)])
    var y := _formation(&"p2_y", P2, [Vector2(10.0, 16.0)])
    a.get_model(1).movement_used = 3.0
    var setup := _consolidation_setup([a, x, y], {&"p1_a": &"p2_y", &"p2_x": &"p1_a", &"p2_y": &"p1_a"})
    var report: Array = setup[0].consolidate([setup[3]])
    _check_eq(a.get_model(0).position, Vector2(10.0, 10.0), "a model in base contact stays where it is")
    _check(a.get_model(1).position.distance_to(Vector2(10.0, 13.0)) < 0.0001,
        "the other moves exactly 2.0 toward its declared target, Y, not toward X: %s" % a.get_model(1).position)
    _check_eq(a.get_model(1).movement_used, 3.0, "consolidation leaves movement accounting untouched")
    _check_eq(x.get_model(0).position, Vector2(11.0, 10.0), "X, in contact, stays")
    _check(ModelPlacement.models_in_contact(y.get_model(0), a.get_model(1)),
        "Y, taken after A, closes 2.0 into contact with A's moved model")
    _check_eq(report.map(func(e): return [e.squad.squad_id, e.target.squad_id, e.moved, e.held]),
        [[&"p1_a", &"p2_y", 1, 1], [&"p2_x", &"p1_a", 0, 1], [&"p2_y", &"p1_a", 1, 0]], "the report, in engagement order")
    _check(_no_overlaps([a, x, y]), "no overlaps")
    _free_consolidation_setup(setup)


func test_consolidation_distance_is_fixed_and_ignores_difficult_terrain() -> void:
    var mud := _terrain([_piece(_rect_poly(5.0, 0.0, 30.0, 30.0), PackedVector2Array(), TerrainPiece.Cover.NONE, true)])
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(20.0, 10.0)])
    a.data.profile.movement = 12.0
    var setup := _consolidation_setup([a, x], {&"p1_a": &"p2_x", &"p2_x": &"p1_a"}, mud)
    setup[0].consolidate([setup[3]])
    _check(a.board_position.distance_to(Vector2(12.0, 10.0)) < 0.0001,
        "2.0 exactly, not a share of M 12, and not slowed by the difficult ground: %s" % a.board_position)
    _free_consolidation_setup(setup)


func test_consolidation_target_falls_back_to_nearest_enemy() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var gone := _formation(&"p2_gone", P2, [Vector2(10.0, 4.0)])
    var near := _formation(&"p2_near", P2, [Vector2(14.0, 10.0)])
    var far := _formation(&"p2_far", P2, [Vector2(10.0, 20.0)])
    var setup := _consolidation_setup([a, gone, near, far], {&"p1_a": &"p2_gone"})
    gone.take_wound(0, false)
    setup[1].remove_squad(&"p2_gone")
    var report: Array = setup[0].consolidate([setup[3]])
    _check_eq(report[0].target, near, "the declared target is destroyed: the nearest living enemy squad instead")
    _check(a.board_position.distance_to(Vector2(12.0, 10.0)) < 0.0001, "moved 2.0 toward it: %s" % a.board_position)
    _free_consolidation_setup(setup)


func test_consolidation_respects_impassable_terrain_collision_and_board() -> void:
    var wall := _terrain([_piece(PackedVector2Array(), PackedVector2Array(), TerrainPiece.Cover.NONE, false, _rect_poly(11.0, 0.0, 11.5, 30.0))])
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(10.0, 12.0)])
    var x := _formation(&"p2_x", P2, [Vector2(13.0, 10.0), Vector2(13.0, 12.0)])
    var setup := _consolidation_setup([a, x], {&"p1_a": &"p2_x", &"p2_x": &"p1_a"}, wall)
    setup[0].consolidate([setup[3]])
    _check(a.get_model(0).position.x <= 10.5 + 0.0001 and x.get_model(0).position.x >= 12.0 - 0.0001,
        "the wall stops both sides' models, in contact with it")
    _check(ModelPlacement.layout_errors([a, x], Vector2(48.0, 32.0), wall).is_empty(), "no base overlaps the wall, a base, or the edge")
    _free_consolidation_setup(setup)
    var b := _formation(&"p1_b", P1, [Vector2(0.6, 5.0), Vector2(0.6, 7.0)])
    var y := _formation(&"p2_y", P2, [Vector2(0.6, 2.0)])
    var edge := _consolidation_setup([b, y], {&"p1_b": &"p2_y"})
    edge[0].consolidate([edge[3]])
    for model in b.get_living_models():
        _check(ModelPlacement.base_on_board(model.position, 0.5, Vector2(48.0, 32.0)), "every base stays on the board")
    _check(_no_overlaps([b, y]), "squad-mates moving in a file never overlap")
    _free_consolidation_setup(edge)


func test_broken_squads_do_not_consolidate_but_all_others_do() -> void:
    var winner := _formation(&"p1_w", P1, [Vector2(10.0, 10.0)])
    var loser := _formation(&"p2_l", P2, [Vector2(14.0, 10.0)])
    var broken := _formation(&"p2_b", P2, [Vector2(10.0, 14.0)])
    broken.morale_status = SquadState.MoraleStatus.BROKEN
    var setup := _consolidation_setup([winner, loser, broken], {&"p1_w": &"p2_l", &"p2_l": &"p1_w", &"p2_b": &"p1_w"})
    var outcome: EngagementOutcome = setup[3]
    outcome.winner = P1
    var report: Array = setup[0].consolidate([outcome])
    _check_eq(report.map(func(e): return e.squad.squad_id), [&"p1_w", &"p2_l"], "the winner and the loser that held consolidate")
    _check_eq(broken.board_position, Vector2(10.0, 14.0), "the Broken squad does not move")
    _check(winner.board_position.x > 10.0 and loser.board_position.x < 14.0, "both others moved")
    _free_consolidation_setup(setup)
    var p := _formation(&"p1_p", P1, [Vector2(10.0, 20.0)])
    var q := _formation(&"p2_q", P2, [Vector2(14.0, 20.0)])
    var draw := _consolidation_setup([p, q], {&"p1_p": &"p2_q", &"p2_q": &"p1_p"})
    _check(draw[3].is_draw(), "(a drawn engagement)")
    _check_eq(draw[0].consolidate([draw[3]]).size(), 2, "both sides of a draw consolidate")
    _free_consolidation_setup(draw)


func test_consolidation_contacts_count_next_round_only() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(13.0, 10.0)])
    var setup := _consolidation_setup([a, x], {&"p1_a": &"p2_x"})
    var tracker: EngagementTracker = setup[2]
    var engagement := tracker.engagement_of(&"p1_a")
    var members := engagement.members.duplicate()
    setup[0].consolidate([setup[3]])
    _check(EngagementRules.squads_in_contact(a, x), "consolidation made new base contact")
    _check(engagement.resolved and engagement.members == members and tracker.get_engagements().size() == 1,
        "the resolved engagement is unchanged by it")
    _check(EngagementRules.group(setup[1].get_squads(), tracker).is_empty(), "no new fight this round")
    tracker.reset(2)
    _check_eq(EngagementRules.group(setup[1].get_squads(), tracker).size(), 1, "next round the contact is an ongoing engagement")
    _free_consolidation_setup(setup)


func test_consolidation_is_deterministic() -> void:
    var outcomes := []
    for reverse in [false, true]:
        var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(9.0, 11.0), Vector2(11.0, 11.0), Vector2(10.0, 12.0)])
        var x := _formation(&"p2_x", P2, [Vector2(14.0, 11.0), Vector2(14.0, 12.0)])
        if reverse:
            a._models.reverse()
            x._models.reverse()
        var setup := _consolidation_setup([x, a] if reverse else [a, x], {&"p1_a": &"p2_x", &"p2_x": &"p1_a"})
        var outcome: EngagementOutcome = setup[3]
        outcome.squads.sort_custom(func(p, q) -> bool: return String(p.squad_id) < String(q.squad_id))
        setup[0].consolidate([outcome])
        outcomes.append([a, x].map(func(sq): return sq.get_living_models().map(func(m): return [m.model_id, m.position])))
        _free_consolidation_setup(setup)
    _check_eq(outcomes[0], outcomes[1], "the same consolidation whatever the storage order")


func test_consolidation_phase_runs_after_assault() -> void:
    # A (P1, two models; the second supports from 0.5 behind) beats X (P2, two
    # models, Ld 7), which fails its test and falls back. Strike dice: A hits
    # 6, 1; A wounds 6; X hits 1, 1.
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(8.5, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(11.0, 10.0), Vector2(12.0, 10.0)])
    x.data.profile.leadership = 7
    var strike_rolls: Array[int] = [6, 1, 6, 1, 1]
    var f := _engagement_fixture([a, x], strike_rolls, false, [6, 6], true)
    var phases := []
    f.tm.phase_started.connect(func(phase, _t, _p): phases.append(phase))
    var used_before := a.get_living_models().map(func(m): return m.movement_used)
    _finish_charge_phase(f)
    _drain_allocations(f)
    _check(Phase.CONSOLIDATION in phases and f.tm.turn_number == 2, "Consolidation ran after Assault, then the round ended")
    var report: Array = f.consolidation.last_report
    _check_eq(report.map(func(e): return e.squad.squad_id), [&"p1_a"],
        "the winner consolidated; the loser, Broken and fallen back, did not")
    _check_eq(a.get_living_models().map(func(m): return m.movement_used), used_before, "movement accounting untouched")
    _free_engagement_fixture(f)


func test_consolidation_report_text() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(10.0, 11.0)])
    var x := _formation(&"p2_x", P2, [Vector2(11.0, 10.0)])
    var setup := _consolidation_setup([a, x], {&"p1_a": &"p2_x", &"p2_x": &"p1_a"})
    var report: Array = setup[0].consolidate([setup[3]])
    _check_eq(HUD.format_consolidation(report),
        "Consolidation:\np1_a -> p2_x: 1 moved, 1 held\np2_x -> p1_a: 0 moved, 1 held", "per squad: target, models moved, models held in contact")
    _free_consolidation_setup(setup)


# --- Task 2.3.1: engagement restrictions and integration cleanup ---

## A started game (Movement phase) whose activation is restricted by a
## round-long engagement tracker, with movement and shooting controllers.
func _restricted_fixture(squads: Array) -> Dictionary:
    var battle := BattleState.new()
    for squad in squads:
        battle.add_squad(squad)
    var tm := _new_turn_manager()
    var activation := ActivationController.new()
    activation.bind(battle, tm)
    var tracker := EngagementTracker.new()
    tracker.bind(tm)
    activation.engagements = tracker
    var movement := MovementController.new()
    movement.bind(battle, tm, Vector2(48.0, 32.0))
    movement.activation = activation
    var allocator := CasualtyAllocator.new()
    allocator.bind(activation, battle)
    var shooting := ShootingController.new()
    shooting.bind(tm, activation, battle, allocator)
    var charge := ChargeController.new()
    charge.bind(tm, activation, battle, tracker, Vector2(48.0, 32.0))
    tm.start_game()
    return {"battle": battle, "tm": tm, "activation": activation, "tracker": tracker, "movement": movement,
        "shooting": shooting, "charge": charge}


func _free_restricted_fixture(f: Dictionary) -> void:
    for key in ["tm", "activation", "movement", "shooting", "charge"]:
        f[key].free()


func test_committed_squad_cannot_activate_in_movement_shooting_or_charge() -> void:
    # A and X are committed to an engagement but nowhere near each other:
    # commitment, not contact, is what restricts them. B and Y are free.
    var a := _squad_at(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var b := _squad_at(&"p1_b", P1, [Vector2(10.0, 20.0)])
    var x := _squad_at(&"p2_x", P2, [Vector2(30.0, 10.0)])
    var y := _squad_at(&"p2_y", P2, [Vector2(30.0, 20.0)])
    var f := _restricted_fixture([a, b, x, y])
    var waiting: Array = [f.tm.get_remaining_activations(P1), f.tm.get_remaining_activations(P2)]
    f.tracker.commit([&"p1_a", &"p2_x"])
    _check(not EngagementRules.squads_in_contact(a, x), "(A and X are not in base contact)")
    _check_eq([f.tm.get_remaining_activations(P1), f.tm.get_remaining_activations(P2)], [waiting[0] - 1, waiting[1] - 1],
        "becoming committed withdraws each squad's waiting Movement activation")
    # Movement
    _check_eq(f.activation.can_activate(a), ActivationController.Result.ENGAGED, "Movement: A is engaged")
    _check_eq(f.activation.activate(a), ActivationController.Result.ENGAGED, "a direct activation attempt is refused")
    _check_eq(f.movement.order_move(a, Vector2(12.0, 10.0)), MovementRules.Result.NOT_ACTIVATED,
        "and a direct move order, bypassing the UI, is refused")
    _check_eq(a.board_position, Vector2(10.0, 10.0), "A has not moved")
    _check_eq(f.activation.activate(b), ActivationController.Result.OK, "an uncommitted squad activates as usual")
    _check_eq(f.movement.order_move(b, Vector2(12.0, 20.0)), MovementRules.Result.OK, "and moves")
    f.activation.end_activation()
    _complete_phase(f.activation, f.battle, f.tm)
    # Shooting
    _check_eq(f.tm.current_phase, Phase.SHOOTING, "Shooting")
    _check(not f.activation.is_squad_eligible(a, Phase.SHOOTING) and not f.activation.is_squad_eligible(x, Phase.SHOOTING),
        "Shooting: committed squads are not counted")
    _check_eq(f.tm.get_remaining_activations(P1), 1, "only B may shoot for Player 1")
    _check_eq(f.shooting.order_shot(a, y), ShootingRules.OrderResult.NOT_ACTIVATED, "a direct shot by A is refused")
    _complete_phase(f.activation, f.battle, f.tm)
    # Charge
    _check_eq(f.tm.current_phase, Phase.CHARGE, "Charge")
    _check(not f.activation.is_squad_eligible(a, Phase.CHARGE), "Charge: A may not declare")
    _check_eq(f.charge.declare_charge(a, y), ChargeRules.Result.NOT_ACTIVATED, "a direct declaration is refused")
    _check_eq(ChargeRules.validate(a, y, Phase.CHARGE, true, f.battle.get_squads(), f.tracker), ChargeRules.Result.ALREADY_ENGAGED,
        "and the charge rules refuse it even as if activated")
    _check(f.activation.is_squad_eligible(b, Phase.CHARGE), "B, uncommitted, may charge")
    _complete_phase(f.activation, f.battle, f.tm)
    # Next round: the commitment resets with the round.
    _check_eq([f.tm.current_phase, f.tm.turn_number], [Phase.MOVEMENT, 2], "round 2")
    _check(not f.tracker.is_committed(&"p1_a"), "commitment reset at the start of the round")
    _check(f.activation.is_squad_eligible(a, Phase.MOVEMENT), "A may move again")
    _free_restricted_fixture(f)


func test_committed_squads_still_fight_in_assault() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(16.0, 10.0)])
    var f := _engagement_fixture([a, x], [], true)
    f.charge.dice = ScriptedDice.new([6])
    _activate_squad(f, a)
    f.charge.declare_charge(a, x)
    _check(f.tracker.is_committed(&"p1_a") and f.tracker.is_committed(&"p2_x"), "both committed by the charge")
    _check_eq(f.activation.can_activate(x), ActivationController.Result.ENGAGED, "the charged squad cannot act in Charge")
    _finish_charge_phase(f)
    _check(not f.log.rolled.is_empty() and [&"p1_a", &"p2_x"] in f.log.rolled[0] and [&"p2_x", &"p1_a"] in f.log.rolled[0],
        "both committed squads strike in the Assault procedure")
    _drain_allocations(f)
    _check_eq(f.log.resolved.size(), 1, "and the engagement resolves")
    _free_engagement_fixture(f)


func test_consolidation_uses_a_phase_start_contact_snapshot() -> void:
    # A0 touches X0 (held). B, consolidating before X, brings B0 into contact
    # with X1, which was not in contact when the phase began; X1 still makes
    # its full move toward its target A.
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var b := _formation(&"p1_b", P1, [Vector2(14.0, 17.0)])
    var x := _formation(&"p2_x", P2, [Vector2(11.0, 10.0), Vector2(14.0, 14.0)])
    var setup := _consolidation_setup([a, b, x], {&"p1_a": &"p2_x", &"p1_b": &"p2_x", &"p2_x": &"p1_a"})
    var x1 := x.get_model(1)
    var start := x1.position
    var report: Array = setup[0].consolidate([setup[3]])
    _check(ModelPlacement.models_in_contact(b.get_model(0), x1) or b.get_model(0).position.distance_to(start) < 1.001,
        "B's consolidation reached X1's starting position")
    _check(x1.position.distance_to(start) > 1.999 and x1.position.distance_to(start) < 2.001,
        "X1, not in contact when Consolidation began, still moves its full 2.0: %.4f" % x1.position.distance_to(start))
    _check_eq(x.get_model(0).position, Vector2(11.0, 10.0), "X0, in contact at the start, stays where it is")
    var x_entry: Dictionary = report.filter(func(e): return e.squad == x)[0]
    _check_eq([x_entry.held, x_entry.paths.has(1)], [1, true], "only X0 is held; X1 is among the models that moved")
    _check(_no_overlaps([a, b, x]), "no overlaps")
    _free_consolidation_setup(setup)


class UnregisteredConsolidation extends ConsolidationController:
    func bind(_tm: TurnManager, _battle: BattleState, _tracker: EngagementTracker,
            _engagements: EngagementController, _board_units: Vector2) -> void:
        pass  # deliberately never registers the Consolidation procedure


func test_required_procedures_are_checked() -> void:
    var tm := _new_turn_manager()
    _check_eq(tm.missing_procedures(), [Phase.MORALE, Phase.ASSAULT, Phase.CONSOLIDATION], "a bare TurnManager has none")
    tm.register_procedure(Phase.MORALE, func(): pass)
    tm.register_procedure(Phase.ASSAULT, func(): pass)
    _check_eq(Main.required_procedure_errors(tm),
        PackedStringArray(["Game setup incomplete: no procedure registered for the Consolidation phase"]), "the missing one is named")
    tm.register_procedure(Phase.CONSOLIDATION, func(): pass)
    _check(tm.missing_procedures().is_empty() and Main.required_procedure_errors(tm).is_empty(), "complete")
    tm.free()
    var bare := _new_turn_manager()
    bare.start_game()
    _check_eq(bare.turn_number, 1, "isolated TurnManagers still start without procedures (test setups)")
    bare.free()
    var main: Node = await _load_main()
    _check(main.procedure_errors.is_empty() and main.turn_manager.turn_number == 1, "the real game registers all three and starts")
    main.queue_free()
    await process_frame
    var broken: Node = _legacy_main()
    broken.consolidation.free()
    broken.consolidation = UnregisteredConsolidation.new()
    print("        (the next error is expected)")
    root.add_child(broken)
    await process_frame
    _check_eq(broken.procedure_errors.size(), 1, "a game missing a required procedure is detected")
    _check_eq(broken.turn_manager.turn_number, 0, "and does not start")
    _check(_notice(broken).begins_with("Game setup incomplete"), "the HUD says why")
    broken.queue_free()
    await process_frame


func test_charge_reach_indicator_matches_charge_rules() -> void:
    var main: Node = await _load_main()
    var overlay: MovementOverlay = main.movement_overlay
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    main.selection.select(line)
    _check(not overlay.is_showing_charge_reach(), "no charge reach outside the Charge phase")
    raider.board_position = Vector2(26.0, 16.0)
    for i in 2:
        _complete_phase(main.activation, main.battle, main.turn_manager)
    _check_eq(main.turn_manager.current_phase, Phase.CHARGE, "Charge phase")
    main.selection.select(line)
    _check(overlay.is_showing_charge_reach(), "a squad that may charge shows its reach")
    var model := line.get_model(0)
    _check_eq(overlay.charge_reach_radius(model), ChargeRules.max_charge_distance(line) + model.get_base_radius(),
        "reach circle: M + 6 plus the base radius")
    _check_eq(overlay.charge_targets(), ChargeRules.valid_targets(line, main.battle.get_squads(), main.engagements),
        "highlighted targets are exactly those the charge rules accept")
    # Agreement at the boundary: a target model whose base edge touches the
    # reach circle is in range; a little further it is not.
    var gap: float = ChargeRules.closest_edge_distance(line, raider)
    raider.board_position += Vector2(ChargeRules.max_charge_distance(line) - gap, 0.0)
    _check(overlay.charge_targets().has(raider), "edge exactly M + 6 away: highlighted")
    _check_eq(ChargeRules.validate(line, raider, Phase.CHARGE, true, main.battle.get_squads(), main.engagements),
        ChargeRules.Result.OK, "and the declaration would be accepted")
    raider.board_position += Vector2(0.05, 0.0)
    _check(not overlay.charge_targets().has(raider), "0.05 further: not highlighted")
    _check_eq(ChargeRules.validate(line, raider, Phase.CHARGE, true, main.battle.get_squads(), main.engagements),
        ChargeRules.Result.OUT_OF_RANGE, "and the declaration would be refused")
    line.morale_status = SquadState.MoraleStatus.SHAKEN
    overlay.queue_redraw()
    _check(not overlay.is_showing_charge_reach(), "a Shaken squad shows no reach")
    line.morale_status = SquadState.MoraleStatus.BROKEN
    _check(not overlay.is_showing_charge_reach(), "nor does a Broken squad")
    line.morale_status = SquadState.MoraleStatus.STEADY
    main.engagements.commit([&"p1_line_squad", &"p2_raider_squad"])
    _check(not overlay.is_showing_charge_reach(), "nor a squad committed to an engagement")
    main.queue_free()
    await process_frame


func test_charge_reach_hidden_once_the_squad_has_acted() -> void:
    var main: Node = await _load_main()
    var overlay: MovementOverlay = main.movement_overlay
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    main.battle.get_squad(&"p2_raider_squad").board_position = Vector2(30.0, 16.0)
    for i in 2:
        _complete_phase(main.activation, main.battle, main.turn_manager)
    main.selection.select(line)
    main.activation.activate(line)
    _check(overlay.is_showing_charge_reach(), "shown while the squad is activated to charge")
    main.activation.end_activation()
    _check(main.activation.has_activated(line) and not overlay.is_showing_charge_reach(),
        "hidden once it has held: it can no longer declare this phase")
    main.queue_free()
    await process_frame


func test_squads_in_contact_cannot_move_or_shoot() -> void:
    # A and X are in base contact (an ongoing engagement) but not committed.
    var a := _squad_at(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var x := _squad_at(&"p2_x", P2, [Vector2(11.0, 10.0)])
    var b := _squad_at(&"p1_b", P1, [Vector2(10.0, 25.0)])
    var y := _squad_at(&"p2_y", P2, [Vector2(30.0, 25.0)])
    var f := _restricted_fixture([a, x, b, y])
    _check(not f.tracker.is_committed(&"p1_a"), "(not committed)")
    _check_eq([f.tm.get_remaining_activations(P1), f.tm.get_remaining_activations(P2)], [1, 1],
        "Movement: only the squads out of contact are counted")
    _check_eq(f.activation.can_activate(a), ActivationController.Result.ENGAGED, "A, in contact, cannot move away")
    _check_eq(f.activation.activate(b), ActivationController.Result.OK, "B can")
    f.activation.end_activation()
    _complete_phase(f.activation, f.battle, f.tm)
    _check_eq(f.tm.current_phase, Phase.SHOOTING, "Shooting")
    _check(not f.activation.is_squad_eligible(a, Phase.SHOOTING) and not f.activation.is_squad_eligible(x, Phase.SHOOTING),
        "squads in contact cannot shoot either")
    _complete_phase(f.activation, f.battle, f.tm)
    _complete_phase(f.activation, f.battle, f.tm)
    _check_eq([f.tm.current_phase, f.tm.turn_number], [Phase.MOVEMENT, 2], "round 2")
    _check_eq(f.activation.can_activate(a), ActivationController.Result.ENGAGED, "still in contact: still restricted")
    var unbound := ActivationController.new()
    var tm := _new_turn_manager()
    unbound.bind(f.battle, tm)
    _check(not unbound.is_engaged_restricted(a, Phase.MOVEMENT), "without a tracker bound (isolated tests) nothing is restricted")
    unbound.free()
    tm.free()
    _free_restricted_fixture(f)


func test_moving_into_contact_withdraws_the_waiting_enemy() -> void:
    var a := _squad_at(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var b := _squad_at(&"p1_b", P1, [Vector2(10.0, 25.0)])
    var x := _squad_at(&"p2_x", P2, [Vector2(14.0, 10.0)])
    var y := _squad_at(&"p2_y", P2, [Vector2(30.0, 25.0)])
    var f := _restricted_fixture([a, b, x, y])
    _check_eq(f.activation.get_active_player(), P1, "Player 1 moves first")
    f.activation.activate(a)
    # No ordinary move may end that close now; any move into contact (here the
    # plan applied directly) has the same effect at the end of the activation.
    _contact_move(f, a, Vector2(13.0, 10.0))  # A moves into base contact with X
    f.activation.end_activation()
    _check_eq(f.tm.get_remaining_activations(P2), 1, "X, now in contact, has lost its waiting activation")
    _check_eq(f.activation.can_activate(x), ActivationController.Result.ENGAGED, "and cannot move")
    _check_eq(f.activation.activate(y), ActivationController.Result.OK, "Y still can: the phase does not stall")
    f.activation.end_activation()
    f.activation.activate(b)
    f.activation.end_activation()
    _check_eq(f.tm.current_phase, Phase.SHOOTING, "Movement ends normally")
    _free_restricted_fixture(f)


func test_rounds_without_input_never_chain_unbounded() -> void:
    # Every squad is locked in contact, so no activation phase has anything to
    # do, and both procedures finish at once: each round needs no input.
    var a := _squad_at(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var x := _squad_at(&"p2_x", P2, [Vector2(11.0, 10.0)])
    var battle := BattleState.new()
    battle.add_squad(a)
    battle.add_squad(x)
    var tm := _new_turn_manager()
    var activation := ActivationController.new()
    activation.bind(battle, tm)
    var tracker := EngagementTracker.new()
    tracker.bind(tm)
    activation.engagements = tracker
    tm.register_procedure(Phase.ASSAULT, func(): tm.complete_procedure_phase(Phase.ASSAULT))
    tm.register_procedure(Phase.CONSOLIDATION, func(): tm.complete_procedure_phase(Phase.CONSOLIDATION))
    tm.start_game()
    _check_eq(tm.turn_number, 2, "round 1 passes and round 2 begins in the same call")
    _check_eq(tm.current_phase, Phase.CONSOLIDATION, "but round 2's end does not start round 3 in that call")
    await process_frame
    _check(tm.turn_number >= 3, "the next round starts on a later frame instead")
    activation.free()
    tm.free()



# --- Task 2.4: engagement shooting restrictions ---

## A Shooting-phase battle (turn 1, Player 1 to activate) laid out so that:
##   p1_s      the Player 1 shooter, alone, well clear of everyone
##   p2_free   an unengaged enemy
##   p1_e/p2_e a two-squad engagement (p2_e has two models, only one touching)
##   p1_f      an unengaged friendly squad
##   p2_x - p1_b - p2_z - p1_c   a chained engagement: p2_x touches only p1_b,
##             p2_z touches p1_b and p1_c
## Rifles (range 30) reach every squad; no line of sight is blocked. The
## activation controller is not bound to the tracker, so every squad may still
## activate: only the shooting target rules are under test. Free with
## _free_shooting_fixture.
func _engaged_shooting_fixture() -> Dictionary:
    var battle := BattleState.new()
    for squad in [
            _squad_at(&"p1_s", P1, [Vector2(10.0, 10.0)]),
            _squad_at(&"p2_free", P2, [Vector2(20.0, 10.0)]),
            _squad_at(&"p1_e", P1, [Vector2(20.0, 15.0)]),
            _squad_at(&"p2_e", P2, [Vector2(21.0, 15.0), Vector2(23.0, 15.0)]),
            _squad_at(&"p1_f", P1, [Vector2(10.0, 20.0)]),
            _squad_at(&"p2_x", P2, [Vector2(18.0, 25.0)]),
            _squad_at(&"p1_b", P1, [Vector2(19.0, 25.0)]),
            _squad_at(&"p2_z", P2, [Vector2(20.0, 25.0)]),
            _squad_at(&"p1_c", P1, [Vector2(21.0, 25.0)])]:
        battle.add_squad(squad)
    var tm := _new_turn_manager()
    var activation := ActivationController.new()
    activation.bind(battle, tm)
    var tracker := EngagementTracker.new()
    tracker.bind(tm)
    var shooting := ShootingController.new()
    shooting.bind(tm, activation, battle)
    shooting.dice = ScriptedDice.new([])
    tm.start_game()
    _complete_phase(activation, battle, tm)
    return {"battle": battle, "tm": tm, "activation": activation, "shooting": shooting, "tracker": tracker}


func _ids(squads: Array) -> Array:
    var ids := squads.map(func(s: SquadState) -> String: return String(s.squad_id))
    ids.sort()
    return ids


func test_engaged_squad_ids_are_current_contact_groups() -> void:
    var f := _engaged_shooting_fixture()
    var squads: Array = f.battle.get_squads()
    var engaged := EngagementRules.engaged_squad_ids(squads).keys().map(func(id): return String(id))
    engaged.sort()
    _check_eq(engaged, ["p1_b", "p1_c", "p1_e", "p2_e", "p2_x", "p2_z"], "every squad of each contact group, nobody else")
    _check(not EngagementRules.is_in_active_engagement(f.battle.get_squad(&"p1_s"), squads), "shooter not engaged")
    _check(not EngagementRules.is_in_active_engagement(f.battle.get_squad(&"p2_free"), squads), "free enemy not engaged")
    _free_shooting_fixture(f)


func test_shooting_validate_order_target_rules() -> void:
    var f := _engaged_shooting_fixture()
    var s: SquadState = f.battle.get_squad(&"p1_s")
    var check := func(target_id: StringName) -> ShootingRules.OrderResult:
        return ShootingRules.validate_order(s, f.battle.get_squad(target_id), Phase.SHOOTING, true, f.battle)
    _check_eq(check.call(&"p1_f"), ShootingRules.OrderResult.OWN_SQUAD, "unengaged friendly squad refused")
    _check_eq(check.call(&"p1_e"), ShootingRules.OrderResult.OWN_SQUAD, "engaged friendly squad refused as friendly")
    _check_eq(check.call(&"p1_s"), ShootingRules.OrderResult.OWN_SQUAD, "itself refused")
    _check_eq(check.call(&"p2_free"), ShootingRules.OrderResult.OK, "unengaged enemy allowed")
    _check_eq(check.call(&"p2_e"), ShootingRules.OrderResult.ENGAGED_TARGET, "engaged enemy refused")
    _free_shooting_fixture(f)


func test_engaged_enemy_protected_even_where_not_touching() -> void:
    var f := _engaged_shooting_fixture()
    var squads: Array = f.battle.get_squads()
    var s: SquadState = f.battle.get_squad(&"p1_s")
    var e: SquadState = f.battle.get_squad(&"p2_e")
    var far: ModelState = e.get_living_models()[1]
    _check(not EngagementRules.model_in_enemy_contact(e, far, squads), "p2_e's second model touches nobody")
    _check_eq(ShootingRules.validate_order(s, e, Phase.SHOOTING, true, f.battle), ShootingRules.OrderResult.ENGAGED_TARGET,
        "the whole squad is protected, not just its model in contact")
    # p2_x touches only p1_b; the shooter faces it, yet it is in the engagement.
    var x: SquadState = f.battle.get_squad(&"p2_x")
    _check(not EngagementRules.squads_in_contact(x, f.battle.get_squad(&"p1_c")), "p2_x is not in contact with p1_c")
    _check_eq(ShootingRules.validate_order(s, x, Phase.SHOOTING, true, f.battle), ShootingRules.OrderResult.ENGAGED_TARGET,
        "a multi-squad engagement protects every enemy in it")
    _free_shooting_fixture(f)


func test_every_squad_of_a_connected_engagement_is_protected() -> void:
    var f := _engaged_shooting_fixture()
    var squads: Array = f.battle.get_squads()
    var group: Array = []
    for found in EngagementRules.group(squads):
        if f.battle.get_squad(&"p2_x") in found.squads:
            group = found.squads
    _check_eq(_ids(group), ["p1_b", "p1_c", "p2_x", "p2_z"], "one connected engagement of four squads")
    var p2_s := _squad_at(&"p2_s", P2, [Vector2(40.0, 40.0)])
    f.battle.add_squad(p2_s)
    for member in group:
        var result := ShootingRules.validate_order(p2_s, member, Phase.SHOOTING, true, f.battle)
        var expected := ShootingRules.OrderResult.OWN_SQUAD if member.get_player() == P2 \
            else ShootingRules.OrderResult.ENGAGED_TARGET
        _check_eq(result, expected, "%s protected from a Player 2 shooter" % member.squad_id)
    f.battle.remove_squad(&"p2_s")
    var s: SquadState = f.battle.get_squad(&"p1_s")
    _check_eq(_ids(f.shooting.valid_targets(s)), ["p2_free"], "Player 1's only target is the unengaged enemy")
    _free_shooting_fixture(f)


func test_squad_leaving_engagement_becomes_targetable() -> void:
    var f := _engaged_shooting_fixture()
    var s: SquadState = f.battle.get_squad(&"p1_s")
    var e: SquadState = f.battle.get_squad(&"p2_e")
    _check(e not in f.shooting.valid_targets(s), "engaged: not a target")
    var models := e.get_living_models()
    e.place_models({models[0].model_id: Vector2(25.0, 15.0), models[1].model_id: Vector2(27.0, 15.0)})
    _check(not EngagementRules.is_in_active_engagement(e, f.battle.get_squads()), "no longer in contact")
    _check(e in f.shooting.valid_targets(s), "now a target again")
    _check_eq(ShootingRules.validate_order(s, e, Phase.SHOOTING, true, f.battle),
        ShootingRules.OrderResult.OK, "order accepted by the rules")
    _free_shooting_fixture(f)


func test_round_commitment_alone_does_not_protect_from_shooting() -> void:
    var f := _engaged_shooting_fixture()
    var s: SquadState = f.battle.get_squad(&"p1_s")
    var e: SquadState = f.battle.get_squad(&"p2_e")
    var tracker: EngagementTracker = f.tracker
    _check(tracker.commit([&"p1_e", &"p2_e"]) != null, "p1_e and p2_e committed to an engagement this round")
    var models := e.get_living_models()
    e.place_models({models[0].model_id: Vector2(25.0, 15.0), models[1].model_id: Vector2(27.0, 15.0)})
    _check(tracker.is_committed(&"p2_e"), "still committed for the round")
    _check(not EngagementRules.is_in_active_engagement(e, f.battle.get_squads()),
        "but not in an active engagement: no contact")
    _check(e in f.shooting.valid_targets(s), "so it may be shot at")
    f.activation.activate(s)
    f.shooting.dice = ScriptedDice.new([1])
    _check_eq(f.shooting.order_shot(s, e), ShootingRules.OrderResult.OK, "the controller accepts the shot")
    _check(f.activation.has_activated(s), "and it resolves normally")
    _free_shooting_fixture(f)


func test_direct_shot_at_engaged_or_friendly_squad_is_rejected() -> void:
    var f := _engaged_shooting_fixture()
    _check_eq([f.tm.current_phase, f.activation.get_active_player()], [Phase.SHOOTING, P1], "Player 1 to shoot")
    var s: SquadState = f.battle.get_squad(&"p1_s")
    var rejections := []
    var resolved := []
    f.shooting.shot_rejected.connect(func(_a, t, r): rejections.append([t.squad_id, r]))
    f.shooting.shot_resolved.connect(func(r): resolved.append(r))
    f.activation.activate(s)
    for id in [&"p2_e", &"p2_x", &"p2_z"]:
        _check_eq(f.shooting.order_shot(s, f.battle.get_squad(id)), ShootingRules.OrderResult.ENGAGED_TARGET,
            "%s refused" % id)
    for id in [&"p1_e", &"p1_f"]:
        _check_eq(f.shooting.order_shot(s, f.battle.get_squad(id)), ShootingRules.OrderResult.OWN_SQUAD,
            "%s refused" % id)
    _check_eq(rejections.size(), 5, "each rejection reported")
    _check(resolved.is_empty(), "nothing resolved: no dice rolled, no damage")
    _check(f.activation.is_active_squad(s), "activation not spent")
    _check_eq(f.tm.current_phase, Phase.SHOOTING, "phase unchanged")
    # A valid target is still accepted afterwards: hit 6, wound 6 (no save).
    f.shooting.dice = ScriptedDice.new([6, 6])
    var free: SquadState = f.battle.get_squad(&"p2_free")
    _check_eq(f.shooting.order_shot(s, free), ShootingRules.OrderResult.OK, "unengaged enemy still shot")
    _check(not f.shooting.is_allocation_pending(), "the wound has one recipient: allocated automatically")
    _check_eq(resolved.size(), 1, "shot resolved")
    _check_eq(resolved[0].get_hits() if not resolved.is_empty() else -1, 1, "rolled as before")
    _check_eq(f.battle.get_squad(&"p2_free"), null, "casualty removed")
    _check(f.activation.has_activated(s), "activation spent")
    _free_shooting_fixture(f)


func test_engaged_targets_not_offered_in_main_scene() -> void:
    var main: Node = await _load_main()
    var activation: ActivationController = main.get_node("ActivationController")
    var shooting: ShootingController = main.get_node("ShootingController")
    var overlay: MovementOverlay = main.get_node("GameBoard/MovementOverlay")
    var tm: TurnManager = main.get_node("TurnManager")
    _complete_phase(activation, main.battle, tm)
    _check_eq(tm.current_phase, Phase.SHOOTING, "Shooting phase")
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    main.selection.select(line)
    # Refinement 4.5: a target click activates the selected squad, so its
    # targets are ringed as soon as it could activate.
    _check_eq(overlay.shooting_targets(), [raider] as Array[SquadState], "targets ringed for a squad that could activate")
    activation.activate(line)
    _check_eq(overlay.shooting_targets(), [raider] as Array[SquadState], "the unengaged enemy is ringed")
    # A Player 1 squad lands in base contact with a Raider: the Raiders are
    # now engaged and no longer offered or accepted.
    var anchor: ModelState = raider.get_living_models()[0]
    var spot := Vector2.INF
    for i in 16:
        var candidate := anchor.position + Vector2.RIGHT.rotated(TAU * i / 16.0)
        var clear := true
        for squad in main.battle.get_squads():
            for model in squad.get_living_models():
                if model != anchor and model.position.distance_to(candidate) < 1.0:
                    clear = false
        if clear:
            spot = candidate
            break
    _check(spot != Vector2.INF, "found a contact spot")
    main.battle.add_squad(_squad_at(&"p1_guard", P1, [spot]))
    _check(EngagementRules.is_in_active_engagement(raider, main.battle.get_squads()), "Raiders engaged")
    _check(overlay.shooting_targets().is_empty(), "the engaged enemy is not ringed")
    _check(shooting.valid_targets(line).is_empty(), "nor offered as a target")
    _check_eq(shooting.order_shot(line, raider), ShootingRules.OrderResult.ENGAGED_TARGET, "a direct order is refused")
    _check_eq(_notice(main), "Raider Squad is engaged in combat: it cannot be shot at", "reason shown")
    _check(activation.is_active_squad(line), "activation kept")
    main.queue_free()
    await process_frame


# --- Task 2.4.1: engagement context is required for shooting validation ---

func test_validate_order_requires_engagement_context() -> void:
    var info := {}
    for method in ShootingRules.new().get_script().get_script_method_list():
        if method.name == "validate_order":
            info = method
    _check(not info.is_empty(), "validate_order found")
    var args: Array = info.get("args", [])
    var names: Array = args.map(func(a): return a.name)
    _check_eq(names, ["firing", "target", "phase", "firing_is_activated", "battle"], "it takes the battlefield")
    _check_eq(args.back().class_name if not args.is_empty() else &"", &"BattleState",
        "as the authoritative BattleState, not a caller-chosen squad list")
    _check_eq(info.get("default_args", ["?"]), [], "no argument is optional: the battlefield cannot be left out")


func test_validate_order_with_missing_or_inconsistent_battlefield_fails_explicitly() -> void:
    var f := _engaged_shooting_fixture()
    var s: SquadState = f.battle.get_squad(&"p1_s")
    var engaged: SquadState = f.battle.get_squad(&"p2_e")
    var free: SquadState = f.battle.get_squad(&"p2_free")
    print("        (the next error is expected)")
    _check_eq(ShootingRules.validate_order(s, engaged, Phase.SHOOTING, true, null),
        ShootingRules.OrderResult.NO_ENGAGEMENT_CONTEXT, "no battlefield: refused, not treated as unengaged")
    print("        (the next error is expected)")
    _check_eq(ShootingRules.validate_order(s, free, Phase.SHOOTING, true, BattleState.new()),
        ShootingRules.OrderResult.NO_ENGAGEMENT_CONTEXT, "target not on that battlefield: refused even for a free enemy")
    # Same id, different object: the battlefield and the squads disagree.
    var impostor := _squad_at(&"p2_free", P2, [Vector2(20.0, 10.0)])
    print("        (the next error is expected)")
    _check_eq(ShootingRules.validate_order(s, impostor, Phase.SHOOTING, true, f.battle),
        ShootingRules.OrderResult.NO_ENGAGEMENT_CONTEXT, "inconsistent target: refused")
    var stray := _squad_at(&"p1_stray", P1, [Vector2(5.0, 5.0)])
    print("        (the next error is expected)")
    _check_eq(ShootingRules.validate_order(stray, free, Phase.SHOOTING, true, f.battle),
        ShootingRules.OrderResult.NO_ENGAGEMENT_CONTEXT, "firing squad not on the battlefield: refused")
    _check_eq(ShootingRules.validate_order(s, f.battle.get_squad(&"p1_e"), Phase.SHOOTING, true, null),
        ShootingRules.OrderResult.OWN_SQUAD, "refusal order kept: a friendly squad is OWN_SQUAD first")
    _check_eq(ShootingRules.validate_order(s, engaged, Phase.SHOOTING, true, f.battle),
        ShootingRules.OrderResult.ENGAGED_TARGET, "with the battlefield: engaged")
    _check_eq(ShootingRules.validate_order(s, free, Phase.SHOOTING, true, f.battle),
        ShootingRules.OrderResult.OK, "with the battlefield: free enemy allowed")
    _free_shooting_fixture(f)


func test_omitted_engagement_neighbour_cannot_unprotect_a_target() -> void:
    # Regression: with a caller-chosen squad list, [shooter, p2_e] (leaving out
    # p1_e, the friendly squad p2_e is fighting) made p2_e look unengaged and
    # the order was accepted. The rules now read every squad from the
    # battlefield itself, so the neighbour cannot be omitted.
    var f := _engaged_shooting_fixture()
    var s: SquadState = f.battle.get_squad(&"p1_s")
    var e: SquadState = f.battle.get_squad(&"p2_e")
    var partial: Array = [s, e]
    _check(not EngagementRules.is_in_active_engagement(e, partial), "the partial list hides the engagement")
    _check(EngagementRules.is_in_active_engagement(e, f.battle.get_squads()), "the battlefield shows it")
    _check_eq(ShootingRules.validate_order(s, e, Phase.SHOOTING, true, f.battle),
        ShootingRules.OrderResult.ENGAGED_TARGET, "the rules judge by the whole battlefield")
    f.activation.activate(s)
    _check_eq(f.shooting.order_shot(s, e), ShootingRules.OrderResult.ENGAGED_TARGET, "the controller refuses it")
    _check(e not in f.shooting.valid_targets(s), "and does not offer it")
    _check(f.activation.is_active_squad(s), "activation not spent")
    _free_shooting_fixture(f)


func test_unbound_shooting_controller_cannot_bypass_engagement() -> void:
    var f := _engaged_shooting_fixture()
    var s: SquadState = f.battle.get_squad(&"p1_s")
    var tm: TurnManager = f.tm
    var activation: ActivationController = f.activation
    activation.activate(s)
    # A controller bound to a different, empty battle has no engagement context
    # for these squads: it must refuse, not judge them unengaged.
    var other := ShootingController.new()
    other.bind(tm, activation, BattleState.new())
    other.dice = ScriptedDice.new([])
    print("        (the next error is expected)")
    _check_eq(other.order_shot(s, f.battle.get_squad(&"p2_e")), ShootingRules.OrderResult.NO_ENGAGEMENT_CONTEXT,
        "refused explicitly")
    _check(other.valid_targets(s).is_empty(), "offers nothing")
    _check(activation.is_active_squad(s), "activation not spent")
    other.free()
    _free_shooting_fixture(f)


func test_valid_targets_and_order_shot_agree() -> void:
    var f := _engaged_shooting_fixture()
    var s: SquadState = f.battle.get_squad(&"p1_s")
    # p2_e is still committed for the round but is moved out of contact.
    f.tracker.commit([&"p1_e", &"p2_e"])
    var e: SquadState = f.battle.get_squad(&"p2_e")
    var models := e.get_living_models()
    e.place_models({models[0].model_id: Vector2(25.0, 15.0), models[1].model_id: Vector2(27.0, 15.0)})
    f.activation.activate(s)
    var offered := _ids(f.shooting.valid_targets(s))
    _check_eq(offered, ["p2_e", "p2_free"], "offered: the free enemy and the committed-but-unengaged one")
    var refused := []
    for target in f.battle.get_squads():
        if String(target.squad_id) in offered:
            continue
        var result: ShootingRules.OrderResult = f.shooting.order_shot(s, target)
        _check(result != ShootingRules.OrderResult.OK, "%s not offered and refused" % target.squad_id)
        refused.append(String(target.squad_id))
    refused.sort()
    _check_eq(refused, ["p1_b", "p1_c", "p1_e", "p1_f", "p1_s", "p2_x", "p2_z"], "every other squad refused")
    _check(f.activation.is_active_squad(s), "refusals spent nothing")
    f.shooting.dice = ScriptedDice.new([1])
    _check_eq(f.shooting.order_shot(s, e), ShootingRules.OrderResult.OK, "an offered target is accepted")
    _check(f.activation.has_activated(s), "and the shot resolves")
    _free_shooting_fixture(f)


# --- Task 2.5.1: fixed objective foundations ---

const OBJECTIVE_BOARD := Vector2(48.0, 32.0)


## An objective setup for tests. Temporary fixture data.
func _objective(objective_id: StringName, position: Vector2, radius := 3.0, display_name := "") -> ObjectiveSetup:
    var setup := ObjectiveSetup.new()
    setup.objective_id = objective_id
    setup.display_name = display_name if display_name != "" else String(objective_id)
    setup.position = position
    setup.control_radius = radius
    return setup


func _objectives(list: Array) -> Array[ObjectiveSetup]:
    var typed: Array[ObjectiveSetup] = []
    typed.assign(list)
    return typed


func _battle_of(squads: Array) -> BattleState:
    var battle := BattleState.new()
    for squad in squads:
        battle.add_squad(squad)
    return battle


func _status(objective: ObjectiveSetup, battle: BattleState) -> Array:
    var status := ObjectiveRules.status_of(objective, battle)
    return [status.control, status.player]


func test_objective_placement_valid() -> void:
    var setups := _objectives([_objective(&"a", Vector2(16.0, 24.0)), _objective(&"b", Vector2(24.0, 16.0)),
        _objective(&"c", Vector2(32.0, 24.0), 2.5)])
    _check_eq(ObjectiveRules.placement_errors(setups, OBJECTIVE_BOARD), PackedStringArray(), "a valid set is accepted")
    _check_eq(ObjectiveRules.placement_errors(_objectives([]), OBJECTIVE_BOARD), PackedStringArray(), "no objectives is valid")
    _check_eq(ObjectiveSetup.new().control_radius, 3.0, "the default control radius is 3.0")


func test_objective_terrain_under_centre_permitted() -> void:
    # A footprint with heavy cover, difficult ground and a line-of-sight
    # blocker all under one objective's centre; impassable terrain only nearby.
    var area := _rect_poly(8.0, 8.0, 14.0, 14.0)
    var wall := _rect_poly(14.5, 10.0, 15.5, 12.0)
    var terrain := _terrain([_piece(area, area, TerrainPiece.Cover.HEAVY, true), _piece(PackedVector2Array(),
        PackedVector2Array(), TerrainPiece.Cover.NONE, false, wall)])
    var on_terrain := _objective(&"t", Vector2(11.0, 11.0))
    _check_eq(ObjectiveRules.placement_errors(_objectives([on_terrain]), OBJECTIVE_BOARD, terrain), PackedStringArray(),
        "footprint, cover, difficult ground and LOS blocker under the centre are allowed")
    var near_wall := _objective(&"w", Vector2(13.0, 11.0))
    _check_eq(ObjectiveRules.placement_errors(_objectives([near_wall]), OBJECTIVE_BOARD, terrain), PackedStringArray(),
        "the circle may overlap impassable terrain: only the centre is restricted")


func test_objective_ids_must_be_present_and_unique() -> void:
    var errors := ObjectiveRules.placement_errors(_objectives([_objective(&"", Vector2(10.0, 10.0))]), OBJECTIVE_BOARD)
    _check_eq(errors.size(), 1, "empty id refused: %s" % [errors])
    _check(errors.size() == 1 and errors[0].contains("has no id"), "and says so")
    errors = ObjectiveRules.placement_errors(_objectives([_objective(&"a", Vector2(10.0, 10.0)),
        _objective(&"b", Vector2(20.0, 10.0)), _objective(&"a", Vector2(30.0, 10.0))]), OBJECTIVE_BOARD)
    _check_eq(errors.size(), 1, "duplicate id refused: %s" % [errors])
    _check(errors.size() == 1 and errors[0].contains("duplicates the id of objective setup #0"), "naming the first")
    var with_null: Array[ObjectiveSetup] = [_objective(&"a", Vector2(10.0, 10.0)), null]
    _check_eq(ObjectiveRules.placement_errors(with_null, OBJECTIVE_BOARD).size(), 1, "an empty setup entry refused")


func test_objective_radius_must_be_valid() -> void:
    for radius in [0.0, -1.0, INF, NAN]:
        var errors := ObjectiveRules.placement_errors(_objectives([_objective(&"a", Vector2(24.0, 16.0), radius)]),
            OBJECTIVE_BOARD)
        _check_eq(errors.size(), 1, "radius %s refused: %s" % [radius, errors])
        _check(errors.size() == 1 and errors[0].contains("invalid control radius"), "radius %s: reason given" % radius)


func test_objective_circle_must_stay_on_board() -> void:
    for position in [Vector2(3.0, 16.0), Vector2(45.0, 16.0), Vector2(24.0, 3.0), Vector2(24.0, 29.0), Vector2(3.0, 3.0)]:
        _check_eq(ObjectiveRules.placement_errors(_objectives([_objective(&"a", position)]), OBJECTIVE_BOARD),
            PackedStringArray(), "circle touching the edge at %s is on the battlefield" % position)
    for position in [Vector2(2.99, 16.0), Vector2(45.01, 16.0), Vector2(24.0, 2.99), Vector2(24.0, 29.01),
            Vector2(-5.0, 16.0)]:
        var errors := ObjectiveRules.placement_errors(_objectives([_objective(&"a", position)]), OBJECTIVE_BOARD)
        _check(errors.size() == 1 and errors[0].contains("not entirely on the battlefield"),
            "circle crossing the edge at %s refused: %s" % [position, errors])


func test_objective_centre_not_in_impassable_terrain() -> void:
    var wall := _rect_poly(20.0, 10.0, 28.0, 12.0)
    var terrain := _terrain([_piece(PackedVector2Array(), PackedVector2Array(), TerrainPiece.Cover.NONE, false, wall)])
    for position in [Vector2(24.0, 11.0), Vector2(24.0, 12.0), Vector2(20.0, 10.0)]:
        var errors := ObjectiveRules.placement_errors(_objectives([_objective(&"a", position)]), OBJECTIVE_BOARD, terrain)
        _check(errors.size() == 1 and errors[0].contains("inside impassable terrain"),
            "centre at %s (inside or on the boundary) refused: %s" % [position, errors])
    _check_eq(ObjectiveRules.placement_errors(_objectives([_objective(&"a", Vector2(24.0, 12.01))]), OBJECTIVE_BOARD,
        terrain), PackedStringArray(), "centre just outside is allowed")


func test_objective_circles_overlap_rejected_tangent_accepted() -> void:
    _check_eq(ObjectiveRules.placement_errors(_objectives([_objective(&"a", Vector2(10.0, 10.0)),
        _objective(&"b", Vector2(16.0, 10.0))]), OBJECTIVE_BOARD), PackedStringArray(), "tangent circles accepted")
    _check_eq(ObjectiveRules.placement_errors(_objectives([_objective(&"a", Vector2(10.0, 10.0)),
        _objective(&"b", Vector2(10.0, 14.0), 1.0)]), OBJECTIVE_BOARD), PackedStringArray(),
        "tangent circles of different radii accepted")
    var errors := ObjectiveRules.placement_errors(_objectives([_objective(&"a", Vector2(10.0, 10.0)),
        _objective(&"b", Vector2(15.99, 10.0))]), OBJECTIVE_BOARD)
    _check(errors.size() == 1 and errors[0].contains("control circles overlap"), "overlapping circles refused: %s" % [errors])
    errors = ObjectiveRules.placement_errors(_objectives([_objective(&"a", Vector2(10.0, 10.0)),
        _objective(&"b", Vector2(10.0, 10.0))]), OBJECTIVE_BOARD)
    _check_eq(errors.size(), 1, "concentric circles refused: %s" % [errors])


func test_objective_range_uses_the_whole_base() -> void:
    var objective := _objective(&"a", Vector2(20.0, 20.0))
    _check(ObjectiveRules.in_range(objective, Vector2(23.5, 20.0), 0.5), "base exactly touching the radius counts")
    _check(ObjectiveRules.in_range(objective, Vector2(20.0, 16.5), 0.5), "touching from another direction")
    _check(ObjectiveRules.in_range(objective, Vector2(23.3, 20.0), 0.5), "centre outside, part of the base inside")
    _check(ObjectiveRules.in_range(objective, Vector2(20.0, 20.0), 0.5), "base on the centre")
    _check(not ObjectiveRules.in_range(objective, Vector2(23.502, 20.0), 0.5), "base 0.002 beyond the radius: out")
    _check(not ObjectiveRules.in_range(objective, Vector2(24.0, 20.0), 0.5), "base a half-unit beyond: out")
    var diagonal := Vector2(20.0, 20.0) + Vector2(1.0, 1.0).normalized() * 4.0
    _check(ObjectiveRules.in_range(objective, diagonal, 1.0), "a larger base touching diagonally counts")
    # Through presence, with real models.
    var battle := _battle_of([_squad_at(&"p1_a", P1, [Vector2(23.5, 20.0), Vector2(20.0, 23.3), Vector2(23.6, 18.0)])])
    _check_eq(ObjectiveRules.presence(objective, battle), {P1: 2, P2: 0}, "touching and partly inside count; beyond does not")


func test_objective_eligibility_by_morale() -> void:
    var objective := _objective(&"a", Vector2(20.0, 20.0))
    var steady := _squad_at(&"p1_s", P1, [Vector2(19.0, 20.0)])
    var shaken := _squad_at(&"p1_h", P1, [Vector2(21.0, 20.0)])
    var broken := _squad_at(&"p2_b", P2, [Vector2(20.0, 19.0), Vector2(20.0, 21.0)])
    shaken.morale_status = SquadState.MoraleStatus.SHAKEN
    broken.morale_status = SquadState.MoraleStatus.BROKEN
    _check(ObjectiveRules.is_eligible(steady), "Steady counts")
    _check(ObjectiveRules.is_eligible(shaken), "Shaken counts")
    _check(not ObjectiveRules.is_eligible(broken), "Broken does not")
    var battle := _battle_of([steady, shaken, broken])
    _check_eq(ObjectiveRules.presence(objective, battle), {P1: 2, P2: 0}, "the Broken squad's two models are not counted")
    _check_eq(_status(objective, battle), [ObjectiveRules.ControlState.CONTROLLED, P1], "Player 1 controls it")
    broken.morale_status = SquadState.MoraleStatus.STEADY
    _check_eq(_status(objective, battle), [ObjectiveRules.ControlState.CONTESTED, TurnManager.NO_PLAYER],
        "once it rallies, its models count again")
    shaken.morale_restricted_this_turn = true
    shaken.rally_attempted_this_turn = true
    _check_eq(ObjectiveRules.presence(objective, battle), {P1: 2, P2: 2}, "regrouping or rallying does not disqualify")


func test_objective_engaged_and_committed_squads_count() -> void:
    var objective := _objective(&"a", Vector2(20.0, 20.0))
    var a := _squad_at(&"p1_a", P1, [Vector2(19.5, 20.0)])
    var x := _squad_at(&"p2_x", P2, [Vector2(20.5, 20.0), Vector2(22.0, 20.0)])
    var battle := _battle_of([a, x])
    _check(EngagementRules.is_in_active_engagement(a, battle.get_squads()), "p1_a and p2_x are engaged")
    _check_eq(ObjectiveRules.presence(objective, battle), {P1: 1, P2: 2}, "engaged squads count normally")
    _check_eq(_status(objective, battle), [ObjectiveRules.ControlState.CONTROLLED, P2], "Player 2 controls it")
    # Committed for the round, but no longer in contact.
    var tracker := EngagementTracker.new()
    tracker.commit([&"p1_a", &"p2_x"])
    a.place_models({a.get_living_models()[0].model_id: Vector2(18.0, 20.0)})
    _check(tracker.is_committed(&"p1_a") and not EngagementRules.is_in_active_engagement(a, battle.get_squads()),
        "p1_a is committed this round but not in an active engagement")
    _check_eq(ObjectiveRules.presence(objective, battle), {P1: 1, P2: 2}, "commitment changes nothing")


func test_objective_presence_sums_squads_and_resolves_control() -> void:
    var objective := _objective(&"a", Vector2(20.0, 20.0))
    var a := _squad_at(&"p1_a", P1, [Vector2(18.0, 18.0)])
    var b := _squad_at(&"p1_b", P1, [Vector2(18.0, 22.0), Vector2(19.5, 22.0)])
    var x := _squad_at(&"p2_x", P2, [Vector2(22.0, 18.0), Vector2(22.0, 19.5)])
    var y := _squad_at(&"p2_y", P2, [Vector2(22.0, 22.0)])
    var battle := _battle_of([a, b, x, y])
    _check_eq(ObjectiveRules.presence(objective, battle), {P1: 3, P2: 3}, "each player's squads are summed")
    _check_eq(_status(objective, battle), [ObjectiveRules.ControlState.CONTESTED, TurnManager.NO_PLAYER],
        "equal presence: contested")
    battle.remove_squad(&"p2_y")
    _check_eq(_status(objective, battle), [ObjectiveRules.ControlState.CONTROLLED, P1], "a one-model margin controls")
    battle.add_squad(y)
    battle.remove_squad(&"p1_a")
    _check_eq(_status(objective, battle), [ObjectiveRules.ControlState.CONTROLLED, P2], "the other way round")
    var status := ObjectiveRules.resolve({P1: 0, P2: 0})
    _check_eq([status.control, status.player], [ObjectiveRules.ControlState.UNCONTROLLED, TurnManager.NO_PLAYER],
        "nobody present: uncontrolled")
    _check_eq(ObjectiveRules.resolve({P1: 5, P2: 4}).player, P1, "5 to 4: Player 1")
    _check_eq(ObjectiveRules.resolve({P1: 0, P2: 1}).player, P2, "0 to 1: Player 2")
    _check_eq(ObjectiveRules.resolve({P1: 2, P2: 2}).control, ObjectiveRules.ControlState.CONTESTED, "2 to 2: contested")


func test_objective_excludes_removed_models_and_squads() -> void:
    var objective := _objective(&"a", Vector2(20.0, 20.0))
    var a := _squad_at(&"p1_a", P1, [Vector2(19.0, 20.0), Vector2(20.0, 19.0)])
    var x := _squad_at(&"p2_x", P2, [Vector2(21.5, 20.0)])
    var battle := _battle_of([a, x])
    _check_eq(ObjectiveRules.presence(objective, battle), {P1: 2, P2: 1}, "all present")
    a.take_wound(a.get_living_models()[1].model_id)
    _check_eq(ObjectiveRules.presence(objective, battle), {P1: 1, P2: 1}, "a removed model no longer counts")
    _check_eq(_status(objective, battle)[0], ObjectiveRules.ControlState.CONTESTED, "now contested")
    battle.remove_squad(&"p2_x")
    _check_eq(_status(objective, battle), [ObjectiveRules.ControlState.CONTROLLED, P1],
        "a squad removed from the battlefield no longer counts")
    a.take_wound(a.get_living_models()[0].model_id)
    _check(a.is_destroyed(), "p1_a destroyed (still listed)")
    _check_eq(ObjectiveRules.presence(objective, battle), {P1: 0, P2: 0}, "a destroyed squad counts nothing")


func test_objective_uncontrolled_when_everyone_leaves() -> void:
    var objective := _objective(&"a", Vector2(20.0, 20.0))
    var a := _squad_at(&"p1_a", P1, [Vector2(20.0, 20.0), Vector2(21.0, 21.0)])
    var battle := _battle_of([a])
    _check_eq(_status(objective, battle), [ObjectiveRules.ControlState.CONTROLLED, P1], "held while present")
    var models := a.get_living_models()
    a.place_models({models[0].model_id: Vector2(23.0, 20.0), models[1].model_id: Vector2(30.0, 20.0)})
    _check_eq(_status(objective, battle), [ObjectiveRules.ControlState.CONTROLLED, P1], "one model still touching")
    a.place_models({models[0].model_id: Vector2(26.0, 20.0)})
    _check_eq(_status(objective, battle), [ObjectiveRules.ControlState.UNCONTROLLED, TurnManager.NO_PLAYER],
        "no eligible model in range: uncontrolled at once, nothing remembered")


func test_objectives_in_main_scene() -> void:
    var main: Node = await _load_main()
    _check(main.objective_errors.is_empty(), "the main scene's objectives are valid: %s" % [main.objective_errors])
    var expected := [[&"objective_a", "A", Vector2(16.0, 24.0)], [&"objective_b", "B", Vector2(24.0, 16.0)],
        [&"objective_c", "C", Vector2(32.0, 24.0)]]
    var actual: Array = main.objectives.map(func(o: ObjectiveSetup) -> Array: return [o.objective_id, o.display_name, o.position])
    _check_eq(actual, expected, "three objectives A, B and C")
    _check(main.objectives.all(func(o: ObjectiveSetup) -> bool: return o.control_radius == 3.0), "each with radius 3.0")
    for objective in main.objectives:
        for placed in main.terrain.get_placed():
            _check(not TerrainGeometry.swept_circle_overlaps(objective.position, objective.position,
                objective.control_radius, placed.footprint, 0.0),
                "%s clear of the %s footprint" % [objective.display_name, placed.piece.terrain_name])
        for squad in main.battle.get_squads():
            for model in squad.get_living_models():
                _check(not ObjectiveRules.in_range(objective, model.position, model.get_base_radius()),
                    "%s clear of %s's starting bases" % [objective.display_name, squad.squad_id])
    # Drawn above the terrain, beneath the movement overlay and the squads.
    var layer: ObjectiveLayer = main.get_node("GameBoard/ObjectiveLayer")
    var order: Array = ["TerrainLayer", "ObjectiveLayer", "MovementOverlay", "Squads"].map(
        func(n: String) -> int: return main.get_node("GameBoard/" + n).get_index())
    _check(order[0] < order[1] and order[1] < order[2] and order[2] < order[3], "draw order: terrain, objectives, overlay, squads: %s" % [order])
    _check_eq(layer.get_objectives(), main.objectives, "the layer shows the validated objectives")
    var b: ObjectiveSetup = main.objectives[1]
    _check_eq(ObjectiveLayer.colors_for(layer.displayed_status(b)), [SquadToken.NEUTRAL_COLOR] as Array[Color],
        "B starts uncontrolled: neutral")
    # The layer follows current positions: move Line Squad onto B, then a Raider.
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    line.board_position = Vector2(22.5, 16.0)
    _check_eq(ObjectiveLayer.colors_for(layer.displayed_status(b)), [SquadToken.PLAYER_COLORS[P1]] as Array[Color],
        "Line Squad on B: Player 1's colour")
    var raiders := raider.get_living_models()
    raider.place_models({raiders[0].model_id: Vector2(26.0, 14.0), raiders[1].model_id: Vector2(26.0, 16.0),
        raiders[2].model_id: Vector2(26.0, 18.0)})
    var line_models := line.get_living_models()
    line.place_models({line_models[0].model_id: Vector2(22.0, 14.0), line_models[1].model_id: Vector2(22.0, 16.0),
        line_models[2].model_id: Vector2(22.0, 18.0), line_models[3].model_id: Vector2(18.0, 16.0)})
    _check_eq(ObjectiveRules.presence(b, main.battle), {P1: 3, P2: 3}, "three each on B")
    _check_eq(ObjectiveLayer.colors_for(layer.displayed_status(b)),
        [SquadToken.PLAYER_COLORS[P1], SquadToken.PLAYER_COLORS[P2]] as Array[Color], "contested: both colours")
    main.queue_free()
    await process_frame


func test_invalid_objective_setup_rejected_in_main() -> void:
    var main: Node = _legacy_main()
    main.scenario.objective_setups = _objectives([_objective(&"a", Vector2(16.0, 24.0)), _objective(&"a", Vector2(32.0, 24.0))])
    print("        (the next error is expected)")
    root.add_child(main)
    await process_frame
    _check_eq(main.objective_errors.size(), 1, "the duplicate id is reported: %s" % [main.objective_errors])
    _check(main.objectives.is_empty(), "no objective is placed from an invalid setup")
    _check(main.objective_layer.get_objectives().is_empty(), "and none is drawn")
    _check_eq(main.turn_manager.turn_number, 0, "the game does not start")
    _check(_notice(main).begins_with("Invalid objective setup"), "the HUD says why: %s" % _notice(main))
    main.queue_free()
    await process_frame


# --- Task 2.5.2: objective scoring and victory ---

## The main scene's objectives: A (16, 24), B (24, 16), C (32, 24), radius 3.
func _scenario_objectives() -> Array[ObjectiveSetup]:
    return _objectives([_objective(&"objective_a", Vector2(16.0, 24.0), 3.0, "A"),
        _objective(&"objective_b", Vector2(24.0, 16.0), 3.0, "B"),
        _objective(&"objective_c", Vector2(32.0, 24.0), 3.0, "C")])


func _points(score: VictoryRules.RoundScore) -> Array:
    return [score.points[P1], score.points[P2]]


func _totals(score: VictoryRules.RoundScore) -> Array:
    return [score.totals[P1], score.totals[P2]]


## A started game of `squads` with the scenario objectives, round-end scoring
## and a round limit (no Assault or Consolidation procedures: those phases end
## at once). Free with _free_scoring_fixture.
func _scoring_fixture(squads: Array, round_limit: int) -> Dictionary:
    var battle := _battle_of(squads)
    var tm := _new_turn_manager()
    tm.round_limit = round_limit
    var activation := ActivationController.new()
    activation.bind(battle, tm)
    var scoring := ObjectiveController.new()
    var objectives := _scenario_objectives()
    scoring.bind(tm, battle, objectives)
    var log := {"scored": [], "ended": [], "turns": [], "phases": []}
    scoring.round_scored.connect(func(score): log.scored.append(score))
    tm.game_ended.connect(func(turn): log.ended.append(turn))
    tm.turn_started.connect(func(turn): log.turns.append(turn))
    tm.phase_changed.connect(func(phase, turn): log.phases.append([turn, phase]))
    tm.start_game()
    return {"battle": battle, "tm": tm, "activation": activation, "scoring": scoring, "objectives": objectives,
        "log": log}


func _free_scoring_fixture(f: Dictionary) -> void:
    f.activation.free()
    f.tm.free()


## Completes phases (every squad activates and ends) until `rounds` more rounds
## have finished or the game is over.
func _play_rounds(activation: ActivationController, battle: BattleState, tm: TurnManager, rounds: int) -> void:
    var target := tm.turn_number + rounds
    var guard := 0
    while not tm.is_game_over() and tm.turn_number < target and guard < 200:
        _complete_phase(activation, battle, tm)
        guard += 1


func test_scoring_one_player_controls_all_three() -> void:
    var battle := _battle_of([_squad_at(&"p1_a", P1, [Vector2(16.0, 24.0), Vector2(17.0, 24.0), Vector2(15.0, 24.0)]),
        _squad_at(&"p1_b", P1, [Vector2(24.0, 16.0)]), _squad_at(&"p1_c", P1, [Vector2(32.0, 24.0)])])
    var score := VictoryRules.score_checkpoint(_scenario_objectives(), battle, 1, VictoryRules.zero_scores())
    _check_eq(_points(score), [3, 0], "Player 1 controls A, B and C: 3 VP")
    _check_eq(_totals(score), [3, 0], "totals")
    _check_eq(score.entries.map(func(e): return e.objective.display_name), ["A", "B", "C"], "each objective scored once, in order")
    _check_eq(score.round, 1, "round recorded")


func test_scoring_split_objectives() -> void:
    var battle := _battle_of([_squad_at(&"p1_a", P1, [Vector2(16.0, 24.0)]),
        _squad_at(&"p2_b", P2, [Vector2(24.0, 16.0), Vector2(25.0, 16.0)]), _squad_at(&"p2_c", P2, [Vector2(32.0, 24.0)])])
    var score := VictoryRules.score_checkpoint(_scenario_objectives(), battle, 1, {P1: 4, P2: 1})
    _check_eq(_points(score), [1, 2], "A to Player 1, B and C to Player 2")
    _check_eq(_totals(score), [5, 3], "added to the previous totals")


func test_scoring_contested_and_uncontrolled_award_nothing() -> void:
    var broken := _squad_at(&"p2_c", P2, [Vector2(32.0, 24.0)])
    broken.morale_status = SquadState.MoraleStatus.BROKEN
    var battle := _battle_of([_squad_at(&"p1_b", P1, [Vector2(23.0, 16.0)]), _squad_at(&"p2_b", P2, [Vector2(25.0, 16.0)]),
        broken])
    var score := VictoryRules.score_checkpoint(_scenario_objectives(), battle, 1, VictoryRules.zero_scores())
    var controls: Array = score.entries.map(func(e): return e.status.control)
    _check_eq(controls, [ObjectiveRules.ControlState.UNCONTROLLED, ObjectiveRules.ControlState.CONTESTED,
        ObjectiveRules.ControlState.UNCONTROLLED], "A empty, B contested, C held only by a Broken squad")
    _check_eq(_points(score), [0, 0], "no points")


func test_scores_accumulate_and_are_never_rewritten() -> void:
    var p1 := _squad_at(&"p1_a", P1, [Vector2(16.0, 24.0)])
    var p2 := _squad_at(&"p2_a", P2, [Vector2(40.0, 8.0)])
    var f := _scoring_fixture([p1, p2], 5)
    _play_rounds(f.activation, f.battle, f.tm, 1)
    var scoring: ObjectiveController = f.scoring
    _check_eq(scoring.history.size(), 1, "round 1 scored once")
    _check_eq(_points(scoring.history[0]), [1, 0], "round 1: Player 1 holds A")
    # Between checkpoints, Player 1 leaves A and Player 2 takes it.
    p1.place_models({p1.get_living_models()[0].model_id: Vector2(8.0, 16.0)})
    p2.place_models({p2.get_living_models()[0].model_id: Vector2(16.0, 24.0)})
    _check_eq(scoring.scores, {P1: 1, P2: 0}, "the score holds until the next checkpoint")
    _play_rounds(f.activation, f.battle, f.tm, 1)
    _check_eq(_points(scoring.history[0]), [1, 0], "round 1's score is unchanged")
    _check_eq(_totals(scoring.history[0]), [1, 0], "and so are its totals")
    _check_eq(_points(scoring.history[1]), [0, 1], "round 2: Player 2 holds A")
    _check_eq(scoring.scores, {P1: 1, P2: 1}, "1-1")
    # Player 2 also takes B; rounds 3 and 4 give 2 each.
    p2.place_models({p2.get_living_models()[0].model_id: Vector2(24.0, 16.0)})
    var second := _squad_at(&"p2_b", P2, [Vector2(16.0, 24.0)])
    f.battle.add_squad(second)
    _play_rounds(f.activation, f.battle, f.tm, 2)
    _check_eq(scoring.history.map(func(s): return _totals(s)), [[1, 0], [1, 1], [1, 3], [1, 5]],
        "totals accumulate round by round")
    _check_eq(f.log.scored.size(), 4, "one round_scored per round")
    _free_scoring_fixture(f)


func test_round_limit_ends_the_game_after_the_last_checkpoint() -> void:
    var f := _scoring_fixture([_squad_at(&"p1_a", P1, [Vector2(16.0, 24.0)]), _squad_at(&"p2_c", P2, [Vector2(32.0, 24.0)]),
        _squad_at(&"p2_b", P2, [Vector2(24.0, 16.0)])], 3)
    var results := []
    f.scoring.game_finished.connect(func(r): results.append(r))
    _play_rounds(f.activation, f.battle, f.tm, 2)
    _check(not f.tm.is_game_over(), "not over after 2 of 3 rounds")
    _check_eq(f.tm.turn_number, 3, "round 3 under way")
    _play_rounds(f.activation, f.battle, f.tm, 5)
    _check(f.tm.is_game_over(), "over after round 3")
    _check_eq([f.tm.turn_number, f.tm.current_phase], [3, Phase.CONSOLIDATION], "still at round 3's Consolidation")
    _check_eq(f.log.ended, [3], "game_ended once, for round 3")
    _check_eq(f.scoring.history.size(), 3, "three checkpoints: the last one before the game ends")
    _check_eq(results.size(), 1, "one result")
    var result: VictoryRules.GameResult = f.scoring.result
    _check(result != null and result.winner == P2 and result.rounds == 3, "Player 2 wins (6-3) after 3 rounds")
    _check_eq(result.scores if result else {}, {P1: 3, P2: 6}, "final scores")
    await process_frame
    await process_frame
    _check_eq(f.log.turns, [1, 2, 3], "no round 4 ever starts, even on later frames")
    _free_scoring_fixture(f)


func test_final_result_winner_and_draw() -> void:
    var result := VictoryRules.final_result({P1: 4, P2: 2}, 5)
    _check_eq([result.winner, result.is_draw(), result.rounds], [P1, false, 5], "4-2: Player 1 wins")
    result = VictoryRules.final_result({P1: 1, P2: 3}, 5)
    _check_eq([result.winner, result.is_draw()], [P2, false], "1-3: Player 2 wins")
    result = VictoryRules.final_result({P1: 3, P2: 3}, 5)
    _check_eq([result.winner, result.is_draw()], [TurnManager.NO_PLAYER, true], "3-3: draw")
    result = VictoryRules.final_result({P1: 0, P2: 0}, 5)
    _check(result.is_draw(), "0-0: draw")
    _check_eq(HUD.format_result(VictoryRules.final_result({P1: 4, P2: 2}, 5)), "Player 1 wins 4-2", "formatted win")
    _check_eq(HUD.format_result(VictoryRules.final_result({P1: 1, P2: 3}, 5)), "Player 2 wins 1-3", "formatted loss")
    _check_eq(HUD.format_result(VictoryRules.final_result({P1: 2, P2: 2}, 5)), "Draw 2-2", "formatted draw")


func test_equal_final_scores_draw_in_play() -> void:
    var f := _scoring_fixture([_squad_at(&"p1_a", P1, [Vector2(16.0, 24.0)]), _squad_at(&"p2_c", P2, [Vector2(32.0, 24.0)])], 2)
    _play_rounds(f.activation, f.battle, f.tm, 5)
    _check(f.tm.is_game_over(), "over after 2 rounds")
    _check_eq(f.scoring.scores, {P1: 2, P2: 2}, "2-2")
    _check(f.scoring.result != null and f.scoring.result.is_draw(), "a draw")
    _free_scoring_fixture(f)


func test_elimination_does_not_end_the_game_early() -> void:
    var p1 := _squad_at(&"p1_a", P1, [Vector2(16.0, 24.0)])
    var p2 := _squad_at(&"p2_c", P2, [Vector2(32.0, 24.0)])
    var f := _scoring_fixture([p1, p2], 4)
    _play_rounds(f.activation, f.battle, f.tm, 1)
    _check_eq(f.scoring.scores, {P1: 1, P2: 1}, "1-1 after round 1")
    f.battle.remove_squad(&"p2_c")
    _check(f.battle.get_squads().all(func(s): return s.get_player() == P1), "Player 2 has no squads left")
    _play_rounds(f.activation, f.battle, f.tm, 1)
    _check(not f.tm.is_game_over(), "the game goes on")
    _check_eq(f.tm.turn_number, 3, "round 3 begins")
    _play_rounds(f.activation, f.battle, f.tm, 5)
    _check_eq(f.log.ended, [4], "it ends only at the round limit")
    _check_eq(f.scoring.history.size(), 4, "every round scored")
    _check_eq(f.scoring.scores, {P1: 4, P2: 1}, "Player 1 keeps scoring A")
    _check_eq(f.scoring.result.winner if f.scoring.result else -1, P1, "and wins on score")
    _free_scoring_fixture(f)


func test_nothing_happens_after_game_end() -> void:
    var p1 := _squad_at(&"p1_a", P1, [Vector2(16.0, 24.0)])
    var f := _scoring_fixture([p1, _squad_at(&"p2_c", P2, [Vector2(32.0, 24.0)])], 1)
    _play_rounds(f.activation, f.battle, f.tm, 5)
    _check(f.tm.is_game_over(), "over after round 1")
    var phases_before: int = f.log.phases.size()
    var tm: TurnManager = f.tm
    _check_eq(f.activation.can_activate(p1), ActivationController.Result.NOT_IN_PHASE, "no squad can activate")
    _check_eq(f.activation.activate(p1), ActivationController.Result.NOT_IN_PHASE, "activation refused")
    print("        (the next 5 errors are expected)")
    tm.start_game()
    _check_eq([tm.state, tm.turn_number], [TurnManager.State.GAME_OVER, 1], "start_game cannot restart a finished game")
    _check(not tm.begin_phase(1, 1), "no phase can begin")
    _check_eq(tm.start_activation(), TurnManager.NO_PLAYER, "no activation can start")
    _check(not tm.end_activation(), "nor end")
    _check(not tm.complete_procedure_phase(Phase.CONSOLIDATION), "the last procedure cannot be completed again")
    _complete_phase(f.activation, f.battle, tm)
    await process_frame
    await process_frame
    _check_eq(f.log.phases.size(), phases_before, "no phase change after the end")
    _check_eq(f.log.turns, [1], "no further round")
    _check_eq(f.scoring.history.size(), 1, "no further scoring")
    _check(tm.is_game_over() and tm.state == TurnManager.State.GAME_OVER, "still over")
    _free_scoring_fixture(f)


func test_round_limit_validation() -> void:
    for limit in [1, 5, 12]:
        _check_eq(VictoryRules.round_limit_errors(limit), PackedStringArray(), "%d rounds accepted" % limit)
    for limit in [0, -1, -5]:
        var errors := VictoryRules.round_limit_errors(limit)
        _check(errors.size() == 1 and errors[0].contains("positive integer"), "%d refused: %s" % [limit, errors])


func test_invalid_round_limit_rejected_in_main() -> void:
    for limit in [0, -2]:
        var main: Node = _legacy_main()
        main.scenario.round_limit = limit
        print("        (the next error is expected)")
        root.add_child(main)
        await process_frame
        _check_eq(main.round_limit_errors.size(), 1, "round limit %d reported: %s" % [limit, main.round_limit_errors])
        _check_eq(main.turn_manager.turn_number, 0, "round limit %d: the game does not start" % limit)
        _check(_notice(main).begins_with("Invalid round limit"), "the HUD says why")
        main.queue_free()
        await process_frame


func test_scoring_and_result_in_main_scene() -> void:
    var main: Node = _legacy_main()
    main.scenario.round_limit = 2
    root.add_child(main)
    await process_frame
    var tm: TurnManager = main.turn_manager
    var banner: PhaseBanner = main.hud.phase_banner
    _check_eq(tm.round_limit, 2, "the scenario's round limit reaches the turn manager")
    _check_eq([banner.points_labels[P1].text, banner.points_labels[P2].text], ["0", "0"], "initial score")
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var a: ObjectiveSetup = main.objectives[0]
    line.board_position = Vector2(16.0, 23.0)
    _check_eq(ObjectiveLayer.colors_for(main.objective_layer.displayed_status(a)), [SquadToken.PLAYER_COLORS[P1]] as Array[Color],
        "the live marker shows Player 1 on A at once")
    _check_eq([banner.points_labels[P1].text, banner.points_labels[P2].text], ["0", "0"], "but the score waits for the checkpoint")
    _play_rounds(main.activation, main.battle, tm, 1)
    _check_eq(tm.turn_number, 2, "round 2")
    _check_eq([banner.points_labels[P1].text, banner.points_labels[P2].text], ["1", "0"], "scored after round 1")
    _check(_latest(main).contains("Round 1 scoring: A Player 1 +1, B uncontrolled, C uncontrolled"),
        "checkpoint summary: %s" % _latest(main))
    line.board_position = Vector2(8.0, 16.0)
    _check_eq(ObjectiveLayer.colors_for(main.objective_layer.displayed_status(a)), [SquadToken.NEUTRAL_COLOR] as Array[Color],
        "the live marker follows Player 1 leaving A")
    _check_eq([banner.points_labels[P1].text, banner.points_labels[P2].text], ["1", "0"], "the score does not")
    _play_rounds(main.activation, main.battle, tm, 1)
    _check(tm.is_game_over(), "over after round 2")
    _check_eq(main.objective_scoring.scores, {P1: 1, P2: 0}, "1-0")
    _check_eq(banner.round_label.text, "Game over", "the banner says the game is over")
    _check_eq([banner.points_labels[P1].text, banner.points_labels[P2].text], ["1", "0"], "final score")
    _check(_latest(main).begins_with("Game over: Player 1 wins 1-0"), "result in the results too: %s" % _latest(main))
    _check(not _latest(main).contains("Round 1 scoring"),
        "round 2's summary replaced round 1's, as nothing else was reported between them: %s" % _latest(main))
    _check(_latest(main).contains("Round 2 scoring"), "only the last checkpoint is shown")
    _check(main.objective_scoring.result != null and main.objective_scoring.result.winner == P1, "result kept for the UI")
    var panel: ActivationPanel = main.hud.activation_panel
    _check_eq(main.hud.move_box.heading.text, "Player 1 wins 1-0", "the move box gives the result")
    _check(not panel.visible,
        "the activation panel no longer invites an activation")
    _check(panel.action_button.disabled, "its button is disabled")
    main.selection.select(line)
    _check(not panel.visible, "even with one of the player's squads selected")
    _check(panel.action_button.disabled and not panel.regroup_button.visible, "nothing to press")
    panel.action_button.pressed.emit()
    _check_eq(main.activation.active_squad, null, "and pressing it activates nothing")
    main.queue_free()
    await process_frame


func test_main_scene_defaults_to_five_rounds() -> void:
    var main: Node = await _load_main()
    _check_eq(main.round_limit, 5, "the scenario's round limit is 5")
    _check_eq(main.turn_manager.round_limit, 5, "and the turn manager uses it")
    _check(main.round_limit_errors.is_empty(), "valid")
    main.queue_free()
    await process_frame


# --- Rules reconciliation (living GDD v0.2 decisions) ---

func test_shaken_squad_cannot_declare_a_charge() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(15.0, 10.0)])
    var f := _charge_fixture([a, x, _formation(&"p2_zz", P2, [Vector2(47.0, 31.0)])])
    _check_eq(f.tm.current_phase, Phase.CHARGE, "Charge phase")
    _check(ChargeRules.can_declare_any(a, f.battle.get_squads(), f.tracker), "a Steady squad in reach may charge")
    a.morale_status = SquadState.MoraleStatus.SHAKEN
    _check(not ChargeRules.can_declare_any(a, f.battle.get_squads(), f.tracker), "a Shaken squad may not")
    _check_eq(ChargeRules.validate(a, x, Phase.CHARGE, true, f.battle.get_squads(), f.tracker),
        ChargeRules.Result.MORALE_RESTRICTED, "its declaration is refused")
    _check(not f.activation.is_squad_eligible(a, Phase.CHARGE), "nor is it eligible to activate in the Charge phase")
    # Its other Shaken effects are unchanged.
    _check_eq(MoraleRules.hit_target(a), a.data.profile.quality + 1, "still +1 to its required hit roll")
    _check_eq(MoraleRules.movement_factor(a), 0.5, "still half movement")
    _free_charge_fixture(f)


## P1's A charges P2's X (Broken, Ld 7), whose second model stands right behind
## its first, so it supports if X fights normally. Charge roll 6.
func _broken_target_battle(morale_rolls: Array[int], with_consolidation := false) -> Dictionary:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(9.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(15.0, 10.0), Vector2(16.0, 10.0)])
    x.data.profile.leadership = 7
    var f := _engagement_fixture([a, x], [], true, morale_rolls, with_consolidation)
    f.charge.morale = f.morale
    f.charge.dice = ScriptedDice.new([6])
    x.morale_status = SquadState.MoraleStatus.BROKEN
    x.rally_attempted_this_turn = true
    f["a"] = a
    f["x"] = x
    var tests := []
    f.morale.morale_tested.connect(func(r): tests.append([r.squad.squad_id, r.kind, r.passed, f.tm.current_phase]))
    f["tests"] = tests
    return f


func test_broken_squad_charged_and_passing_rallies_and_fights_normally() -> void:
    var f := _broken_target_battle([1, 2, 1, 2, 1, 2])
    var a: SquadState = f.a
    var x: SquadState = f.x
    _check(_activate_squad(f, a), "A activates")
    _check_eq(f.charge.declare_charge(a, x), ChargeRules.Result.OK, "A charges the Broken X")
    var outcome: ChargeResult = f.charge.last_result
    _check(outcome.succeeded, "the charge makes contact")
    _check(outcome.target_test != null and outcome.target_test.kind == MoraleResult.Kind.CHARGED, "X tests at once")
    _check(outcome.target_test.passed and x.morale_status == SquadState.MoraleStatus.STEADY, "1 + 2 passes: X rallies")
    _check(not x.morale_restricted_this_turn, "no special no-shooting/no-charging restriction is attached")
    _check(HUD.format_charge_result(outcome).contains("Passed: rallies and fights normally"), "the charge report says so")
    _check_eq(AssaultRules.engagement_eligible(x, [a]).size(), 2, "X's supporting model may fight: no Broken contact-only rule")
    var strikes := []
    f.engagement.strikes_rolled.connect(func(_e, rs): strikes.append_array(rs))
    _finish_charge_phase(f)
    _drain_allocations(f)
    var x_strike: Array = strikes.filter(func(r): return r.attacker_squad == x)
    _check(x_strike.size() == 1 and x_strike[0].get_eligible_count() == 2, "in the Assault X strikes with both models")
    var charged_tests: Array = f.tests.filter(func(t): return t[1] == MoraleResult.Kind.CHARGED)
    _check_eq(charged_tests, [[&"p2_x", MoraleResult.Kind.CHARGED, true, Phase.CHARGE]], "one charged-squad test, in the Charge phase")
    _free_engagement_fixture(f)


func test_broken_squad_charged_and_failing_is_destroyed() -> void:
    var f := _broken_target_battle([6, 6], true)
    f.consolidation.morale = f.morale
    var a: SquadState = f.a
    var x: SquadState = f.x
    var removed := []
    f.battle.squad_removed.connect(func(sq): removed.append(sq.squad_id))
    _activate_squad(f, a)
    f.charge.declare_charge(a, x)
    var outcome: ChargeResult = f.charge.last_result
    _check(outcome.succeeded and outcome.target_test != null and not outcome.target_test.passed, "the charge lands; 12 fails")
    _check(outcome.target_test.removed and f.battle.get_squad(&"p2_x") == null, "X is destroyed: removed at once")
    _check(x.is_destroyed(), "with all its models")
    _check(HUD.format_charge_result(outcome).contains("Failed: destroyed"), "the charge report says so")
    _check(not f.activation.is_active_squad(a), "the charge still ends A's activation")
    _finish_charge_phase(f)
    _drain_allocations(f)
    _check_eq(removed, [&"p2_x"], "removed once")
    _check(f.consolidation.last_fallbacks.is_empty(), "a destroyed squad does not also fall back")
    _check_eq(f.tests.size(), 1, "and takes no further test")
    _free_engagement_fixture(f)


## A charge by A that destroys Broken X, while B and Player 1's reserve have yet
## to charge. X is Player 2's last squad unless `with_reserve`.
func _charge_destroys_x(with_reserve: bool) -> Dictionary:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var b := _formation(&"p1_b", P1, [Vector2(10.0, 20.0)])
    var x := _formation(&"p2_x", P2, [Vector2(15.0, 10.0)])
    var f := _engagement_fixture([a, b, x], [], true, [6, 6])
    f.charge.morale = f.morale
    f.charge.dice = ScriptedDice.new([6])
    x.morale_status = SquadState.MoraleStatus.BROKEN
    x.rally_attempted_this_turn = true
    if not with_reserve:
        f.battle.remove_squad(&"p2_zz_reserve")
    f.activation.activate(a)
    _check_eq(f.charge.declare_charge(a, x), ChargeRules.Result.OK, "A charges X")
    _check(x.is_destroyed(), "and destroys it")
    return f


func test_destroying_the_last_enemy_ends_the_charge_phase() -> void:
    var f := _charge_destroys_x(false)
    _check(f.tm.current_phase != Phase.CHARGE, "nobody is left to charge, so the phase does not wait for B")
    _free_engagement_fixture(f)


func test_destroying_one_of_several_enemies_leaves_other_charges_waiting() -> void:
    var f := _charge_destroys_x(true)
    _check_eq(f.tm.current_phase, Phase.CHARGE, "the phase goes on")
    _check_eq(f.tm.get_remaining_activations(P1), 2, "B and Player 1's reserve keep their activations")
    _check_eq(f.tm.get_remaining_activations(P2), 1, "and so does Player 2's reserve")
    _free_engagement_fixture(f)


func test_broken_squad_gets_one_charged_test_per_resolution() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var b := _formation(&"p1_b", P1, [Vector2(15.0, 14.0)])
    var x := _formation(&"p2_x", P2, [Vector2(15.0, 10.0), Vector2(16.0, 10.0)])
    x.data.profile.leadership = 7
    # Exactly one test's dice: a second test would run out of scripted rolls.
    var f := _engagement_fixture([a, b, x], [], true, [1, 2])
    f.charge.morale = f.morale
    f.charge.dice = ScriptedDice.new([6, 6])
    x.morale_status = SquadState.MoraleStatus.BROKEN
    x.rally_attempted_this_turn = true
    var charged := []
    f.morale.morale_tested.connect(func(r):
        if r.kind == MoraleResult.Kind.CHARGED:
            charged.append(r.squad.squad_id))
    _activate_squad(f, a)
    f.charge.declare_charge(a, x)
    _check(f.charge.last_result.succeeded and x.morale_status == SquadState.MoraleStatus.STEADY, "first charge: X tests and rallies")
    _activate_squad(f, b)
    _check_eq(f.charge.declare_charge(b, x), ChargeRules.Result.OK, "a second squad charges X too")
    _check(f.charge.last_result.succeeded and f.charge.last_result.target_test == null, "X is no longer Broken: no second test")
    _check_eq(charged, [&"p2_x"], "one charged-squad test in all")
    _free_engagement_fixture(f)


## A Movement-phase battle: P1's A in contact with P2's X (Broken, Ld 7),
## every controller bound as in Main. A far-off reserve per player keeps each
## phase waiting for input. Free with _free_rally_fixture.
func _engaged_rally_fixture(morale_rolls: Array[int]) -> Dictionary:
    var a := _formation(&"p1_a", P1, [Vector2(20.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(21.0, 10.0), Vector2(22.0, 10.0)])
    x.data.profile.leadership = 7
    x.morale_status = SquadState.MoraleStatus.BROKEN
    var battle := _battle_of([a, x, _formation(&"p1_zz", P1, [Vector2(1.0, 31.0)]),
        _formation(&"p2_zz", P2, [Vector2(47.0, 31.0)])])
    var tm := _new_turn_manager(P2)
    var activation := ActivationController.new()
    activation.bind(battle, tm)
    var tracker := EngagementTracker.new()
    tracker.bind(tm)
    activation.engagements = tracker
    var movement := MovementController.new()
    movement.bind(battle, tm, Vector2(48.0, 32.0))
    movement.activation = activation
    var morale := MoraleController.new()
    morale.bind(battle, tm, activation, Vector2(48.0, 32.0))
    morale.dice = ScriptedDice.new(morale_rolls)
    tm.start_game()
    return {"a": a, "x": x, "battle": battle, "tm": tm, "activation": activation, "tracker": tracker,
        "movement": movement, "morale": morale}


func _free_rally_fixture(f: Dictionary) -> void:
    for key in ["tm", "activation", "movement", "morale"]:
        f[key].free()


func test_engaged_broken_squad_may_attempt_its_rally() -> void:
    var f := _engaged_rally_fixture([1, 2])
    var a: SquadState = f.a
    var x: SquadState = f.x
    _check_eq(f.tm.current_phase, Phase.MOVEMENT, "Movement")
    _check(not f.activation.is_squad_eligible(a, Phase.MOVEMENT), "the engaged Steady squad stays restricted")
    _check_eq([f.tm.get_remaining_activations(P1), f.tm.get_remaining_activations(P2)], [1, 2],
        "Player 1: only its reserve; Player 2: its reserve and X's rally")
    _check_eq(f.tm.active_player, P2, "Player 2 won the roll")
    _check_eq(f.activation.can_activate(x), ActivationController.Result.OK, "the engaged Broken squad may activate to rally")
    var before := x.get_living_models().map(func(m): return m.position)
    _check_eq(f.activation.activate(x), ActivationController.Result.OK, "X activates")
    _check_eq(x.morale_status, SquadState.MoraleStatus.STEADY, "1 + 2 passes: X rallies")
    _check(not f.activation.is_active_squad(x), "the activation ends at once: still engaged, it may not move")
    _check_eq(x.get_living_models().map(func(m): return m.position), before, "no model moved")
    _check(x.morale_restricted_this_turn, "and, as after any rally, no shooting or charging this turn")
    _check_eq(f.movement.order_move(x, Vector2(30.0, 10.0)), MovementRules.Result.NOT_ACTIVATED, "no move order is accepted")
    _check_eq(f.activation.can_activate(x), ActivationController.Result.ALREADY_ACTIVATED, "no second Movement activation")
    _complete_phase(f.activation, f.battle, f.tm)
    _check_eq(f.tm.current_phase, Phase.SHOOTING, "Shooting")
    _check(not f.activation.is_squad_eligible(x, Phase.SHOOTING), "in Shooting X is restricted as usual")
    _free_rally_fixture(f)


func test_engaged_broken_squad_failing_its_rally_falls_back() -> void:
    var f := _engaged_rally_fixture([6, 6])
    var x: SquadState = f.x
    f.activation.activate(x)
    _check_eq(x.morale_status, SquadState.MoraleStatus.BROKEN, "12 fails: still Broken")
    _check(x.board_position.y < 10.0, "it falls back towards the north edge, as after any failed rally: %s" % x.board_position)
    _check(not f.activation.is_active_squad(x), "the activation ends")
    _check_eq(f.activation.can_activate(x), ActivationController.Result.ALREADY_ACTIVATED, "no second activation")
    _free_rally_fixture(f)


func test_squad_freed_from_combat_gets_its_own_movement_activation() -> void:
    var f := _engaged_rally_fixture([6, 6])
    var a: SquadState = f.a
    var reserve: SquadState = f.battle.get_squad(&"p1_zz")
    _check_eq(f.activation.can_activate(a), ActivationController.Result.WRONG_PLAYER, "Player 2 acts first")
    f.activation.activate(f.x)  # fails its rally and falls back, out of contact
    _check_eq(f.tm.get_remaining_activations(P1), 2, "Player 1: its reserve, and A, now free")
    _check(f.activation.is_available(a) and f.activation.is_available(reserve), "both are shown as able to act")
    _check_eq(f.activation.activate(a), ActivationController.Result.OK, "A activates in the same phase")
    _check_eq(f.movement.order_move(a, Vector2(20.0, 13.0)), MovementRules.Result.OK, "and moves")
    f.activation.end_activation()
    _check_eq(f.activation.can_activate(a), ActivationController.Result.ALREADY_ACTIVATED, "once only")
    f.activation.activate(f.battle.get_squad(&"p2_zz"))
    f.activation.end_activation()
    _check_eq(f.tm.current_phase, Phase.MOVEMENT, "the phase waits for the reserve")
    _check_eq(f.activation.activate(reserve), ActivationController.Result.OK, "which kept its own activation")
    f.activation.end_activation()
    _check_eq(f.tm.current_phase, Phase.SHOOTING, "then the phase ends")
    _free_rally_fixture(f)


func test_squad_freed_by_the_last_activation_still_moves() -> void:
    var f := _engaged_rally_fixture([6, 6])
    for id in [&"p2_zz", &"p1_zz"]:
        f.activation.activate(f.battle.get_squad(id))
        f.activation.end_activation()
    _check_eq([f.tm.get_remaining_activations(P1), f.tm.get_remaining_activations(P2)], [0, 1], "only X is left")
    f.activation.activate(f.x)
    _check_eq(f.tm.current_phase, Phase.MOVEMENT, "the phase does not end")
    _check_eq([f.tm.active_player, f.activation.can_activate(f.a)], [P1, ActivationController.Result.OK], "A may act")
    _free_rally_fixture(f)


func test_squad_freed_by_an_enemy_leaving_the_battlefield_moves() -> void:
    var f := _engaged_rally_fixture([6, 6])
    # The same fight beside the north edge: X falls back off the battlefield.
    f.a.place_models({0: Vector2(20.0, 1.0)})
    f.x.place_models({0: Vector2(21.0, 1.0), 1: Vector2(22.0, 1.0)})
    f.activation.activate(f.x)
    _check(f.battle.get_squad(&"p2_x") == null, "X is gone")
    _check_eq(f.activation.activate(f.a), ActivationController.Result.OK, "A may act")
    _free_rally_fixture(f)


func test_squad_still_in_contact_is_not_freed() -> void:
    var f := _engaged_rally_fixture([1, 2])
    f.activation.activate(f.x)  # rallies, and so stays in the fight
    _check_eq(f.tm.get_remaining_activations(P1), 1, "Player 1: only its reserve")
    _check_eq(f.activation.can_activate(f.a), ActivationController.Result.ENGAGED, "A is still engaged")
    _free_rally_fixture(f)


func test_broken_squad_rally_exception_is_bounded() -> void:
    var f := _engaged_rally_fixture([1, 2])
    var x: SquadState = f.x
    x.rally_attempted_this_turn = true
    _check(not f.activation.is_rally_only(x, Phase.MOVEMENT), "a squad that already attempted its rally gets no exception")
    x.rally_attempted_this_turn = false
    for phase in [Phase.SHOOTING, Phase.CHARGE]:
        _check(not f.activation.is_rally_only(x, phase), "no exception in %s" % TurnManager.phase_to_string(phase))
    x.morale_status = SquadState.MoraleStatus.SHAKEN
    _check(not f.activation.is_rally_only(x, Phase.MOVEMENT), "no exception for a squad that is not Broken")
    _free_rally_fixture(f)


func test_squad_broken_before_assault_falls_back_at_consolidation() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(9.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(11.0, 10.0), Vector2(12.0, 10.0)])
    x.data.profile.leadership = 7
    # Every strike misses (A: 1, 1; X, contact only: 1): no casualties, 2 v 2,
    # a draw, so nobody tests.
    var f := _engagement_fixture([a, x], [1, 1, 1], false, [], true)
    f.consolidation.morale = f.morale
    x.morale_status = SquadState.MoraleStatus.BROKEN
    x.rally_attempted_this_turn = true
    var a_front: ModelState = a.get_living_models()[0]
    var fallbacks := []
    f.morale.morale_tested.connect(func(r):
        if r.kind == MoraleResult.Kind.FALL_BACK:
            fallbacks.append([r.squad.squad_id, f.tm.current_phase]))
    _finish_charge_phase(f)
    _drain_allocations(f)
    _check(f.log.resolved.size() == 1 and f.log.resolved[0].is_draw(), "the fight is a draw")
    _check_eq(fallbacks, [[&"p2_x", Phase.CONSOLIDATION]], "the already-Broken X falls back once, at Consolidation")
    _check(x.get_living_models().all(func(m): return m.position.y < 10.0), "towards the north edge")
    _check(f.consolidation.last_report.all(func(e): return e.squad != x), "and does not consolidate")
    # The contact snapshot is taken at the start of Consolidation, before X
    # falls back: A's front model was in contact then, so it stays put; its
    # second model was not, so it consolidates.
    var a_entry: Array = f.consolidation.last_report.filter(func(e): return e.squad == a)
    _check(a_entry.size() == 1 and a_entry[0].held == 1, "A's model in contact at phase start is held: %s" % [a_entry])
    _check_eq(a_front.position, Vector2(10.0, 10.0), "and does not move, although X has fallen back")
    _check(a_entry.size() == 1 and a_entry[0].moved == 1, "A's other model consolidates")
    _free_engagement_fixture(f)


func test_squad_broken_during_assault_falls_back_at_consolidation() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(9.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(11.0, 10.0), Vector2(12.0, 10.0)])
    x.data.profile.leadership = 7
    # As _loss_test_battle: A kills one of X; X loses and fails its test (12).
    var f := _engagement_fixture([a, x], [6, 1, 6, 1, 1], false, [6, 6], true)
    f.consolidation.morale = f.morale
    var events := []
    f.morale.morale_tested.connect(func(r): events.append([r.kind, f.tm.current_phase]))
    _finish_charge_phase(f)
    _drain_allocations(f)
    _check_eq(events, [[MoraleResult.Kind.ASSAULT_LOSS, Phase.ASSAULT], [MoraleResult.Kind.FALL_BACK, Phase.CONSOLIDATION]],
        "Broken by its loss test in Assault, it falls back at Consolidation, once")
    _check(x.get_living_models().all(func(m): return m.position.y < 10.0), "towards the north edge")
    _check(f.consolidation.last_report.any(func(e): return e.squad == a), "the winner consolidates")
    _free_engagement_fixture(f)


func test_rallied_charged_squad_takes_the_ordinary_loss_test() -> void:
    # X is Broken and charged; it passes (1 + 2) and is Steady. It then loses
    # the Assault (A kills one of its models: A hits 6, 1, wounds 6; X hits 1,
    # 1) and, being Steady, takes the ordinary assault-loss test: 12 fails.
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(9.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(15.0, 10.0), Vector2(16.0, 10.0)])
    x.data.profile.leadership = 7
    var f := _engagement_fixture([a, x], [6, 1, 6, 1, 1], false, [1, 2, 6, 6], true)
    f.charge.morale = f.morale
    f.consolidation.morale = f.morale
    f.charge.dice = ScriptedDice.new([6])
    x.morale_status = SquadState.MoraleStatus.BROKEN
    x.rally_attempted_this_turn = true
    var kinds := []
    f.morale.morale_tested.connect(func(r): kinds.append([r.kind, r.passed]))
    _activate_squad(f, a)
    f.charge.declare_charge(a, x)
    _check_eq(x.morale_status, SquadState.MoraleStatus.STEADY, "X rallied when charged")
    _finish_charge_phase(f)
    _drain_allocations(f)
    var outcome: EngagementOutcome = f.log.resolved[0]
    _check_eq(outcome.loser(), P2, "X loses the assault")
    _check_eq(outcome.testing, [x] as Array[SquadState], "as a Steady squad it takes the assault-loss test")
    _check_eq(kinds, [[MoraleResult.Kind.CHARGED, true], [MoraleResult.Kind.ASSAULT_LOSS, false],
        [MoraleResult.Kind.FALL_BACK, true]], "charged test passed, loss test failed, then one fall-back at Consolidation")
    _check_eq(x.morale_status, SquadState.MoraleStatus.BROKEN, "Broken again")
    _free_engagement_fixture(f)


func test_shooting_range_is_measured_base_edge_to_base_edge() -> void:
    var firing := _squad_at(&"p1_s", P1, [Vector2(5.0, 10.0)])  # range 30, bases 0.5
    var exact := _squad_at(&"p2_e", P2, [Vector2(36.0, 10.0)])  # centres 31 apart: bases 30 apart
    var los := LineOfSight.new()
    var result := ShootingRules.resolve(firing, exact, los, ScriptedDice.new([6]))
    _check_eq(result.model_results[0].eligibility, CombatResult.Eligibility.ELIGIBLE, "bases exactly 30 apart: in range")
    _check(is_equal_approx(result.model_results[0].distance, 30.0), "the reported distance is base to base")
    var far := _squad_at(&"p2_f", P2, [Vector2(36.02, 10.0)])
    result = ShootingRules.resolve(firing, far, los, ScriptedDice.new([]))
    _check_eq(result.model_results[0].eligibility, CombatResult.Eligibility.OUT_OF_RANGE, "bases 30.02 apart: out of range")
    _check(HUD.format_combat_result(result).contains("out of range"), "and the HUD reports it out of range")
    # Centre to centre would have refused this one (30.5 between centres).
    var near := _squad_at(&"p2_n", P2, [Vector2(35.5, 10.0)])
    result = ShootingRules.resolve(firing, near, los, ScriptedDice.new([6]))
    _check_eq(result.model_results[0].eligibility, CombatResult.Eligibility.ELIGIBLE, "30.5 between centres is 29.5 between bases")


func test_shooting_ui_and_orders_agree_on_range() -> void:
    var f := _shooting_fixture()
    var p1: SquadState = f.battle.get_squad(&"p1_a")  # rifle 24 at (10, 10)
    var p2: SquadState = f.battle.get_squad(&"p2_a")
    _to_shooting(f)
    f.activation.activate(p1)
    p2.board_position = Vector2(35.0, 10.0)  # bases exactly 24 apart
    var shown := []
    f.shooting.shot_resolved.connect(func(r): shown.append(HUD.format_combat_result(r)))
    _check(p2 in f.shooting.valid_targets(p1), "offered as a target")
    f.shooting.dice = ScriptedDice.new([1])
    _check_eq(f.shooting.order_shot(p1, p2), ShootingRules.OrderResult.OK, "the order is accepted")
    _check(not shown.is_empty() and shown[0].contains("Fired: 1"), "the rifle fires at exactly 24: %s" % [shown])
    _free_shooting_fixture(f)


func test_invalid_terrain_setup_prevents_game_start() -> void:
    var main: Node = _legacy_main()
    var setups: Array[TerrainSetup] = []
    for position in [Vector2(9.0, 26.5), Vector2(10.0, 26.5)]:
        var setup := TerrainSetup.new()
        setup.piece = load("res://tests/fixtures/terrain/crater.tres")
        setup.position = position
        setups.append(setup)
    main.scenario.terrain_setups = setups
    print("        (the next error is expected)")
    root.add_child(main)
    await process_frame
    _check_eq(main.terrain_errors.size(), 1, "the overlapping footprints are reported: %s" % [main.terrain_errors])
    _check(main.terrain.get_placed().is_empty(), "no terrain is placed")
    _check_eq(main.turn_manager.turn_number, 0, "the game does not start")
    _check(_notice(main).begins_with("Invalid terrain setup: Terrain footprints overlap"),
        "the HUD says why: %s" % _notice(main))
    main.queue_free()
    await process_frame


func test_default_scenario_setup_is_valid() -> void:
    var main: Node = await _load_main()
    _check(main.terrain_errors.is_empty() and main.terrain.get_placed().size() == 5, "five terrain pieces placed")
    _check(main.layout_errors.is_empty() and main.objective_errors.is_empty() and main.round_limit_errors.is_empty(),
        "squads, objectives and round limit valid")
    _check_eq(main.turn_manager.turn_number, 1, "the game starts")
    _check(main.charge.morale == main.morale, "charges test Broken targets through the morale controller")
    _check(main.consolidation.morale == main.morale, "Consolidation falls Broken participants back through it")
    main.queue_free()
    await process_frame


# --- Task 3.1: fixed forces, scenario setup and deployment ---

const FIXED_SCENARIO := "res://data/scenarios/fixed_scenario.tres"
## Legal leader positions for deploying the fixed forces, in placement order:
## Player 2 and Player 1 alternate Line, Assault and Support Squads.
const DEPLOY_POINTS := [Vector2(45.3, 6.0), Vector2(2.7, 6.0), Vector2(45.3, 16.0), Vector2(2.7, 16.0),
    Vector2(45.3, 26.0), Vector2(2.7, 26.0)]


## Main.tscn with its own scenario (the fixed scenario), in the tree.
func _fixed_main(round_limit := 0) -> Node:
    var main: Node = load("res://scenes/core/Main.tscn").instantiate()
    if round_limit > 0:
        main.scenario = load(FIXED_SCENARIO).duplicate()
        main.scenario.round_limit = round_limit
    root.add_child(main)
    await process_frame
    return main


## Places every squad of `main`'s deployment at DEPLOY_POINTS, in order.
func _deploy_all(main: Node) -> void:
    for point in DEPLOY_POINTS:
        if main.deployment.is_deploying():
            main.deployment.place(point)


func _profile_of(data: SquadData) -> Array:
    var p := data.profile
    return [p.movement, p.quality, p.toughness, p.wounds, p.armor_save, p.leadership]


func _weapon_stats(w: WeaponProfile) -> Array:
    return [w.weapon_name, w.range, w.attacks, w.strength, w.armor_piercing]


func test_fixed_forces_are_identical_and_complete() -> void:
    var scenario: ScenarioData = load(FIXED_SCENARIO)
    var ids := scenario.forces.map(func(e: ForceEntry) -> Array: return [e.player, String(e.squad_id)])
    _check_eq(ids, [[P1, "p1_line_squad"], [P1, "p1_assault_squad"], [P1, "p1_support_squad"],
        [P2, "p2_line_squad"], [P2, "p2_assault_squad"], [P2, "p2_support_squad"]], "three squads per player")
    for i in 3:
        _check(scenario.forces[i].squad == scenario.forces[i + 3].squad, "both players field the same %s" % scenario.forces[i].squad.display_name)
    var line := scenario.forces[0].create_squad_data()
    var assault := scenario.forces[1].create_squad_data()
    var support := scenario.forces[2].create_squad_data()
    _check_eq([line.squad_id, line.player, line.display_name], [&"p1_line_squad", P1, "Line Squad"], "the entry's id and player")
    _check_eq(scenario.forces[3].create_squad_data().player, P2, "Player 2's copy")
    _check_eq([line.models.size(), assault.models.size(), support.models.size()], [10, 5, 3], "10, 5 and 3 models")
    # M, Q, T, W, Sv, base Ld (the sergeant adds 1).
    _check_eq(_profile_of(line), [6.0, 5, 3, 1, 5, 5], "Line Squad profile")
    _check_eq(_profile_of(assault), [8.0, 4, 3, 1, 6, 5], "Assault Squad profile (Ld 5, as the Line Squad)")
    _check_eq(_profile_of(support), [4.0, 4, 3, 2, 5, 5], "Support Squad profile")
    for data in [line, assault, support]:
        var bonuses: Array = data.models.map(func(m: SquadModel) -> int: return m.leadership_bonus)
        _check_eq(bonuses[0], 1, "%s: its first model is the sergeant (+1 Ld)" % data.display_name)
        _check(bonuses.slice(1).all(func(b): return b == 0), "%s: nobody else adds Leadership" % data.display_name)
    _check(line.models.all(func(m): return m.base_radius == 0.5), "Line Squad on standard bases")
    _check(support.models.all(func(m): return m.base_radius == 0.75), "Support Squad on larger bases (0.75)")


func test_fixed_force_weapons() -> void:
    var scenario: ScenarioData = load(FIXED_SCENARIO)
    var line: SquadData = scenario.forces[0].squad
    var assault: SquadData = scenario.forces[1].squad
    var support: SquadData = scenario.forces[2].squad
    # [name, range, attacks, S, AP]: AP -1 is stored as armor_piercing 1 (added to the save target).
    for m in line.models:
        _check_eq(_weapon_stats(m.weapon), ["Standard rifle", 18.0, 1, 3, 0], "Line: standard rifle")
        _check_eq(_weapon_stats(m.melee_weapon), ["Combat blade", 0.0, 1, 3, 0], "Line: combat blade")
        _check(m.alternate_weapons.is_empty(), "Line: one ranged weapon")
    for m in assault.models:
        _check_eq(_weapon_stats(m.weapon), ["Pistol", 12.0, 1, 3, 0], "Assault: pistol")
        _check_eq(_weapon_stats(m.melee_weapon), ["Heavy combat blade", 0.0, 1, 4, 1], "Assault: heavy combat blade, AP -1")
    for m in support.models:
        _check_eq(_weapon_stats(m.weapon), ["Heavy weapon", 30.0, 3, 5, 1], "Support: heavy weapon, AP -1")
        _check_eq(m.alternate_weapons.map(_weapon_stats), [["Support rifle", 24.0, 2, 3, 0]], "Support: support rifle")
        _check_eq(_weapon_stats(m.melee_weapon), ["Combat blade", 0.0, 2, 3, 0], "Support: combat blade, Melee 2")
    var save := DamageRules.save_target(5, 1)
    _check_eq(save, 6, "AP -1 worsens a 5+ save to 6+")


func test_support_squad_is_three_models_with_two_wounds() -> void:
    var scenario: ScenarioData = load(FIXED_SCENARIO)
    var support := SquadState.new(scenario.forces[2].create_squad_data())
    _check_eq(support.get_model_count(), 3, "three physical models (each a two-person team)")
    _check(support.get_living_models().all(func(m): return m.wounds_remaining == 2), "two wounds each")
    var first: ModelState = support.get_living_models()[0]
    support.take_wound(first.model_id)
    _check(not first.removed and first.wounds_remaining == 1, "one wound does not remove a team")
    support.take_wound(first.model_id)
    _check(first.removed and support.get_model_count() == 2, "the second does")


func test_sergeant_leadership_bonus() -> void:
    var scenario: ScenarioData = load(FIXED_SCENARIO)
    var expected := {"Line Squad": [6, 5], "Assault Squad": [6, 5], "Support Squad": [6, 5]}
    for i in 3:
        var squad := SquadState.new(scenario.forces[i].create_squad_data())
        var name := squad.data.display_name
        _check_eq(MoraleRules.base_leadership(squad), expected[name][0], "%s: Ld with its sergeant" % name)
        var sergeant: ModelState = squad.get_leader()
        for w in sergeant.wounds_remaining:
            squad.take_wound(sergeant.model_id)
        _check(sergeant.removed, "%s: sergeant removed" % name)
        _check_eq(squad.get_leader().model_id, 1, "%s: the next model takes over as leader" % name)
        _check_eq(MoraleRules.base_leadership(squad), expected[name][1], "%s: but the +1 is lost" % name)


func test_support_squad_chooses_its_weapon_each_shot() -> void:
    var scenario: ScenarioData = load(FIXED_SCENARIO)
    var support := SquadState.new(scenario.forces[2].create_squad_data(), Vector2(10.0, 16.0))
    var line := SquadState.new(scenario.forces[0].create_squad_data(), Vector2(10.0, 4.0))
    var target := SquadState.new(scenario.forces[3].create_squad_data(), Vector2(30.0, 16.0))
    var battle := _battle_of([support, line, target])
    var tm := _new_turn_manager()
    var activation := ActivationController.new()
    activation.bind(battle, tm)
    var shooting := ShootingController.new()
    shooting.bind(tm, activation, battle)
    var heavy: WeaponProfile = support.get_living_models()[0].get_weapon()
    var rifle: WeaponProfile = support.get_living_models()[0].get_ranged_weapons()[1]
    _check(shooting.has_weapon_choice(support), "the Support Squad has a choice")
    _check(not shooting.has_weapon_choice(line), "the Line Squad does not")
    _check_eq(shooting.weapon_options(support), [heavy, rifle] as Array[WeaponProfile], "heavy weapon or support rifle")
    _check_eq(shooting.get_selected_weapon(support), heavy, "the heavy weapon by default")
    _check(not shooting.select_weapon(support, line.get_living_models()[0].get_weapon()), "a weapon it does not carry is refused")
    # Bases 18.5 apart: in range of both weapons.
    var by_heavy := ShootingRules.resolve(support, target, LineOfSight.new(), ScriptedDice.new([1, 1, 1, 1, 1, 1, 1, 1, 1]), null, heavy)
    _check_eq(by_heavy.get_total_attacks(), 9, "heavy weapon: 3 attacks x 3 teams")
    _check(shooting.select_weapon(support, rifle), "the player chooses the support rifle")
    var by_rifle := ShootingRules.resolve(support, target, LineOfSight.new(), ScriptedDice.new([1, 1, 1, 1, 1, 1]), null,
        shooting.get_selected_weapon(support))
    _check_eq(by_rifle.get_total_attacks(), 6, "support rifle: 2 attacks x 3 teams, one weapon per model")
    _check(by_rifle.model_results.all(func(r): return r.weapon == rifle), "every team fires the chosen weapon")
    activation.free()
    tm.free()
    shooting.free()


func test_fixed_scenario_setup() -> void:
    var main: Node = await _fixed_main()
    _check_eq(main.game_board.board_size, Vector2(48.0, 32.0), "48 x 32 battlefield")
    _check_eq(main.round_limit, 5, "five rounds")
    _check_eq(main.turn_manager.round_limit, 5, "used by the turn manager")
    _check_eq(main.objectives.map(func(o): return [o.display_name, o.position, o.control_radius]),
        [["A", Vector2(16.0, 24.0), 3.0], ["B", Vector2(24.0, 16.0), 3.0], ["C", Vector2(32.0, 24.0), 3.0]], "objectives")
    for errors in [main.terrain_errors, main.objective_errors, main.layout_errors, main.round_limit_errors, main.deployment_errors]:
        _check(errors.is_empty(), "valid: %s" % [errors])
    var counts := {}
    for setup in main.scenario.terrain_setups:
        counts[setup.piece.terrain_name] = counts.get(setup.piece.terrain_name, 0) + 1
    _check_eq(counts, {"Barricade": 6, "Ruins": 4, "Crater": 2, "Solid Block": 4, "Scrubland": 4, "Rough Ground": 2}, "its pieces")
    _check_eq(main.terrain.get_placed().size(), 22, "all twenty-two placed")
    _check_eq(main.game_board.ground, GameBoard.Ground.DUST, "on brown dust")
    main.queue_free()
    await process_frame


func _extent(polygon: PackedVector2Array) -> Vector2:
    var box := Rect2(polygon[0], Vector2.ZERO)
    for v in polygon:
        box = box.expand(v)
    return box.size


func _centroid(polygon: PackedVector2Array) -> Vector2:
    var sum := Vector2.ZERO
    for v in polygon:
        sum += v
    return sum / polygon.size()


func test_fixed_scenario_is_symmetrical() -> void:
    var scenario: ScenarioData = load(FIXED_SCENARIO)
    var mirror := func(p: Vector2) -> Vector2: return Vector2(48.0 - p.x, p.y)
    for setup in scenario.terrain_setups:
        var twin: Array = scenario.terrain_setups.filter(func(o: TerrainSetup) -> bool:
            return o.piece == setup.piece and o.position.is_equal_approx(mirror.call(setup.position)) \
                and is_equal_approx(o.rotation_degrees, setup.rotation_degrees))
        _check_eq(twin.size(), 1, "%s at %s has its mirror image" % [setup.piece.terrain_name, setup.position])
    var objectives := scenario.objective_setups.map(func(o): return o.position)
    for position in objectives:
        _check(mirror.call(position) in objectives, "objective at %s mirrored" % position)
    _check_eq(scenario.player_one_zone, Rect2(0.0, 0.0, 8.0, 32.0), "Player 1 deploys in x 0-8")
    _check_eq(scenario.player_two_zone, Rect2(40.0, 0.0, 8.0, 32.0), "Player 2 deploys in x 40-48")
    _check_eq(scenario.first_deployer, P2, "Player 2 deploys first")


func test_terrain_may_stand_in_a_deployment_zone() -> void:
    var main: Main = load("res://scenes/core/Main.tscn").instantiate()
    main.seats.armored_walkers = true
    root.add_child(main)
    await process_frame
    _check(main.deployment_errors.is_empty() and main.deployment.is_deploying(), "deployment starts: %s" % [main.deployment_errors])
    var d := main.deployment
    _check_eq(d.check(Vector2(44.0, 6.5)), DeploymentRules.Result.OK, "a squad may start in scrubland")
    _check_eq(d.check(Vector2(41.8, 16.0)), DeploymentRules.Result.IMPASSABLE, "but not on a solid block")
    _check_eq(d.flagged_models(Vector2(44.0, 16.0)).values().count(DeploymentRules.Result.IMPASSABLE), 5,
        "its rear rank, which would stand on it, is flagged")
    main.queue_free()
    await process_frame
    # Ruins in a zone: open to infantry and Ruin Walkers, closed to other vehicles.
    var ruins := TerrainMap.new()
    ruins.add(load("res://data/terrain/ruins.tres"), Vector2(4.0, 10.0))
    var zone := Rect2(0, 0, 8, 32)
    var results := []
    for path in ["line_squad", "armored_walker", "iso_frame", "alter_frame"]:
        var squad := SquadState.new(load("res://data/forces/%s.tres" % path))
        results.append(DeploymentRules.check_placement(squad, Vector2(4.0, 10.0), zone, Vector2(48, 32), ruins, []))
        _check_eq(DeploymentRules.flagged_models(squad, Vector2(4.0, 10.0), zone, Vector2(48, 32), ruins, []).is_empty(),
            path != "armored_walker", "%s: flagged only if it is barred" % path)
    _check_eq(results, [DeploymentRules.Result.OK, DeploymentRules.Result.IMPASSABLE, DeploymentRules.Result.OK,
        DeploymentRules.Result.OK], "only the armored walker is kept out")


func test_deployment_starts_with_player_two() -> void:
    var main: Node = await _fixed_main()
    _check_eq(main.turn_manager.state, TurnManager.State.NOT_STARTED, "no round has begun")
    _check(main.deployment.is_deploying(), "deployment is under way")
    _check_eq(main.deployment.current_player, P2, "Player 2 deploys first")
    _check_eq(main.deployment.get_current_squad().squad_id, &"p2_line_squad", "its first squad in hand")
    _check(main.battle.get_squads().is_empty(), "no squad is on the battlefield yet")
    _check_eq([main.hud.phase_banner.round_label.text, main.hud.action_prompt.player], ["Deployment", P2], "the banner says so")
    _check(main.hud.deployment_panel.visible and not main.hud.activation_panel.visible, "the deployment panel replaces activation")
    _check_eq(main.hud.move_box.heading.text, "Player 2: place Line Squad", "it names the squad being placed")
    _check_eq(main.hud.deployment_panel.facing_label.text, "Facing 0°. Zone: x 40-48", "and the legal zone")
    _check(main.deployment_layer.zone_color(P2).a > main.deployment_layer.zone_color(P1).a, "the placing player's zone is highlighted")
    main.queue_free()
    await process_frame


func test_deployment_alternates_and_places_in_formation() -> void:
    var main: Node = await _fixed_main()
    var order := []
    for point in DEPLOY_POINTS:
        order.append([main.deployment.current_player, String(main.deployment.get_current_squad().squad_id)])
        _check_eq(main.deployment_layer.preview_result(point), DeploymentRules.Result.OK, "the preview accepts %s" % point)
        _check_eq(main.deployment.place(point), DeploymentRules.Result.OK, "placed at %s" % point)
    _check_eq(order, [[P2, "p2_line_squad"], [P1, "p1_line_squad"], [P2, "p2_assault_squad"], [P1, "p1_assault_squad"],
        [P2, "p2_support_squad"], [P1, "p1_support_squad"]], "the players alternate, Player 2 first")
    var line: SquadState = main.battle.get_squad(&"p2_line_squad")
    var expected_positions := [Vector2(45.3, 6), Vector2(45.3, 4.8), Vector2(45.3, 7.2), Vector2(45.3, 3.6), Vector2(45.3, 8.4),
        Vector2(44.1, 6), Vector2(44.1, 4.8), Vector2(44.1, 7.2), Vector2(44.1, 3.6), Vector2(44.1, 8.4)]
    var positions: Array = line.get_living_models().map(func(m): return m.position)
    _check(positions.size() == 10 and range(10).all(func(i): return positions[i].is_equal_approx(expected_positions[i])),
        "its ten models stand in two ranks of five around the sergeant, 1.2 apart: %s" % [positions])
    _check(main.squad_layer.get_token(&"p2_line_squad") != null, "and are drawn")
    _check(ModelPlacement.layout_errors(main.battle.get_squads(), Vector2(48, 32), main.terrain).is_empty(), "a legal layout")
    main.queue_free()
    await process_frame


func test_invalid_placements_are_refused() -> void:
    var main: Node = await _fixed_main()
    var d: DeploymentController = main.deployment
    _check_eq(d.place(Vector2(30.0, 16.0)), DeploymentRules.Result.OUTSIDE_ZONE, "outside the zone")
    _check_eq(d.place(Vector2(40.3, 16.0)), DeploymentRules.Result.OUTSIDE_ZONE, "a base poking out of the zone")
    _check_eq(d.place(Vector2(44.0, 1.0)), DeploymentRules.Result.OUTSIDE_ZONE, "models off the top edge")
    _check(_notice(main).contains("wholly inside your deployment zone"), "the reason is shown")
    _check_eq([d.current_player, d.get_deployed().size()], [P2, 0], "a refusal changes nothing")
    _check_eq(d.place(Vector2(47.5, 16.0)), DeploymentRules.Result.OK, "touching the zone's (and board's) edge is fine")
    d.place(Vector2(4.0, 16.0))
    # The Line Squad's rear rank stands 1.2 behind its sergeant, at x 46.3.
    _check_eq(d.place(Vector2(46.0, 16.0)), DeploymentRules.Result.OVERLAPS_MODEL, "overlapping a placed squad")
    _check_eq(d.place(Vector2(46.0, 16.0)), DeploymentRules.Result.OVERLAPS_MODEL, "however often it is tried")
    _check_eq(d.place(Vector2(45.3, 16.0)), DeploymentRules.Result.OK, "exactly touching its rear rank is fine")
    _check_eq(d.current_player, P1, "a successful placement passes the turn")
    main.queue_free()
    await process_frame
    # Impassable terrain inside a zone (open ground elsewhere).
    var squad := SquadState.new(load(FIXED_SCENARIO).forces[0].create_squad_data())
    var wall := _rect_poly(3.0, 10.0, 5.0, 10.5)
    var terrain := _terrain([_piece(PackedVector2Array(), PackedVector2Array(), TerrainPiece.Cover.NONE, false, wall)])
    _check_eq(DeploymentRules.check_placement(squad, Vector2(4.0, 10.0), Rect2(0, 0, 8, 32), Vector2(48, 32), terrain, []),
        DeploymentRules.Result.IMPASSABLE, "overlapping impassable terrain")
    _check_eq(DeploymentRules.check_placement(squad, Vector2(4.0, 20.0), Rect2(0, 0, 8, 32), Vector2(48, 32), terrain, []),
        DeploymentRules.Result.OK, "clear of it")


func test_player_may_choose_which_squad_to_place() -> void:
    var main: Node = await _fixed_main()
    var d: DeploymentController = main.deployment
    d.select_next_squad()
    _check_eq(d.get_current_squad().squad_id, &"p2_assault_squad", "Switch squad puts the next one in hand")
    _check(not d.select_squad(main.deployment.get_pending(P1)[0]), "Player 1's squad cannot be chosen on Player 2's turn")
    d.place(Vector2(44.0, 16.0))
    _check(main.battle.get_squad(&"p2_assault_squad") != null, "the chosen squad was placed")
    _check_eq(d.get_pending(P2).map(func(s): return s.squad_id), [&"p2_line_squad", &"p2_support_squad"], "the others wait")
    main.queue_free()
    await process_frame


# --- Formation rotation in deployment ---

## Living models' positions keyed by model id, for comparing previews.
func _positions_by_id(positions: Dictionary) -> Dictionary:
    var by_id := {}
    for model in positions:
        by_id[model.model_id] = positions[model]
    return by_id


func test_rotating_a_full_turn_returns_every_model_exactly() -> void:
    var main: Node = await _fixed_main()
    var d: DeploymentController = main.deployment
    var point := Vector2(44.0, 16.0)
    for squad in d.get_pending(P2):
        d.select_squad(squad)
        var start := _positions_by_id(d.preview_positions(point))
        for i in DeploymentRules.STEPS_PER_TURN:
            d.rotate(1)
        _check_eq(d.get_rotation_steps(P2), 0, "%s: 24 steps of 15° are a whole turn" % squad.squad_id)
        _check_eq(_positions_by_id(d.preview_positions(point)), start, "%s: every model back exactly (15° steps)" % squad.squad_id)
        for i in 4:
            d.rotate(-6)
        _check_eq(_positions_by_id(d.preview_positions(point)), start, "%s: and with four 90° steps back" % squad.squad_id)
    main.queue_free()
    await process_frame


func test_rotation_turns_the_whole_formation_about_its_centre() -> void:
    var squad := SquadState.new(load(FIXED_SCENARIO).forces[0].create_squad_data())  # a Line Squad
    var anchor := Vector2(4.0, 16.0)
    var base := DeploymentRules.formation_positions(squad, anchor)
    _check_eq(base, DeploymentRules.formation_positions(squad, anchor, 0), "no rotation: the formation as before")
    _check_eq(base[squad.get_leader()], anchor, "unrotated, the sergeant stands at the point")
    var center := Vector2.ZERO
    for model in base:
        center += base[model]
    center /= base.size()
    var models: Array = base.keys()
    for steps in range(1, DeploymentRules.STEPS_PER_TURN):
        var turned := DeploymentRules.formation_positions(squad, anchor, steps)
        var turned_center := Vector2.ZERO
        for model in turned:
            turned_center += turned[model]
        turned_center /= turned.size()
        _check(turned_center.is_equal_approx(center), "%d steps: the centre stays put" % steps)
        for i in models.size():
            for j in range(i + 1, models.size()):
                var before: float = base[models[i]].distance_to(base[models[j]])
                var after: float = turned[models[i]].distance_to(turned[models[j]])
                if absf(before - after) > 0.0001:
                    _failures.append("%d steps: models %d and %d moved relative to each other (%f -> %f)" \
                        % [steps, i, j, before, after])
    var quarter := DeploymentRules.formation_positions(squad, anchor, 6)
    for model in models:
        var offset: Vector2 = base[model] - center
        _check(quarter[model].is_equal_approx(center + Vector2(-offset.y, offset.x)),
            "6 steps turn model %d 90° clockwise on screen" % model.model_id)
    _check_eq([DeploymentRules.facing_degrees(6), DeploymentRules.facing_degrees(-1), DeploymentRules.facing_degrees(24)],
        [90, 345, 0], "facing in degrees")


func test_rotation_out_of_the_zone_is_flagged_and_blocks_placement() -> void:
    var main: Node = await _fixed_main()
    var d: DeploymentController = main.deployment
    var point := Vector2(46.0, 11.0)
    _check_eq([d.check(point), d.flagged_models(point).size()], [DeploymentRules.Result.OK, 0], "unrotated it fits")
    _check(d.rotate(6), "rotating is allowed even though models will leave the zone")
    _check_eq(d.get_facing_degrees(), 90, "the formation faces 90°")
    # Turned 90° about its centre (x 45.4), the Line Squad spans x 42.5 to 48.3.
    var flagged := d.flagged_models(point)
    _check(not flagged.is_empty() and flagged.size() < d.get_current_squad().get_model_count(), "some models are flagged, not all")
    _check(flagged.values().all(func(r): return r == DeploymentRules.Result.OUTSIDE_ZONE), "for leaving the zone")
    for model in flagged:
        _check_eq(main.deployment_layer.model_color(model, d.check(point), flagged), DeploymentLayer.INVALID_COLOR,
            "flagged model %d is drawn red" % model.model_id)
    _check_eq(main.deployment_layer.preview_result(point), DeploymentRules.Result.OUTSIDE_ZONE, "the preview refuses it")
    _check_eq(d.place(point), DeploymentRules.Result.OUTSIDE_ZONE, "placement is blocked until fixed")
    _check_eq([d.current_player, d.get_deployed().size(), d.get_facing_degrees()], [P2, 0, 90], "and nothing changes")
    var fixed := Vector2(44.0, 11.0)
    _check_eq([d.check(fixed), d.flagged_models(fixed).size()], [DeploymentRules.Result.OK, 0], "moved inwards it fits")
    var expected := _positions_by_id(d.preview_positions(fixed))
    var squad := d.get_current_squad()
    _check_eq(d.place(fixed), DeploymentRules.Result.OK, "and is placed")
    _check_eq(squad.facing_degrees, 90, "the squad keeps the rotation as its facing")
    for model in squad.get_living_models():
        _check_eq(model.position, expected[model.model_id], "model %d stands where the preview showed" % model.model_id)
    main.queue_free()
    await process_frame


func test_rotation_onto_impassable_terrain_is_flagged() -> void:
    var squad := SquadState.new(load(FIXED_SCENARIO).forces[1].create_squad_data())  # Player 1's Line Squad
    var wall := _rect_poly(0.0, 14.5, 1.2, 15.5)
    var terrain := _terrain([_piece(PackedVector2Array(), PackedVector2Array(), TerrainPiece.Cover.NONE, false, wall)])
    var zone := Rect2(0, 0, 8, 32)
    var anchor := Vector2(4.0, 15.0)
    _check_eq(DeploymentRules.check_placement(squad, anchor, zone, Vector2(48, 32), terrain, []), DeploymentRules.Result.OK,
        "unrotated, clear of the wall")
    _check(DeploymentRules.flagged_models(squad, anchor, zone, Vector2(48, 32), terrain, []).is_empty(), "nothing flagged")
    var flagged := DeploymentRules.flagged_models(squad, anchor, zone, Vector2(48, 32), terrain, [], 6)
    _check(not flagged.is_empty() and flagged.values().all(func(r): return r == DeploymentRules.Result.IMPASSABLE),
        "turned 90°, the models on the wall are flagged: %s" % [flagged.values()])
    _check_eq(DeploymentRules.check_placement(squad, anchor, zone, Vector2(48, 32), terrain, [], 6),
        DeploymentRules.Result.IMPASSABLE, "and the placement is refused")


func test_each_player_rotates_independently() -> void:
    var main: Node = await _fixed_main()
    var d: DeploymentController = main.deployment
    d.rotate(12)
    _check_eq(d.place(Vector2(45.3, 16.0)), DeploymentRules.Result.OK, "Player 2 places a squad turned 180°")
    _check_eq([d.current_player, d.get_rotation_steps(P1), d.get_facing_degrees()], [P1, 0, 0], "Player 1's formation is not turned")
    var p1_squad := d.get_current_squad()
    _check_eq(d.place(Vector2(4.0, 16.0)), DeploymentRules.Result.OK, "Player 1 places unrotated")
    _check_eq(p1_squad.facing_degrees, 0, "facing 0")
    _check_eq(p1_squad.board_position, Vector2(4.0, 16.0), "with its sergeant at the point, as before")
    _check_eq([d.current_player, d.get_facing_degrees()], [P2, 180], "Player 2's rotation carries over to their next squad")
    _check(not d.rotate(1) or d.get_rotation_steps(P1) == 0, "rotating on Player 2's turn leaves Player 1's alone")
    _deploy_all(main)
    _check(not d.rotate(1), "no rotation once deployment is over")
    main.queue_free()
    await process_frame


func test_rotation_controls() -> void:
    var main: Node = await _fixed_main()
    var d: DeploymentController = main.deployment
    var key := func(code: Key, shift: bool) -> InputEventKey:
        var event := InputEventKey.new()
        event.keycode = code
        event.shift_pressed = shift
        event.pressed = true
        return event
    _check_eq([Main.deployment_rotation_steps(key.call(KEY_Q, false)), Main.deployment_rotation_steps(key.call(KEY_E, false)),
        Main.deployment_rotation_steps(key.call(KEY_Q, true)), Main.deployment_rotation_steps(key.call(KEY_E, true)),
        Main.deployment_rotation_steps(key.call(KEY_W, false))], [-1, 1, -6, 6, 0], "Q/E 15°, Shift+Q/E 90°, other keys nothing")
    var released: InputEventKey = key.call(KEY_E, false)
    released.pressed = false
    _check_eq(Main.deployment_rotation_steps(released), 0, "a key release does nothing")
    Input.parse_input_event(key.call(KEY_E, true))
    await process_frame
    _check_eq(d.get_facing_degrees(), 90, "Shift+E turns the formation 90° clockwise")
    var panel: DeploymentPanel = main.hud.deployment_panel
    _check_eq(panel.facing_label.text, "Facing 90°. Zone: x 40-48", "the move box shows the facing")
    panel.rotate_buttons[1].pressed.emit()
    _check_eq(d.get_facing_degrees(), 75, "the -15° button")
    panel.rotate_buttons[3].pressed.emit()
    _check_eq(d.get_facing_degrees(), 165, "the +90° button")
    panel.rotate_buttons[0].pressed.emit()
    panel.rotate_buttons[2].pressed.emit()
    _check_eq(d.get_facing_degrees(), 90, "the -90° and +15° buttons")
    main.queue_free()
    await process_frame


func test_no_ordinary_activation_during_deployment() -> void:
    var main: Node = await _fixed_main()
    for i in 5:
        main.deployment.place(DEPLOY_POINTS[i])
    _check(main.deployment.is_deploying(), "five of six placed: deployment is not over")
    _check_eq(main.turn_manager.turn_number, 0, "round 1 has not begun")
    var placed: SquadState = main.battle.get_squad(&"p1_line_squad")
    _check_eq(main.activation.can_activate(placed), ActivationController.Result.NOT_IN_PHASE, "no squad may activate")
    _check_eq(main.activation.activate(placed), ActivationController.Result.NOT_IN_PHASE, "an activation is refused")
    _check(main.movement.order_move(placed, Vector2(10.0, 6.0)) != MovementRules.Result.OK, "no move order is accepted")
    main._on_destination_clicked(Vector2(20.0, 20.0))
    _check_eq(main.deployment.get_deployed().size(), 5, "a right-click outside the zone places nothing")
    _check(placed.board_position == DEPLOY_POINTS[1], "and moves nothing")
    main.queue_free()
    await process_frame


func test_round_one_begins_after_deployment() -> void:
    var main: Node = await _fixed_main()
    var completed := []
    main.deployment.deployment_completed.connect(func(): completed.append(main.turn_manager.turn_number))
    _deploy_all(main)
    _check_eq(completed, [1], "deployment completes once, and round 1 starts from it")
    _check(main.deployment.is_complete(), "deployment is over")
    _check_eq([main.turn_manager.turn_number, main.turn_manager.current_phase], [1, Phase.MOVEMENT], "round 1, Movement")
    _check_eq(main.battle.get_squads().size(), 6, "all six squads on the battlefield")
    _check_eq(main.activation.get_active_player(), P1, "Player 1 won the roll and acts first")
    _check(main.hud.activation_panel.visible and not main.hud.deployment_panel.visible, "the activation panel returns")
    _check_eq([main.hud.phase_banner.round_label.text, main.hud.phase_banner.first_label.text], ["Round 1 of 5", "Player 1 acts first"], "the banner shows round 1")
    _check_eq(main.activation.can_activate(main.battle.get_squad(&"p1_line_squad")), ActivationController.Result.OK,
        "ordinary activations may begin")
    main.queue_free()
    await process_frame


func test_new_match_restores_the_initial_state() -> void:
    var main: Node = await _fixed_main(1)
    var first_main := main
    _deploy_all(main)
    # Play the single round with casualties, broken morale and a score.
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    line.take_wound(line.get_leader().model_id)
    main.battle.get_squad(&"p2_line_squad").morale_status = SquadState.MoraleStatus.BROKEN
    main.battle.get_squad(&"p1_assault_squad").board_position = Vector2(16.0, 24.0)
    var guard := 0
    while not main.turn_manager.is_game_over() and guard < 40:
        guard += 1
        _complete_phase(main.activation, main.battle, main.turn_manager)
    _check(main.turn_manager.is_game_over(), "the one-round game is over")
    _check(main.objective_scoring.scores[P1] > 0, "with a score")
    _check(main.hud.new_match_button.visible, "the Rematch button appears")
    var parent := main.get_parent()
    main.hud.new_match_button.pressed.emit()
    await process_frame
    var fresh: Node = parent.get_child(parent.get_child_count() - 1)
    _check(fresh != first_main and fresh is Main, "a fresh match replaced the old one")
    _check(not is_instance_valid(first_main) or not first_main.is_inside_tree(), "the old match is gone")
    _check_eq(fresh.scenario, first_main.scenario if is_instance_valid(first_main) else fresh.scenario, "same scenario")
    _check_eq([fresh.turn_manager.state, fresh.turn_manager.turn_number], [TurnManager.State.NOT_STARTED, 0], "no round, no game over")
    _check(fresh.deployment.is_deploying() and fresh.deployment.current_player == P2, "deployment starts again with Player 2")
    _check(fresh.battle.get_squads().is_empty(), "no squad carried over")
    _check_eq(fresh.objective_scoring.scores, {P1: 0, P2: 0}, "scores reset")
    _check(fresh.objective_scoring.history.is_empty() and fresh.objective_scoring.result == null, "no scoring history or result")
    _check(not fresh.hud.new_match_button.visible, "the Rematch button is hidden again")
    _deploy_all(fresh)
    for squad in fresh.battle.get_squads():
        _check(squad.get_model_count() == squad.get_models().size() and squad.get_living_models().all(
            func(m): return m.wounds_remaining == squad.data.profile.wounds), "%s at full strength" % squad.squad_id)
        _check_eq(squad.morale_status, SquadState.MoraleStatus.STEADY, "%s Steady" % squad.squad_id)
    _check_eq(fresh.battle.get_squad(&"p1_assault_squad").board_position, DEPLOY_POINTS[3], "positions come from the new deployment")
    _check(fresh.objectives.all(func(o): return ObjectiveRules.status_of(o, fresh.battle).control == ObjectiveRules.ControlState.UNCONTROLLED),
        "no objective control carried over")
    _check_eq([fresh.turn_manager.turn_number, fresh.turn_manager.current_phase], [1, Phase.MOVEMENT], "round 1 begins")
    fresh.queue_free()
    await process_frame


# --- Refinement 1: sequential wound allocation ---

## Shooting phase: P1's A (3 attacks) and B (2 attacks) can each fire at a
## fresh fixed-force Support Squad (three 2-wound teams, Sv 5+). Every shot
## hits, wounds and fails its save. A is activated. Free with
## _free_shooting_fixture.
func _support_target_fixture() -> Dictionary:
    var battle := BattleState.new()
    battle.add_squad(_make_shooter(&"p1_a", P1, Vector2(10.0, 10.0), [["Gun", _make_weapon(30.0, 3), Vector2.ZERO]]))
    battle.add_squad(_make_shooter(&"p1_b", P1, Vector2(10.0, 20.0), [["Gun", _make_weapon(30.0, 2), Vector2.ZERO]]))
    var scenario: ScenarioData = load(FIXED_SCENARIO)
    var support := SquadState.new(scenario.forces[5].create_squad_data(), Vector2(25.0, 15.0))
    battle.add_squad(support)
    var tm := _new_turn_manager()
    var activation := ActivationController.new()
    activation.bind(battle, tm)
    var shooting := ShootingController.new()
    shooting.bind(tm, activation, battle)
    # A: hits 6, 6, 6; then per hit wound 6 and save 1. B: the same for 2.
    shooting.dice = ScriptedDice.new([6, 6, 6, 6, 6, 6, 1, 1, 1, 6, 6, 6, 6, 1, 1])
    tm.start_game()
    var f := {"battle": battle, "tm": tm, "activation": activation, "shooting": shooting, "support": support}
    _to_shooting(f)
    activation.activate(battle.get_squad(&"p1_a"))
    return f


func _team_wounds(squad: SquadState) -> Array:
    return squad.get_models().map(func(m: ModelState) -> int: return 0 if m.removed else m.wounds_remaining)


func test_three_wounds_on_a_support_squad_destroy_one_team() -> void:
    var f := _support_target_fixture()
    var shooting: ShootingController = f.shooting
    var support: SquadState = f.support
    _check_eq(shooting.order_shot(f.battle.get_squad(&"p1_a"), support), ShootingRules.OrderResult.OK, "A shoots")
    _check_eq(shooting.get_wounds_left(), 3, "three unsaved wounds")
    for id in [0, 1, 2]:
        _check(f.shooting.allocator.can_allocate(id), "the first wound may go to any team (#%d)" % id)
    _check_eq(shooting.allocate_wound(1), DamageRules.AllocationResult.OK, "the defender chooses team #1")
    _check(support.get_model(1).removed, "#1 takes the second wound too (forced, so automatic): team #1 destroyed")
    _check_eq(shooting.get_wounds_left(), 1, "not spread: one wound left for a new choice")
    _check_eq(shooting.allocator.get_eligible_model_ids(), [0, 2] as Array[int], "#0 or #2")
    _check_eq(shooting.allocate_wound(2), DamageRules.AllocationResult.OK, "then the defender chooses again: #2")
    _check_eq(_team_wounds(support), [2, 0, 1], "one team destroyed, one wounded, not three teams on one wound each")
    _check_eq(support.get_model_count(), 2, "a casualty, as the wounds were concentrated")
    _free_shooting_fixture(f)


func test_separate_shots_do_not_carry_allocation_over() -> void:
    var f := _support_target_fixture()
    var shooting: ShootingController = f.shooting
    var support: SquadState = f.support
    shooting.order_shot(f.battle.get_squad(&"p1_a"), support)
    shooting.allocate_wound(0)  # #0 then takes the second wound automatically
    shooting.allocate_wound(1)
    _check_eq(_team_wounds(support), [0, 1, 2], "first shot: #0 destroyed, #1 left on one wound")
    # Player 2's Support Squad holds; then Player 1's B shoots: a new resolution.
    f.activation.activate(support)
    f.activation.end_activation()
    _check(f.activation.activate(f.battle.get_squad(&"p1_b")) == ActivationController.Result.OK, "B activates")
    shooting.order_shot(f.battle.get_squad(&"p1_b"), support)
    _check_eq(shooting.get_wounds_left(), 2, "two unsaved wounds")
    _check(shooting.allocator.can_allocate(2), "the wounded #1 is not forced: the defender may start on #2")
    _check_eq(shooting.allocate_wound(2), DamageRules.AllocationResult.OK, "the defender chooses fresh team #2")
    _check(not shooting.is_allocation_pending(), "#2 takes the second wound automatically")
    _check_eq(_team_wounds(support), [0, 1, 0], "#2 destroyed; the wounded #1 is untouched by the second shot")
    _free_shooting_fixture(f)


func test_a_model_on_its_last_wound_is_finished_first_then_choice_returns() -> void:
    var f := _support_target_fixture()
    var shooting: ShootingController = f.shooting
    var support: SquadState = f.support
    support.take_wound(0)  # a wound left over from an earlier resolution
    shooting.order_shot(f.battle.get_squad(&"p1_a"), support)
    _check_eq(shooting.allocate_wound(0), DamageRules.AllocationResult.OK, "the defender may start on the wounded #0")
    _check(support.get_model(0).removed, "one wound finishes it")
    _check(shooting.allocator.can_allocate(1) and shooting.allocator.can_allocate(2), "free choice again")
    _check_eq(shooting.allocate_wound(2), DamageRules.AllocationResult.OK, "#2 chosen")
    _check(not shooting.is_allocation_pending(), "and #2 is finished automatically")
    _check_eq(_team_wounds(support), [0, 2, 0], "no wound spilled beyond a model's remaining wounds")
    _free_shooting_fixture(f)


func test_one_wound_models_are_still_allocated_freely() -> void:
    var f := _allocation_fixture([["A", null, Vector2.ZERO], ["B", null, Vector2(1.0, 0.0)], ["C", null, Vector2(0.0, 1.0)]], 1, 3)
    var shooting: ShootingController = f.shooting
    var target: SquadState = f.battle.get_squad(&"p2_a")
    shooting.order_shot(f.battle.get_squad(&"p1_a"), target)
    for id in [2, 0]:
        _check_eq(shooting.allocate_wound(id), DamageRules.AllocationResult.OK, "each wound removes a model: any order (#%d)" % id)
    _check_eq(target.get_model_count(), 0, "all three removed: the last wound goes to the last model automatically")
    _free_shooting_fixture(f)


func test_assault_strikes_use_the_same_allocation_rule() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var b := _formation(&"p1_b", P1, [Vector2(14.0, 10.0)])
    var scenario: ScenarioData = load(FIXED_SCENARIO)
    var support := SquadState.new(scenario.forces[5].create_squad_data(), Vector2(12.0, 11.5))
    var f := _queue_fixture([a, b, support])
    var panel: AllocationPanel = AllocationPanel.new()
    root.add_child(panel)
    panel.bind(f.allocator)
    var strikes: Array[CombatResult] = [_strike(a, support, 3), _strike(b, support, 2)]
    _check(f.allocator.enqueue(strikes), "two simultaneous strikes on the Support Squad")
    _check(not panel.get_button(0).disabled and not panel.get_button(2).disabled, "any team for the first wound")
    _check_eq(f.allocator.allocate_wound(0), DamageRules.AllocationResult.OK, "A's strike: #0 first")
    _check(support.get_model(0).removed, "assault: no spreading either; #0 takes the second wound automatically")
    _check(panel.get_button(0) == null and not panel.get_button(1).disabled and not panel.get_button(2).disabled, "#0 destroyed: free choice again")
    _check_eq(f.allocator.allocate_wound(1), DamageRules.AllocationResult.OK, "third wound on #1")
    _check_eq(_team_wounds(support), [0, 1, 2], "A's strike done")
    # B's strike is a separate resolution: the wounded #1 is not forced.
    _check_eq(f.allocator.allocate_wound(2), DamageRules.AllocationResult.OK, "B's strike may start on #2")
    _check(support.get_model(2).removed, "then #2 is finished automatically")
    _check_eq(_team_wounds(support), [0, 1, 0], "one team left, on one wound")
    _check(not f.allocator.is_pending(), "the queue is done")
    panel.queue_free()
    _free_queue_fixture(f)
    await process_frame


# --- Refinement 2: shooting target feedback ---

## Shooting phase with `squads`; `shooter_id` (Player 1) is activated. Line of
## sight blockers in `blockers` (Rect2s). Free with _free_shooting_fixture.
func _feedback_fixture(squads: Array, shooter_id: StringName, blockers: Array = []) -> Dictionary:
    var battle := _battle_of(squads)
    var tm := _new_turn_manager()
    var activation := ActivationController.new()
    activation.bind(battle, tm)
    var shooting := ShootingController.new()
    shooting.bind(tm, activation, battle)
    for rect in blockers:
        shooting.line_of_sight.add_blocker(rect)
    shooting.dice = ScriptedDice.new([])
    tm.start_game()
    var f := {"battle": battle, "tm": tm, "activation": activation, "shooting": shooting}
    _to_shooting(f)
    _check(_activate_squad(f, battle.get_squad(shooter_id)), "the shooter activates")
    return f


func _feedback(f: Dictionary, target_id: StringName) -> int:
    return f.shooting.target_feedback(f.battle.get_squad(&"p1_s"), f.battle.get_squad(target_id))


func test_target_feedback_in_range_out_of_range_and_unseen() -> void:
    var gun := _make_weapon(12.0, 1)
    var shooter := _make_shooter(&"p1_s", P1, Vector2(10.0, 10.0), [["A", gun, Vector2.ZERO]])
    var near := _squad_at(&"p2_near", P2, [Vector2(20.0, 10.0)])   # bases 9 apart
    var far := _squad_at(&"p2_far", P2, [Vector2(30.0, 10.0)])     # bases 19 apart
    var hidden := _squad_at(&"p2_hidden", P2, [Vector2(10.0, 20.0)])
    var f := _feedback_fixture([shooter, near, far, hidden], &"p1_s", [Rect2(5.0, 14.0, 10.0, 2.0)])
    var TF := ShootingController.TargetFeedback
    _check_eq(_feedback(f, &"p2_near"), TF.IN_RANGE, "visible and in range: the prominent ring")
    _check_eq(_feedback(f, &"p2_far"), TF.OUT_OF_RANGE, "visible but out of range: the subdued ring")
    _check(far in f.shooting.valid_targets(shooter), "it is still a legal target")
    _check_eq(_feedback(f, &"p2_hidden"), TF.NONE, "no line of sight: no ring")
    _check(hidden not in f.shooting.valid_targets(shooter), "and it is not a legal target")
    _free_shooting_fixture(f)


func test_target_feedback_none_for_friendly_and_engaged_squads() -> void:
    var shooter := _squad_at(&"p1_s", P1, [Vector2(10.0, 10.0)])
    var friend := _squad_at(&"p1_f", P1, [Vector2(15.0, 10.0)])
    var engaged := _squad_at(&"p2_e", P2, [Vector2(20.0, 20.0)])
    var engager := _squad_at(&"p1_c", P1, [Vector2(21.0, 20.0)])
    var free := _squad_at(&"p2_free", P2, [Vector2(20.0, 10.0)])
    var f := _feedback_fixture([shooter, friend, engaged, engager, free], &"p1_s")
    var TF := ShootingController.TargetFeedback
    _check_eq(_feedback(f, &"p1_f"), TF.NONE, "a friendly squad gets no ring")
    _check_eq(_feedback(f, &"p2_e"), TF.NONE, "an engaged enemy gets no ring, though in range and visible")
    _check_eq(_feedback(f, &"p2_free"), TF.IN_RANGE, "a free enemy does")
    _check_eq(f.shooting.target_feedback(null, free), TF.NONE, "no shooter, no ring")
    _free_shooting_fixture(f)


func test_target_feedback_with_mixed_model_outcomes() -> void:
    var gun := _make_weapon(12.0, 1)
    # A is in range of the target (bases 10 apart); B, 8 further back, is not.
    var shooter := _make_shooter(&"p1_s", P1, Vector2(10.0, 10.0), [["A", gun, Vector2.ZERO], ["B", gun, Vector2(-8.0, 0.0)]])
    var target := _squad_at(&"p2_x", P2, [Vector2(21.0, 10.0)])
    var f := _feedback_fixture([shooter, target], &"p1_s")
    _check_eq(_feedback(f, &"p2_x"), ShootingController.TargetFeedback.IN_RANGE, "one model able to fire is enough")
    _free_shooting_fixture(f)
    # A is in range of X's first model but a wall blocks that line; X's second
    # model, which A can see, is out of range.
    var wall := Rect2(15.0, 9.0, 1.0, 2.0)
    var points := [Vector2(21.0, 10.0), Vector2(21.0, 30.0)]
    var no_weapon := _make_shooter(&"p1_s", P1, Vector2(10.0, 10.0), [["A", gun, Vector2.ZERO], ["B", null, Vector2(0.0, -6.0)]])
    f = _feedback_fixture([no_weapon, _squad_at(&"p2_x", P2, points)], &"p1_s", [wall])
    _check(f.battle.get_squad(&"p2_x") in f.shooting.valid_targets(no_weapon), "a legal target (A sees X's far model)")
    _check_eq(ShootingRules.shot_outlook(no_weapon, f.battle.get_squad(&"p2_x"), f.shooting.line_of_sight),
        ShootingRules.ShotOutlook.CANNOT_FIRE, "A's only in-range target is blocked; B has no ranged weapon")
    _check_eq(_feedback(f, &"p2_x"), ShootingController.TargetFeedback.NONE,
        "not attributable to range: no ring, not the out-of-range ring")
    _free_shooting_fixture(f)
    var far_gunner := _make_shooter(&"p1_s", P1, Vector2(10.0, 10.0), [["A", gun, Vector2.ZERO], ["B", gun, Vector2(-8.0, -6.0)]])
    f = _feedback_fixture([far_gunner, _squad_at(&"p2_x", P2, points)], &"p1_s", [wall])
    _check_eq(_feedback(f, &"p2_x"), ShootingController.TargetFeedback.OUT_OF_RANGE,
        "A blocked, B held back only by range: the out-of-range ring")
    _free_shooting_fixture(f)


func test_target_feedback_follows_the_selected_weapon() -> void:
    var scenario: ScenarioData = load(FIXED_SCENARIO)
    var data := scenario.forces[2].create_squad_data()  # Player 1's Support Squad
    data.squad_id = &"p1_s"
    var support_state := SquadState.new(data, Vector2(10.0, 16.0))
    # Bases 27 apart: in reach of the heavy weapon (30), not the support rifle (24).
    var target := _squad_at(&"p2_x", P2, [Vector2(10.0 + 0.75 + 27.0 + 0.5, 16.0)])
    var f := _feedback_fixture([support_state, target], &"p1_s")
    var redraws := []
    f.shooting.weapon_selected.connect(func(_s, w): redraws.append(w.weapon_name))
    _check_eq(_feedback(f, &"p2_x"), ShootingController.TargetFeedback.IN_RANGE, "heavy weapon (default): in range")
    var rifle: WeaponProfile = f.shooting.weapon_options(support_state)[1]
    f.shooting.select_weapon(support_state, rifle)
    _check_eq(redraws, ["Support rifle"], "choosing the weapon announces it (the overlay redraws)")
    _check_eq(_feedback(f, &"p2_x"), ShootingController.TargetFeedback.OUT_OF_RANGE, "support rifle: out of range")
    _free_shooting_fixture(f)


func test_target_feedback_does_not_change_orders() -> void:
    var gun := _make_weapon(12.0, 1)
    var shooter := _make_shooter(&"p1_s", P1, Vector2(10.0, 10.0), [["A", gun, Vector2.ZERO]])
    var far := _squad_at(&"p2_far", P2, [Vector2(30.0, 10.0)])
    var f := _feedback_fixture([shooter, far], &"p1_s")
    _check_eq(_feedback(f, &"p2_far"), ShootingController.TargetFeedback.OUT_OF_RANGE, "a subdued ring")
    var shots := []
    f.shooting.shot_resolved.connect(func(r): shots.append(r.get_total_attacks()))
    _check_eq(f.shooting.order_shot(shooter, far), ShootingRules.OrderResult.OK, "the order is still accepted")
    _check_eq(shots, [0], "it resolves with no attack, as before")
    _check(f.activation.has_activated(shooter), "and still spends the activation")
    _free_shooting_fixture(f)


func test_shooting_rings_in_main_scene() -> void:
    var main: Node = await _load_main()
    var tm: TurnManager = main.turn_manager
    _complete_phase(main.activation, main.battle, tm)
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    main.selection.select(line)
    main.activation.activate(line)
    var overlay: MovementOverlay = main.movement_overlay
    _check_eq(overlay.shooting_rings(), {raider: ShootingController.TargetFeedback.IN_RANGE}, "the Raiders in range: full ring")
    raider.board_position = Vector2(46.0, 16.0)  # beyond every Line Squad weapon, still in sight
    _check_eq(overlay.shooting_rings(), {raider: ShootingController.TargetFeedback.OUT_OF_RANGE}, "out of range: subdued ring")
    _check_eq(overlay.shooting_targets(), [raider] as Array[SquadState], "still offered as a target")
    main.queue_free()
    await process_frame


# --- Refinement 3: double-click activation and display adaptation ---

## Sends a left double-click at `position` in viewport coordinates: the second
## press of a double-click, as the platform reports it.
func _double_click(position: Vector2) -> void:
    var click := InputEventMouseButton.new()
    click.button_index = MOUSE_BUTTON_LEFT
    click.position = position
    click.global_position = position
    click.pressed = true
    click.double_click = true
    root.push_input(click, true)
    var release := click.duplicate() as InputEventMouseButton
    release.pressed = false
    release.double_click = false
    root.push_input(release, true)


func test_double_click_activates_an_eligible_squad() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var token: SquadToken = main.squad_layer.get_token(&"p1_line_squad")
    _check_eq([main.turn_manager.current_phase, main.activation.get_active_player()], [Phase.MOVEMENT, P1], "Player 1's Movement")
    _double_click(token.global_position)
    _check_eq(main.selection.selected_squad, line, "the double-click selects the squad")
    _check(main.activation.is_active_squad(line), "and activates it")
    _check_eq(main.hud.move_box.heading.text, "Player 1: move Line Squad", "the move box shows it active")
    main.queue_free()
    await process_frame


func test_single_click_selects_without_activating() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    _click(main.squad_layer.get_token(&"p1_line_squad").global_position)
    _check_eq(main.selection.selected_squad, line, "a single click selects")
    _check_eq(main.activation.active_squad, null, "but activates nothing")
    _double_click(main.game_board.global_position + Vector2(300.0, 600.0))
    _check_eq(main.selection.selected_squad, null, "a double-click on empty ground clears the selection, as a click does")
    _check_eq(main.activation.active_squad, null, "and activates nothing")
    main.queue_free()
    await process_frame


func test_double_click_refuses_ineligible_squads() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var raider_token: SquadToken = main.squad_layer.get_token(&"p2_raider_squad")
    _double_click(raider_token.global_position)
    _check_eq(main.selection.selected_squad, raider, "the enemy squad is selected for inspection")
    _check_eq(main.activation.active_squad, null, "but not activated: it is Player 1's turn")
    _check(_prompt(main).begins_with("Raider Squad is not the active player's squad"), "the move box says why")
    _double_click(main.squad_layer.get_token(&"p1_line_squad").global_position)
    _check(main.activation.is_active_squad(line), "Player 1 activates the Line Squad")
    _double_click(raider_token.global_position)
    _check(main.activation.is_active_squad(line), "a double-click elsewhere during an activation changes nothing")
    main.activation.end_activation()
    _check_eq(main.activation.get_active_player(), P2, "Player 2's turn")
    _double_click(main.squad_layer.get_token(&"p1_line_squad").global_position)
    _check(main.activation.active_squad == null and main.activation.has_activated(line),
        "an already activated squad cannot be activated again")
    main.queue_free()
    await process_frame


func test_double_click_during_deployment_and_after_game_over() -> void:
    var main: Node = await _fixed_main()
    main.deployment.place(DEPLOY_POINTS[0])
    var placed: SquadState = main.battle.get_squad(&"p2_line_squad")
    _double_click(main.squad_layer.get_token(&"p2_line_squad").global_position)
    _check_eq(main.activation.active_squad, null, "no activation during deployment")
    _check(main.deployment.is_deploying() and main.deployment.current_player == P1, "deployment carries on: Player 1 to place")
    _check_eq(placed.board_position, DEPLOY_POINTS[0], "the placed squad is untouched")
    main.queue_free()
    await process_frame
    main = await _fixed_main(1)
    _deploy_all(main)
    var guard := 0
    while not main.turn_manager.is_game_over() and guard < 40:
        guard += 1
        _complete_phase(main.activation, main.battle, main.turn_manager)
    _check(main.turn_manager.is_game_over(), "the one-round game is over")
    _double_click(main.squad_layer.get_token(&"p1_line_squad").global_position)
    _check_eq(main.activation.active_squad, null, "no activation after the game ends")
    _check(main.turn_manager.is_game_over(), "still over")
    main.queue_free()
    await process_frame


func test_double_click_on_the_interface_does_not_reach_the_battlefield() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    main.selection.select(line)
    var panel: ActivationPanel = main.hud.activation_panel
    var over_panel := panel.get_global_rect().position + Vector2(panel.size.x / 2.0, 8.0)
    _check(not panel.action_button.get_global_rect().has_point(over_panel), "the point is on the panel, not its button")
    var layer_clicks := []
    main.squad_layer.squad_double_clicked.connect(func(s): layer_clicks.append(s))
    main.squad_layer.empty_space_clicked.connect(func(): layer_clicks.append(null))
    _double_click(over_panel)
    _check(layer_clicks.is_empty(), "the panel takes the double-click: the battlefield never sees it")
    _check_eq(main.selection.selected_squad, line, "the selection is unchanged")
    _check_eq(main.activation.active_squad, null, "nothing is activated")
    main.queue_free()
    await process_frame


func test_board_stays_centred_in_extra_window_space() -> void:
    var design := HUD.DESIGN_SIZE
    var origin := HUD.BATTLEFIELD.position
    _check_eq(Main.design_size(), design, "the design viewport is 1600 x 900")
    _check_eq(ProjectSettings.get_setting("display/window/stretch/mode"), "canvas_items", "everything scales with the window")
    _check_eq(ProjectSettings.get_setting("display/window/stretch/aspect"), "expand", "other window shapes add space, not black bars")
    _check_eq(Main.board_origin_for(origin, design, design), origin, "16:9 (1920 x 1080, 2560 x 1440 ...): unchanged")
    _check_eq(Main.board_origin_for(origin, design, Vector2(2100.0, 900.0)), origin + Vector2(250.0, 0.0), "a wider window: centred horizontally")
    _check_eq(Main.board_origin_for(origin, design, Vector2(1600.0, 1000.0)), origin + Vector2(0.0, 50.0), "a taller (16:10) window: centred vertically")
    _check_eq(Main.board_origin_for(origin, design, Vector2(1500.0, 800.0)), origin, "never moved up or left of the design position")
    var main: Node = await _load_main()
    var visible: Vector2 = main.get_viewport().get_visible_rect().size
    _check_eq(main.game_board.position, Main.board_origin_for(origin, design, visible),
        "the main scene places its board by the rule for the visible area %s" % visible)
    _check_eq([main.game_board.board_size, main.game_board.pixels_per_unit], [Vector2(48.0, 32.0), 20.0],
        "board units and scale are untouched")
    main.queue_free()
    await process_frame


# --- Refinement 4.1: selection and availability feedback ---

func _display(main: Node, squad_id: StringName) -> int:
    return main.squad_layer.get_token(squad_id).activation_display


func _rings(main: Node, squad_id: StringName) -> Array:
    return main.squad_layer.get_token(squad_id).selection_highlights()


func test_selection_rings_every_living_model() -> void:
    var main: Node = await _fixed_main()
    _deploy_all(main)
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var support: SquadState = main.battle.get_squad(&"p1_support_squad")
    main.selection.select(line)
    var rings: Array = _rings(main, &"p1_line_squad")
    _check_eq(rings.size(), 10, "all ten Line Squad models are ringed, not just the leader")
    _check(rings.all(func(r): return is_equal_approx(r[1], 0.5 * 20.0 + SquadToken.SELECTION_MARGIN)), "rings fit standard bases")
    _check(_rings(main, &"p1_support_squad").is_empty(), "other squads are not ringed")
    main.selection.select(support)
    _check(_rings(main, &"p1_line_squad").is_empty(), "changing selection clears the previous squad's rings")
    rings = _rings(main, &"p1_support_squad")
    _check_eq(rings.size(), 3, "all three Support teams are ringed")
    _check(rings.all(func(r): return is_equal_approx(r[1], 0.75 * 20.0 + SquadToken.SELECTION_MARGIN)), "rings fit the larger bases")
    main.selection.clear_selection()
    _check(_rings(main, &"p1_support_squad").is_empty(), "clearing the selection clears the rings")
    main.queue_free()
    await process_frame


func test_selection_rings_follow_casualties() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    main.selection.select(line)
    _check_eq(_rings(main, &"p1_line_squad").size(), 4, "four models ringed")
    line.take_wound(line.get_living_models()[2].model_id)
    _check_eq(_rings(main, &"p1_line_squad").size(), 3, "a removed model's ring goes with it")
    line.take_wound(line.get_leader().model_id)
    _check_eq(_rings(main, &"p1_line_squad").size(), 2, "including the leader's: the new leader is ringed with the rest")
    main.queue_free()
    await process_frame


func test_availability_follows_activations_and_phases() -> void:
    var main: Node = await _load_main()
    var AD := SquadToken.ActivationDisplay
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    _check_eq([_display(main, &"p1_line_squad"), _display(main, &"p2_raider_squad")], [AD.READY, AD.READY],
        "Movement: both squads can act")
    _check(not main.squad_layer.get_token(&"p1_line_squad").is_dimmed(), "available squads are not dimmed")
    main.activation.activate(line)
    _check_eq([_display(main, &"p1_line_squad"), _display(main, &"p2_raider_squad")], [AD.ACTIVE, AD.READY],
        "the activating squad is marked active; the other is still available")
    main.activation.end_activation()
    _check_eq([_display(main, &"p1_line_squad"), _display(main, &"p2_raider_squad")], [AD.SPENT, AD.READY],
        "once activated, unavailable; Player 2's squad still available")
    _check(main.squad_layer.get_token(&"p1_line_squad").is_dimmed(), "unavailable squads are dimmed")
    main.activation.activate(raider)
    main.activation.end_activation()
    _check_eq(main.turn_manager.current_phase, Phase.SHOOTING, "Shooting")
    _check_eq([_display(main, &"p1_line_squad"), _display(main, &"p2_raider_squad")], [AD.READY, AD.READY],
        "a new phase: both available again")
    var morale_displays := []
    main.turn_manager.phase_started.connect(func(phase, _t, _p):
        if phase == Phase.MORALE:
            morale_displays.append([_display(main, &"p1_line_squad"), _display(main, &"p2_raider_squad")]))
    raider.lost_models_since_morale = true
    main.morale.dice = ScriptedDice.new([1, 1])
    _complete_phase(main.activation, main.battle, main.turn_manager)
    _check_eq(morale_displays, [[AD.NEUTRAL, AD.NEUTRAL]], "Morale: a procedure, so no squad shown as available")
    _check_eq(main.turn_manager.current_phase, Phase.CHARGE, "Morale resolved itself: Charge")
    main.queue_free()
    await process_frame


func test_status_indicators_with_selection_and_availability() -> void:
    var main: Node = await _load_main()
    var AD := SquadToken.ActivationDisplay
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    # The Raiders end up in base contact with the Line Squad's sergeant.
    raider.board_position = line.get_leader().position + Vector2(1.0, 0.0) + Vector2(1.4, 1.4)
    var models := raider.get_living_models()
    raider.place_models({models[0].model_id: line.get_leader().position + Vector2(1.0, 0.0),
        models[1].model_id: line.get_leader().position + Vector2(1.0, -3.0), models[2].model_id: line.get_leader().position + Vector2(3.0, -3.0)})
    raider.morale_status = SquadState.MoraleStatus.BROKEN
    main._on_activation_changed()
    _check_eq(_display(main, &"p2_raider_squad"), AD.READY,
        "an engaged Broken squad that has yet to rally is available (its rally-only activation)")
    raider.rally_attempted_this_turn = true
    line.morale_status = SquadState.MoraleStatus.SHAKEN
    main._on_activation_changed()
    main.selection.select(raider)
    var token: SquadToken = main.squad_layer.get_token(&"p2_raider_squad")
    _check_eq(token.activation_display, AD.ENGAGED, "the engaged squad keeps its engaged marker")
    _check_eq(token.morale_status, SquadState.MoraleStatus.BROKEN, "and its Broken marker")
    _check_eq(token.selection_highlights().size(), 3, "and is fully ringed while selected, though unavailable")
    _check_eq(main.squad_layer.get_token(&"p1_line_squad").morale_status, SquadState.MoraleStatus.SHAKEN, "Shaken shown")
    var colours := [SquadToken.SELECTION_COLOR, SquadToken.ENGAGED_COLOR, SquadToken.SHAKEN_COLOR,
        SquadToken.BROKEN_COLOR, SquadToken.ACTIVE_COLOR, MovementOverlay.SHOOT_TARGET_COLOR]
    for i in colours.size():
        for j in range(i + 1, colours.size()):
            _check(colours[i] != colours[j], "markers %d and %d use different colours" % [i, j])
    _check(SquadToken.SELECTION_MARGIN > 4.0 + 1.0, "selection rings sit clear of the shooting-target ring (4 px)")
    _check(SquadToken.LEADER_RING_MARGIN > SquadToken.SELECTION_MARGIN + 2.0, "active and engaged rings sit outside them")
    main.queue_free()
    await process_frame


func test_selected_unavailable_squad_stays_ringed() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    main.selection.select(line)
    main.activation.activate(line)
    main.activation.end_activation()
    var token: SquadToken = main.squad_layer.get_token(&"p1_line_squad")
    _check(token.is_dimmed() and token.selected, "spent and selected")
    _check_eq(token.selection_highlights().size(), 4, "every model still ringed")
    main.queue_free()
    await process_frame


func test_no_availability_shown_in_deployment_or_after_game_over() -> void:
    var main: Node = await _fixed_main(1)
    var AD := SquadToken.ActivationDisplay
    main.deployment.place(DEPLOY_POINTS[0])
    _check_eq(_display(main, &"p2_line_squad"), AD.NEUTRAL, "a placed squad shows no availability during deployment")
    _check(not main.squad_layer.get_token(&"p2_line_squad").is_dimmed(), "and is not dimmed")
    for i in range(1, 6):
        main.deployment.place(DEPLOY_POINTS[i])
    _check(main.battle.get_squads().all(func(s): return _display(main, s.squad_id) == AD.READY), "round 1: every squad available")
    var guard := 0
    while not main.turn_manager.is_game_over() and guard < 40:
        guard += 1
        _complete_phase(main.activation, main.battle, main.turn_manager)
    _check(main.turn_manager.is_game_over(), "the one-round game is over")
    _check(main.battle.get_squads().all(func(s): return _display(main, s.squad_id) == AD.NEUTRAL),
        "after the game: no squad shown as available or unavailable")
    main.queue_free()
    await process_frame


# --- Refinement 4.2: battlefield grid and movement feedback ---

func test_grid_is_coarser_and_aligned_to_board_units() -> void:
    var main: Node = await _load_main()
    var board: GameBoard = main.get_node("GameBoard")
    _check_eq([board.minor_grid_step, board.major_grid_step], [3.0, 6.0], "faint lines every 3 units, strong every 6")
    _check(is_equal_approx(fmod(board.major_grid_step, board.minor_grid_step), 0.0), "strong lines fall on faint ones")
    _check_eq([board.board_size, board.pixels_per_unit], [Vector2(48.0, 32.0), 20.0], "board size and unit scale unchanged")
    _check_eq(GameBoard.grid_line_positions(board.minor_grid_step, board.board_size.x).size(), 15, "15 vertical lines")
    _check_eq(GameBoard.grid_line_positions(board.minor_grid_step, board.board_size.y),
        PackedFloat32Array([3.0, 6.0, 9.0, 12.0, 15.0, 18.0, 21.0, 24.0, 27.0, 30.0]), "lines at whole board units")
    _check_eq(board.units_to_pixels(Vector2(3.0, 6.0)), Vector2(60.0, 120.0), "a grid line sits at its board position")
    main.queue_free()
    await process_frame


func test_move_range_only_for_a_squad_that_can_move() -> void:
    var main: Node = await _load_main()
    var overlay: MovementOverlay = main.movement_overlay
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var allowance := line.movement_allowance
    main.selection.select(line)
    _check(not overlay.is_showing_move_range(), "awaiting activation: no movement preview")
    main.activation.activate(line)
    _check(overlay.is_showing_move_range(), "activated to move: range shown")
    _check(main.movement.order_move(line, line.board_position + Vector2(2.0, 0.0)) == MovementRules.Result.OK, "a move")
    _check(overlay.is_showing_move_range(), "still shown while movement remains")
    _check(is_equal_approx(line.get_remaining_movement(), allowance - 2.0), "movement allowance unchanged by the display")
    main.activation.end_activation()
    _check_eq(main.selection.selected_squad, line, "still selected")
    _check(not overlay.is_showing_move_range(), "activation over: no range around the spent squad")
    main.selection.select(raider)
    _check(not overlay.is_showing_move_range(), "a squad yet to activate shows none either")
    main.activation.activate(raider)
    _check(overlay.is_showing_move_range(), "the other player's activated squad shows its range")
    main.activation.end_activation()
    _check_eq(main.turn_manager.current_phase, Phase.SHOOTING, "Shooting")
    main.activation.activate(line)
    main.selection.select(line)
    _check(not line.movement_complete and not overlay.is_showing_move_range(), "no movement range outside Movement")
    main.queue_free()
    await process_frame


func test_move_range_hidden_for_restricted_activation() -> void:
    var main: Node = await _load_main()
    var overlay: MovementOverlay = main.movement_overlay
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    main.selection.select(line)
    main.activation.activate(line)
    _check(overlay.is_showing_move_range(), "shown while free to move")
    # An enemy comes into base contact: the squad is engaged and may not move.
    var models := raider.get_living_models()
    var at := line.get_leader().position
    raider.place_models({models[0].model_id: at + Vector2(1.0, 0.0), models[1].model_id: at + Vector2(1.0, -3.0),
        models[2].model_id: at + Vector2(3.0, -3.0)})
    _check(main.activation.is_engaged_restricted(line, Phase.MOVEMENT), "engaged")
    _check(not main.movement.can_order_move(line) and not overlay.is_showing_move_range(),
        "an engaged activation shows no ordinary movement range")
    # A rally-only squad (Broken, engaged, yet to rally) awaiting activation.
    raider.morale_status = SquadState.MoraleStatus.BROKEN
    main._on_activation_changed()
    _check(main.activation.is_rally_only(raider, Phase.MOVEMENT), "the Raiders may activate only to rally")
    main.selection.select(raider)
    _check(not main.movement.can_order_move(raider) and not overlay.is_showing_move_range(),
        "a rally-only squad shows no movement range")
    main.queue_free()
    await process_frame


# --- Refinement 4.3: automatic wound allocation ---

## The models DamageRules lets take `result`'s next wound (for test logs; it
## does not capture the allocator, so no reference cycle is made).
static func _legal_recipients(result: CombatResult, left: int) -> Array:
    return result.target_squad.get_living_models().filter(func(m): return DamageRules.validate_allocation(
        result, m.model_id, left) == DamageRules.AllocationResult.OK).map(func(m): return m.model_id)


## Records allocation_required prompts and resolved results from `allocator`.
func _allocation_log(allocator: CasualtyAllocator) -> Dictionary:
    var log := {"prompts": [], "eligible": [], "resolved": []}
    allocator.allocation_required.connect(func(r, left):
        log.prompts.append(left)
        log.eligible.append(_legal_recipients(r, left)))
    allocator.resolved.connect(func(r): log.resolved.append(r))
    return log


func _allocated_ids(result: CombatResult) -> Array:
    return result.allocations.map(func(a): return a.model_id)


func test_single_multi_wound_model_takes_its_wounds_automatically() -> void:
    # Example A: one living two-wound model, three unsaved wounds.
    var f := _allocation_fixture([["A", null, Vector2.ZERO]], 2, 3)
    var shooting: ShootingController = f.shooting
    var log := _allocation_log(shooting.allocator)
    var shooter: SquadState = f.battle.get_squad(&"p1_a")
    var target: SquadState = f.battle.get_squad(&"p2_a")
    _check_eq(shooting.order_shot(shooter, target), ShootingRules.OrderResult.OK, "shot accepted")
    _check(log.prompts.is_empty(), "no allocation choice is asked for")
    _check(not shooting.is_allocation_pending(), "nothing left pending")
    _check_eq(log.resolved.size(), 1, "resolved once")
    var result: CombatResult = log.resolved[0]
    _check_eq(_allocated_ids(result), [0, 0], "both of its wounds go to the model")
    _check_eq([result.allocations[0].removed, result.allocations[1].removed], [false, true], "removed on the second")
    _check_eq(result.wasted_wounds, 1, "the third wound does not spill over: wasted")
    _check(result.target_destroyed and f.battle.get_squad(&"p2_a") == null, "squad destroyed and removed")
    _check(target.lost_models_since_morale, "the casualty counts for morale, as a chosen one would")
    _check(not f.activation.locked and f.activation.active_squad == null, "lock released, activation ended")
    _free_shooting_fixture(f)


func test_choice_then_forced_wounds_then_choice_again() -> void:
    # Examples B and C: three two-wound models, three unsaved wounds.
    var f := _allocation_fixture([["A", null, Vector2.ZERO], ["B", null, Vector2(1.0, 0.0)], ["C", null, Vector2(0.0, 1.0)]], 2, 3)
    var shooting: ShootingController = f.shooting
    var log := _allocation_log(shooting.allocator)
    var target: SquadState = f.battle.get_squad(&"p2_a")
    shooting.order_shot(f.battle.get_squad(&"p1_a"), target)
    _check_eq(log.prompts, [3], "the first wound is the defender's choice")
    _check_eq(log.eligible, [[0, 1, 2]], "among all three models")
    _check(f.activation.locked, "the shooter's activation is held open meanwhile")
    _check_eq(shooting.allocate_wound(1), DamageRules.AllocationResult.OK, "the defender chooses B")
    _check(target.get_model(1).removed, "B takes the forced second wound without a prompt")
    _check_eq(log.prompts, [3, 1], "then one new prompt, once B is destroyed")
    _check_eq(log.eligible[1], [0, 2], "offering only the living A and C")
    _check_eq(shooting.allocate_wound(2), DamageRules.AllocationResult.OK, "the defender chooses C")
    _check_eq(_allocated_ids(log.resolved[0]), [1, 1, 2], "allocation record: B, B, C")
    _check_eq(_team_wounds(target), [2, 0, 1], "A untouched, B destroyed, C wounded")
    _check(not f.activation.locked and f.activation.active_squad == null, "activation ended")
    _free_shooting_fixture(f)


func test_last_survivor_takes_the_remaining_wounds_automatically() -> void:
    # Example D: two one-wound models, three unsaved wounds.
    var f := _allocation_fixture([["A", null, Vector2.ZERO], ["B", null, Vector2(1.0, 0.0)]], 1, 3)
    var shooting: ShootingController = f.shooting
    var log := _allocation_log(shooting.allocator)
    shooting.order_shot(f.battle.get_squad(&"p1_a"), f.battle.get_squad(&"p2_a"))
    _check_eq(log.prompts, [3], "a choice between two models")
    shooting.allocate_wound(0)
    _check_eq(log.prompts, [3], "no further prompt: B is the only model left")
    _check_eq(_allocated_ids(log.resolved[0]), [0, 1], "A chosen, then B automatically")
    _check_eq(log.resolved[0].wasted_wounds, 1, "the excess wound is wasted")
    _check(f.battle.get_squad(&"p2_a") == null, "the destroyed squad is removed")
    _check(f.activation.active_squad == null, "activation ended")
    _free_shooting_fixture(f)


func test_separate_resolutions_offer_a_fresh_choice() -> void:
    # Example E, for shooting: a model wounded by an earlier shot is not forced.
    var f := _support_target_fixture()
    var shooting: ShootingController = f.shooting
    var support: SquadState = f.support
    support.take_wound(1)
    var log := _allocation_log(shooting.allocator)
    shooting.order_shot(f.battle.get_squad(&"p1_a"), support)
    _check_eq(log.eligible, [[0, 1, 2]], "every team may take the first wound, the wounded #1 included")
    _check(shooting.is_allocation_pending(), "the defender is asked")
    _free_shooting_fixture(f)


func test_queued_strikes_auto_allocate_within_their_own_resolutions() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var b := _formation(&"p1_b", P1, [Vector2(14.0, 10.0)])
    var scenario: ScenarioData = load(FIXED_SCENARIO)
    var support := SquadState.new(scenario.forces[5].create_squad_data(), Vector2(12.0, 11.5))
    var f := _queue_fixture([a, b, support])
    var eligible := []
    f.allocator.allocation_required.connect(func(r, left): eligible.append(_legal_recipients(r, left)))
    # A's strike: 1 wound on Support; B's: 2 on Support; Support's: 2 on A.
    var strikes: Array[CombatResult] = [_strike(a, support, 1), _strike(b, support, 2), _strike(support, a, 2)]
    f.allocator.enqueue(strikes)
    _check_eq(f.log.prompts, [["p1_a's strike on Support Squad (1 of 3)", P2, 1]], "A's strike: a choice")
    f.allocator.allocate_wound(0)
    _check_eq(f.log.strikes, [1], "A's strike done after one wound")
    _check_eq(f.log.prompts.back(), ["p1_b's strike on Support Squad (2 of 3)", P2, 2],
        "B's strike is a new resolution: the defender chooses again")
    _check_eq(eligible.back(), [0, 1, 2], "#0, wounded by A's strike, is not forced")
    f.allocator.allocate_wound(2)
    _check_eq(_allocated_ids(strikes[1]), [2, 2], "#2 chosen, then forced: allocated automatically")
    _check_eq(f.log.strikes, [1, 2, 3], "then Support's strike on the one-model A needs no choice")
    _check_eq(f.log.prompts.size(), 2, "only two prompts in all")
    _check_eq([_allocated_ids(strikes[2]), strikes[2].wasted_wounds], [[0], 1], "A's model takes one, one wasted")
    _check_eq(f.log.queues, [3], "the queue resolves once")
    _check(f.battle.get_squad(&"p1_a") == null, "A removed at the end of the queue")
    _check(f.log.resolved.is_empty() and f.activation.end_calls == 0 and not f.activation.locked,
        "queue mode never resolves or ends an activation")
    _check(not f.allocator.is_pending(), "nothing pending")
    _free_queue_fixture(f)


func test_fully_forced_queue_completes_without_prompts() -> void:
    var a := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var x := _formation(&"p2_x", P2, [Vector2(11.0, 10.0)])
    var f := _queue_fixture([a, x])
    var strikes: Array[CombatResult] = [_strike(a, x, 2), _strike(x, a, 1)]
    _check(f.allocator.enqueue(strikes), "queued")
    _check(f.log.prompts.is_empty(), "no prompts")
    _check_eq(f.log.strikes, [1, 2], "each strike finished in order")
    _check_eq([strikes[0].wasted_wounds, strikes[1].wasted_wounds], [1, 0], "per-strike wasted wounds")
    _check_eq(f.log.queues, [2], "queue resolved")
    _check(f.battle.get_squads().is_empty(), "both destroyed squads removed")
    _free_queue_fixture(f)


func test_allocation_panel_only_for_genuine_choices() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var panel: AllocationPanel = main.hud.allocation_panel
    var shown := [0]
    panel.visibility_changed.connect(func(): if panel.visible: shown[0] += 1)
    # A genuine choice: all three Raiders may take the first wound.
    var strikes: Array[CombatResult] = [_strike(line, raider, 2)]
    main.casualties.enqueue(strikes)
    _check(panel.visible, "the panel opens for a real choice")
    var enabled := raider.get_living_models().filter(func(m): return not panel.get_button(m.model_id).disabled)
    _check_eq(enabled.size(), 3, "every legal recipient offered")
    panel.get_button(0).pressed.emit()
    _check(panel.visible and panel.get_button(0) == null, "refreshed: the removed Raider is gone")
    panel.get_button(2).pressed.emit()
    _check(not panel.visible, "closed once the strike is done")
    _check_eq(shown[0], 1, "opened once, and refreshed in place")
    # One Raider left: nothing to choose.
    strikes = [_strike(line, raider, 1)]
    main.casualties.enqueue(strikes)
    _check_eq(shown[0], 1, "the panel never opens for a forced wound")
    _check(raider.is_destroyed() and main.battle.get_squad(&"p2_raider_squad") == null, "the last Raider falls")
    main.queue_free()
    await process_frame


# --- Refinement 4.4: automatic Morale phase ---

func test_morale_phase_tests_every_flagged_squad_automatically() -> void:
    # Player 2 wins the roll for priority.
    var a := _squad(&"p1_a", P1, Vector2(5.0, 5.0), 4)
    var b := _squad(&"p1_b", P1, Vector2(5.0, 20.0), 4)
    var x := _squad(&"p2_x", P2, Vector2(40.0, 5.0), 4)
    var y := _squad(&"p2_y", P2, Vector2(40.0, 15.0), 4)
    var z := _squad(&"p2_z", P2, Vector2(40.0, 25.0), 4)
    # x: 1+1=2 passes; a: 6+6=12 fails; b: 3+4=7 passes (Ld 7).
    var f := _morale_fixture([a, b, x, y, z], [1, 1, 6, 6, 3, 4], P2)
    for squad in [b, a, x]:
        squad.take_wound(3)
    var log := {"tested": [], "phase": [], "batches": [], "activations": [], "phases": []}
    f.morale.morale_tested.connect(func(r): log.tested.append([r.squad.squad_id, f.tm.current_phase]))
    f.morale.morale_phase_resolved.connect(func(rs):
        log.batches.append(rs)
        log.phase.append([f.tm.current_phase, f.tm.state, a.lost_models_since_morale]))
    f.tm.activation_started.connect(func(_p, phase): log.activations.append(phase))
    f.tm.phase_ended.connect(func(phase, _t): log.phases.append(phase))
    _advance_to(f, Phase.SHOOTING, 1)
    _check_eq(f.tm.priority_player, P2, "Player 2 has priority")
    _complete_phase(f.activation, f.battle, f.tm)
    _check_eq(log.batches.size(), 1, "one Morale phase report")
    var results: Array = log.batches[0] if log.batches.size() == 1 else []
    _check_eq(results.map(func(r): return r.squad.squad_id), [&"p2_x", &"p1_a", &"p1_b"],
        "priority player first, alternating; Player 2 then has none left, so Player 1's next follows in battle order")
    _check(results.all(func(r): return r.kind == MoraleResult.Kind.ORDINARY), "all ordinary tests")
    _check_eq(log.tested.map(func(t): return t[1]), [Phase.MORALE, Phase.MORALE, Phase.MORALE], "taken in the Morale phase")
    _check_eq(results.map(func(r): return [r.dice[0], r.dice[1], r.total, r.leadership, r.passed]),
        [[1, 1, 2, 7, true], [6, 6, 12, 7, false], [3, 4, 7, 7, true]], "the dice, Leadership and outcome of each")
    _check_eq([x.morale_status, a.morale_status, b.morale_status],
        [SquadState.MoraleStatus.STEADY, SquadState.MoraleStatus.SHAKEN, SquadState.MoraleStatus.STEADY],
        "a pass changes nothing; a fail makes the squad Shaken")
    _check_eq(results.map(func(r): return r.status_after), [SquadState.MoraleStatus.STEADY,
        SquadState.MoraleStatus.SHAKEN, SquadState.MoraleStatus.STEADY], "and the results record it")
    _check(not y.lost_models_since_morale and not z.lost_models_since_morale and log.tested.size() == 3,
        "squads without losses are not tested; each flagged squad exactly once")
    _check([a, b, x].all(func(s): return not s.lost_models_since_morale), "every tested squad's flag cleared")
    _check_eq(log.phase, [[Phase.MORALE, TurnManager.State.PROCEDURE_IN_PROGRESS, false]],
        "reported during the Morale procedure, after the flags cleared")
    _check(f.morale.dice.rolls.is_empty(), "two dice per test, no more")
    _check(Phase.MORALE not in log.activations, "no squad activation in Morale")
    var m: int = log.phases.find(Phase.MORALE)
    _check_eq(log.phases.slice(m, m + 2), [Phase.MORALE, Phase.CHARGE], "Morale ends, then Charge, without input")
    _check_eq([f.tm.current_phase, f.tm.turn_number], [Phase.MOVEMENT, 2], "nothing charges, so the round ends")
    _free_morale_fixture(f)


func test_morale_phase_uses_the_below_half_modifier() -> void:
    var hurt := _squad(&"p1_hurt", P1, Vector2(5.0, 5.0), 4)
    var other := _squad(&"p2_o", P2, Vector2(40.0, 5.0), 1)
    # 3+4 = 7: passes Ld 7, but fails the below-half Ld 6.
    var f := _morale_fixture([hurt, other], [3, 4])
    for id in [0, 1, 2]:
        hurt.take_wound(id)
    var results := []
    f.morale.morale_phase_resolved.connect(func(rs): results.append_array(rs))
    _advance_to(f, Phase.MOVEMENT, 2)
    _check_eq(results.size(), 1, "one test")
    var r: MoraleResult = results[0] if results.size() == 1 else MoraleResult.new()
    _check_eq([r.below_half, r.base_leadership, r.leadership, r.total, r.passed], [true, 7, 6, 7, false],
        "below half strength: Ld 7 - 1 = 6, and 7 fails")
    _check_eq(hurt.morale_status, SquadState.MoraleStatus.SHAKEN, "Shaken")
    _free_morale_fixture(f)


func test_empty_morale_phase_passes_without_input() -> void:
    var a := _squad(&"p1_a", P1, Vector2(5.0, 5.0), 2)
    var x := _squad(&"p2_x", P2, Vector2(40.0, 5.0), 2)
    var f := _morale_fixture([a, x], [])
    var batches := []
    f.morale.morale_phase_resolved.connect(func(rs): batches.append(rs.size()))
    _advance_to(f, Phase.MOVEMENT, 2)
    _check_eq(batches, [0], "the Morale phase ran, with no tests (no dice: ScriptedDice is empty)")
    _check_eq(f.tm.turn_number, 2, "and the round went on")
    _free_morale_fixture(f)


func test_rally_stays_in_movement_not_in_the_morale_batch() -> void:
    var broken := _squad(&"p1_b", P1, Vector2(20.0, 16.0), 4)
    var other := _squad(&"p2_o", P2, Vector2(40.0, 5.0), 1)
    # Rally in Movement: 6+6 fails, falls back; still Broken, so no ordinary test.
    var f := _morale_fixture([broken, other], [6, 6])
    broken.morale_status = SquadState.MoraleStatus.BROKEN
    broken.take_wound(3)
    var tests := []
    f.morale.morale_tested.connect(func(r): tests.append([r.kind, f.tm.current_phase]))
    var batches := []
    f.morale.morale_phase_resolved.connect(func(rs): batches.append(rs.size()))
    _check_eq(f.activation.activate(broken), ActivationController.Result.OK, "Movement activation")
    _check_eq(tests, [[MoraleResult.Kind.RALLY, Phase.MOVEMENT]], "the rally test is taken at Movement activation")
    _advance_to(f, Phase.MOVEMENT, 2)
    _check_eq(batches, [0], "the Morale batch does not retest the Broken squad")
    _check(not broken.lost_models_since_morale, "its loss flag still clears in Morale")
    _check_eq(tests.size(), 1, "no other test")
    _free_morale_fixture(f)


func test_morale_phase_report_in_main_scene() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    line.take_wound(3)
    line.take_wound(2)
    line.take_wound(1)  # one model left of four: below half strength
    raider.take_wound(2)
    var during := []
    main.turn_manager.phase_started.connect(func(phase, _t, _p):
        if phase == Phase.MORALE:
            during.append([main.activation.can_activate(line), main.activation.can_activate(raider),
                main.hud.activation_panel.action_button.disabled]))
    var p: int = main.turn_manager.priority_player
    var first := line if p == P1 else raider
    # The priority player's squad tests first: it rolls 2+3; the other 5+6.
    main.morale.dice = ScriptedDice.new([2, 3, 5, 6])
    _complete_phase(main.activation, main.battle, main.turn_manager)  # Movement
    _complete_phase(main.activation, main.battle, main.turn_manager)  # Shooting, then Morale
    _check_eq(during, [[ActivationController.Result.NOT_IN_PHASE, ActivationController.Result.NOT_IN_PHASE, true]],
        "in Morale no squad can be activated, and the panel offers nothing to press")
    var ld_line := "Ld %d (%d, -1 below half)" % [line.data.profile.leadership - 1, line.data.profile.leadership]
    var ld_raider := "Ld %d" % raider.data.profile.leadership
    var line_text := "Line Squad (Player 1): %s vs %s - %s" % ["2+3=5" if first == line else "5+6=11", ld_line,
        "Passed, Steady" if first == line else "Failed, Shaken"]
    var raider_text := "Raider Squad (Player 2): %s vs %s - %s" % ["2+3=5" if first == raider else "5+6=11", ld_raider,
        "Passed, Steady" if first == raider else "Failed, Shaken"]
    var expected := "Morale\n" + ("\n".join([line_text, raider_text]) if first == line else "\n".join([raider_text, line_text]))
    _check_eq(_latest(main), expected, "every ordinary test, with its dice, Leadership and outcome")
    _check_eq(main.turn_manager.current_phase, Phase.CHARGE, "then Charge")
    main.queue_free()
    await process_frame


# --- Refinement 4.5: implicit activation and automatic passes in Shooting ---

## Legacy main scene in the Shooting phase (Player 1 to act), seeded dice.
func _shooting_main() -> Node:
    var main: Node = await _load_main()
    _complete_phase(main.activation, main.battle, main.turn_manager)
    main.shooting.dice = DiceRoller.new(7)
    return main


func _token_pos(main: Node, squad_id: StringName) -> Vector2:
    return main.squad_layer.get_token(squad_id).global_position


## Allocates every pending wound to the first legal model.
func _drain_main_allocation(main: Node) -> void:
    var guard := 0
    while main.casualties.is_pending() and guard < 40:
        guard += 1
        main.casualties.allocate_wound(main.casualties.get_eligible_model_ids()[0])


## Moves `squad` so its leader stands at `point`, keeping its formation.
func _shift_squad(squad: SquadState, point: Vector2) -> void:
    var offset := point - squad.board_position
    var moves := {}
    for model in squad.get_living_models():
        moves[model.model_id] = model.position + offset
    squad.place_models(moves)


func test_select_then_click_target_activates_and_fires() -> void:
    var main: Node = await _shooting_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var resolved := []
    main.shooting.shot_resolved.connect(func(r): resolved.append(r))
    var ended := []
    main.turn_manager.activation_ended.connect(func(player, phase): ended.append([player, phase]))
    _check_eq(main.turn_manager.current_phase, Phase.SHOOTING, "Shooting, Player 1 to act")
    _click(_token_pos(main, &"p1_line_squad"))
    _check_eq(main.selection.selected_squad, line, "a left-click selects the Line Squad")
    _check(main.activation.active_squad == null and not main.activation.has_activated(line), "selection alone activates nothing")
    _check_eq(main.shooting.target_feedback(line, raider), ShootingController.TargetFeedback.IN_RANGE, "Raiders in range")
    var remaining: int = main.turn_manager.get_remaining_activations(P1)
    _right_click(_token_pos(main, &"p2_raider_squad"))
    _check(main.activation.is_active_squad(line) or main.activation.has_activated(line), "the click activated the Line Squad")
    _check(resolved.size() == 1 or main.casualties.is_pending(), "and it fired")
    if main.casualties.is_pending():
        _check(main.activation.locked and main.hud.activation_panel.action_button.disabled,
            "the activation is locked while wounds are allocated")
        _drain_main_allocation(main)
    _check_eq(resolved.size(), 1, "one shot resolved")
    _check(main.activation.active_squad == null and not main.activation.locked, "activation over, lock released")
    _check_eq(ended.slice(0, 1), [[P1, Phase.SHOOTING]], "Player 1's Shooting activation ended through the normal path")
    _check(remaining == 1, "it was Player 1's one Shooting activation")
    main.queue_free()
    await process_frame


func test_click_target_with_active_squad_fires_normally() -> void:
    var main: Node = await _shooting_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var resolved := []
    main.shooting.shot_resolved.connect(func(r): resolved.append(r))
    main.selection.select(line)
    main.hud.activation_panel.action_button.pressed.emit()
    _check(main.activation.is_active_squad(line), "activated with the button")
    _click(_token_pos(main, &"p2_raider_squad"))  # inspecting the enemy does not change who fires
    _right_click(_token_pos(main, &"p2_raider_squad"))
    _drain_main_allocation(main)
    _check_eq(resolved.size(), 1, "the active squad fired")
    _check_eq(resolved[0].attacker_squad if resolved.size() == 1 else null, line, "the Line Squad")
    main.queue_free()
    await process_frame


func test_out_of_range_target_needs_confirmation() -> void:
    var main: Node = await _shooting_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var board: GameBoard = main.game_board
    _shift_squad(raider, Vector2(45.0, 16.0))
    _check_eq(main.shooting.target_feedback(line, raider), ShootingController.TargetFeedback.OUT_OF_RANGE, "out of range")
    var resolved := []
    main.shooting.shot_resolved.connect(func(r): resolved.append(r))
    var remaining: int = main.turn_manager.get_remaining_activations(P1)
    main.selection.select(line)
    _right_click(_token_pos(main, &"p2_raider_squad"))
    _check_eq([main.shooting_input.get_pending_firing(), main.shooting_input.get_pending_target()], [line, raider],
        "the first click only marks the target")
    _check_eq(main.movement_overlay.get_pending_shot(), raider, "shown on the battlefield")
    _check(_notice(main).contains("Right-click it again"), "with a confirmation prompt")
    _check(main.activation.active_squad == null and not main.activation.has_activated(line), "no activation yet")
    _check_eq(main.turn_manager.get_remaining_activations(P1), remaining, "no activation spent")
    # Right-click on open ground cancels.
    _right_click(board.get_global_transform_with_canvas() * board.units_to_pixels(Vector2(24.0, 4.0)))
    _check(not main.shooting_input.has_pending() and main.movement_overlay.get_pending_shot() == null, "cancelled")
    _check_eq(_notice(main), "Shot cancelled", "and said so")
    # A selection change cancels too.
    _right_click(_token_pos(main, &"p2_raider_squad"))
    _check(main.shooting_input.has_pending(), "pending again")
    _click(_token_pos(main, &"p2_raider_squad"))
    _check(not main.shooting_input.has_pending(), "selecting another squad cancels it")
    # Confirmed: activates and spends the activation, though nothing can hit.
    main.selection.select(line)
    _right_click(_token_pos(main, &"p2_raider_squad"))
    _right_click(_token_pos(main, &"p2_raider_squad"))
    _check_eq(resolved.size(), 1, "the second click on the same target fires")
    _check_eq(resolved[0].get_hits() if resolved.size() == 1 else -1, 0, "nothing in range: no hits, as before")
    _check(main.activation.has_activated(line) and main.activation.active_squad == null, "the activation is spent")
    _check_eq(main.turn_manager.get_remaining_activations(P1), remaining - 1, "through the normal path")
    main.queue_free()
    await process_frame


func test_pending_shot_cancelled_by_other_target_phase_or_invalid_target() -> void:
    var main: Node = await _shooting_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var input: ShootingInteraction = main.shooting_input
    _shift_squad(raider, Vector2(45.0, 16.0))
    main.selection.select(line)
    _check_eq(input.target_clicked(raider), ShootingInteraction.Outcome.CONFIRM_REQUIRED, "pending")
    _check_eq(input.target_clicked(line), ShootingInteraction.Outcome.CANCELLED, "a click on another squad cancels")
    _check(not input.has_pending() and main.activation.active_squad == null, "nothing pending or activated")
    # The target becomes engaged while the shot is pending: it is not fired at.
    _check_eq(input.target_clicked(raider), ShootingInteraction.Outcome.CONFIRM_REQUIRED, "pending again")
    var anchor: ModelState = raider.get_living_models()[0]
    main.battle.add_squad(_squad_at(&"p1_guard", P1, [anchor.position + Vector2(-1.0, 0.0)]))
    _check_eq(input.target_clicked(raider), ShootingInteraction.Outcome.REFUSED, "an engaged target cannot be confirmed")
    _check_eq(_notice(main), "Raider Squad is engaged in combat: it cannot be shot at",
        "the refusal is reported, not silent")
    _check(main.activation.active_squad == null and not main.activation.has_activated(line), "and nothing was spent")
    main.battle.remove_squad(&"p1_guard")
    # A destroyed target clears the pending shot.
    _check_eq(input.target_clicked(raider), ShootingInteraction.Outcome.CONFIRM_REQUIRED, "pending")
    raider.remove_all_models()
    main.battle.remove_squad(&"p2_raider_squad")
    _check(not input.has_pending() and main.movement_overlay.get_pending_shot() == null, "a removed target clears it")
    main.queue_free()
    await process_frame


func test_pending_shot_cleared_by_phase_change_and_refused_after_game_over() -> void:
    var main: Node = await _shooting_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var input: ShootingInteraction = main.shooting_input
    _shift_squad(raider, Vector2(45.0, 16.0))
    main.selection.select(line)
    input.target_clicked(raider)
    _check(input.has_pending(), "pending")
    main.turn_manager.phase_changed.emit(Phase.MORALE, main.turn_manager.turn_number)  # as on a phase change
    _check(not input.has_pending(), "a phase change clears it")
    main.turn_manager.state = TurnManager.State.GAME_OVER
    _check_eq(input.target_clicked(raider), ShootingInteraction.Outcome.REFUSED, "nothing after game over")
    _check(main.activation.active_squad == null and not main.activation.has_activated(line), "no activation")
    main.queue_free()
    await process_frame


func test_only_the_entitled_players_available_squads_fire() -> void:
    var main: Node = await _shooting_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var input: ShootingInteraction = main.shooting_input
    var resolved := []
    main.shooting.shot_resolved.connect(func(r): resolved.append(r))
    main.selection.select(raider)
    _check_eq(input.target_clicked(line), ShootingInteraction.Outcome.REFUSED, "the other player's selected squad never fires")
    _check_eq(input.last_activation_refusal, ActivationController.Result.WRONG_PLAYER, "wrong player")
    _check(_notice(main).contains("not the active player's squad"), "feedback says so")
    main.selection.select(line)
    _check_eq(input.target_clicked(line), ShootingInteraction.Outcome.REFUSED, "a friendly target is refused")
    _check_eq(_notice(main), "Cannot shoot your own squad", "with the usual reason")
    _check(main.activation.active_squad == null, "and nothing activated")
    # Spent: hold the Line Squad, then try again.
    main.activation.activate(line)
    main.activation.end_activation()
    main.selection.select(line)
    _check_eq(input.target_clicked(raider), ShootingInteraction.Outcome.REFUSED, "a spent squad cannot fire")
    _check_eq(input.last_activation_refusal, ActivationController.Result.ALREADY_ACTIVATED, "already activated")
    _check(resolved.is_empty(), "no shot in any of these")
    main.queue_free()
    await process_frame


func test_morale_restricted_and_engaged_squads_cannot_fire() -> void:
    var main: Node = await _shooting_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var input: ShootingInteraction = main.shooting_input
    main.selection.select(line)
    line.morale_restricted_this_turn = true
    _check_eq(input.target_clicked(raider), ShootingInteraction.Outcome.REFUSED, "a regrouped squad may not shoot")
    _check(main.activation.active_squad == null, "and is not activated by the click")
    line.morale_restricted_this_turn = false
    var anchor: ModelState = line.get_living_models()[0]
    main.battle.add_squad(_squad_at(&"p2_guard", P2, [anchor.position + Vector2(-1.0, 0.0)]))
    _check_eq(input.target_clicked(raider), ShootingInteraction.Outcome.REFUSED, "an engaged squad cannot shoot")
    _check_eq(input.last_activation_refusal, ActivationController.Result.ENGAGED, "engagement restriction applies")
    main.queue_free()
    await process_frame


func test_weapon_choice_is_required_before_an_implicit_shot() -> void:
    var main: Node = await _fixed_main()
    _deploy_all(main)
    var support: SquadState = main.battle.get_squad(&"p1_support_squad")
    var line: SquadState = main.battle.get_squad(&"p2_line_squad")
    _shift_squad(support, Vector2(20.0, 16.0))
    _shift_squad(line, Vector2(30.0, 16.0))
    for squad in main.battle.get_squads():
        if squad.get_player() == P2 and squad != line:
            _shift_squad(squad, Vector2(44.0, 4.0 + 12.0 * main.battle.get_squads().find(squad) / 3.0))
    _complete_phase(main.activation, main.battle, main.turn_manager)
    _check_eq(main.turn_manager.current_phase, Phase.SHOOTING, "Shooting")
    _check(main.shooting.has_weapon_choice(support), "the Support Squad has a choice of weapon")
    _check_eq(main.shooting.check_order(support, line), ShootingRules.OrderResult.OK, "the target may be shot")
    # Make sure Player 1 is the one to act.
    while main.activation.get_active_player() != P1 and main.turn_manager.current_phase == Phase.SHOOTING:
        var other: SquadState = main.battle.get_squads().filter(func(s): return main.activation.can_activate(s) == ActivationController.Result.OK)[0]
        main.activation.activate(other)
        main.activation.end_activation()
    main.shooting.dice = DiceRoller.new(3)
    var resolved := []
    main.shooting.shot_resolved.connect(func(r): resolved.append(r))
    main.selection.select(support)
    var panel: ActivationPanel = main.hud.activation_panel
    _check(panel.weapon_button.visible and panel.weapon_button.text.begins_with("Choose weapon"), "the Weapon button is offered before activation")
    _check_eq(main.shooting_input.target_clicked(line), ShootingInteraction.Outcome.WEAPON_CHOICE_REQUIRED,
        "a target click does not silently pick a weapon")
    _check(main.activation.active_squad == null, "nor activate the squad")
    _check(_notice(main).begins_with("Choose Support Squad's weapon first"), "it asks for the choice")
    panel.weapon_button.pressed.emit()
    var chosen: WeaponProfile = main.shooting.get_selected_weapon(support)
    _check(main.shooting.has_chosen_weapon(support), "chosen with the existing button")
    var outcome: ShootingInteraction.Outcome = main.shooting_input.target_clicked(line)
    _check(outcome == ShootingInteraction.Outcome.FIRED or outcome == ShootingInteraction.Outcome.CONFIRM_REQUIRED, "then the click proceeds")
    if outcome == ShootingInteraction.Outcome.CONFIRM_REQUIRED:
        main.shooting_input.target_clicked(line)
    _drain_main_allocation(main)
    _check_eq(resolved.size(), 1, "it fired")
    _check(resolved.size() == 1 and resolved[0].model_results.any(func(m): return m.weapon == chosen),
        "with the chosen weapon (%s)" % chosen.weapon_name)
    _check(chosen != main.shooting.weapon_options(support)[0], "which is not the default the click would have used")
    main.queue_free()
    await process_frame


## Shooting phase of a small battle with automatic passes on.
func _auto_pass_fixture(squads: Array) -> Dictionary:
    var f := _battle_fixture(squads)
    f.shooting.auto_pass = true
    f["log"] = {"acts": [], "passed": []}
    f.tm.activation_started.connect(func(player, phase): if phase == Phase.SHOOTING: f.log.acts.append(player))
    f.shooting.squad_auto_passed.connect(func(s): f.log.passed.append(s.squad_id))
    _complete_phase(f.activation, f.battle, f.tm)
    return f


func test_auto_pass_preserves_alternation() -> void:
    var gun := _make_weapon(30.0, 1)
    # Player 1: a (can shoot), b (no weapon). Player 2: x (can shoot), y (no weapon).
    var a := _make_shooter(&"p1_a", P1, Vector2(10.0, 10.0), [["A", gun, Vector2.ZERO]])
    var b := _make_shooter(&"p1_b", P1, Vector2(10.0, 20.0), [["B", null, Vector2.ZERO]])
    var x := _make_shooter(&"p2_x", P2, Vector2(30.0, 10.0), [["X", gun, Vector2.ZERO]])
    var y := _make_shooter(&"p2_y", P2, Vector2(30.0, 20.0), [["Y", null, Vector2.ZERO]])
    var f := _auto_pass_fixture([a, b, x, y])
    _check_eq(f.tm.current_phase, Phase.SHOOTING, "Shooting")
    _check([a, x].all(f.shooting.has_useful_target) and not [b, y].any(f.shooting.has_useful_target),
        "a and x have useful targets; b and y have none")
    _check(f.log.passed.is_empty(), "Player 1 still has a useful squad: nothing passes, the player chooses")
    _check_eq(f.activation.get_active_player(), P1, "Player 1 to act")
    # Player 1 holds a (voluntary pass, the End activation path).
    f.activation.activate(a)
    _check(f.activation.is_active_squad(a), "a squad with a target is never passed automatically")
    f.activation.end_activation()
    _check(f.log.passed.is_empty() and f.activation.get_active_player() == P2, "Player 2, with x useful, chooses")
    f.activation.activate(x)
    f.activation.end_activation()
    _check_eq(f.log.passed, [&"p1_b", &"p2_y"], "then b and y pass by themselves, in turn")
    _check_eq(f.log.acts, [P1, P2, P1, P2], "the players still alternate, one activation each time")
    _check_eq([f.tm.current_phase, f.tm.turn_number], [Phase.MOVEMENT, 2],
        "every activation spent, so Shooting ends (and, with nothing else to do here, the round)")
    _free_battle_fixture(f)


func test_auto_pass_skips_a_player_with_nothing_useful() -> void:
    var gun := _make_weapon(30.0, 1)
    # Player 1 has nothing to shoot with; Player 2 has two useful squads.
    var b := _make_shooter(&"p1_b", P1, Vector2(10.0, 20.0), [["B", null, Vector2.ZERO]])
    var c := _make_shooter(&"p1_c", P1, Vector2(10.0, 5.0), [["C", null, Vector2.ZERO]])
    var x := _make_shooter(&"p2_x", P2, Vector2(30.0, 10.0), [["X", gun, Vector2.ZERO]])
    var z := _make_shooter(&"p2_z", P2, Vector2(30.0, 25.0), [["Z", gun, Vector2.ZERO]])
    var f := _auto_pass_fixture([b, c, x, z])
    _check_eq(f.log.passed, [&"p1_b"], "Player 1's first squad passes at once, in battle order")
    _check_eq(f.activation.get_active_player(), P2, "Player 2 then chooses")
    f.activation.activate(x)
    f.activation.end_activation()
    _check_eq(f.log.passed, [&"p1_b", &"p1_c"], "Player 1's next turn passes too")
    _check_eq(f.activation.get_active_player(), P2, "back to Player 2")
    _check_eq(f.log.acts, [P1, P2, P1], "alternating")
    _free_battle_fixture(f)


func test_auto_pass_waits_for_a_pending_allocation() -> void:
    var gun := _make_weapon(30.0, 2)
    var a := _make_shooter(&"p1_a", P1, Vector2(10.0, 10.0), [["A", gun, Vector2.ZERO]])
    var x := _make_shooter(&"p2_x", P2, Vector2(30.0, 10.0), [["X", null, Vector2.ZERO], ["X2", null, Vector2(0.0, 1.0)]])
    var f := _auto_pass_fixture([a, x])
    f.shooting.dice = ScriptedDice.new([6, 6, 6, 6])  # two hits, two wounds, no save
    _check_eq(f.shooting.order_shot(a, x), ShootingRules.OrderResult.NOT_ACTIVATED, "orders still need an activation")
    f.activation.activate(a)
    f.shooting.order_shot(a, x)
    _check(f.shooting.is_allocation_pending() and f.activation.locked, "locked while Player 2 allocates")
    _check(f.log.passed.is_empty(), "no automatic pass meanwhile")
    f.shooting.allocate_wound(0)
    _check(not f.activation.locked, "unlocked once allocated")
    _check_eq(f.log.passed, [], "x was destroyed, so nothing is left to pass")
    _check_eq([f.tm.current_phase, f.tm.turn_number], [Phase.MOVEMENT, 2], "the phase ends")
    _free_battle_fixture(f)


func test_pending_shot_ring_is_distinct() -> void:
    _check(MovementOverlay.PENDING_SHOT_COLOR != SquadToken.SELECTION_COLOR, "not the selection colour")
    _check(MovementOverlay.PENDING_SHOT_COLOR != MovementOverlay.SHOOT_OUT_OF_RANGE_COLOR, "not the faint out-of-range ring")
    _check(MovementOverlay.PENDING_SHOT_MARGIN > 4.0 + 2.0, "drawn outside the ordinary target ring")


func test_pending_shot_dropped_when_the_firing_squad_becomes_unavailable() -> void:
    var main: Node = await _shooting_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var input: ShootingInteraction = main.shooting_input
    var resolved := []
    main.shooting.shot_resolved.connect(func(r): resolved.append(r))
    var started := []
    main.turn_manager.activation_started.connect(func(player, _phase): started.append(player))
    _shift_squad(raider, Vector2(45.0, 16.0))
    main.selection.select(line)
    _check_eq(input.target_clicked(raider), ShootingInteraction.Outcome.CONFIRM_REQUIRED, "pending")
    # The Line Squad loses its waiting activation (as when it becomes
    # restricted mid-phase): an activation-state change.
    _check(main.activation.withdraw(line), "withdrawn")
    _check(not input.has_pending() and main.movement_overlay.get_pending_shot() == null, "the pending shot is dropped")
    # That was Player 1's only Shooting activation, so the turn passed to
    # Player 2: the authoritative reason is now the wrong player.
    _check_eq(main.activation.get_active_player(), P2, "Player 2 to act")
    _check_eq(_notice(main), "Line Squad is not the active player's squad", "and the player is told why")
    _check(started.is_empty() and resolved.is_empty() and not main.activation.has_activated(line),
        "no activation was started or spent, and nothing fired")
    _check_eq(input.target_clicked(raider), ShootingInteraction.Outcome.REFUSED, "a fresh click is refused too")
    _check_eq(input.last_activation_refusal, ActivationController.Result.WRONG_PLAYER, "for the same reason")
    _check(started.is_empty() and resolved.is_empty(), "still nothing spent")
    main.queue_free()
    await process_frame


func test_pending_shot_dropped_when_another_squad_activates() -> void:
    var main: Node = await _fixed_main()
    _deploy_all(main)
    _complete_phase(main.activation, main.battle, main.turn_manager)
    _check_eq(main.turn_manager.current_phase, Phase.SHOOTING, "Shooting")
    var p: int = main.activation.get_active_player()
    var line: SquadState = main.battle.get_squad(&"p%d_line_squad" % p)
    var assault: SquadState = main.battle.get_squad(&"p%d_assault_squad" % p)
    var enemy: SquadState = main.battle.get_squad(&"p%d_line_squad" % (3 - p))
    var input: ShootingInteraction = main.shooting_input
    main.selection.select(line)
    _check_eq(input.target_clicked(enemy), ShootingInteraction.Outcome.CONFIRM_REQUIRED, "pending (out of range)")
    _check_eq(main.activation.activate(assault), ActivationController.Result.OK, "another squad of the player activates")
    _check(not input.has_pending(), "the pending shot is dropped")
    _check_eq(_notice(main), "Another squad is activated: end its activation first", "with the reason")
    _check(not main.activation.has_activated(line) and not main.activation.is_active_squad(line), "the Line Squad spent nothing")
    main.queue_free()
    await process_frame


func test_confirmation_refused_with_feedback_when_the_squad_cannot_act() -> void:
    var main: Node = await _shooting_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var input: ShootingInteraction = main.shooting_input
    var started := []
    main.turn_manager.activation_started.connect(func(player, _phase): started.append(player))
    _shift_squad(raider, Vector2(45.0, 16.0))
    main.selection.select(line)
    _check_eq(input.target_clicked(raider), ShootingInteraction.Outcome.CONFIRM_REQUIRED, "pending")
    # An enemy model comes into base contact with the Line Squad without any
    # activation-state notification: the pending shot survives to the confirm.
    var anchor: ModelState = line.get_living_models()[0]
    main.battle.add_squad(_squad_at(&"p2_guard", P2, [anchor.position + Vector2(-1.0, 0.0)]))
    _check(input.has_pending(), "still pending")
    _check_eq(input.target_clicked(raider), ShootingInteraction.Outcome.REFUSED, "the confirmation re-checks and refuses")
    _check_eq(input.last_activation_refusal, ActivationController.Result.ENGAGED, "the squad is now engaged")
    _check_eq(_notice(main), "Line Squad is engaged: it fights in Assault", "and the player is told why")
    _check(not input.has_pending() and started.is_empty() and not main.activation.has_activated(line),
        "the pending shot is gone and nothing was spent")
    main.queue_free()
    await process_frame


# --- Refinement 4.6: implicit charge activation and charge preview ---

## Legacy main scene in the Charge phase, Player 1 to act, the Raiders moved
## within charge reach. The charge die is scripted with `charge_rolls`.
func _charge_main(charge_rolls: Array[int]) -> Node:
    var main: Node = await _load_main()
    main.battle.get_squad(&"p2_raider_squad").board_position = Vector2(21.0, 16.0)
    main.charge.dice = ScriptedDice.new(charge_rolls)
    main.engagement.dice = DiceRoller.new(11)
    main.morale.dice = DiceRoller.new(12)
    main.shooting.dice = ScriptedDice.new([])
    for i in 2:
        _complete_phase(main.activation, main.battle, main.turn_manager)
    return main


## Everything a preview must leave alone.
func _charge_state(main: Node) -> Array:
    var snapshot := []
    for squad in main.battle.get_squads():
        for model in squad.get_models():
            snapshot.append([squad.squad_id, model.model_id, model.position, model.movement_used, model.removed])
        snapshot.append([squad.squad_id, main.engagements.is_committed(squad.squad_id),
            main.activation.has_activated(squad), main.activation.is_active_squad(squad), squad.morale_status])
    snapshot.append([main.turn_manager.state, main.turn_manager.active_player,
        main.turn_manager.get_remaining_activations(P1), main.turn_manager.get_remaining_activations(P2)])
    return snapshot


func test_charge_target_click_previews_without_rolling_or_changing_state() -> void:
    var main: Node = await _charge_main([6])
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    _check_eq(main.turn_manager.current_phase, Phase.CHARGE, "Charge, Player 1 to act")
    var started := []
    main.turn_manager.activation_started.connect(func(player, _phase): started.append(player))
    _click(_token_pos(main, &"p1_line_squad"))
    _check(main.selection.selected_squad == line and main.activation.active_squad == null, "selected, not activated")
    _check(main.movement_overlay.is_showing_charge_reach(), "the reach circles show for the selected squad")
    var before := _charge_state(main)
    _right_click(_token_pos(main, &"p2_raider_squad"))
    var plan: ChargePlan = main.charge_input.get_pending_plan()
    _check(plan != null and main.charge_input.get_pending_target() == raider, "a pending charge preview")
    _check_eq(main.movement_overlay.get_charge_preview(), plan, "shown on the battlefield")
    _check(not main.movement_overlay.is_showing_charge_reach(), "in place of the reach circles")
    _check_eq(main.charge.dice.rolls, [6] as Array[int], "no die rolled")
    _check(started.is_empty(), "no activation started")
    _check_eq(_charge_state(main), before, "no position, commitment, activation or morale state changed")
    var text: String = _notice(main)
    _check(text.begins_with("Preview: charge on Raider Squad, reach at most 12.0 (M 6.0 + 6); the D6 decides"),
        "identified as a maximum-reach preview: %s" % text)
    _check(text.contains("Right-click it again to charge"), "with how to confirm")
    # Clicking the preview again repeatedly from scratch never rolls either.
    for i in 3:
        main.charge_input.cancel()
        main.charge_input.target_clicked(raider)
    _check_eq(main.charge.dice.rolls, [6] as Array[int], "still no die rolled")
    _check_eq(_charge_state(main), before, "still nothing changed")
    main.queue_free()
    await process_frame


func test_charge_preview_is_the_authoritative_plan_at_maximum_distance() -> void:
    var main: Node = await _charge_main([6])
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    main.selection.select(line)
    main.charge_input.target_clicked(raider)
    var plan: ChargePlan = main.charge_input.get_pending_plan()
    _check_eq(plan.distance, ChargeRules.max_charge_distance(line), "planned for M + 6")
    _check_eq(plan.distance, line.data.profile.movement + 6.0, "= %.1f" % (line.data.profile.movement + 6.0))
    var mover := SquadMover.plan_charge(line, raider, plan.distance, main.battle.get_squads(), main.terrain, main.game_board.board_size)
    for model in line.get_living_models():
        _check(plan.positions[model.model_id] == mover.position_of(model), "%s: SquadMover's own charge position" % model.get_model_name())
        _check_eq(plan.assignments[model.model_id], ChargeRules.nearest_target_model(model, raider).model_id,
            "%s pursues its nearest Raider" % model.get_model_name())
        var path: PackedVector2Array = plan.paths[model.model_id]
        _check(path[0] == model.position and path[path.size() - 1] == plan.positions[model.model_id], "path from start to end")
        var travelled := 0.0
        for i in range(1, path.size()):
            travelled += path[i - 1].distance_to(path[i])
        _check(travelled <= plan.distance + 0.01, "path within the maximum distance (%.2f)" % travelled)
        _check(ModelPlacement.base_on_board(plan.positions[model.model_id], model.get_base_radius(), main.game_board.board_size),
            "projected base on the board")
    for model in line.get_living_models():
        for squad in main.battle.get_squads():
            for other in squad.get_living_models():
                if other != model and squad != line:
                    _check(not ModelPlacement.bases_overlap(plan.positions[model.model_id], model.get_base_radius(),
                        other.position, other.get_base_radius()), "no projected overlap")
    var contacting := 0
    for model in line.get_living_models():
        for enemy in raider.get_living_models():
            if ModelPlacement.in_base_contact(plan.positions[model.model_id], model.get_base_radius(), enemy.position, enemy.get_base_radius()):
                contacting += 1
                break
    _check_eq(plan.models_in_contact(), contacting, "models reaching contact counted from the projected positions")
    _check(plan.succeeds(), "at maximum reach the charge would make contact")
    main.queue_free()
    await process_frame


func test_charge_preview_keeps_off_other_enemies() -> void:
    var main: Node = await _charge_main([6])
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    # A second enemy squad stands across the Line Squad's way.
    var guard := _squad_at(&"p2_guard", P2, [Vector2(16.0, 16.0)])
    main.battle.add_squad(guard)
    main.selection.select(line)
    _check_eq(main.charge_input.target_clicked(raider), ChargeInteraction.Outcome.PREVIEW, "preview")
    var plan: ChargePlan = main.charge_input.get_pending_plan()
    for model in line.get_living_models():
        _check(not ModelPlacement.in_base_contact(plan.positions[model.model_id], model.get_base_radius(),
            guard.get_leader().position, guard.get_leader().get_base_radius()),
            "%s never projected into contact with a non-target enemy" % model.get_model_name())
    main.queue_free()
    await process_frame


func test_charge_confirmation_rolls_once_and_uses_the_rolled_distance() -> void:
    var main: Node = await _charge_main([1])
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    raider.board_position = Vector2(23.0, 16.0)  # within M + 6, beyond M + 1
    _check(ChargeRules.closest_edge_distance(line, raider) > 7.0 + 0.5, "a 1 cannot reach")
    var ended := []
    main.turn_manager.activation_ended.connect(func(player, phase): ended.append([player, phase]))
    main.selection.select(line)
    main.charge_input.target_clicked(raider)
    var preview: ChargePlan = main.charge_input.get_pending_plan()
    var expected := ChargePlan.compute(line, raider, ChargeRules.charge_distance(line, 1), main.battle.get_squads(),
        main.terrain, main.game_board.board_size)
    _check_eq(main.charge_input.target_clicked(raider), ChargeInteraction.Outcome.CHARGED, "the second click confirms")
    var result: ChargeResult = main.charge.last_result
    _check_eq([result.roll, result.distance], [1, 7.0], "one D6, rolled on confirmation: M 6 + 1")
    _check(main.charge.dice.rolls.is_empty(), "exactly one die (the script holds one; a second would fail the test)")
    var moved_as_rolled := true
    var differs_from_preview := false
    for model in line.get_living_models():
        moved_as_rolled = moved_as_rolled and model.position == expected.positions[model.model_id]
        differs_from_preview = differs_from_preview or model.position != preview.positions[model.model_id]
    _check(moved_as_rolled, "models moved as far as the roll allows")
    _check(differs_from_preview, "not to the preview's maximum-reach positions")
    _check(not result.succeeded and not main.engagements.is_committed(&"p1_line_squad"), "1 falls short: no contact, no commitment")
    _check_eq(ended.slice(0, 1), [[P1, Phase.CHARGE]], "the activation is spent")
    _check(main.charge_input.get_pending_plan() == null and main.movement_overlay.get_charge_preview() == null, "preview gone")
    main.queue_free()
    await process_frame


func test_charge_confirmation_success_commits_as_before() -> void:
    var main: Node = await _charge_main([6])
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var started := []
    main.engagement.engagement_started.connect(func(_e, squads): started.append(squads.map(func(s): return s.squad_id)))
    main.selection.select(line)
    main.hud.activation_panel.action_button.pressed.emit()
    _check(main.activation.is_active_squad(line), "an already active squad previews too")
    _right_click(_token_pos(main, &"p2_raider_squad"))
    var preview: ChargePlan = main.charge_input.get_pending_plan()
    _check(preview != null and main.charge.last_result == null, "a preview, nothing rolled")
    _right_click(_token_pos(main, &"p2_raider_squad"))
    var result: ChargeResult = main.charge.last_result
    _check(result != null and result.roll == 6 and result.succeeded, "a 6: the charge makes contact")
    _check_eq(result.models_in_contact, preview.models_in_contact(), "a 6 is the maximum: as many in contact as previewed")
    for model in line.get_living_models():
        _check(result.paths[model.model_id][1] == preview.positions[model.model_id], "a 6 reaches the previewed positions")
    _check_eq(started, [[&"p1_line_squad", &"p2_raider_squad"]], "commitment and the Assault follow as before")
    main.queue_free()
    await process_frame


func test_charge_preview_cancelled_without_rolling_or_spending() -> void:
    var main: Node = await _charge_main([6])
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var input: ChargeInteraction = main.charge_input
    var board: GameBoard = main.game_board
    var started := []
    main.turn_manager.activation_started.connect(func(player, _phase): started.append(player))
    var before := _charge_state(main)
    main.selection.select(line)
    input.target_clicked(raider)
    _right_click(board.get_global_transform_with_canvas() * board.units_to_pixels(Vector2(30.0, 4.0)))
    _check(not input.has_pending() and main.movement_overlay.get_charge_preview() == null, "a right-click on ground cancels")
    _check_eq(_notice(main), "Charge cancelled", "and says so")
    input.target_clicked(raider)
    _check_eq(input.target_clicked(line), ChargeInteraction.Outcome.CANCELLED, "a click on another squad cancels")
    input.target_clicked(raider)
    main.selection.select(raider)
    _check(not input.has_pending(), "a selection change cancels")
    main.selection.select(line)
    input.target_clicked(raider)
    main.turn_manager.phase_changed.emit(Phase.ASSAULT, main.turn_manager.turn_number)
    _check(not input.has_pending(), "a phase change cancels")
    _check_eq(main.charge.dice.rolls, [6] as Array[int], "nothing rolled")
    _check(started.is_empty() and _charge_state(main) == before, "nothing activated, spent or moved")
    main.queue_free()
    await process_frame


func test_charge_preview_dropped_or_refused_when_no_longer_valid() -> void:
    var main: Node = await _charge_main([6])
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var input: ChargeInteraction = main.charge_input
    var started := []
    main.turn_manager.activation_started.connect(func(player, _phase): started.append(player))
    main.selection.select(line)
    # The target moves out of reach (no notification): refused on confirmation.
    input.target_clicked(raider)
    raider.board_position = Vector2(40.0, 16.0)
    _check_eq(input.target_clicked(raider), ChargeInteraction.Outcome.REFUSED, "confirmation re-checks the target")
    _check_eq(_notice(main), "Raider Squad is beyond the maximum charge distance", "the reason is shown")
    _check(not input.has_pending(), "and the preview cleared")
    raider.board_position = Vector2(21.0, 16.0)
    # The charger comes into base contact with an enemy (no notification).
    input.target_clicked(raider)
    var guard := _squad_at(&"p2_guard", P2, [line.get_living_models()[0].position + Vector2(-1.0, 0.0)])
    main.battle.add_squad(guard)
    _check_eq(input.target_clicked(raider), ChargeInteraction.Outcome.REFUSED, "an engaged charger is refused on confirmation")
    _check_eq(_notice(main), "Line Squad is engaged: it fights in Assault", "with the reason")
    main.battle.remove_squad(&"p2_guard")
    # The charger loses its activation while the preview is pending.
    input.target_clicked(raider)
    _check(input.has_pending(), "pending")
    main.activation.withdraw(line)
    _check(not input.has_pending(), "dropped when the charger becomes unavailable")
    _check(_notice(main).ends_with("is not the active player's squad"), "with the reason")
    _check_eq(main.charge.dice.rolls, [6] as Array[int], "no die rolled in any of these")
    _check(started.is_empty(), "no activation started")
    main.queue_free()
    await process_frame


func test_charge_preview_cleared_when_the_target_is_removed() -> void:
    var main: Node = await _charge_main([6])
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    main.selection.select(line)
    main.charge_input.target_clicked(raider)
    raider.remove_all_models()
    main.battle.remove_squad(&"p2_raider_squad")
    _check(not main.charge_input.has_pending() and main.movement_overlay.get_charge_preview() == null, "cleared")
    main.queue_free()
    await process_frame


func test_invalid_charge_clicks_are_refused_with_feedback() -> void:
    var main: Node = await _charge_main([6])
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var input: ChargeInteraction = main.charge_input
    var started := []
    main.turn_manager.activation_started.connect(func(player, _phase): started.append(player))
    main.selection.select(raider)
    _check_eq(input.target_clicked(line), ChargeInteraction.Outcome.REFUSED, "the other player's squad never charges")
    _check_eq(_notice(main), "Raider Squad is not the active player's squad", "reason shown")
    main.selection.select(line)
    _check_eq(input.target_clicked(line), ChargeInteraction.Outcome.REFUSED, "own squad")
    _check_eq(_notice(main), "Cannot charge your own squad", "the usual message")
    raider.board_position = Vector2(40.0, 16.0)
    _check_eq(input.target_clicked(raider), ChargeInteraction.Outcome.REFUSED, "beyond M + 6")
    _check_eq(_notice(main), "Raider Squad is beyond the maximum charge distance", "the usual message")
    line.morale_status = SquadState.MoraleStatus.SHAKEN
    raider.board_position = Vector2(21.0, 16.0)
    _check_eq(input.target_clicked(raider), ChargeInteraction.Outcome.REFUSED, "a Shaken squad cannot charge")
    _check(not input.has_pending() and started.is_empty() and main.charge.dice.rolls == ([6] as Array[int]),
        "no preview, activation or roll for any of these")
    main.queue_free()
    await process_frame


func test_charge_hint_for_a_selected_available_squad() -> void:
    var main: Node = await _charge_main([6])
    main.selection.select(main.battle.get_squad(&"p1_line_squad"))
    _check_eq(_prompt(main),
        "Right-click an enemy squad to preview a charge; a second right-click charges.", "the Charge hint")
    main.queue_free()
    await process_frame


# --- Refinement 4.7: drag-based movement ---

## Screen position of board point `p` (headless: canvas transform is identity).
func _screen_of(main: Node, p: Vector2) -> Vector2:
    return main.game_board.get_global_transform_with_canvas() * main.game_board.units_to_pixels(p)


## A real left-button drag: press at `from`, `steps` motions to `to`, release
## there (unless `release` is false). `double` marks the press as a double-click.
func _drag(from: Vector2, to: Vector2, release := true, double := false, steps := 4) -> void:
    var press := InputEventMouseButton.new()
    press.button_index = MOUSE_BUTTON_LEFT
    press.position = from
    press.global_position = from
    press.pressed = true
    press.double_click = double
    root.push_input(press, true)
    for i in range(1, steps + 1):
        var motion := InputEventMouseMotion.new()
        motion.position = from.lerp(to, float(i) / steps)
        motion.global_position = motion.position
        motion.button_mask = MOUSE_BUTTON_MASK_LEFT
        root.push_input(motion, true)
    if release:
        var up := InputEventMouseButton.new()
        up.button_index = MOUSE_BUTTON_LEFT
        up.position = to
        up.global_position = to
        up.pressed = false
        root.push_input(up, true)


## The movement state a preview must leave alone.
func _move_state(main: Node) -> Array:
    var snapshot := []
    for squad in main.battle.get_squads():
        for model in squad.get_models():
            snapshot.append([model.model_id, model.position, model.movement_used])
        snapshot.append([squad.squad_id, squad.movement_complete, squad.movement_allowance, squad.board_position,
            main.activation.has_activated(squad), main.activation.is_active_squad(squad)])
    snapshot.append([main.turn_manager.state, main.turn_manager.active_player,
        main.turn_manager.get_remaining_activations(P1), main.turn_manager.get_remaining_activations(P2)])
    return snapshot


func test_drag_preview_changes_nothing_and_matches_the_order() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    main.selection.select(line)
    var before := _move_state(main)
    var press := line.get_leader().position
    main.move_drag.drag_started(line, press)
    main.move_drag.drag_moved(line, press + Vector2(3.0, 2.0))
    var preview: MovementController.MovePreview = main.move_drag.get_preview()
    _check(preview != null and preview.result == MovementRules.Result.OK, "a valid preview")
    _check_eq(main.movement_overlay.get_move_preview(), preview, "drawn on the battlefield")
    _check(main.movement_overlay.is_move_preview_valid(), "as a move releasing would order")
    _check_eq(_move_state(main), before, "previewing changed no position, movement, activation or turn state")
    for model in line.get_living_models():
        var path: PackedVector2Array = preview.paths[model.model_id]
        _check(path[0] == model.position and path[path.size() - 1] == preview.plan.position_of(model),
            "%s: path from its base to its projected base" % model.get_model_name())
    var same := SquadMover.plan_move(line, preview.destination, main.battle.get_squads(), main.terrain, main.game_board.board_size)
    _check(main.move_drag._same_plan(same, preview.plan), "the preview is SquadMover's own plan")
    var expected := {}
    for model_id in preview.plan.moves:
        expected[model_id] = preview.plan.moves[model_id]
    _check_eq(main.move_drag.drag_released(line, press + Vector2(3.0, 2.0)), MovementDragInteraction.Outcome.MOVED, "released: moved")
    for model in line.get_living_models():
        _check(model.position == expected[model.model_id][0], "%s ends where previewed" % model.get_model_name())
        _check(is_equal_approx(model.movement_used, expected[model.model_id][1]), "%s pays what was previewed" % model.get_model_name())
    _check(main.move_drag.get_preview() == null and main.movement_overlay.get_move_preview() == null, "preview cleared on release")
    main.queue_free()
    await process_frame


func test_drag_implicitly_activates_and_moves_with_real_input() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var started := []
    main.turn_manager.activation_started.connect(func(player, _phase): started.append(player))
    _click(_token_pos(main, &"p1_line_squad"))
    _check(main.selection.selected_squad == line and main.activation.active_squad == null, "selected, not activated")
    var start := line.board_position
    var leader := line.get_leader().position
    _drag(_screen_of(main, leader), _screen_of(main, leader + Vector2(2.0, 0.0)))
    _check(main.activation.is_active_squad(line), "the drag activated the Line Squad")
    _check_eq(started, [P1], "one activation, Player 1's")
    _check(line.board_position.is_equal_approx(start + Vector2(2.0, 0.0)), "moved by the drag: %s" % line.board_position)
    _check(not line.movement_complete and main.activation.is_active_squad(line), "movement left: the activation stays open")
    _check(_latest(main).contains("Line Squad moving"), "the usual move feedback")
    # A second leg while movement remains (pressed where the model is drawn,
    # once its token has finished gliding there).
    var token: SquadToken = main.squad_layer.get_token(&"p1_line_squad")
    for i in 300:
        if not token.is_moving():
            break
        await process_frame
    leader = line.get_leader().position
    _drag(_screen_of(main, leader), _screen_of(main, leader + Vector2(0.0, 2.0)))
    _check(line.board_position.is_equal_approx(start + Vector2(2.0, 2.0)), "a second leg")
    _check(main.activation.is_active_squad(line) and is_equal_approx(line.get_leader().movement_used, 4.0),
        "still active with 2 left")
    _check_eq(started, [P1], "no second activation")
    main.queue_free()
    await process_frame


## Main with the Raider Squad moved so that its models stand at the Line
## Squad's leader plus (6, 0), (4.6, -1.4) and (7.4, -1.4).
func _main_with_raiders_ahead() -> Node:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var at := line.get_leader().position + Vector2(6.0, 0.0)
    raider.place_models({0: at, 1: at + Vector2(-1.4, -1.4), 2: at + Vector2(1.4, -1.4)})
    _check(ModelPlacement.layout_errors(main.battle.get_squads(), main.game_board.board_size, main.terrain).is_empty(),
        "the raiders stand legally")
    return main


func test_drag_ending_near_the_enemy_is_refused_with_its_reason() -> void:
    var main: Node = await _main_with_raiders_ahead()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var started := []
    main.turn_manager.activation_started.connect(func(player, _phase): started.append(player))
    main.selection.select(line)
    var before := _move_state(main)
    var leader := line.get_leader().position
    # The leader ends 1.1 from the nearest raider, but the model behind it
    # (slot (0, -1.75)) would end 0.6 from one.
    main.move_drag.drag_started(line, leader)
    main.move_drag.drag_moved(line, leader + Vector2(3.0, 0.0))
    var preview: MovementController.MovePreview = main.move_drag.get_preview()
    _check_eq(preview.result, MovementRules.Result.TOO_CLOSE_TO_ENEMY, "the preview is refused")
    _check(not preview.too_close.is_empty(), "naming the model that would end too close")
    _check(not main.movement_overlay.is_move_preview_valid(), "and shown as refused")
    _check_eq(_notice(main), "Must end more than 1 from the enemy", "with the reason")
    _check_eq(main.move_drag.drag_released(line, leader + Vector2(3.0, 0.0)), MovementDragInteraction.Outcome.REFUSED, "refused")
    _check_eq(_notice(main), "Must end more than 1 from the enemy", "reported on release")
    _check(started.is_empty() and _move_state(main) == before, "nothing activated or moved")
    # The same through a right-click order.
    main.activation.activate(line)
    main._on_destination_clicked(leader + Vector2(3.0, 0.0))
    _check_eq(_notice(main), "Must end more than 1 from the enemy", "a clicked order says the same")
    _check_eq(line.get_leader().position, leader, "and moves nothing")
    # A shorter drag ends clear and moves.
    main.move_drag.drag_started(line, leader)
    main.move_drag.drag_moved(line, leader + Vector2(1.5, 0.0))
    _check(main.movement_overlay.is_move_preview_valid(), "a move ending clear is shown as valid")
    _check_eq(main.move_drag.drag_released(line, leader + Vector2(1.5, 0.0)), MovementDragInteraction.Outcome.MOVED, "and moves")
    main.queue_free()
    await process_frame


func test_computer_move_options_all_end_clear_of_the_enemy() -> void:
    var main: Node = await _main_with_raiders_ahead()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    main.activation.activate(line)
    var decisions = main.computer.decisions
    decisions.sampler.seed = 3
    var decision = decisions.next_decision()
    var moves: Array = decision.options.filter(func(o): return o.type == "move")
    _check(moves.size() > 5, "moves are offered: %d" % moves.size())
    var refused := 0
    for option in moves:
        if main.movement.preview_move(line, option.to).result != MovementRules.Result.OK:
            refused += 1
    _check_eq(refused, 0, "every one would be accepted (planned in full)")
    # Three quarters of the way to the raiders' leader (one of the points the
    # computer tries) would end 0.5 from it.
    var straight: Vector2 = line.board_position + (main.battle.get_squad(&"p2_raider_squad").board_position - line.board_position) \
        .limit_length(line.get_remaining_movement() * 0.75)
    _check_eq(main.movement.check_move(line, straight), MovementRules.Result.TOO_CLOSE_TO_ENEMY, "that move is refused")
    _check(moves.all(func(o): return o.to != straight), "and is not offered")
    # The computer opponent checks moves in full one at a time, between frames.
    decisions.sampler.seed = 3
    var lazy = decisions.next_decision(false)
    var confirmed := []
    for option in lazy.options:
        if decisions.confirm(lazy, option):
            confirmed.append(option)
    _check(lazy.options.any(func(o): return o.type == "move"), "unconfirmed moves are offered")
    _check_eq(confirmed, decision.options, "those it confirms are exactly the moves checked in full")
    var leader := line.get_leader().position
    var follower_near := {"type": "move", "to": leader + Vector2(3.0, 0.0), "unconfirmed": true}
    _check_eq(main.movement.check_move(line, leader + Vector2(3.0, 0.0)), MovementRules.Result.TOO_CLOSE_TO_ENEMY,
        "a move whose follower would end near the raiders")
    _check(not decisions.confirm(lazy, follower_near), "is not confirmed")
    var clear := {"type": "move", "to": leader + Vector2(1.5, 0.0), "unconfirmed": true}
    _check(decisions.confirm(lazy, clear) and not clear.has("unconfirmed"), "a move ending clear is")
    main.queue_free()
    await process_frame


func test_drag_exhausting_movement_ends_the_activation_once() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var ended := []
    main.turn_manager.activation_ended.connect(func(player, phase): ended.append([player, phase]))
    main.selection.select(line)
    var leader := line.get_leader().position
    main.move_drag.drag_started(line, leader)
    _check_eq(main.move_drag.drag_released(line, leader + Vector2(6.0, 0.0)), MovementDragInteraction.Outcome.MOVED, "full move")
    _check(line.movement_complete, "the allowance is spent")
    _check_eq(ended, [[P1, Phase.MOVEMENT]], "the activation ended once, through the normal path")
    _check(main.activation.has_activated(line) and main.activation.active_squad == null, "recorded as activated")
    _check_eq(main.activation.get_active_player(), P2, "Player 2 to act")
    # A further drag of the spent squad is refused and ends nothing more.
    main.move_drag.drag_started(line, line.get_leader().position)
    _check(not main.movement_overlay.is_move_preview_valid(), "previewed as refused")
    _check_eq(main.move_drag.drag_released(line, line.get_leader().position + Vector2(1.0, 0.0)),
        MovementDragInteraction.Outcome.REFUSED, "a spent squad cannot be dragged")
    _check(_notice(main).contains("already acted"), "with the reason: %s" % _notice(main))
    _check_eq(ended.size(), 1, "still ended exactly once")
    main.queue_free()
    await process_frame


func test_invalid_drag_destination_activates_nothing() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var started := []
    main.turn_manager.activation_started.connect(func(player, _phase): started.append(player))
    main.selection.select(line)
    var before := _move_state(main)
    var leader := line.get_leader().position
    main.move_drag.drag_started(line, leader)
    main.move_drag.drag_moved(line, leader + Vector2(10.0, 0.0))
    _check(not main.movement_overlay.is_move_preview_valid(), "an out-of-range destination is shown as refused")
    _check(_notice(main).begins_with("Out of range: 10.0 > 6.0 left"), "with the reason: %s" % _notice(main))
    _check_eq(main.move_drag.drag_released(line, leader + Vector2(10.0, 0.0)), MovementDragInteraction.Outcome.REFUSED, "refused")
    _check(_notice(main).begins_with("Out of range"), "reported on release")
    _check(started.is_empty() and _move_state(main) == before, "nothing activated or moved")
    main.move_drag.drag_started(line, leader)
    _check_eq(main.move_drag.drag_released(line, Vector2(-3.0, 16.0)), MovementDragInteraction.Outcome.REFUSED, "off the board")
    _check_eq(_notice(main), "Destination is off the battlefield", "with the reason")
    _check(started.is_empty(), "still nothing activated")
    main.queue_free()
    await process_frame


func test_drag_refused_for_squads_that_cannot_act() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var started := []
    main.turn_manager.activation_started.connect(func(player, _phase): started.append(player))
    main.selection.select(raider)
    var at := raider.get_leader().position
    main.move_drag.drag_started(raider, at)
    _check_eq(main.move_drag.drag_released(raider, at + Vector2(-2.0, 0.0)), MovementDragInteraction.Outcome.REFUSED,
        "the other player's squad")
    _check_eq(_notice(main), "Raider Squad is not the active player's squad", "reason shown")
    line.morale_status = SquadState.MoraleStatus.BROKEN
    main.selection.select(line)
    at = line.get_leader().position
    main.move_drag.drag_started(line, at)
    _check_eq(main.move_drag.refusal(line), MovementDragInteraction.Refusal.RALLY_FIRST, "a Broken squad must rally first")
    _check_eq(main.move_drag.drag_released(line, at + Vector2(1.0, 0.0)), MovementDragInteraction.Outcome.REFUSED, "refused")
    _check(_notice(main).begins_with("Line Squad is Broken: activate it first"), "with how to proceed")
    _check(started.is_empty(), "no activation, so no rally test was taken")
    main.queue_free()
    await process_frame


func test_click_without_drag_still_selects() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    main.selection.select(line)
    var at := _token_pos(main, &"p1_line_squad")
    _drag(at, at + Vector2(3.0, 0.0))  # under the drag threshold
    _check(main.move_drag.get_dragged() == null and main.movement_overlay.get_move_preview() == null, "no drag")
    _check(main.activation.active_squad == null and line.distance_moved == 0.0, "nothing activated or moved")
    _click(_token_pos(main, &"p2_raider_squad"))
    _check_eq(main.selection.selected_squad, main.battle.get_squad(&"p2_raider_squad"), "clicks select as before")
    main.queue_free()
    await process_frame


func test_dragging_an_unselected_squad_orders_nothing() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    main.selection.select(line)
    var before := _move_state(main)
    var at := _token_pos(main, &"p2_raider_squad")
    _drag(at, at + Vector2(-60.0, 0.0))
    _check_eq(main.selection.selected_squad, raider, "the press selects the Raiders")
    _check(main.move_drag.get_dragged() == null, "but a drag needs the squad selected before the press")
    _check_eq(_move_state(main), before, "neither the Line Squad nor the Raiders were ordered or activated")
    # The same with an unselected squad that could act: pressing it selects it,
    # but the drag that follows must not move or activate it.
    main.selection.select(raider)
    at = _token_pos(main, &"p1_line_squad")
    _drag(at, at + Vector2(40.0, 0.0))
    _check_eq(main.selection.selected_squad, line, "the press selects the Line Squad")
    _check_eq(_move_state(main), before, "but nothing is ordered or activated")
    main.queue_free()
    await process_frame


func test_drag_never_triggers_double_click_activation() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var started := []
    main.turn_manager.activation_started.connect(func(player, _phase): started.append(player))
    _click(_token_pos(main, &"p1_line_squad"))
    var leader := line.get_leader().position
    # A double-click press that turns into a drag to an invalid destination.
    _drag(_screen_of(main, leader), _screen_of(main, leader + Vector2(10.0, 0.0)), true, true)
    _check(started.is_empty(), "the double-click did not activate the squad, and the refused drag did not either")
    _double_click(_token_pos(main, &"p1_line_squad"))
    _check_eq(started, [P1], "a real double-click (no drag) still activates")
    main.queue_free()
    await process_frame


func test_drag_preview_cancelled_and_invalidated() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var started := []
    main.turn_manager.activation_started.connect(func(player, _phase): started.append(player))
    main.selection.select(line)
    var before := _move_state(main)
    var leader := line.get_leader().position
    # Right-click during a real drag cancels it; the release then orders nothing.
    _drag(_screen_of(main, leader), _screen_of(main, leader + Vector2(2.0, 0.0)), false)
    _check(main.movement_overlay.get_move_preview() != null, "previewing")
    _right_click(_screen_of(main, leader + Vector2(2.0, 0.0)))
    _check(main.movement_overlay.get_move_preview() == null and main.move_drag.get_dragged() == null, "right-click cancels")
    _click(_screen_of(main, leader + Vector2(2.0, 0.0)))
    _check(started.is_empty() and _move_state(main) == before, "nothing ordered, not even by the right-click")
    main.selection.select(line)
    main.move_drag.drag_started(line, leader)
    main.selection.select(main.battle.get_squad(&"p2_raider_squad"))
    _check(main.movement_overlay.get_move_preview() == null, "a selection change clears it")
    main.selection.select(line)
    main.move_drag.drag_started(line, leader)
    main.battle.remove_squad(&"p2_raider_squad")
    _check(main.movement_overlay.get_move_preview() != null, "another squad leaving does not")
    main.battle.remove_squad(&"p1_line_squad")
    _check(main.movement_overlay.get_move_preview() == null, "the dragged squad leaving clears it")
    _check(started.is_empty(), "nothing activated throughout")
    main.queue_free()
    await process_frame


func test_drag_preview_cleared_by_a_phase_change() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    main.selection.select(raider)
    main.move_drag.drag_started(raider, raider.get_leader().position)
    _check(main.movement_overlay.get_move_preview() != null, "previewing (refused: not Player 2's turn yet)")
    main.activation.activate(line)
    main.activation.end_activation()
    _check(main.movement_overlay.get_move_preview() != null, "activations alone do not clear it")
    main.activation.activate(raider)
    main.activation.end_activation()
    _check_eq(main.turn_manager.current_phase, Phase.SHOOTING, "the phase changed")
    _check(main.movement_overlay.get_move_preview() == null and main.move_drag.get_dragged() == null, "and cleared it")
    main.queue_free()
    await process_frame


func test_click_movement_and_other_phases_unchanged() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    main.selection.select(line)
    main.activation.activate(line)
    var start := line.board_position
    _right_click(_screen_of(main, start + Vector2(6.0, 0.0)))
    _check(line.board_position.is_equal_approx(start + Vector2(6.0, 0.0)), "a right-click still orders a move")
    _check(line.movement_complete and main.activation.is_active_squad(line),
        "and, as before, a click order does not end the activation by itself")
    main.activation.end_activation()
    _complete_phase(main.activation, main.battle, main.turn_manager)
    _check_eq(main.turn_manager.current_phase, Phase.SHOOTING, "Shooting")
    main.selection.select(line)
    var before := _move_state(main)
    var leader := line.get_leader().position
    _drag(_screen_of(main, leader), _screen_of(main, leader + Vector2(2.0, 0.0)))
    _check(main.move_drag.get_dragged() == null and main.movement_overlay.get_move_preview() == null,
        "no drag preview outside Movement")
    _check_eq(_move_state(main), before, "and no move or activation")
    main.queue_free()
    await process_frame


func test_movement_hint_for_a_selected_available_squad() -> void:
    var main: Node = await _load_main()
    main.selection.select(main.battle.get_squad(&"p1_line_squad"))
    _check_eq(_prompt(main), "Drag one of its models to move it. 6 of 6 movement left.",
        "the Movement hint")
    _check(not main.hud.activation_panel.action_button.disabled, "the Activate button is still offered")
    main.queue_free()
    await process_frame


func test_movement_hint_for_the_active_squad() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var panel: ActivationPanel = main.hud.activation_panel
    main.selection.select(line)
    panel.action_button.pressed.emit()
    _check(main.activation.is_active_squad(line), "activated")
    _check_eq(_prompt(main), "Drag one of its models to move it. 6 of 6 movement left.", "drag first")
    _check_eq(panel.action_button.text, "End activation", "End activation unchanged")
    # After a drag leg the activation stays open and the hint is unchanged.
    main.move_drag.drag_started(line, line.get_leader().position)
    main.move_drag.drag_released(line, line.get_leader().position + Vector2(2.0, 0.0))
    _check(main.activation.is_active_squad(line), "still active with movement left")
    _check_eq(_prompt(main), "Drag one of its models to move it. 4 of 6 movement left.", "still the drag hint")
    main.queue_free()
    await process_frame


# --- Refinement 4.8: Assault declaration feedback ---

## Legacy main scene in the Assault phase with one engagement in which every
## squad must declare: p1_a and p1_b each in contact with both p2_x and p2_y.
## The Line Squad (friendly) and the Raiders (enemy) stand apart, unengaged.
func _declaration_main() -> Node:
    var main: Node = await _load_main()
    var h := sqrt(0.75) + 0.00003
    for squad in [_squad_at(&"p1_a", P1, [Vector2(24.0, 6.0)]), _squad_at(&"p1_b", P1, [Vector2(24.0, 7.0)]),
            _squad_at(&"p2_x", P2, [Vector2(24.0 + h, 6.5)]), _squad_at(&"p2_y", P2, [Vector2(24.0 - h, 6.5)])]:
        main.battle.add_squad(squad)
    main.engagement.dice = DiceRoller.new(21)
    main.morale.dice = DiceRoller.new(22)
    main.shooting.dice = DiceRoller.new(23)
    var guard := 0
    while main.engagement.get_declaring_squad() == null and guard < 12:
        guard += 1
        _complete_phase(main.activation, main.battle, main.turn_manager)
    return main


func _sorted_ids(squads: Array) -> Array:
    var ids := squads.map(func(s): return String(s.squad_id))  # StringNames do not sort by text
    ids.sort()
    return ids


func test_assault_declaration_shows_declarer_and_exactly_its_options() -> void:
    var main: Node = await _declaration_main()
    var overlay: MovementOverlay = main.movement_overlay
    _check_eq(main.turn_manager.current_phase, Phase.ASSAULT, "Assault, a declaration pending")
    var declarer: SquadState = main.engagement.get_declaring_squad()
    _check(declarer != null, "someone must declare")
    _check_eq(overlay.get_declaring_squad(), declarer, "the declaring squad is shown")
    _check_eq(_sorted_ids(overlay.get_declaration_targets()), _sorted_ids(main.engagement.get_target_options(declarer)),
        "exactly the controller's target options are ringed")
    _check_eq(overlay.get_declaration_targets().size(), 2, "both enemies of its engagement")
    for id in [&"p1_line_squad", &"p2_raider_squad"]:
        _check(main.battle.get_squad(id) not in overlay.get_declaration_targets(), "%s (outside the engagement) is not" % id)
    for squad in overlay.get_declaration_targets():
        _check(squad.get_player() != declarer.get_player(), "no friendly squad is ringed")
    _check(main.selection.selected_squad != declarer, "the declarer is not made the selected squad")
    var colours := [MovementOverlay.DECLARER_COLOR, MovementOverlay.DECLARE_TARGET_COLOR, SquadToken.SELECTION_COLOR,
        SquadToken.ACTIVE_COLOR, SquadToken.ENGAGED_COLOR, SquadToken.SHAKEN_COLOR, SquadToken.BROKEN_COLOR]
    for i in 2:
        for j in range(i + 1, colours.size()):
            _check(colours[i] != colours[j], "declaration colour %d differs from marker %d" % [i, j])
    _check(MovementOverlay.DECLARATION_MARGIN > SquadToken.LEADER_RING_MARGIN, "drawn outside the token's own rings")
    main.queue_free()
    await process_frame


func test_assault_declaration_highlights_follow_each_declaration_then_clear() -> void:
    var main: Node = await _declaration_main()
    var overlay: MovementOverlay = main.movement_overlay
    # What the battlefield shows at the moment the strikes are rolled.
    var at_strikes := []
    main.engagement.strikes_rolled.connect(func(_e, _results):
        at_strikes.append([overlay.get_declaring_squad(), overlay.get_declaration_targets().size()]))
    var shown := []
    var guard := 0
    while main.engagement.get_declaring_squad() != null and guard < 8:
        guard += 1
        var declarer: SquadState = main.engagement.get_declaring_squad()
        _check_eq(overlay.get_declaring_squad(), declarer, "the current declarer is shown (%s)" % declarer.squad_id)
        _check_eq(_sorted_ids(overlay.get_declaration_targets()), _sorted_ids(main.engagement.get_target_options(declarer)),
            "with its own options")
        shown.append(declarer.squad_id)
        var target: SquadState = main.engagement.get_target_options(declarer)[0]
        main._on_squad_right_clicked(target, target.board_position)
    _check_eq(shown.size(), 4, "four declarations, each shown in turn: %s" % [shown])
    _check_eq(_sorted_ids(shown.map(func(id): return main.battle.get_squad(id))), ["p1_a", "p1_b", "p2_x", "p2_y"],
        "every squad of the engagement declared")
    _check(not at_strikes.is_empty() and at_strikes[0] == [null, 0],
        "already cleared when the strikes are rolled: %s" % [at_strikes])
    _check(overlay.get_declaring_squad() == null and overlay.get_declaration_targets().is_empty(),
        "and still clear afterwards")
    var guard2 := 0
    while main.turn_manager.current_phase == Phase.ASSAULT and guard2 < 20:
        guard2 += 1
        if main.casualties.is_pending():
            main.casualties.allocate_wound(main.casualties.get_eligible_model_sorted_ids()[0])
        else:
            break
    _check(overlay.get_declaring_squad() == null, "still clear after the Assault")
    main.queue_free()
    await process_frame


func test_invalid_assault_target_click_keeps_the_declaration() -> void:
    var main: Node = await _declaration_main()
    var declarer: SquadState = main.engagement.get_declaring_squad()
    var options: Array[SquadState] = main.engagement.get_target_options(declarer)
    var names := "Player %d's %s" % [options[0].get_player(), " or ".join(options.map(func(s): return s.data.display_name))]
    var declared := []
    main.engagement.target_declared.connect(func(s, t): declared.append([s, t]))
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var friendly: SquadState = main.battle.get_squad(&"p1_line_squad") if declarer.get_player() == P1 \
        else main.battle.get_squad(&"p2_raider_squad")
    var unrelated: SquadState = raider if declarer.get_player() == P1 else main.battle.get_squad(&"p1_line_squad")
    _right_click(_token_pos(main, unrelated.squad_id))
    _check_eq(_notice(main), "%s is not in %s's engagement: choose %s" % [unrelated.data.display_name,
        declarer.data.display_name, names], "an enemy outside the engagement is explained")
    _check(main.engagement.get_declaring_squad() == declarer and declared.is_empty(), "the declaration stays pending")
    _check_eq(main.movement_overlay.get_declaring_squad(), declarer, "and its highlights stay")
    _right_click(_token_pos(main, friendly.squad_id))
    _check_eq(_notice(main), "%s cannot target a friendly squad: choose %s" % [declarer.data.display_name, names],
        "a friendly squad is explained")
    _check(main.engagement.get_declaring_squad() == declarer and declared.is_empty(), "still pending")
    _check(main.hud.target_panel.visible, "the target panel is still offered")
    _right_click(_token_pos(main, options[0].squad_id))
    _check_eq(declared, [[declarer, options[0]]], "a valid right-click declares as before")
    main.queue_free()
    await process_frame


func test_assault_declaration_cleared_on_game_over() -> void:
    var main: Node = await _declaration_main()
    _check(main.movement_overlay.get_declaring_squad() != null, "shown")
    main.turn_manager.state = TurnManager.State.GAME_OVER
    main.turn_manager.game_ended.emit(main.turn_manager.turn_number)
    _check(main.movement_overlay.get_declaring_squad() == null and main.movement_overlay.get_declaration_targets().is_empty(),
        "cleared when the game ends")
    main.queue_free()
    await process_frame


func test_assault_refusal_text_without_a_pending_declaration() -> void:
    _check_eq(HUD.assault_target_refusal_text(null, null, []), "No Assault target to declare now", "nothing pending")


# --- Refinement 4.9: on-board action prompt ---

## Everything the latest result says, whether or not it is on show yet.
func _latest(main: Node) -> String:
    var entry: ResultsBox.Entry = main.hud.results.latest()
    return entry.text() if entry else ""


## Every result reported so far, the oldest first.
func _said(main: Node) -> String:
    return "\n".join(main.hud.results.entries.map(func(entry: ResultsBox.Entry) -> String: return entry.text()))


## The refusal or preview shown in the move box, or "".
func _notice(main: Node) -> String:
    return main.hud.move_box.notice


## The dice of the result on show (its first attack's).
func _dice(main: Node) -> DiceView:
    return main.hud.results.get_dice()[0]


func _prompt(main: Node) -> String:
    return main.hud.action_prompt.text


func test_move_box_shows_the_prompt() -> void:
    var main: Node = await _load_main()
    var box: MoveBox = main.hud.move_box
    _check_eq([box.heading.text, box.instruction.text], [main.hud.action_prompt.heading, _prompt(main)], "who and how")
    _click(_token_pos(main, &"p1_line_squad"))
    _check_eq(main.selection.selected_squad, main.battle.get_squad(&"p1_line_squad"), "battlefield clicks still work")
    _check_eq([box.heading.text, box.instruction.text], [main.hud.action_prompt.heading, _prompt(main)], "it follows")
    main.queue_free()
    await process_frame


func test_action_prompt_movement_follows_selection_and_activation() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    _check_eq(_prompt(main), "Select one of your squads.", "nothing selected")
    main.selection.select(line)
    _check_eq(_prompt(main), "Drag one of its models to move it. 6 of 6 movement left.",
        "a selection updates it at once")
    main.selection.select(raider)
    _check_eq(_prompt(main), "Raider Squad is not the active player's squad. Select one of your squads.",
        "never offers a move the squad cannot make")
    main.selection.select(line)
    main.activation.activate(line)
    _check_eq([main.hud.action_prompt.heading, _prompt(main)],
        ["Player 1: move Line Squad", "Drag one of its models to move it. 6 of 6 movement left."], "and stays while it is active")
    main.movement.order_move(line, line.board_position + Vector2(6.0, 0.0))
    main.activation.activation_changed.emit()
    _check_eq(_prompt(main), "It has finished moving: press End activation.", "a click order that spent the move")
    main.activation.end_activation()
    _check_eq(_prompt(main), "Line Squad has already acted this phase. Select one of your squads.",
        "ending the activation updates it")
    main.queue_free()
    await process_frame


func test_action_prompt_movement_for_a_broken_squad() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    line.morale_status = SquadState.MoraleStatus.BROKEN
    main.selection.select(line)
    _check_eq(_prompt(main), "It is Broken: press Activate to take its rally test, then drag it to move.",
        "the drag interaction's own rule: rally first")
    main.queue_free()
    await process_frame


func test_action_prompt_shooting_targets_and_confirmation() -> void:
    var main: Node = await _shooting_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    _check_eq(_prompt(main), "Select one of your squads.", "Shooting, nothing selected")
    main.selection.select(line)
    _check_eq(_prompt(main), "Right-click a ringed enemy squad to shoot it.", "a squad that can shoot")
    _shift_squad(raider, Vector2(45.0, 16.0))
    main.shooting_input.target_clicked(raider)
    _check_eq(_prompt(main), "Right-click Player 2's Raider Squad again to shoot anyway (it is out of reach); right-click elsewhere to cancel.",
        "a pending out-of-range shot")
    main.shooting_input.cancel()
    _check_eq(_prompt(main), "Right-click a ringed enemy squad to shoot it.", "back after cancelling")
    line.morale_restricted_this_turn = true
    main.hud.action_prompt.refresh()  # not activation_changed: that would (correctly) auto-pass the squad
    _check_eq(_prompt(main), "It has no enemy squad it can shoot. Select another squad, or Activate then End to hold.",
        "a squad with nothing to shoot is not told to shoot")
    line.morale_restricted_this_turn = false
    main.hud.action_prompt.refresh()
    main.activation.activate(line)
    _check_eq(_prompt(main), "Right-click a ringed enemy squad to shoot it, or End activation to hold.", "active")
    main.queue_free()
    await process_frame


func test_action_prompt_shooting_wound_allocation() -> void:
    var main: Node = await _shooting_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    main.shooting.dice = ScriptedDice.new([6, 6, 6, 6, 6, 6, 6, 1, 6, 1, 6, 1, 6, 1, 6, 1, 6, 1])
    main.selection.select(line)
    main.shooting_input.target_clicked(raider)
    _check(main.casualties.get_pending_result() != null, "wounds await a choice")
    _check_eq(main.hud.action_prompt.heading.left(18), "Player 2: allocate", "the allocating player is told")
    main.queue_free()
    await process_frame


func test_action_prompt_weapon_choice_first() -> void:
    var facts := {"started": true, "phase": TurnManager.Phase.SHOOTING, "player": P1, "squad": "Support Squad",
        "active": false, "needs_weapon": true}
    _check_eq(ActionPrompt.compose(facts).text, "Choose its weapon below, then right-click a ringed enemy squad.",
        "weapon choice before the target, when the squad has a target")
    facts["no_target"] = true
    _check_eq(ActionPrompt.compose(facts).text,
        "It has no enemy squad it can shoot. Select another squad, or Activate then End to hold.",
        "with no target as well, it says there is nothing to shoot rather than asking for a weapon")
    var main: Node = await _fixed_main()
    _deploy_all(main)
    _complete_phase(main.activation, main.battle, main.turn_manager)
    var p: int = main.activation.get_active_player()
    var support: SquadState = main.battle.get_squad(&"p%d_support_squad" % p)
    main.selection.select(support)
    _check(main.shooting.has_weapon_choice(support) and not main.shooting.has_chosen_weapon(support), "a real choice, not made")
    _check_eq(_prompt(main), "Choose its weapon below, then right-click a ringed enemy squad.",
        "the live prompt asks for the weapon first")
    # The same squad with nothing it can shoot (as after regrouping): both facts
    # hold, and the prompt says there is nothing to shoot.
    support.morale_restricted_this_turn = true
    main.hud.action_prompt.refresh()
    var both: Dictionary = main.hud.action_prompt.gather()
    _check(both.get("needs_weapon", false) and both.get("no_target", false), "live: weapon unchosen and no target")
    _check_eq(_prompt(main), "It has no enemy squad it can shoot. Select another squad, or Activate then End to hold.",
        "no target takes precedence over the weapon choice")
    support.morale_restricted_this_turn = false
    main.hud.action_prompt.refresh()
    _check_eq(_prompt(main), "Choose its weapon below, then right-click a ringed enemy squad.",
        "with a target again, the weapon prompt returns")
    main.hud.activation_panel.weapon_button.pressed.emit()
    _check(not _prompt(main).contains("Choose its weapon"), "and stops once it is chosen: %s" % _prompt(main))
    main.queue_free()
    await process_frame


func test_action_prompt_charge_preview_then_confirmation() -> void:
    var main: Node = await _charge_main([6])
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    main.selection.select(line)
    _check_eq(_prompt(main), "Right-click an enemy squad to preview a charge; a second right-click charges.",
        "preview first, then the confirming roll")
    main.charge_input.target_clicked(raider)
    _check_eq(_prompt(main),
        "Right-click Player 2's Raider Squad again to charge and roll the D6; right-click elsewhere to cancel.",
        "the preview is not a promise")
    main.charge_input.cancel()
    main.activation.activate(line)
    _check_eq(_prompt(main), "Right-click an enemy squad to preview a charge, or End activation to hold.", "active charger")
    main.queue_free()
    await process_frame


func test_action_prompt_automatic_phases() -> void:
    var main: Node = await _load_main()
    var seen := {}
    main.turn_manager.phase_started.connect(func(phase, _t, _p):
        if phase in [Phase.MORALE, Phase.CONSOLIDATION]:
            seen[phase] = _prompt(main))
    main.morale.dice = DiceRoller.new(3)
    var guard := 0
    while main.turn_manager.turn_number == 1 and guard < 12:
        guard += 1
        _complete_phase(main.activation, main.battle, main.turn_manager)
    _check_eq(seen.get(Phase.MORALE, ""), "Morale tests are resolving automatically.", "Morale: no activation asked for")
    _check_eq(seen.get(Phase.CONSOLIDATION, ""), "Consolidation is resolving automatically.", "Consolidation likewise")
    _check_eq(ActionPrompt.compose({"started": true, "phase": TurnManager.Phase.ASSAULT}).text, "Close combat is resolving automatically.",
        "Assault with no declaration pending asks for nothing")
    main.queue_free()
    await process_frame


func test_action_prompt_assault_declaration() -> void:
    var main: Node = await _declaration_main()
    var declarer: SquadState = main.engagement.get_declaring_squad()
    _check_eq(main.hud.action_prompt.heading, "Player %d: choose %s target" \
        % [declarer.get_player(), HUD.possessive(declarer.data.display_name)], "names the declarer and its player")
    main._on_squad_right_clicked(main.engagement.get_target_options(declarer)[0], Vector2.ZERO)
    var next: SquadState = main.engagement.get_declaring_squad()
    _check(next != declarer and main.hud.action_prompt.heading.contains(next.data.display_name), "follows to the next declarer")
    main.queue_free()
    await process_frame


func test_action_prompt_deployment_and_game_over() -> void:
    var main: Node = await _fixed_main(1)
    var squad: SquadState = main.deployment.get_current_squad()
    _check_eq(main.hud.action_prompt.heading, "Player %d: place %s" \
        % [main.deployment.current_player, squad.data.display_name], "deployment")
    main.deployment.place(DEPLOY_POINTS[0])
    _check_eq(main.hud.action_prompt.heading, "Player %d: place %s" \
        % [main.deployment.current_player, main.deployment.get_current_squad().data.display_name], "follows each placement")
    _deploy_all(main)
    _check_eq(main.hud.action_prompt.heading, "Player %d: move a squad" % main.activation.get_active_player(), "round 1")
    var guard := 0
    while not main.turn_manager.is_game_over() and guard < 40:
        guard += 1
        _complete_phase(main.activation, main.battle, main.turn_manager)
    _check_eq(_prompt(main), "Play it again with the same players and forces, or choose another scenario.", "game over: only Rematch or Choose scenario")
    main.queue_free()
    await process_frame


# --- Scenario 2: Offset Front ---

const OFFSET_FRONT := "res://data/scenarios/offset_front.tres"
const OFFSET_FRONT_SCENE := "res://scenes/core/OffsetFront.tscn"


## The Offset Front scene, optionally with a shorter round limit.
func _offset_main(round_limit := 0) -> Node:
    var main: Node = load(OFFSET_FRONT_SCENE).instantiate()
    if round_limit > 0:
        main.scenario = load(OFFSET_FRONT).duplicate()
        main.scenario.round_limit = round_limit
    root.add_child(main)
    await process_frame
    return main


## Every point of every terrain polygon (footprint, line of sight, impassable),
## in board units.
func _terrain_points(terrain: TerrainMap) -> Array:
    var points := []
    for placed in terrain.get_placed():
        for polygon in [placed.footprint, placed.los_blocker, placed.impassable_area]:
            for point in polygon:
                points.append(point)
    return points


## `scenario`'s terrain is `expected`: [piece file, position, rotation] each.
func _check_layout(scenario: ScenarioData, expected: Array) -> void:
    var setups := scenario.terrain_setups
    _check_eq(setups.size(), expected.size(), "%s: number of pieces" % scenario.scenario_name)
    for i in mini(setups.size(), expected.size()):
        var name := setups[i].piece.resource_path.get_file().get_basename()
        _check(name == expected[i][0] and setups[i].position.is_equal_approx(expected[i][1])
            and is_equal_approx(setups[i].rotation_degrees, expected[i][2]),
            "%s, piece %d: expected %s, got %s at %s turned %s" % [scenario.scenario_name, i, expected[i], name,
                setups[i].position, setups[i].rotation_degrees])


func test_offset_front_configuration_is_valid() -> void:
    var scenario: ScenarioData = load(OFFSET_FRONT)
    var fixed: ScenarioData = load(FIXED_SCENARIO)
    _check_eq(scenario.scenario_name, "Offset Front", "named")
    _check_eq([scenario.board_size, scenario.round_limit], [Vector2(48.0, 32.0), 5], "48 x 32, five rounds")
    _check_eq([scenario.player_one_zone, scenario.player_two_zone, scenario.first_deployer],
        [Rect2(0, 0, 8, 32), Rect2(40, 0, 8, 32), TurnManager.PLAYER_TWO], "the existing zones and first deployer")
    _check(scenario.squad_setups.is_empty(), "nothing is placed before deployment")
    # The same three squads per player, from the same force resources.
    var roster := scenario.forces.map(func(e: ForceEntry): return [e.player, String(e.squad_id), e.squad.resource_path])
    var fixed_roster := fixed.forces.map(func(e: ForceEntry): return [e.player, String(e.squad_id), e.squad.resource_path])
    _check_eq(roster, fixed_roster, "Line, Assault and Support Squads for each player, as in the fixed scenario")
    for player in [P1, P2]:
        _check_eq(scenario.forces.filter(func(e: ForceEntry): return e.player == player).size(), 3, "three squads for player %d" % player)
    # Objectives: the offset diagonal, radius 3, valid on this terrain.
    _check_eq(scenario.objective_setups.map(func(o: ObjectiveSetup): return [String(o.objective_id), o.display_name, o.position, o.control_radius]),
        [["objective_a", "A", Vector2(14, 8), 3.0], ["objective_b", "B", Vector2(24, 16), 3.0], ["objective_c", "C", Vector2(34, 24), 3.0]],
        "A (14, 8), B (24, 16), C (34, 24), radius 3")
    var terrain := TerrainMap.new(scenario.terrain_setups)
    _check(terrain.errors.is_empty(), "terrain valid (no overlapping footprints): %s" % [terrain.errors])
    _check_eq(terrain.get_placed().size(), 23, "twenty-three terrain pieces")
    _check_layout(scenario, [
        ["ruins", Vector2(15.0, 3.6), 0.0], ["barricade", Vector2(16.7, 9.0), 90.0],
        ["solid_block_long", Vector2(22.0, 9.0), 0.0], ["rough_ground", Vector2(30.0, 5.0), 0.0],
        ["scrubland", Vector2(37.0, 8.0), 0.0], ["ruins_large", Vector2(33.5, 12.2), 0.0],
        ["barricade", Vector2(22.2, 17.8), 135.0], ["crater", Vector2(25.6, 13.6), 0.0],
        ["solid_block_square", Vector2(16.5, 18.5), 0.0], ["scrubland", Vector2(11.0, 14.5), 0.0],
        ["crater", Vector2(11.0, 25.0), 0.0], ["rough_ground", Vector2(20.0, 26.5), 0.0],
        ["solid_block_short", Vector2(27.0, 22.5), 90.0], ["crater", Vector2(31.4, 27.6), 0.0],
        ["barricade", Vector2(31.3, 23.5), 90.0], ["solid_block_short", Vector2(38.0, 20.0), 0.0],
        ["ruins", Vector2(36.2, 28.4), 0.0], ["barricade", Vector2(6.8, 7.0), 90.0],
        ["scrubland", Vector2(4.5, 17.0), 90.0], ["solid_block_narrow", Vector2(6.0, 25.5), 0.0],
        ["solid_block_narrow", Vector2(42.0, 6.5), 0.0], ["scrubland", Vector2(43.5, 15.0), 90.0],
        ["barricade", Vector2(41.2, 25.0), 90.0]])
    _check_eq(scenario.ground, GameBoard.Ground.ASH, "on gray ash")
    _check(ObjectiveRules.placement_errors(scenario.objective_setups, scenario.board_size, terrain).is_empty(), "objectives valid")
    _check(DeploymentRules.setup_errors(scenario, scenario.board_size).is_empty(), "deployment setup valid")
    var board := Rect2(Vector2.ZERO, scenario.board_size)
    for point in _terrain_points(terrain):
        _check(board.has_point(point) or board.grow(0.001).has_point(point), "terrain on the board: %s" % point)
    for setup in scenario.terrain_setups:
        _check(setup.piece.resource_path.begins_with("res://data/terrain/"), "pieces of the set: %s" % setup.piece.resource_path)


func test_offset_front_is_not_a_mirror_of_itself_or_the_fixed_scenario() -> void:
    var scenario: ScenarioData = load(OFFSET_FRONT)
    var placements := scenario.terrain_setups.map(func(t: TerrainSetup): return [t.piece.resource_path, t.position, t.rotation_degrees])
    var mirrored := func(t: Array, transform: Callable) -> bool: return placements.has([t[0], transform.call(t[1]), t[2]])
    var left_right := placements.filter(func(t): return not mirrored.call(t, func(p): return Vector2(48.0 - p.x, p.y)))
    var rotated := placements.filter(func(t): return not mirrored.call(t, func(p): return Vector2(48.0 - p.x, 32.0 - p.y)))
    _check(not left_right.is_empty(), "not a left-right mirror")
    _check(not rotated.is_empty(), "not a half-turn mirror either")
    var fixed: ScenarioData = load(FIXED_SCENARIO)
    _check(scenario.objective_setups.map(func(o): return o.position) != fixed.objective_setups.map(func(o): return o.position),
        "objectives differ from the fixed scenario")
    # The objectives themselves are fair: a half turn about the centre maps the
    # set onto itself (A <-> C, B fixed), and each outer objective is 6 units
    # from its nearer deployment zone.
    var objectives := scenario.objective_setups.map(func(o): return o.position)
    for p in objectives:
        _check(objectives.has(Vector2(48.0, 32.0) - p), "objective %s has its half-turn counterpart" % p)
    _check_eq([objectives[0].x - 8.0, 40.0 - objectives[2].x], [6.0, 6.0], "A and C equally far from their zones")


func test_fixed_scenario_unchanged() -> void:
    var fixed: ScenarioData = load(FIXED_SCENARIO)
    _check_eq([fixed.scenario_name, fixed.board_size, fixed.round_limit, fixed.first_deployer, fixed.player_one_zone, fixed.player_two_zone],
        ["Fixed Scenario", Vector2(48, 32), 5, TurnManager.PLAYER_TWO, Rect2(0, 0, 8, 32), Rect2(40, 0, 8, 32)], "header unchanged")
    _check_eq(fixed.objective_setups.map(func(o): return [o.display_name, o.position, o.control_radius]),
        [["A", Vector2(16, 24), 3.0], ["B", Vector2(24, 16), 3.0], ["C", Vector2(32, 24), 3.0]], "objectives unchanged")
    _check_layout(fixed, [
        ["barricade", Vector2(18.6, 24.0), 90.0], ["barricade", Vector2(29.4, 24.0), 90.0],
        ["ruins", Vector2(13.5, 28.6), 0.0], ["ruins", Vector2(34.5, 28.6), 0.0],
        ["crater", Vector2(14.0, 20.8), 0.0], ["crater", Vector2(34.0, 20.8), 0.0],
        ["barricade_short", Vector2(21.7, 16.0), 90.0], ["barricade_short", Vector2(26.3, 16.0), 90.0],
        ["solid_block_wide", Vector2(18.0, 16.5), 0.0], ["solid_block_wide", Vector2(30.0, 16.5), 0.0],
        ["ruins_small", Vector2(17.5, 8.0), 0.0], ["ruins_small", Vector2(30.5, 8.0), 0.0],
        ["scrubland", Vector2(11.5, 12.5), 0.0], ["scrubland", Vector2(36.5, 12.5), 0.0],
        ["solid_block_narrow", Vector2(6.2, 16.0), 0.0], ["solid_block_narrow", Vector2(41.8, 16.0), 0.0],
        ["barricade", Vector2(6.8, 25.0), 90.0], ["barricade", Vector2(41.2, 25.0), 90.0],
        ["scrubland", Vector2(4.0, 6.5), 0.0], ["scrubland", Vector2(44.0, 6.5), 0.0],
        ["rough_ground", Vector2(24.0, 8.0), 0.0], ["rough_ground", Vector2(24.0, 26.0), 0.0]])
    var main: Node = await _fixed_main()
    _check_eq(main.scene_file_path, "res://scenes/core/Main.tscn", "the default scene still plays it")
    _check_eq(main.scenario.scenario_name, "Fixed Scenario", "as its scenario")
    _check(main.terrain_errors.is_empty() and main.objective_errors.is_empty() and main.deployment_errors.is_empty(), "still valid")
    main.queue_free()
    await process_frame


func test_offset_front_launches_and_deploys() -> void:
    var main: Node = await _offset_main()
    _check_eq(main.scenario.scenario_name, "Offset Front", "the Offset Front scene loads its scenario")
    for errors in [main.terrain_errors, main.layout_errors, main.objective_errors, main.round_limit_errors,
            main.deployment_errors, main.procedure_errors]:
        _check(errors.is_empty(), "no setup error: %s" % [errors])
    _check_eq([main.game_board.board_size, main.turn_manager.round_limit], [Vector2(48, 32), 5], "board and rounds")
    _check_eq(main.terrain.get_placed().size(), 23, "its terrain is placed")
    _check_eq(main.objectives.map(func(o): return o.position), [Vector2(14, 8), Vector2(24, 16), Vector2(34, 24)], "its objectives")
    _check(main.deployment.is_deploying() and main.deployment.current_player == P2, "deployment begins, Player 2 first")
    for point in DEPLOY_POINTS:
        _check_eq(main.deployment.place(point), DeploymentRules.Result.OK, "legal placement at %s" % point)
    _check_eq([main.turn_manager.current_phase, main.turn_manager.turn_number], [Phase.MOVEMENT, 1], "round 1 begins")
    _check_eq(main.battle.get_squads().size(), 6, "all six squads on the battlefield")
    main.queue_free()
    await process_frame


func test_offset_front_plays_to_the_end() -> void:
    var main: Node = await _offset_main()
    _deploy_all(main)
    main.morale.dice = DiceRoller.new(31)
    _play_rounds(main.activation, main.battle, main.turn_manager, 5)
    _check(main.turn_manager.is_game_over(), "five rounds, then game over")
    _check_eq(main.turn_manager.turn_number, 5, "after round 5")
    _check(main.objective_scoring.result != null, "a final result")
    _check_eq(_prompt(main), "Play it again with the same players and forces, or choose another scenario.", "and the usual game-over prompt")
    main.queue_free()
    await process_frame


func test_offset_front_new_match_rebuilds_it() -> void:
    var main: Node = await _offset_main()
    _deploy_all(main)
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    main.activation.activate(line)
    main.movement.order_move(line, line.board_position + Vector2(3.0, 0.0))
    main.activation.end_activation()
    var fresh: Node = main.start_new_match()
    await process_frame
    _check_eq(fresh.scene_file_path, OFFSET_FRONT_SCENE, "the same scene")
    _check_eq(fresh.scenario.scenario_name, "Offset Front", "the same scenario")
    _check_eq(fresh.terrain.get_placed().size(), 23, "terrain rebuilt")
    _check_eq(fresh.objectives.map(func(o): return o.position), [Vector2(14, 8), Vector2(24, 16), Vector2(34, 24)], "objectives rebuilt")
    _check(fresh.battle.get_squads().is_empty() and fresh.deployment.is_deploying(), "forces back in hand, deploying again")
    _check_eq(fresh.deployment.current_player, P2, "Player 2 first again")
    _check_eq([fresh.turn_manager.turn_number, fresh.turn_manager.state], [0, TurnManager.State.NOT_STARTED], "round state reset")
    _check_eq(fresh.objective_scoring.scores, {P1: 0, P2: 0}, "scores reset")
    _deploy_all(fresh)
    _check_eq(fresh.battle.get_squad(&"p1_line_squad").board_position, DEPLOY_POINTS[1], "fresh squads, not the moved one")
    fresh.queue_free()
    await process_frame


# --- Scenario selection ---

const SCENARIO_SELECT_SCENE := "res://scenes/core/ScenarioSelect.tscn"


## The scenario-selection screen, opened as the application opens it.
func _open_selector() -> ScenarioSelect:
    var selector: ScenarioSelect = load(SCENARIO_SELECT_SCENE).instantiate()
    root.add_child(selector)
    await process_frame
    return selector


## The one node of `type_name` ("Main" or "ScenarioSelect") among the root's children, or null.
func _root_child(type_name: String) -> Node:
    var found: Node = null
    for child in root.get_children():
        if child.is_queued_for_deletion():
            continue
        if (type_name == "Main" and child is Main) or (type_name == "ScenarioSelect" and child is ScenarioSelect):
            _check(found == null, "only one %s" % type_name)
            found = child
    return found


## Clicks entry `index`, then Start Match, with real pointer clicks. Returns the
## match started, with the scenario's own forces in place of the armies chosen.
func _choose_and_start(selector: ScenarioSelect, index: int) -> Node:
    _click(selector.get_entry(index).get_global_rect().get_center())
    _check_eq(selector.selected_index, index, "entry %d selected by clicking it" % index)
    for player in [P1, P2]:
        selector.seats.set_army(player, null)
    _click(selector.start_button.get_global_rect().get_center())
    await process_frame
    return _root_child("Main")


## Plays `main` to the end of its last round.
func _play_to_game_over(main: Node) -> void:
    _deploy_all(main)
    main.morale.dice = DiceRoller.new(31)
    _play_rounds(main.activation, main.battle, main.turn_manager, main.round_limit)
    _check(main.turn_manager.is_game_over(), "the match is over")


func test_application_starts_at_scenario_selection() -> void:
    _check_eq(ProjectSettings.get_setting("application/run/main_scene"), SCENARIO_SELECT_SCENE,
        "the project opens the scenario-selection screen")
    var selector := await _open_selector()
    _check(_root_child("Main") == null, "no match is running yet")
    _check_eq(selector.scenarios.map(func(s: ScenarioData) -> String: return s.resource_path),
        [FIXED_SCENARIO, OFFSET_FRONT], "both existing scenarios are offered, from their resources")
    _check_eq(selector.entries_box.get_child_count(), 2, "one entry each")
    for i in 2:
        var data: ScenarioData = selector.scenarios[i]
        var entry := selector.get_entry(i)
        _check_eq((entry.find_child("Name", true, false) as Label).text, data.scenario_name, "%s: name" % data.scenario_name)
        var description := (entry.find_child("Description", true, false) as Label).text
        _check(not description.is_empty() and description == data.description, "%s: its description" % data.scenario_name)
        _check_eq((entry.find_child("Summary", true, false) as Label).text, ScenarioSelect.summary_text(data),
            "%s: summary read from its data" % data.scenario_name)
    _check_eq(ScenarioSelect.summary_text(selector.scenarios[0]), "3 objectives · 22 terrain pieces · 5 rounds", "Fixed Scenario summary")
    _check_eq(ScenarioSelect.summary_text(selector.scenarios[1]), "3 objectives · 23 terrain pieces · 5 rounds", "Offset Front summary")
    _check_eq(selector.selected_index, 0, "Fixed Scenario selected to begin with")
    _check_eq([selector.get_entry(0).button_pressed, selector.get_entry(1).button_pressed], [true, false], "shown selected")
    _click(selector.get_entry(1).get_global_rect().get_center())
    _check_eq(selector.selected_index, 1, "clicking Offset Front selects it")
    _check_eq([selector.get_entry(0).button_pressed, selector.get_entry(1).button_pressed], [false, true], "only it shown selected")
    _click(selector.get_entry(1).get_global_rect().get_center())
    _check_eq(selector.selected_index, 1, "clicking the selected entry again keeps it selected")
    _check(_root_child("Main") == null, "selecting starts nothing")
    selector.queue_free()
    await process_frame


func test_each_scenario_starts_its_match_in_deployment() -> void:
    for case in [[0, FIXED_SCENARIO], [1, OFFSET_FRONT]]:
        var selector := await _open_selector()
        var main := await _choose_and_start(selector, case[0])
        _check(main != null, "a match started")
        if main == null:
            continue
        var data: ScenarioData = load(case[1])
        _check_eq(main.scene_file_path, ScenarioSelect.MAIN_SCENE, "%s: the shared match scene" % data.scenario_name)
        _check(main.scenario == data, "%s: built from %s" % [data.scenario_name, case[1]])
        _check(_root_child("ScenarioSelect") == null, "%s: the selector is gone" % data.scenario_name)
        _check_eq(main.terrain.get_placed().size(), data.terrain_setups.size(), "%s: its terrain" % data.scenario_name)
        _check_eq(main.objectives.map(func(o): return o.position), data.objective_setups.map(func(o): return o.position),
            "%s: its objectives" % data.scenario_name)
        _check(main.deployment.is_deploying() and main.deployment.current_player == P2,
            "%s: deployment begins, Player 2 first" % data.scenario_name)
        _check_eq([main.turn_manager.state, main.turn_manager.turn_number], [TurnManager.State.NOT_STARTED, 0],
            "%s: no round yet" % data.scenario_name)
        _deploy_all(main)
        _check_eq([main.turn_manager.turn_number, main.turn_manager.current_phase], [1, Phase.MOVEMENT],
            "%s: round 1 follows deployment" % data.scenario_name)
        main.queue_free()
        await process_frame


func test_rematch_restarts_the_same_scenario_from_selection() -> void:
    var selector := await _open_selector()
    var main := await _choose_and_start(selector, 1)
    await _play_to_game_over(main)
    _check(main.objective_scoring.result != null, "a result")
    _check(main.hud.new_match_button.visible and main.hud.choose_scenario_button.visible, "Rematch and Choose scenario appear")
    _check_eq(main.hud.new_match_button.text, "Rematch", "labelled Rematch")
    _check_eq(_prompt(main), "Play it again with the same players and forces, or choose another scenario.", "the prompt names both")
    var played := main
    main.hud.new_match_button.pressed.emit()
    await process_frame
    var fresh := _root_child("Main")
    _check(fresh != null and fresh != played, "a fresh match")
    _check(_root_child("ScenarioSelect") == null, "not the selection screen")
    if fresh:
        _check(fresh.scenario == load(OFFSET_FRONT), "still Offset Front")
        _check(fresh.battle.get_squads().is_empty() and fresh.deployment.is_deploying(), "forces back in hand, deploying")
        _check_eq(fresh.deployment.current_player, P2, "Player 2 first again")
        _check_eq([fresh.turn_manager.state, fresh.turn_manager.turn_number], [TurnManager.State.NOT_STARTED, 0], "round state reset")
        _check_eq(fresh.objective_scoring.scores, {P1: 0, P2: 0}, "scores reset")
        _check(fresh.objective_scoring.result == null, "no result")
        _check(not fresh.hud.new_match_button.visible and not fresh.hud.choose_scenario_button.visible, "the buttons are hidden again")
        fresh.queue_free()
    await process_frame


func test_choose_scenario_returns_to_selection_and_switches() -> void:
    var selector := await _open_selector()
    var main := await _choose_and_start(selector, 1)
    await _play_to_game_over(main)
    main.hud.choose_scenario_button.pressed.emit()
    await process_frame
    _check(_root_child("Main") == null, "the match is gone")
    selector = _root_child("ScenarioSelect")
    _check(selector != null, "back at the selection screen")
    if selector == null:
        return
    await process_frame
    _check_eq(selector.selected_index, 1, "the scenario just played is selected to begin with")
    var next := await _choose_and_start(selector, 0)
    _check(next != null and next.scenario == load(FIXED_SCENARIO), "the newly chosen Fixed Scenario is loaded")
    if next:
        _check(next.deployment.is_deploying() and next.battle.get_squads().is_empty(), "a fresh deployment")
        _check_eq(next.objective_scoring.scores, {P1: 0, P2: 0}, "nothing carried over")
        next.queue_free()
    await process_frame


## Deep text of a resource's stored properties, sub-resources included, for
## checking that play never writes to shared scenario data.
func _resource_snapshot(value, depth := 0) -> String:
    if depth > 12:
        return "..."
    if value is Resource:
        var parts := []
        for p in value.get_property_list():
            if p.usage & PROPERTY_USAGE_STORAGE and not String(p.name).begins_with("resource_") and p.name != "script":
                parts.append("%s=%s" % [p.name, _resource_snapshot(value.get(p.name), depth + 1)])
        return "{%s}" % ",".join(parts)
    if value is Array:
        return "[%s]" % ",".join(value.map(func(x): return _resource_snapshot(x, depth + 1)))
    return var_to_str(value)


## Deploys `main`, wounds and kills models, breaks and shakes squads and puts
## a squad on an objective, then plays to game over: a match with real state.
func _play_hard_match(main: Node) -> void:
    _deploy_all(main)
    for squad in main.battle.get_squads():
        var models: Array = squad.get_living_models()
        squad.take_wound(models[0].model_id)
        if models.size() > 2:
            squad.take_wound(models[1].model_id)
    main.battle.get_squad(&"p2_line_squad").morale_status = SquadState.MoraleStatus.BROKEN
    main.battle.get_squad(&"p1_support_squad").morale_status = SquadState.MoraleStatus.SHAKEN
    main.battle.get_squad(&"p1_assault_squad").board_position = main.objectives[0].position
    await _play_to_game_over(main)
    _check(main.objective_scoring.scores[P1] > 0, "%s: a score was earned" % main.scenario.scenario_name)


## Checks a match freshly built by Rematch or Start Match: nothing from an
## earlier match, deploying from scratch, then everything at full strength.
func _check_fresh_match(main: Node, scenario_path: String, label: String) -> void:
    _check(main.scenario == load(scenario_path), "%s: %s" % [label, scenario_path.get_file()])
    _check(current_scene == main, "%s: the current scene" % label)
    _check(main.deployment.is_deploying() and main.battle.get_squads().is_empty(), "%s: deploying, nothing placed" % label)
    _check_eq([main.turn_manager.state, main.turn_manager.turn_number], [TurnManager.State.NOT_STARTED, 0], "%s: no round" % label)
    _check_eq(main.objective_scoring.scores, {P1: 0, P2: 0}, "%s: no score" % label)
    _check(main.objective_scoring.history.is_empty() and main.objective_scoring.result == null, "%s: no scoring history" % label)
    _check(main.selection.selected_squad == null and main.activation.active_squad == null, "%s: nothing selected or active" % label)
    _check(not main.hud.new_match_button.visible and not main.hud.choose_scenario_button.visible,
        "%s: no game-over buttons" % label)
    _deploy_all(main)
    for squad in main.battle.get_squads():
        _check(squad.get_model_count() == squad.get_models().size() and squad.get_living_models().all(
            func(m): return m.wounds_remaining == squad.data.profile.wounds), "%s: %s at full strength" % [label, squad.squad_id])
        _check_eq(squad.morale_status, SquadState.MoraleStatus.STEADY, "%s: %s Steady" % [label, squad.squad_id])
    _check(main.objectives.all(func(o): return ObjectiveRules.status_of(o, main.battle).control == ObjectiveRules.ControlState.UNCONTROLLED),
        "%s: no objective control" % label)
    _check_eq([main.turn_manager.turn_number, main.turn_manager.current_phase], [1, Phase.MOVEMENT], "%s: round 1" % label)


## The whole lifecycle, both scenarios, with real casualties, morale and scores:
## start -> game over -> Rematch -> game over -> Choose scenario -> the other
## scenario -> game over -> Choose scenario. Each new scene becomes the current
## scene; a resize right after each swap reaches only the new scene; no
## viewport connection or orphan node accumulates; the shared scenario
## resources are never written to.
func test_match_lifecycle_round_trip_leaves_nothing_behind() -> void:
    var fixed_before := _resource_snapshot(load(FIXED_SCENARIO))
    var offset_before := _resource_snapshot(load(OFFSET_FRONT))
    var selector := await _open_selector()
    current_scene = selector
    var connections := root.get_signal_connection_list("size_changed").size()
    var orphans := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
    var main := await _choose_and_start(selector, 0)
    _check(current_scene == main, "Start Match: the match is the current scene")
    await _play_hard_match(main)
    main.hud.new_match_button.pressed.emit()
    root.size_changed.emit()  # before the old match is freed: it must not react
    await process_frame
    main = _root_child("Main")
    _check_fresh_match(main, FIXED_SCENARIO, "Rematch")
    await _play_to_game_over(main)
    main.hud.choose_scenario_button.pressed.emit()
    root.size_changed.emit()
    await process_frame
    selector = _root_child("ScenarioSelect")
    _check(selector != null and current_scene == selector, "Choose scenario: the selector is the current scene")
    if selector == null:
        return
    _check_eq(selector.selected_index, 0, "Fixed Scenario still selected")
    main = await _choose_and_start(selector, 1)
    root.size_changed.emit()
    _check_fresh_match(main, OFFSET_FRONT, "Offset Front after Fixed Scenario")
    await _play_hard_match(main)
    main.hud.choose_scenario_button.pressed.emit()
    await process_frame
    selector = _root_child("ScenarioSelect")
    _check(selector != null and selector.selected_index == 1, "back at the selector with Offset Front selected")
    await process_frame
    _check_eq(root.get_signal_connection_list("size_changed").size(), connections, "no viewport connection left behind")
    _check_eq(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT), orphans, "no orphaned nodes left behind")
    _check(_resource_snapshot(load(FIXED_SCENARIO)) == fixed_before, "fixed_scenario.tres untouched by play")
    _check(_resource_snapshot(load(OFFSET_FRONT)) == offset_before, "offset_front.tres untouched by play")
    current_scene = null
    if selector:
        selector.queue_free()
    await process_frame


## The development wrapper still works and its match can also return to selection.
func test_offset_front_wrapper_can_choose_a_scenario() -> void:
    var main: Node = await _offset_main()
    _check(main.scenario == load(OFFSET_FRONT), "the wrapper plays Offset Front")
    var selector: Node = main.return_to_scenario_selection()
    await process_frame
    _check(selector is ScenarioSelect and selector.is_inside_tree(), "the selection screen replaces it")
    _check_eq(selector.selected_index, 1, "with Offset Front selected")
    selector.queue_free()
    await process_frame


# --- Unit profile reconciliation: ten-model Line Squad, Assault Squad Ld 5 ---

func test_reconciled_force_profiles() -> void:
    var line: SquadData = load("res://data/forces/line_squad.tres")
    var assault: SquadData = load("res://data/forces/assault_squad.tres")
    var support: SquadData = load("res://data/forces/support_squad.tres")
    _check_eq(line.models.size(), 10, "the Line Squad has ten models")
    var names := ["Sergeant"]
    for i in 9:
        names.append("Trooper")
    _check_eq(line.models.map(func(m): return m.model_name), names, "a sergeant and nine troopers")
    _check(line.models.all(func(m): return m.weapon == line.models[0].weapon and m.melee_weapon == line.models[0].melee_weapon),
        "every Line model carries the standard rifle and combat blade")
    var offsets: Array = line.models.map(func(m): return m.formation_offset)
    _check(range(10).all(func(i): return offsets[i].is_equal_approx(FormationRules.ranks_of_five(10)[i])),
        "two ranks of five (FormationRules): %s" % [offsets])
    _check_eq([line.profile.leadership, assault.profile.leadership, support.profile.leadership], [5, 5, 5], "base Ld 5 for all three")
    for data in [line, assault, support]:
        _check_eq(data.models[0].leadership_bonus, 1, "%s: the sergeant adds 1" % data.display_name)
    # Nothing else about the Assault Squad changed.
    _check_eq([assault.profile.movement, assault.profile.quality, assault.profile.toughness, assault.profile.wounds,
        assault.profile.armor_save, assault.models.size()], [8.0, 4, 3, 1, 6, 5], "Assault Squad otherwise unchanged")


func test_ten_model_line_squad_deployment_band() -> void:
    # Two ranks of five reach 2.4 above and below the sergeant, and the rear
    # rank stands 1.2 behind it (in -x): in Player 2's zone (x 40-48) the
    # sergeant can stand from y 2.9 to 29.1 and from x 41.7 to 47.5.
    var main: Node = await _fixed_main()
    _check_eq(String(main.deployment.get_current_squad().squad_id), "p2_line_squad", "Player 2 places the Line Squad first")
    for case in [[Vector2(44.0, 2.9), true], [Vector2(44.0, 2.8), false], [Vector2(44.0, 29.1), true], [Vector2(44.0, 29.2), false],
            [Vector2(41.7, 11.0), true], [Vector2(41.6, 11.0), false], [Vector2(47.5, 11.0), true], [Vector2(47.6, 11.0), false]]:
        _check_eq(main.deployment.check(case[0]) == DeploymentRules.Result.OK, case[1],
            "a sergeant at %s is %s" % [case[0], "accepted" if case[1] else "refused (a model would leave the zone or board)"])
    main.queue_free()
    await process_frame


func test_both_scenarios_deploy_and_start_with_the_revised_forces() -> void:
    for scene_path in ["res://scenes/core/Main.tscn", OFFSET_FRONT_SCENE]:
        var main: Node = load(scene_path).instantiate()
        root.add_child(main)
        await process_frame
        _deploy_all(main)
        var label: String = main.scenario.scenario_name
        _check_eq([main.turn_manager.current_phase, main.turn_manager.turn_number], [Phase.MOVEMENT, 1], "%s: round 1 begins" % label)
        _check(ModelPlacement.layout_errors(main.battle.get_squads(), main.game_board.board_size, main.terrain).is_empty(),
            "%s: no overlaps, every base on the board and off impassable terrain" % label)
        for player in [P1, P2]:
            var line: SquadState = main.battle.get_squad(StringName("p%d_line_squad" % player))
            var assault: SquadState = main.battle.get_squad(StringName("p%d_assault_squad" % player))
            var zone: Rect2 = main.scenario.zone_for(player)
            _check_eq(line.get_model_count(), 10, "%s: Player %d's Line Squad has ten models" % [label, player])
            _check(line.get_living_models().all(func(m): return zone.grow(0.001).has_point(m.position)),
                "%s: all ten inside Player %d's zone" % [label, player])
            _check_eq([MoraleRules.base_leadership(line), MoraleRules.base_leadership(assault)], [6, 6],
                "%s: Ld 6 with the sergeant, in play" % label)
        main.queue_free()
        await process_frame


## The squad's cohesion deficit (0 when in cohesion), from its living bases.
func _deficit_of(squad: SquadState) -> float:
    return SquadMover.cohesion_deficit(squad.get_living_models().map(func(m): return [m.position, m.get_base_radius()]))


# --- Movement cohesion enforcement and the 5 x N small-base formation ---

## A small-base squad of `count` models in the default formation
## (FormationRules) with its sergeant at `at`, Movement 6.
func _rank_squad(squad_id: StringName, player: int, at: Vector2, count: int) -> SquadState:
    var offsets := FormationRules.ranks_of_five(count)
    var models := []
    for i in count:
        models.append(["M%d" % i, null, offsets[i]])
    var state := _make_shooter(squad_id, player, at, models)
    state.data.profile.movement = 6.0
    return state


## Plans `squad`'s move to `destination` and returns the largest cohesion
## deficit seen at any intermediate step (with the plan, as [plan, worst]).
func _plan_watching_cohesion(squad: SquadState, destination: Vector2, f: Dictionary, terrain: TerrainMap = null) -> Array:
    var radii := {}
    for m in squad.get_living_models():
        radii[m.model_id] = m.get_base_radius()
    var worst := [0.0, 0]
    var observer := func(positions: Dictionary) -> void:
        worst[1] += 1
        var bases := []
        for id in positions:
            bases.append([positions[id], radii[id]])
        worst[0] = maxf(worst[0], SquadMover.cohesion_deficit(bases))
    var plan := SquadMover.plan_move(squad, destination, f.battle.get_squads(), terrain, Vector2(48.0, 32.0), observer)
    return [plan, worst[0], worst[1]]


func test_formation_rules_ranks_of_five() -> void:
    _check_eq(FormationRules.ranks_of_five(5), [Vector2(0, 0), Vector2(0, -1.2), Vector2(0, 1.2), Vector2(0, -2.4), Vector2(0, 2.4)] as Array[Vector2],
        "five: one rank of five, the sergeant at its centre")
    for count in [5, 10, 15]:
        var offsets := FormationRules.ranks_of_five(count)
        var xs := {}
        for o in offsets:
            xs[snappedf(o.x, 0.001)] = xs.get(snappedf(o.x, 0.001), 0) + 1
        _check_eq(xs.size(), count / 5, "%d: %d rank(s)" % [count, count / 5])
        _check(xs.values().all(func(n): return n == 5), "%d: five in every rank" % count)
        _check(offsets.all(func(o): return o.x <= 0.0), "%d: further ranks stand behind, in -x" % count)
        var min_gap := INF
        for i in offsets.size():
            for j in range(i + 1, offsets.size()):
                min_gap = minf(min_gap, offsets[i].distance_to(offsets[j]))
        _check(is_equal_approx(min_gap, 1.2), "%d: neighbours 1.2 apart, so bases of radius 0.5 never overlap" % count)
        _check_eq(SquadMover.cohesion_deficit(offsets.map(func(o): return [o, 0.5])), 0.0, "%d: in cohesion" % count)
    # The fixed forces: small-base squads use the rule; the Support Squad keeps its own.
    var line: SquadData = load("res://data/forces/line_squad.tres")
    var assault: SquadData = load("res://data/forces/assault_squad.tres")
    var support: SquadData = load("res://data/forces/support_squad.tres")
    for data in [line, assault]:
        _check(FormationRules.is_small_base(data), "%s is small-base" % data.display_name)
        var expected := FormationRules.ranks_of_five(data.models.size())
        _check(range(data.models.size()).all(func(i): return data.models[i].formation_offset.is_equal_approx(expected[i])),
            "%s stands in ranks of five" % data.display_name)
    _check(not FormationRules.is_small_base(support), "the Support Squad is on larger bases")
    _check_eq(support.models.map(func(m): return m.formation_offset), [Vector2(0, 0), Vector2(0, -1.7), Vector2(0, 1.7)],
        "and keeps its formation unchanged")


func test_line_squad_deployment_band_for_player_one() -> void:
    var squad := SquadState.new(load(FIXED_SCENARIO).forces[0].create_squad_data())
    var zone := Rect2(0, 0, 8, 32)
    for case in [[Vector2(1.7, 16.0), true], [Vector2(1.6, 16.0), false], [Vector2(7.5, 16.0), true], [Vector2(7.6, 16.0), false],
            [Vector2(4.0, 2.9), true], [Vector2(4.0, 2.8), false]]:
        _check_eq(DeploymentRules.check_placement(squad, case[0], zone, Vector2(48, 32), null, []) == DeploymentRules.Result.OK,
            case[1], "Player 1's sergeant at %s is %s" % [case[0], "accepted" if case[1] else "refused"])


func test_move_keeps_cohesion_at_every_step_around_an_obstacle() -> void:
    # A block of impassable ground in front of the rank's upper flank.
    var rock := _rect_poly(12.0, 7.0, 13.0, 8.5)
    var terrain := _terrain([_piece(PackedVector2Array(), PackedVector2Array(), TerrainPiece.Cover.NONE, false, rock)])
    var squad := _rank_squad(&"p1_rank", P1, Vector2(10.0, 10.0), 10)
    var f := _terrain_move_fixture([squad], terrain)
    var result := _plan_watching_cohesion(squad, Vector2(15.0, 10.0), f, terrain)
    _check_eq(result[1], 0.0, "in cohesion at every single step of the move")
    var plan: SquadMover.Plan = result[0]
    _check(plan.leader_reached, "the leader still reaches its destination")
    _check_eq(f.movement.order_move(squad, Vector2(15.0, 10.0)), MovementRules.Result.OK, "the order itself")
    _check(CohesionRules.is_coherent(squad) and _no_overlaps([squad]), "ends in cohesion, no overlaps")
    for m in squad.get_living_models():
        _check(not terrain.base_crosses_impassable(m.position, m.position, m.get_base_radius(), 0.0), "no base inside the rock")
    _free_fixture(f)


func test_blocked_flank_holds_the_squad_in_cohesion() -> void:
    # A wall across the path of the rank's lowest model only.
    var wall := _rect_poly(11.0, 11.6, 11.5, 13.5)
    var terrain := _terrain([_piece(PackedVector2Array(), PackedVector2Array(), TerrainPiece.Cover.NONE, false, wall)])
    var squad := _rank_squad(&"p1_rank", P1, Vector2(10.0, 10.0), 5)
    var f := _terrain_move_fixture([squad], terrain)
    var result := _plan_watching_cohesion(squad, Vector2(16.0, 10.0), f, terrain)
    _check_eq(result[1], 0.0, "never out of cohesion, not even for a step")
    _check(result[2] < 1000, "and the plan ends once nothing can progress (%d model steps), not after its iteration cap" % result[2])
    _check_eq(f.movement.order_move(squad, Vector2(16.0, 10.0)), MovementRules.Result.OK, "the order is accepted")
    _check(CohesionRules.is_coherent(squad), "the squad ends in cohesion")
    # Not over-restrictive: the blocked model's neighbour gets right out to the
    # cohesion limit (1.0 edge to edge), no less.
    var blocked: ModelState = squad.get_model(4)
    var neighbour: ModelState = squad.get_model(2)
    var gap := blocked.position.distance_to(neighbour.position) - 1.0
    _check(gap > 0.99 and gap <= 1.0 + CohesionRules.EPSILON, "its neighbour stops at the 1.0 limit (gap %.4f)" % gap)
    _check(squad.board_position.x < 16.0, "so the leader stops short of its destination: %s" % squad.board_position)
    _check(f.movement.last_plan.cohesion_limited, "the plan says cohesion held it back")
    _check(not squad.movement_complete, "allowance remains")
    _check(_no_overlaps([squad]), "no bases overlap")
    _free_fixture(f)


func test_board_edge_and_other_squads_constrain_without_breaking_cohesion() -> void:
    # Along the top edge: the upper models cannot go further up, the rest keep
    # with them.
    var squad := _rank_squad(&"p1_rank", P1, Vector2(10.0, 3.0), 10)
    var blocker := _squad_at(&"p2_block", P2, [Vector2(14.0, 1.2), Vector2(14.0, 2.2)])
    var f := _terrain_move_fixture([squad, blocker])
    var result := _plan_watching_cohesion(squad, Vector2(13.0, 2.0), f)
    _check_eq(result[1], 0.0, "in cohesion at every step")
    _contact_move(f, squad, Vector2(13.0, 2.0))  # the blocker stops models next to it
    _check(CohesionRules.is_coherent(squad), "ends in cohesion")
    _check(squad.get_living_models().all(func(m): return ModelPlacement.base_on_board(m.position, m.get_base_radius(), Vector2(48, 32))),
        "every base still on the board")
    _check(_no_overlaps([squad, blocker]), "and none overlapping the other squad")
    _free_fixture(f)


func test_squad_out_of_cohesion_can_close_up_but_never_get_worse() -> void:
    # A three-model squad whose third model has strayed 4 units away.
    var squad := _squad_at(&"p1_s", P1, [Vector2(10.0, 10.0), Vector2(10.0, 11.2), Vector2(10.0, 8.8)])
    squad.place_models({2: Vector2(6.0, 8.8)})
    var f := _terrain_move_fixture([squad])
    var start := _deficit_of(squad)
    _check(start > 1.0, "it starts out of cohesion (deficit %.2f)" % start)
    var result := _plan_watching_cohesion(squad, Vector2(12.0, 10.0), f)
    _check(result[1] <= start + 0.0001, "no step is ever worse than the start (worst %.3f)" % result[1])
    f.movement.order_move(squad, Vector2(12.0, 10.0))
    _check(CohesionRules.is_coherent(squad), "the straggler closes up: back in cohesion")
    _free_fixture(f)
    # The same squad with its straggler walled in: the others may not pull away.
    var held := _squad_at(&"p1_h", P1, [Vector2(10.0, 10.0), Vector2(10.0, 11.2), Vector2(10.0, 8.8)])
    held.place_models({2: Vector2(6.0, 8.8)})
    var wall := _rect_poly(6.6, 7.0, 7.0, 10.6)
    var terrain := _terrain([_piece(PackedVector2Array(), PackedVector2Array(), TerrainPiece.Cover.NONE, false, wall)])
    var g := _terrain_move_fixture([held], terrain)
    var held_start := _deficit_of(held)
    var held_result := _plan_watching_cohesion(held, Vector2(16.0, 10.0), g, terrain)
    _check(held_result[1] <= held_start + 0.0001, "moving away from a walled-in straggler never widens the gap")
    g.movement.order_move(held, Vector2(16.0, 10.0))
    _check(_deficit_of(held) <= held_start + 0.0001, "and the order ends no worse than it began")
    _check(held.board_position.x < 16.0, "so the others stop short")
    _free_fixture(g)


func test_move_that_cannot_progress_stops_and_allows_another_order() -> void:
    # A wall right in front of every model but the leader, which has a gap.
    var upper := _rect_poly(11.0, 6.0, 11.5, 9.4)
    var lower := _rect_poly(11.0, 10.6, 11.5, 14.0)
    var terrain := _terrain([_piece(PackedVector2Array(), PackedVector2Array(), TerrainPiece.Cover.NONE, false, upper),
        _piece(PackedVector2Array(), PackedVector2Array(), TerrainPiece.Cover.NONE, false, lower)])
    var squad := _rank_squad(&"p1_rank", P1, Vector2(10.0, 10.0), 5)
    var f := _terrain_move_fixture([squad], terrain)
    _check_eq(f.movement.order_move(squad, Vector2(16.0, 10.0)), MovementRules.Result.OK, "the leader's own path is clear")
    _check(CohesionRules.is_coherent(squad), "the move ends (it does not run forever) in cohesion")
    _check(squad.board_position.x < 13.0, "the leader got only as far as cohesion allows: %s" % squad.board_position)
    _check(not squad.movement_complete and squad.get_remaining_movement() > 0.0, "allowance remains")
    var at := squad.board_position
    _check_eq(f.movement.order_move(squad, at + Vector2(-1.0, 0.0)), MovementRules.Result.OK, "a further order is still possible")
    _check(CohesionRules.is_coherent(squad), "and keeps cohesion")
    _free_fixture(f)


func test_cohesion_keeps_movement_costs_and_shaken_limits() -> void:
    # Mud across the whole frontage: every model pays double for it.
    var mud := _rect_poly(12.0, 0.0, 14.0, 32.0)
    var terrain := _terrain([_piece(mud, PackedVector2Array(), TerrainPiece.Cover.NONE, true)])
    var squad := _rank_squad(&"p1_rank", P1, Vector2(10.0, 10.0), 10)
    var f := _terrain_move_fixture([squad], terrain)
    _check_cost(MovementRules.leader_cost(squad, Vector2(14.0, 10.0), terrain), 6.0, "2 clear + 2 mud doubled = 6")
    _check_eq(f.movement.order_move(squad, Vector2(14.0, 10.0)), MovementRules.Result.OK, "the whole allowance")
    _check(squad.movement_complete and CohesionRules.is_coherent(squad), "complete, in cohesion")
    for m in squad.get_living_models():
        _check(m.movement_used <= 6.0 + 0.001, "%s paid at most its allowance (%.3f)" % [m.get_model_name(), m.movement_used])
    _free_fixture(f)
    # Shaken: half movement, enforced for every model as before.
    var shaken := _rank_squad(&"p1_shaken", P1, Vector2(10.0, 20.0), 10)
    var g := _terrain_move_fixture([shaken])
    shaken.morale_status = SquadState.MoraleStatus.SHAKEN
    shaken.begin_turn_movement(MovementRules.allowance_for(shaken.data) * MoraleRules.movement_factor(shaken))
    _check_eq(shaken.movement_allowance, 3.0, "Shaken: 3")
    _check_eq(g.movement.order_move(shaken, Vector2(13.1, 20.0)), MovementRules.Result.OUT_OF_RANGE, "3.1 is too far")
    _check_eq(g.movement.order_move(shaken, Vector2(13.0, 20.0)), MovementRules.Result.OK, "3 is allowed")
    _check(shaken.movement_complete and CohesionRules.is_coherent(shaken), "complete, in cohesion")
    _check(shaken.get_living_models().all(func(m): return m.movement_used <= 3.0 + 0.001), "no model exceeded 3")
    _free_fixture(g)


func test_feedback_says_when_cohesion_held_a_squad_back() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var plan := SquadMover.Plan.new()
    plan.cohesion_limited = true
    main.movement.last_plan = plan
    main.hud._on_move_ordered(line, line.board_position, line.board_position)
    _check(_latest(main).ends_with("; held back to keep cohesion"), "the move report says why: %s" % _latest(main))
    main.queue_free()
    await process_frame


# --- Cohesion along a whole step (PR #37 follow-up) ---

## Bases [centre, radius 0.5] at `points` shifted by `origin`.
func _small_bases(points: Array, origin := Vector2.ZERO) -> Array:
    return points.map(func(p): return [origin + p, 0.5])


## The squad's deficit with one base at `at` and the others `fixed`.
func _deficit_at(at: Vector2, fixed: Array) -> float:
    var bases := [[at, 0.5]]
    bases.append_array(fixed)
    return SquadMover.cohesion_deficit(bases)


## Two groups of models joined only by one moving model M, which walks along
## y = 0 (local). Upper group: a1 at (0, 1.5) and a2 at (`a2_x`, 1.5), linked
## to each other only through a3 above them. Lower group: a file at y -1.3 that
## M stays linked to all the way. M's link to the upper group passes from a1
## to a2 as it walks: M reaches a1 up to x 1.3244, and a2 from a2_x - 1.3244.
func _handover_layout(a2_x: float) -> Array:
    return [Vector2(0.0, 1.5), Vector2(a2_x, 1.5), Vector2(a2_x * 0.5, 2.8),
        Vector2(-0.6, -1.3), Vector2(0.6, -1.3), Vector2(1.8, -1.3), Vector2(3.0, -1.3)]


func test_cohesion_deficit_can_dip_within_one_step() -> void:
    # With a2 at x 2.8, M reaches neither a1 nor a2 between x 1.3244 and
    # 1.4756: a gap narrower than one 0.2 step.
    var fixed := _small_bases(_handover_layout(2.8))
    var from := Vector2(1.3, 0.0)
    var to := Vector2(1.5, 0.0)
    _check_eq(_deficit_at(from, fixed), 0.0, "in cohesion where the step starts (linked to a1)")
    _check_eq(_deficit_at(to, fixed), 0.0, "and where it ends (linked to a2)")
    _check(_deficit_at(Vector2(1.4, 0.0), fixed) > 0.04, "but not in between: the deficit is not monotone along the step")
    var reach := SquadMover.cohesive_reach(from, to, 0.5, fixed, 0.0)
    var stop := from.lerp(to, reach)
    _check(stop.x <= 1.3245 and stop.x > 1.32, "the step is cut where a1's link ends, not allowed across the gap (x %.5f)" % stop.x)
    var worst := 0.0
    for i in 101:
        worst = maxf(worst, _deficit_at(from.lerp(stop, i / 100.0), fixed))
    _check(worst <= 0.00001, "in cohesion all along the part it allows (worst %.6f)" % worst)
    _check_eq(SquadMover.cohesive_reach(stop, to, 0.5, fixed, 0.0) * stop.distance_to(to) < SquadMover.MIN_PROGRESS, true,
        "and from there no further progress is allowed along y = 0")


func test_cohesive_reach_allows_a_handover_between_links() -> void:
    # With a2 at x 2.5, M reaches both a1 and a2 between x 1.1756 and 1.3244,
    # so passing its link from one to the other is legitimate.
    var fixed := _small_bases(_handover_layout(2.5))
    var from := Vector2(1.2, 0.0)
    var to := Vector2(1.4, 0.0)
    _check(_deficit_at(Vector2(1.4, 0.0), fixed) == 0.0 and _deficit_at(from, fixed) == 0.0, "both ends in cohesion")
    _check(SquadMover.cohesive_reach(from, Vector2(1.4, 0.0), 0.5, [[Vector2(0.0, 1.5), 0.5]] + fixed.slice(3), 0.0) < 1.0,
        "(without a2, the same step would be cut: it leaves a1's reach)")
    _check_eq(SquadMover.cohesive_reach(from, to, 0.5, fixed, 0.0), 1.0, "the whole step is allowed: a2 is already in reach")


func test_cohesive_reach_keeps_the_deficit_within_bounds_along_the_whole_step() -> void:
    # The invariant, on many random layouts and steps: everywhere along the
    # part of a step that cohesive_reach allows, the deficit stays within the
    # allowance. Includes layouts out of cohesion and steps longer than STEP.
    var rng := RandomNumberGenerator.new()
    rng.seed = 4242
    var cut := 0
    var dips := 0
    for case in 300:
        var points := [Vector2.ZERO]
        for i in rng.randi_range(2, 6):
            var anchor: Vector2 = points[rng.randi_range(0, points.size() - 1)]
            var p := anchor + Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(1.05, 2.6)
            if points.all(func(q): return q.distance_to(p) >= 1.0):
                points.append(p)
        var fixed := _small_bases(points.slice(1))
        var from: Vector2 = points[0]
        var to := from + Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(0.05, 0.6)
        var allowed := _deficit_at(from, fixed)
        allowed += 0.000001 if allowed > 0.0 else 0.0
        var reach := SquadMover.cohesive_reach(from, to, 0.5, fixed, allowed)
        if reach < 1.0:
            cut += 1
        var worst := 0.0
        var dipped := false
        for i in 201:
            var at := from.lerp(to, i / 200.0)
            var d := _deficit_at(at, fixed)
            if i / 200.0 <= reach:
                worst = maxf(worst, d - allowed)
            dipped = dipped or d > allowed + 0.00001
        if dipped and _deficit_at(to, fixed) <= allowed:
            dips += 1  # an end-only check would have accepted this step
        if worst > 0.00001:
            _check(false, "case %d: deficit %.6f over the allowance inside the allowed part" % [case, worst])
            return
    _check(true, "300 random steps: never over the allowance along the allowed part")
    _check(cut > 20, "the cases include cut steps (%d)" % cut)
    print("    (random steps cut: %d; steps an end-only check would have let through a dip: %d)" % [cut, dips])


## A squad whose followers stand still (their slots are where they stand
## relative to `destination`), so that only the leader, at `start`, moves.
func _lone_mover_squad(start: Vector2, followers: Array, destination: Vector2) -> SquadState:
    var models := [["M0", null, Vector2.ZERO]]
    for i in followers.size():
        models.append(["M%d" % (i + 1), null, followers[i] - destination])
    var squad := _make_shooter(&"p1_handover", P1, start, models)
    var living := squad.get_living_models()
    living[0].position = start
    for i in followers.size():
        living[i + 1].position = followers[i]
    return squad


## Plans `squad`'s move and checks cohesion at points all along the leader's
## straight path, not only where each step ends. Returns [plan, worst, leader].
func _plan_sweeping_cohesion(squad: SquadState, destination: Vector2, f: Dictionary) -> Array:
    var leader := squad.get_leader()
    var fixed := []
    for m in squad.get_living_models():
        if m != leader:
            fixed.append([m.position, m.get_base_radius()])
    var trail := [leader.position]
    var observer := func(positions: Dictionary) -> void:
        if positions[leader.model_id] != trail.back():
            trail.append(positions[leader.model_id])
    var plan := SquadMover.plan_move(squad, destination, f.battle.get_squads(), null, Vector2(48.0, 32.0), observer)
    var worst := 0.0
    for k in range(1, trail.size()):
        for i in 41:
            worst = maxf(worst, _deficit_at((trail[k - 1] as Vector2).lerp(trail[k], i / 40.0), fixed))
    return [plan, worst, plan.position_of(leader)]


func test_a_moving_model_cannot_jump_a_gap_in_its_cohesion_links() -> void:
    # The leader's link to the upper group passes from a1 to a2 with a gap
    # (x 1.3244 to 1.4756) where it reaches neither. One 0.2 step (1.3 to 1.5)
    # spans the gap with both ends in cohesion. There is no way round, so it
    # must stop at the gap's near side.
    var o := Vector2(20.0, 16.0)
    var followers := _handover_layout(2.8).map(func(p): return o + p)
    var squad := _lone_mover_squad(o + Vector2(1.3, 0.0), followers, o + Vector2(2.5, 0.0))
    var f := _terrain_move_fixture([squad])
    _check(CohesionRules.is_coherent(squad), "the squad starts in cohesion")
    var result := _plan_sweeping_cohesion(squad, o + Vector2(2.5, 0.0), f)
    var stop: Vector2 = result[2] - o
    _check(stop.x <= 1.3245, "the leader stops before the gap, not past it (x %.4f)" % stop.x)
    _check(stop.x > 1.32, "but goes right up to it")
    _check(result[1] <= 0.0001, "in cohesion all along its path (worst %.6f)" % result[1])
    _check((result[0] as SquadMover.Plan).cohesion_limited, "the plan reports cohesion held it back")
    _free_fixture(f)


func test_a_moving_model_hands_its_cohesion_link_over_when_both_are_in_reach() -> void:
    # The same, but with a2 at 2.5 M reaches both between x 1.1756 and 1.3244,
    # so the leader passes from a1's reach to a2's and arrives.
    var o := Vector2(20.0, 16.0)
    var followers := _handover_layout(2.5).map(func(p): return o + p)
    var squad := _lone_mover_squad(o + Vector2(1.0, 0.0), followers, o + Vector2(2.4, 0.0))
    var f := _terrain_move_fixture([squad])
    _check(CohesionRules.is_coherent(squad), "the squad starts in cohesion")
    var result := _plan_sweeping_cohesion(squad, o + Vector2(2.4, 0.0), f)
    _check((result[2] as Vector2).distance_to(o + Vector2(2.4, 0.0)) <= ModelPlacement.CONTACT_TOLERANCE,
        "the leader reaches its destination: %s" % (result[2] - o))
    _check(result[1] <= 0.0001, "in cohesion all along its path (worst %.6f)" % result[1])
    _check(not (result[0] as SquadMover.Plan).cohesion_limited, "nothing held it back")
    _free_fixture(f)


# --- Movement congestion: slot matching, detours and waiting on squad-mates ---

## A squad from `positions` (the first is the leader), each model's formation
## slot given by `slots` (default: the 5 x N ranks), Movement 6.
func _placed_squad(id: StringName, player: int, positions: Array, slots: Array = []) -> SquadState:
    var offsets: Array = slots if not slots.is_empty() else FormationRules.ranks_of_five(positions.size())
    var models := []
    for i in positions.size():
        models.append(["M%d" % i, null, offsets[i]])
    var squad := _make_shooter(id, player, positions[0], models)
    squad.data.profile.movement = 6.0
    var living := squad.get_living_models()
    for i in positions.size():
        living[i].position = positions[i]
    return squad


## Plans `squad`'s voluntary move and checks every intermediate state: no
## model jumps more than one step, no base overlaps another (own squad or
## any other), the cohesion deficit never exceeds its value at the start, and
## each model's cost is the length of the path it was seen to travel.
## Returns [plan, list of violations].
func _plan_checking_steps(squad: SquadState, destination: Vector2, f: Dictionary) -> Array:
    var radii := {}
    var prev := {}
    var travelled := {}
    for m in squad.get_living_models():
        radii[m.model_id] = m.get_base_radius()
        prev[m.model_id] = m.position
        travelled[m.model_id] = 0.0
    var others := []
    for s in f.battle.get_squads():
        if s != squad:
            for m in s.get_living_models():
                others.append([m.position, m.get_base_radius()])
    var start := _deficit_of(squad)
    var bad := []
    var observer := func(positions: Dictionary) -> void:
        var bases := []
        for id in positions:
            var p: Vector2 = positions[id]
            var jump := p.distance_to(prev[id])
            if jump > SquadMover.STEP + SquadMover.MIN_PROGRESS + 0.0001:
                bad.append("model %d jumped %.4f" % [id, jump])
            travelled[id] += jump
            prev[id] = p
            bases.append([p, radii[id]])
            for o in others:
                if p.distance_to(o[0]) < radii[id] + o[1] - ModelPlacement.CONTACT_TOLERANCE:
                    bad.append("model %d overlaps another squad at %s" % [id, o[0]])
        for i in bases.size():
            for j in range(i + 1, bases.size()):
                if (bases[i][0] as Vector2).distance_to(bases[j][0]) < bases[i][1] + bases[j][1] - ModelPlacement.CONTACT_TOLERANCE:
                    bad.append("squad-mates overlap at %s" % bases[i][0])
        if SquadMover.cohesion_deficit(bases) > start + 0.000002:
            bad.append("cohesion deficit rose to %.6f from %.6f" % [SquadMover.cohesion_deficit(bases), start])
    var plan := SquadMover.plan_move(squad, destination, f.battle.get_squads(), null, Vector2(48.0, 32.0), observer)
    for m in squad.get_living_models():
        # A step's straight part and its slide are seen as one straight jump,
        # so the path paid for may exceed the jumps seen by a hair per step.
        if plan.cost_of(m) < travelled[m.model_id] - 0.0001 or plan.cost_of(m) > travelled[m.model_id] + 0.01:
            bad.append("model %d paid %.4f for a path of %.4f" % [m.model_id, plan.cost_of(m), travelled[m.model_id]])
        if plan.cost_of(m) > squad.movement_allowance + MovementRules.EPSILON:
            bad.append("model %d paid %.4f, beyond its allowance" % [m.model_id, plan.cost_of(m)])
    return [plan, bad]


func test_slot_matching_keeps_each_model_its_own_slot_in_formation() -> void:
    # A squad standing in its formation that simply moves: every model keeps
    # its own slot (a pure translation is the unique best match), so ordinary
    # moves are unchanged.
    for player in [P1, P2]:
        var squad := _rank_squad(&"line", player, Vector2(24.0, 16.0), 10)
        var leader := squad.get_leader()
        for angle in range(0, 360, 45):
            var dest := Vector2(24.0, 16.0) + Vector2.from_angle(deg_to_rad(angle)) * 4.0
            var targets := SquadMover.assign_slots(squad, dest)
            var own := squad.get_living_models().all(func(m):
                return (targets[m.model_id] as Vector2).is_equal_approx(dest + m.get_formation_slot() - leader.get_formation_slot()))
            _check(own, "player %d, moving at %d degrees: every model keeps its own slot" % [player, angle])


## A Line Squad of `count` models deployed with its formation turned by
## `steps` rotation steps, as DeploymentController.place leaves it.
func _deployed_rank_squad(squad_id: StringName, player: int, at: Vector2, count: int, steps: int) -> SquadState:
    var squad := _rank_squad(squad_id, player, at, count)
    var positions := DeploymentRules.formation_positions(squad, at, steps)
    for model in positions:
        model.position = positions[model]
    squad.facing_degrees = DeploymentRules.facing_degrees(steps)
    return squad


func test_slot_matching_keeps_a_rotated_formation_turned() -> void:
    # A squad turned at deployment heads for its formation turned the same
    # way: at every facing, every model keeps its own place relative to the
    # leader, so a pure move is still a pure translation.
    for steps in DeploymentRules.STEPS_PER_TURN:
        var squad := _deployed_rank_squad(&"line", P1, Vector2(24.0, 16.0), 10, steps)
        var leader := squad.get_leader()
        var bad := []
        for angle in range(0, 360, 45):
            var dest := leader.position + Vector2.from_angle(deg_to_rad(angle)) * 4.0
            var targets := SquadMover.assign_slots(squad, dest)
            for m in squad.get_living_models():
                if not (targets[m.model_id] as Vector2).is_equal_approx(dest + m.position - leader.position):
                    bad.append("model %d at %d degrees" % [m.model_id, angle])
        _check_eq(bad, [], "facing %d: every model keeps its place relative to the leader" % squad.facing_degrees)


func test_formation_offset_is_unchanged_at_facing_zero() -> void:
    # Unrotated squads (facing 0, or a whole turn) move exactly as before.
    var squad := _rank_squad(&"line", P1, Vector2(24.0, 16.0), 10)
    var leader := squad.get_leader()
    for facing in [0, 360]:
        squad.facing_degrees = facing
        var same := squad.get_living_models().all(func(m):
            return SquadMover.formation_offset(squad, m) == m.get_formation_slot() - leader.get_formation_slot())
        _check(same, "facing %d: the formation offsets are exactly the unrotated ones" % facing)


func test_a_rotated_squad_keeps_its_orientation_when_it_moves() -> void:
    # The bug this fixes: a squad turned at deployment re-formed unrotated on
    # its first move. It now arrives in the same layout it stood in, turned
    # to its facing, every step legal and in cohesion. Nothing else changes:
    # the leader still pays the same distance for the same order.
    for steps in [3, 6, 12, 18]:  # 45, 90, 180 and 270 degrees
        var squad := _deployed_rank_squad(&"line", P1, Vector2(24.0, 16.0), 10, steps)
        var leader := squad.get_leader()
        var before := {}
        for m in squad.get_living_models():
            before[m.model_id] = m.position - leader.position
        var dest := leader.position + Vector2(3.0, 1.0)
        var f := _terrain_move_fixture([squad])
        var result := _plan_checking_steps(squad, dest, f)
        var plan: SquadMover.Plan = result[0]
        var facing := squad.facing_degrees
        _check_eq(result[1], [], "facing %d: every step legal, in cohesion and paid for" % facing)
        _check(plan.leader_reached, "facing %d: the leader arrives" % facing)
        _check_eq(plan.fell_short, [] as Array[ModelState], "facing %d: every model reaches its slot" % facing)
        _check(is_equal_approx(plan.cost_of(leader), Vector2(3.0, 1.0).length()), "facing %d: the leader pays its straight path" % facing)
        var kept := squad.get_living_models().all(func(m):
            return (plan.position_of(m) - plan.position_of(leader)).distance_to(before[m.model_id]) <= ModelPlacement.CONTACT_TOLERANCE)
        _check(kept, "facing %d: the squad keeps its turned layout after the move" % facing)
        _check_eq(squad.facing_degrees, facing, "facing %d: the move does not change the facing" % facing)
        _free_fixture(f)


func test_slot_matching_fills_every_slot_once_at_least_total_squared_distance() -> void:
    # Five models scattered: the leader takes the destination, the four
    # followers fill the four other slots, once each, and no other way of
    # filling them has a smaller total of squared distances (all 24 checked).
    var squad := _placed_squad(&"five", P1, [Vector2(20.0, 16.0), Vector2(23.1, 14.9), Vector2(18.2, 17.4),
        Vector2(21.6, 18.8), Vector2(19.4, 13.7)])
    var dest := Vector2(22.0, 15.0)
    var targets := SquadMover.assign_slots(squad, dest)
    var leader := squad.get_leader()
    _check_eq(targets[leader.model_id], dest, "the leader heads for its destination")
    var followers := squad.get_living_models().filter(func(m): return m != leader)
    var slots := followers.map(func(m): return dest + m.get_formation_slot() - leader.get_formation_slot())
    var used := followers.map(func(m): return targets[m.model_id])
    _check(used.all(func(t): return slots.count(t) == 1) and slots.all(func(s): return used.count(s) == 1),
        "each slot is filled exactly once, and only the formation's slots")
    var matched := 0.0
    for m in followers:
        matched += m.position.distance_squared_to(targets[m.model_id])
    var best := INF
    for perm in _permutations([0, 1, 2, 3]):
        var total := 0.0
        for i in 4:
            total += followers[i].position.distance_squared_to(slots[perm[i]])
        best = minf(best, total)
    _check(is_equal_approx(matched, best), "the match has the least total of squared distances (%.4f, best %.4f)" % [matched, best])
    _check_eq(SquadMover.assign_slots(squad, dest), targets, "and the same positions always give the same match")


func _permutations(items: Array) -> Array:
    if items.size() <= 1:
        return [items]
    var result := []
    for i in items.size():
        var rest := items.duplicate()
        rest.remove_at(i)
        for tail in _permutations(rest):
            result.append([items[i]] + tail)
    return result


func test_a_squad_out_of_formation_no_longer_walls_itself_off() -> void:
    # Same-squad congestion: a Line Squad standing in a 5 x 2 block (turned
    # from its 2 x 5 ranks) re-forms as it moves. Each model used to head for
    # its own slot across the others' paths; those that arrived first walled
    # the rest off, and the leader stopped behind a squad-mate. Matched to the
    # nearest slots, the whole squad now arrives.
    for dest in [Vector2(10.0, 13.0), Vector2(12.0, 12.0)]:
        var positions := []
        for i in 10:
            positions.append(Vector2(10.0 - 1.2 * (i % 5), 10.0 + 1.2 * (i / 5)))
        var squad := _placed_squad(&"line", P1, positions)
        var f := _terrain_move_fixture([squad])
        var result := _plan_checking_steps(squad, dest, f)
        var plan: SquadMover.Plan = result[0]
        _check_eq(result[1], [], "to %s: every step legal, in cohesion and paid for" % dest)
        _check(plan.leader_reached, "to %s: the leader arrives" % dest)
        _check_eq(plan.fell_short, [] as Array[ModelState], "to %s: every model reaches a slot" % dest)
        _free_fixture(f)


func test_a_model_waits_for_a_squad_mate_in_its_way() -> void:
    # Movement order: F and M are level along the squad's heading, so F (the
    # lower id) moves first, straight at M, which stands on F's slot and has
    # not moved yet. Head-on, F cannot slide. It used to stop for good, and
    # cohesion then held M back with it. Now F waits a step for M to move on.
    var squad := _placed_squad(&"trio", P1, [Vector2(10.0, 10.0), Vector2(11.0, 11.0), Vector2(11.0, 12.0)],
        [Vector2.ZERO, Vector2(0.0, 2.0), Vector2(0.0, 3.2)])
    var f := _terrain_move_fixture([squad])
    _check(CohesionRules.is_coherent(squad), "the squad starts in cohesion")
    var targets := SquadMover.assign_slots(squad, Vector2(11.0, 10.0))
    _check_eq([targets[1], targets[2]], [Vector2(11.0, 12.0), Vector2(11.0, 13.2)], "F's slot is where M stands")
    var result := _plan_checking_steps(squad, Vector2(11.0, 10.0), f)
    var plan: SquadMover.Plan = result[0]
    _check_eq(result[1], [], "every step legal, in cohesion and paid for")
    _check_eq(plan.fell_short, [] as Array[ModelState], "F waited for M, then both reached their slots")
    _check(not plan.cohesion_limited, "nothing was held back by cohesion")
    _free_fixture(f)


func test_the_leader_steps_round_its_own_squad_mate() -> void:
    # The leader's ordered line is checked against other squads and terrain,
    # not its own squad. A squad-mate stands across it (it reaches its own
    # slot at once and stops). The leader cannot slide, so it used to stop in
    # contact; it may now step round its own squad-mate, and arrives.
    var squad := _placed_squad(&"pair", P1, [Vector2(10.1, 10.0), Vector2(12.0, 10.3)],
        [Vector2.ZERO, Vector2(-1.9, 0.3)])
    var f := _terrain_move_fixture([squad])
    _check(CohesionRules.is_coherent(squad), "the pair starts in cohesion")
    _check(ModelPlacement.path_hits_base(Vector2(10.1, 10.0), Vector2(14.0, 10.0), 0.5, Vector2(12.1, 10.3), 0.5, 0.0),
        "the leader's straight line crosses its squad-mate's slot")
    _check_eq(f.movement.order_move(squad, Vector2(14.0, 10.0)), MovementRules.Result.OK, "the order is accepted")
    _check_eq(squad.get_leader().position, Vector2(14.0, 10.0), "the leader arrives, round its squad-mate")
    _check(_no_overlaps([squad]) and CohesionRules.is_coherent(squad), "no overlap, in cohesion")
    _free_fixture(f)


func test_a_dispersed_squad_beside_an_enemy_re_forms_without_touching_it() -> void:
    # Opposing-squad case (from the randomized congestion benchmark): a Line
    # Squad scattered after combat, with an enemy rank just beyond its
    # destination. It used to leave nine models short, the leader among them.
    var squad := _placed_squad(&"line", P1, [Vector2(21.90654, 15.71603), Vector2(23.38103, 15.26617),
        Vector2(20.75991, 16.35859), Vector2(22.87224, 16.86329), Vector2(23.92898, 16.51615), Vector2(24.02057, 14.0783),
        Vector2(25.10651, 13.18253), Vector2(25.13181, 11.44125), Vector2(22.89901, 14.30218), Vector2(24.83267, 9.908436)])
    var enemy := _rank_squad(&"enemy", P2, Vector2(27.43147, 15.3759), 5)
    var f := _terrain_move_fixture([squad, enemy])
    _check(CohesionRules.is_coherent(squad), "the squad starts in cohesion")
    var result := _plan_checking_steps(squad, Vector2(24.22923, 16.31688), f)
    var plan: SquadMover.Plan = result[0]
    _check_eq(result[1], [], "every step legal (never overlapping the enemy), in cohesion and paid for")
    _check(plan.leader_reached, "the leader arrives")
    _check_eq(plan.fell_short, [] as Array[ModelState], "and so does every other model")
    _free_fixture(f)


func test_a_squad_blocked_by_an_enemy_stops_short_in_contact() -> void:
    # Opposing-squad case that is not improved: an enemy rank stands on part
    # of the Line Squad's destination, so some slots are behind or under it.
    # Those models stop in contact; nothing overlaps, cohesion holds, and the
    # models whose way is clear still arrive.
    var squad := _rank_squad(&"line", P1, Vector2(10.0, 10.0), 10)
    var enemy := _rank_squad(&"enemy", P2, Vector2(14.0, 14.0), 5)
    var f := _terrain_move_fixture([squad, enemy])
    var result := _plan_checking_steps(squad, Vector2(16.0, 10.0), f)
    var plan: SquadMover.Plan = result[0]
    _check_eq(result[1], [], "every step legal, in cohesion and paid for")
    _check(plan.leader_reached, "the leader's own line is clear, and it arrives")
    _check(plan.fell_short.size() > 0 and plan.fell_short.size() < 10, "some models fall short (%d), not all" % plan.fell_short.size())
    for m in plan.fell_short:
        var p: Vector2 = plan.position_of(m)
        var touching := enemy.get_living_models().any(func(e): return p.distance_to(e.position) <= 1.0 + 0.01) \
            or squad.get_living_models().any(func(o): return o != m and p.distance_to(plan.position_of(o)) <= 1.0 + 0.01)
        _check(touching or plan.cost_of(m) >= 6.0 - 0.01, "model %d stops against something, or with its allowance spent: %s" % [m.model_id, p])
    _free_fixture(f)


func test_a_slide_never_snaps_past_its_checks() -> void:
    # A slide does not point at the target. Snapping onto the target after a
    # slide skipped the checks on that jump; with slot matching this left a
    # squad-mate overlapped by 0.0003 here (from the randomized benchmark).
    var squad := _placed_squad(&"line", P1, [Vector2(32.37888336, 19.08483124), Vector2(31.69991684, 17.88759804),
        Vector2(33.43607712, 18.70367432), Vector2(30.77811050, 19.79249191),
        Vector2(30.51110077, 17.62049484), Vector2(34.85785294, 18.41510963),
        Vector2(32.66681290, 20.48782539), Vector2(30.22599411, 20.65555000),
        Vector2(29.70547295, 22.20151901), Vector2(28.99351311, 22.92236328)])
    var enemy := _placed_squad(&"enemy", P2, [Vector2(37.29217911, 12.49950027), Vector2(37.29217911, 11.29950047),
        Vector2(37.29217911, 13.69950008), Vector2(37.29217911, 10.09950066),
        Vector2(37.29217911, 14.89949989)])
    var f := _terrain_move_fixture([squad, enemy])
    var result := _plan_checking_steps(squad, Vector2(28.06890488, 14.91924286), f)
    _check_eq(result[1], [], "every step legal, in cohesion and paid for")
    _free_fixture(f)


func test_a_fall_back_slide_never_snaps_into_a_base() -> void:
    # The same for forced moves. The follower's fall-back target lies 0.0003
    # inside contact with an enemy base beside its line, so it meets that base
    # nearly tangentially just short of the target and slides. The slide's
    # snap onto the target skipped the checks and left it overlapping by
    # 0.0003. (Charges and consolidation aim at enemy model centres, which a
    # slide can never come within a step of, so their snap cannot fire.)
    var board := Vector2(48.0, 32.0)
    var runner := _placed_squad(&"runner", P1, [Vector2(10.0, 10.0), Vector2(10.0, 12.0)],
        [Vector2.ZERO, Vector2(0.0, 2.0)])
    var post := _placed_squad(&"post", P2, [Vector2(15.0, 11.0003)])
    var post_at := post.get_leader().position
    var overlaps := [0]
    var observer := func(positions: Dictionary) -> void:
        for id in positions:
            if ModelPlacement.bases_overlap(positions[id], 0.5, post_at, 0.5) \
                    or ModelPlacement.bases_overlap(positions[id], 0.5, positions[1 - id], 0.5):
                overlaps[0] += 1
    var plan := SquadMover.plan_shift(runner, Vector2.RIGHT, 5.0, [runner, post], null, board, observer)
    var follower := runner.get_model(1)
    _check_eq(overlaps[0], 0, "no intermediate position overlaps a base")
    var gap := plan.position_of(follower).distance_to(post_at) - 1.0
    _check(gap >= -ModelPlacement.CONTACT_TOLERANCE, "the follower ends in contact, not overlapping: gap %.7f" % gap)
    _check(not plan.reached[follower.model_id], "its target is inside contact, so it falls short of it")
    _check(plan.reached[runner.get_leader().model_id], "the leader's line is clear, and it arrives")


func test_a_detour_step_never_snaps_onto_the_target() -> void:
    # A detour step is turned away from the target, so it must not snap onto
    # it either: here that would have jumped a model 0.9 into a squad-mate
    # (from the randomized benchmark: a squad in formation between an enemy
    # rank and a friendly one).
    var squad := _placed_squad(&"line", P1, [Vector2(37.05155945, 11.31155777), Vector2(37.05155945, 10.11155796),
        Vector2(37.05155945, 12.51155758), Vector2(37.05155945, 8.91155815), Vector2(37.05155945, 13.71155739),
        Vector2(35.85155869, 11.31155777), Vector2(35.85155869, 10.11155796),
        Vector2(35.85155869, 12.51155758), Vector2(35.85155869, 8.91155815), Vector2(35.85155869, 13.71155739)])
    var enemy := _placed_squad(&"enemy", P2, [Vector2(30.83870316, 6.10749531), Vector2(30.83870316, 4.90749550), Vector2(30.83870316, 7.30749512),
        Vector2(30.83870316, 3.70749521), Vector2(30.83870316, 8.50749588)])
    var friend := _placed_squad(&"friend", P1, [Vector2(30.79624176, 16.86197853), Vector2(30.79624176, 15.66197872),
        Vector2(30.79624176, 18.06197929), Vector2(30.79624176, 14.46197891),
        Vector2(30.79624176, 19.26197815)])
    var f := _terrain_move_fixture([squad, enemy, friend])
    var result := _plan_checking_steps(squad, Vector2(31.91821098, 9.18743992), f)
    _check_eq(result[1], [], "every step legal, in cohesion and paid for")
    _free_fixture(f)


func test_the_final_step_checks_the_jump_onto_its_target() -> void:
    # A full step may end inside the rounding band of contact. The jump from
    # there onto the target skipped the checks, and could go just past the band
    # (from a computer match: two Levy models 0.00001 too close).
    var tolerance := ModelPlacement.CONTACT_TOLERANCE
    var squad := _placed_squad(&"line", P1, [Vector2(1.0, 1.0), Vector2(2.1, 1.0)])
    var mover := SquadMover._Mover.new()
    mover.model = squad.get_leader()
    mover.radius = 0.5
    mover.position = Vector2(1.0, 1.0)
    mover.target = Vector2(1.1 + 1.6 * tolerance, 1.0)
    mover.budget = 5.0
    var mate := SquadMover._Mover.new()
    mate.model = squad.get_model(1)
    mate.radius = 0.5
    mate.position = Vector2(2.1, 1.0)
    var step := Vector2(0.1 + 0.8 * tolerance, 0.0)
    SquadMover._try(mover, step, [mover, mate], [mate], [], null, Vector2(48.0, 32.0), true)
    _check(mover.position.x > 1.09, "it takes the step")
    _check(not ModelPlacement.bases_overlap(mover.position, 0.5, mate.position, 0.5),
        "and never ends on its squad-mate: gap %.7f" % (mover.position.distance_to(mate.position) - 1.0))


func test_preview_and_order_agree_for_a_re_forming_squad() -> void:
    # Slot matching, detours and waiting are part of the one plan that both
    # the drag preview and the order use: the preview shows exactly where
    # each model will end, and changes nothing.
    var positions := []
    for i in 10:
        positions.append(Vector2(10.0 - 1.2 * (i % 5), 10.0 + 1.2 * (i / 5)))
    var squad := _placed_squad(&"line", P1, positions)
    var f := _terrain_move_fixture([squad])
    var preview: MovementController.MovePreview = f.movement.preview_move(squad, Vector2(12.0, 12.0))
    _check_eq(preview.result, MovementRules.Result.OK, "the preview is valid")
    _check(squad.get_living_models().all(func(m): return m.position == positions[m.model_id]), "the preview moves nothing")
    _check_eq(f.movement.order_move(squad, Vector2(12.0, 12.0)), MovementRules.Result.OK, "the order is accepted")
    for m in squad.get_living_models():
        _check_eq(m.position, preview.plan.position_of(m), "model %d ends where the preview showed" % m.model_id)
        var path: PackedVector2Array = preview.paths[m.model_id]
        _check_eq(path[path.size() - 1], m.position, "and its previewed path ends there too")
    _free_fixture(f)


# --- Moving through friendly squads ---

const BOARD := Vector2(48.0, 32.0)


func _rank(id: StringName, player: int, x: float) -> SquadState:
    var points := []
    for i in 9:
        points.append(Vector2(x, 6.0 + i))
    return _formation(id, player, points)


func test_squad_moves_through_a_friendly_squad() -> void:
    var squad := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(10.0, 11.2), Vector2(8.8, 10.0), Vector2(8.8, 11.2)])
    var friend := _rank(&"p1_b", P1, 12.0)
    var f := _terrain_move_fixture([squad, friend])
    var preview: MovementController.MovePreview = f.movement.preview_move(squad, Vector2(15.0, 10.0))
    _check_eq(f.movement.order_move(squad, Vector2(15.0, 10.0)), MovementRules.Result.OK, "the line through a friendly squad is legal")
    _check(f.movement.last_plan.fell_short.is_empty(), "every model gets through to its slot")
    for m in squad.get_living_models():
        _check(absf(m.movement_used - 5.0) < 0.001, "model %d pays for the distance, no more: %s" % [m.model_id, m.movement_used])
        _check_eq(preview.plan.position_of(m), m.position, "as previewed")
        var path: PackedVector2Array = preview.paths[m.model_id]
        _check_eq(path[path.size() - 1], m.position, "along the previewed path")
    _check(CohesionRules.is_coherent(squad) and _no_overlaps([squad, friend]), "in cohesion, overlapping nobody")
    _check_eq(friend.board_position, Vector2(12.0, 6.0), "the friendly squad does not move")
    _free_fixture(f)


func test_no_model_may_end_on_a_friendly_model() -> void:
    var squad := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var friend := _rank(&"p1_b", P1, 12.0)
    var f := _terrain_move_fixture([squad, friend])
    _check_eq(f.movement.order_move(squad, Vector2(12.5, 10.0)), MovementRules.Result.ENDS_ON_FRIEND, "not onto a friendly model")
    _check_eq(squad.board_position, Vector2(10.0, 10.0), "a refused order moves nothing")
    _check_eq(f.movement.order_move(squad, Vector2(13.0, 10.0)), MovementRules.Result.OK, "but up against its far side")
    _check_eq(squad.board_position, Vector2(13.0, 10.0), "it arrives")
    _free_fixture(f)
    # A move that cannot get clear stops at the near side: 2.2 lands on them.
    var runner := _formation(&"p1_r", P1, [Vector2(10.0, 10.0)])
    var plan := SquadMover.plan_shift(runner, Vector2.RIGHT, 2.2, [friend], null, BOARD)
    _check(plan.position_of(runner.get_leader()).distance_to(Vector2(11.0, 10.0)) < 0.001,
        "it stops in contact, at the last free spot: %s" % plan.position_of(runner.get_leader()))
    _check(not plan.leader_reached, "and is reported short")


func test_first_friend_passed_second_friend_stops() -> void:
    var runner := _formation(&"p1_r", P1, [Vector2(10.0, 10.0)])
    var near := _rank(&"p1_b", P1, 12.0)
    var far := _rank(&"p1_c", P1, 15.0)
    var plan := SquadMover.plan_shift(runner, Vector2.RIGHT, 5.5, [near, far], null, BOARD)
    _check(plan.position_of(runner.get_leader()).distance_to(Vector2(14.0, 10.0)) < 0.001,
        "through the first, stopped by the one it would end on: %s" % plan.position_of(runner.get_leader()))


func test_charge_fall_back_and_consolidation_pass_through_friends() -> void:
    var squad := _formation(&"p1_a", P1, [Vector2(10.0, 10.0), Vector2(10.0, 11.5)])
    var friend := _rank(&"p1_b", P1, 11.0)
    var enemy := _formation(&"p2_e", P2, [Vector2(13.0, 10.0), Vector2(13.0, 11.5)])
    var squads := [squad, friend, enemy]
    var charge := SquadMover.plan_charge(squad, enemy, 7.0, squads, null, BOARD)
    var consolidation := SquadMover.plan_consolidate(squad, squad.get_living_models(), enemy, 2.0, squads, null, BOARD)
    for m in squad.get_living_models():
        _check(absf(charge.position_of(m).x - 12.0) < 0.001, "charge: model %d reaches the enemy" % m.model_id)
        _check(absf(consolidation.position_of(m).x - 12.0) < 0.001, "consolidation: model %d too" % m.model_id)
    var shift := SquadMover.plan_shift(squad, Vector2.RIGHT, 5.0, [squad, friend], null, BOARD)
    _check(shift.fell_short.is_empty(), "fall-back: the whole squad gets through")
    var behind := _rank(&"p1_c", P1, 2.0)
    var leaving := SquadMover.plan_shift(squad, Vector2.LEFT, 12.0, [squad, behind], null, BOARD, Callable(), Vector2(0.0, 10.0))
    _check(leaving.leader_reached, "a leader fleeing the battlefield is not stopped by a friendly squad")


func test_enemies_among_friends_still_block() -> void:
    var squad := _formation(&"p1_a", P1, [Vector2(10.0, 10.0)])
    var friend := _rank(&"p1_b", P1, 12.0)
    var enemy := _rank(&"p2_e", P2, 14.0)
    var f := _terrain_move_fixture([squad, friend, enemy])
    _check_eq(f.movement.order_move(squad, Vector2(15.5, 10.0)), MovementRules.Result.BLOCKED_BY_MODEL, "not through the enemy behind")
    _free_fixture(f)


func test_random_moves_among_friends_stay_legal() -> void:
    var rng := RandomNumberGenerator.new()
    rng.seed = 21
    var bad := []
    var passed := 0
    for n in 60:
        var origin := Vector2(rng.randf_range(12.0, 30.0), rng.randf_range(10.0, 20.0))
        var positions := []
        for i in 10:
            positions.append(origin + Vector2(-1.2 * (i / 5), 1.2 * (i % 5)))
        var squad := _placed_squad(&"line", P1, positions)
        var squads := [squad]
        # Scattered models of a friendly squad and an enemy one.
        for id in [&"p1_b", &"p2_e"]:
            var spots := []
            for t in 200:
                var at := origin + Vector2(rng.randf_range(-3.0, 9.0), rng.randf_range(-3.0, 8.0))
                var taken: Array = positions + spots
                for s in squads.slice(1):
                    taken = taken + s.get_living_models().map(func(m: ModelState) -> Vector2: return m.position)
                if spots.size() < 6 and taken.all(func(p: Vector2) -> bool: return p.distance_to(at) >= 1.0):
                    spots.append(at)
            squads.append(_placed_squad(id, P1 if id == &"p1_b" else P2, spots))
        var f := _terrain_move_fixture(squads)
        var to := origin + Vector2(rng.randf_range(2.0, 6.0), 0.0).rotated(rng.randf_range(-0.6, 0.6))
        var plans := {
            "charge": SquadMover.plan_charge(squad, squads[2], 7.0, squads, null, BOARD),
            "fall-back": SquadMover.plan_shift(squad, Vector2.RIGHT, 6.0, squads, null, BOARD),
            "consolidation": SquadMover.plan_consolidate(squad, squad.get_living_models(), squads[2], 2.0, squads, null, BOARD),
        }
        # A move refused only for ending near the enemy is still planned: how
        # it would move is what is checked here.
        if f.movement.preview_move(squad, to).result in [MovementRules.Result.OK, MovementRules.Result.TOO_CLOSE_TO_ENEMY]:
            plans["move"] = SquadMover.plan_move(squad, to, squads, null, BOARD)
        for kind in plans:
            var plan: SquadMover.Plan = plans[kind]
            for m in squad.get_living_models():
                m.position = plan.position_of(m)
                for o in squads[1].get_living_models():
                    if TerrainGeometry.distance_to_segment(o.position, positions[m.model_id], m.position) < 0.9:
                        passed += 1
            if not _no_overlaps(squads):
                bad.append("%d %s: overlap" % [n, kind])
            if kind == "move" and not CohesionRules.is_coherent(squad):
                bad.append("%d: move broke cohesion" % n)
            for i in positions.size():
                squad.get_living_models()[i].position = positions[i]
        _free_fixture(f)
    _check_eq(bad, [], "no overlaps, and moves keep cohesion")
    _check(passed > 100, "with plenty of models passing through friends: %d" % passed)


# --- Playtest bot (tools/playtest_bot) ---

const BotMatch := preload("res://tools/playtest_bot/BotMatch.gd")
const BotReport := preload("res://tools/playtest_bot/BotReport.gd")
const BotChecks := preload("res://tools/playtest_bot/BotChecks.gd")


## A one-round match of the scenario at `path`. `after_order` can plant a fault.
func _play_bot_match(path: String, p1: String, p2: String, match_seed: int, after_order := Callable()) -> Dictionary:
    var scenario: ScenarioData = load(path).duplicate()
    scenario.round_limit = 1
    var bot_match := BotMatch.new()
    bot_match.after_order = after_order
    return await bot_match.play(self, scenario, "test", p1, p2, match_seed)


func test_playtest_bot_finishes_a_match_of_each_scenario() -> void:
    for path in ["res://data/scenarios/fixed_scenario.tres", "res://data/scenarios/offset_front.tres"]:
        var record := await _play_bot_match(path, "objective", "aggressive", 1)
        _check_eq(record.problem, "", "%s: nothing goes wrong" % path)
        _check_eq(record.status, "finished", "%s: the match finishes" % path)
        _check_eq(record.rounds.size(), 1, "%s: its one round is scored" % path)
        _check_eq(record.models_left.size(), 6, "%s: all six squads were deployed" % path)
        _check_eq(load(path).round_limit, 5, "%s: the scenario itself is unchanged" % path)


func test_playtest_bot_repeats_a_match_from_its_seed() -> void:
    var path := "res://data/scenarios/fixed_scenario.tres"
    var first := await _play_bot_match(path, "random", "random", 7)
    var second := await _play_bot_match(path, "random", "random", 7)
    var other := await _play_bot_match(path, "random", "random", 8)
    _check_eq(JSON.stringify(second), JSON.stringify(first), "the same seed gives the same record")
    _check_eq(first.acted_first.size(), first.rounds.size(), "with a roll for who acts first each round")
    _check(other.fingerprint != first.fingerprint, "another seed gives another match")


func test_playtest_bot_reports_an_overlap() -> void:
    var plant := func(game: Main) -> void:
        if game.turn_manager.turn_number == 1:
            var models := game.battle.get_squads()[0].get_living_models()
            models[1].position = models[0].position
    var record := await _play_bot_match("res://data/scenarios/fixed_scenario.tres", "random", "random", 1, plant)
    _check_eq(record.status, "failed", "the match is stopped as failed")
    _check(record.problem.contains("overlaps"), "and says why: %s" % record.problem)
    _check(record.problem.begins_with("Round 1 Movement"), "and when: %s" % record.problem)


func test_playtest_bot_checks_moves_end_clear_of_the_enemy() -> void:
    var main: Node = await _load_main()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    var raider: SquadState = main.battle.get_squad(&"p2_raider_squad")
    var at := line.get_leader().position + Vector2(10.0, 0.0)
    raider.place_models({0: at, 1: at + Vector2(-1.4, -1.4), 2: at + Vector2(1.4, -1.4)})
    _check_eq(BotChecks.movement_gap(main, line).size(), 0, "far from the enemy: nothing to report")
    line.place_models({2: at + Vector2(0.0, 1.5)})  # 0.5 from the raiders' leader, edge to edge
    var problems := BotChecks.movement_gap(main, line)
    _check_eq(problems.size(), 1, "a model 0.5 from an enemy is reported: %s" % [problems])
    _check(problems[0].contains("ended a move 0.500"), "with the gap: %s" % [problems])
    line.place_models({2: at + Vector2(0.0, 2.5)})
    _check_eq(BotChecks.movement_gap(main, line).size(), 0, "1.5 away passes")
    main.queue_free()
    await process_frame


func test_playtest_bot_reports_a_logged_error() -> void:
    var plant := func(game: Main) -> void:
        if game.turn_manager.turn_number == 1:
            print("(the next error is expected)")
            push_error("planted fault")
    var record := await _play_bot_match("res://data/scenarios/fixed_scenario.tres", "random", "random", 1, plant)
    _check_eq(record.status, "failed", "the match is stopped as failed")
    _check(record.problem.contains("planted fault"), "and quotes the error: %s" % record.problem)


func test_playtest_bot_reports_a_stuck_match() -> void:
    # A phase that nobody begins: the match waits for ever.
    var plant := func(game: Main) -> void:
        if game.turn_manager.turn_number == 1 and game.activation.active_squad == null:
            game.turn_manager.state = TurnManager.State.AWAITING_PHASE_START
    var record := await _play_bot_match("res://data/scenarios/fixed_scenario.tres", "random", "random", 1, plant)
    _check_eq(record.status, "stuck", "the match is stopped as stuck")
    _check(record.problem.begins_with("Round 1 Movement"), "and says when: %s" % record.problem)
    var summary := BotReport.summarize([record.merged({"commit": "abc", "godot": "4"})], "godot")
    _check(summary.contains("--matches=1 --seed=1 --trace"), "the summary says how to replay it")


func test_playtest_bot_recounts_scores() -> void:
    var main: Main = await _fixed_main()
    var line: SquadState = main.deployment.get_pending(P1)[0]
    line.board_position = main.objectives[0].position
    main.battle.add_squad(line)
    var none := VictoryRules.zero_scores()
    var score := VictoryRules.score_checkpoint(main.objectives, main.battle, 1, none)
    _check_eq(BotChecks.round_score(main, score, none).size(), 0, "a right score passes")
    score.points[P2] += 1
    score.totals[P2] += 1
    _check_eq(BotChecks.round_score(main, score, none).size(), 1, "a point nobody earned is reported")
    main.queue_free()


func test_playtest_bot_margin_of_error() -> void:
    var even := BotReport.interval(100, 200)
    _check(absf(even[0] - 0.431) < 0.001 and absf(even[1] - 0.569) < 0.001, "100 of 200: %s" % str(even))
    var never := BotReport.interval(0, 10)
    _check(never[0] == 0.0 and absf(never[1] - 0.278) < 0.001, "0 of 10 is not certainty: %s" % str(never))


# --- Computer opponent ---

const Seat := SeatSettings.Seat
const Speed := SeatSettings.Speed
const RandomBot := preload("res://tools/playtest_bot/RandomBot.gd")
const ObjectiveBot := preload("res://scripts/computer/ObjectiveBot.gd")
const AggressiveBot := preload("res://scripts/computer/AggressiveBot.gd")
const BotDecision := preload("res://scripts/computer/BotDecision.gd")


func _seats(p1: Seat, p2: Seat) -> SeatSettings:
    var seats := SeatSettings.new()
    seats.set_seat(P1, p1)
    seats.set_seat(P2, p2)
    return seats


## A match of the scenario at `path` (its round limit changed to `rounds` if
## given) with these seats. The computer's _process is left to the test.
func _computer_match(path: String, p1: Seat, p2: Seat, rounds := 0) -> Main:
    var main: Main = load("res://scenes/core/Main.tscn").instantiate()
    main.scenario = load(path).duplicate()
    if rounds > 0:
        main.scenario.round_limit = rounds
    main.seats = _seats(p1, p2)
    root.add_child(main)
    main.computer.set_process(false)
    main.computer.instant = true
    main.computer.decisions.sampler.seed = 11
    return main


## Gives one order for the person who must choose now, through the game's
## controllers. Returns false if no person must choose.
func _order_for_person(main: Main, person: RandomBot) -> bool:
    if main.computer.is_choosing():
        return false
    var decision := main.computer.decisions.next_decision()
    if decision == null or decision.options.is_empty():
        return false
    var refusal := main.computer.decisions.apply(decision, decision.options[person.choose(decision)])
    _check_eq(refusal, "", "a person's legal order is accepted")
    return true


## Runs `main` until `stop` returns true or the game ends; the computer plays
## its seats and `person` any others. Returns false if it got stuck.
func _run_computer_match(main: Main, person: RandomBot, stop := Callable()) -> bool:
    var idle := 0
    while not main.turn_manager.is_game_over():
        if stop.is_valid() and stop.call():
            return true
        var given := [false]
        var note := func(_d: BotDecision, _o: Dictionary) -> void: given[0] = true
        main.computer.order_given.connect(note, CONNECT_ONE_SHOT)
        main.computer._process(0.0)
        if main.computer.order_given.is_connected(note):
            main.computer.order_given.disconnect(note)
        if given[0] or _order_for_person(main, person):
            idle = 0
            continue
        idle += 1
        if idle > 10:
            return false
        await process_frame
    return true


func test_computer_plays_every_mix_of_seats_to_a_result() -> void:
    var person := RandomBot.new()
    person.rng.seed = 5
    for path in [FIXED_SCENARIO, OFFSET_FRONT]:
        for p1 in SeatSettings.SEAT_NAMES.size():
            for p2 in SeatSettings.SEAT_NAMES.size():
                var what := "%s, %s against %s" % [path.get_file(), SeatSettings.SEAT_NAMES[p1], SeatSettings.SEAT_NAMES[p2]]
                var main := _computer_match(path, p1 as Seat, p2 as Seat, 1)
                _check(await _run_computer_match(main, person), "%s: never stuck" % what)
                _check(main.objective_scoring.result != null, "%s: there is a result" % what)
                main.queue_free()
                await process_frame


func test_seats_start_as_people_and_reach_the_match() -> void:
    var selector := await _open_selector()
    for player in [P1, P2]:
        _check_eq(selector.seat_options[player].selected, Seat.PERSON, "player %d starts as a person" % player)
        _check_eq(selector.seat_options[player].item_count, 3, "player %d: three choices" % player)
    selector.seat_options[P2].select(Seat.AGGRESSIVE)
    selector.seat_options[P2].item_selected.emit(Seat.AGGRESSIVE)
    var main: Main = await _choose_and_start(selector, 1)
    _check_eq([main.seats.get_seat(P1), main.seats.get_seat(P2)], [Seat.PERSON, Seat.AGGRESSIVE], "the match has the seats")
    main.hud.speed_button.pressed.emit()
    _check_eq(main.seats.speed, Speed.FAST, "Normal, then Fast")
    _check_eq(main.hud.speed_button.text, "Speed: Fast", "the button says so")
    var again: Main = main.start_new_match()
    await process_frame
    _check_eq([again.seats.get_seat(P2), again.seats.speed], [Seat.AGGRESSIVE, Speed.FAST], "Rematch keeps seats and speed")
    _check_eq(again.hud.speed_button.text, "Speed: Fast", "and shows the speed")
    selector = again.return_to_scenario_selection()
    await process_frame
    _check_eq(selector.seat_options[P2].selected, Seat.AGGRESSIVE, "Choose scenario still has the seat selected")
    _check_eq(selector.seats.speed, Speed.FAST, "and the speed")
    selector.queue_free()
    await process_frame


func test_a_match_between_people_shows_no_computer() -> void:
    var main: Main = await _fixed_main()
    _check(not main.computer.is_processing(), "nothing runs for the computer")
    _check(not main.hud.speed_button.visible, "no speed button")
    _check(main.hud.leave_match_button.visible, "Leave match is offered")
    _check_eq([main.hud.phase_banner.round_label.text, main.hud.action_prompt.player], ["Deployment", P2], "seats are not labelled")
    main.queue_free()
    await process_frame


## Everything a person could order with, tried while the choice is the computer's.
func _try_every_order(main: Main, squad: SquadState, enemy: SquadState) -> void:
    var layer := main.squad_layer
    var at := squad.board_position
    layer.squad_double_clicked.emit(squad)
    layer.destination_clicked.emit(at + Vector2(1, 1))
    layer.squad_right_clicked.emit(enemy, enemy.board_position)
    layer.squad_right_clicked.emit(enemy, enemy.board_position)
    layer.drag_started.emit(squad, at)
    layer.drag_moved.emit(squad, at + Vector2(1, 1))
    layer.drag_released.emit(squad, at + Vector2(1, 1))
    main.hud.activation_panel.action_button.pressed.emit()
    main.hud.activation_panel.regroup_button.pressed.emit()
    main.hud.activation_panel.weapon_button.pressed.emit()
    var key := InputEventKey.new()
    key.keycode = KEY_E
    key.pressed = true
    root.push_input(key)


func test_people_cannot_order_while_the_computer_chooses() -> void:
    var person := RandomBot.new()
    var main := _computer_match(FIXED_SCENARIO, Seat.PERSON, Seat.OBJECTIVE)
    var panel := main.hud.deployment_panel
    _check(main.computer.is_choosing(), "the computer deploys first")
    _check(not panel.is_visible_in_tree(), "it has no deployment buttons")
    var steps := main.deployment.get_rotation_steps(P2)
    var key := InputEventKey.new()
    key.keycode = KEY_E
    key.pressed = true
    root.push_input(key)
    main.squad_layer.destination_clicked.emit(main.deployment.zone_for(P2).get_center())
    _check_eq(main.deployment.get_rotation_steps(P2), steps, "its formation cannot be turned")
    _check_eq(main.deployment.get_deployed().size(), 0, "its squad cannot be placed")
    for phase in [Phase.MOVEMENT, Phase.SHOOTING]:
        for active in [false, true]:
            var stop := func() -> bool:
                return main.turn_manager.turn_number > 0 and main.turn_manager.current_phase == phase \
                    and main.computer.is_choosing() and (main.activation.active_squad != null) == active \
                    and not main.casualties.is_pending()
            _check(await _run_computer_match(main, person, stop), "reaches the moment")
            _check(stop.call(), "phase %d, active %s" % [phase, active])
            var squad := main.activation.active_squad
            var enemy: SquadState = null
            for state in main.battle.get_squads():
                if state.get_player() == P1:
                    enemy = state
                elif squad == null:
                    squad = state
            main.selection.select(squad)
            _check(main.selection.selected_squad == squad, "its squads can still be selected")
            _check(not main.hud.activation_panel.is_visible_in_tree(), "no Activate/End button")
            _check_eq(main.hud.action_prompt.heading, "Player 2: computer's turn", "the move box says who plays")
            _check(_prompt(main).begins_with("Computer (Objective) is "), "and what it is doing: %s" % _prompt(main))
            var before := [main.activation.active_squad, squad.board_position, main.turn_manager.active_player,
                main.activation.get_activated_squads(), enemy.get_model_count()]
            _try_every_order(main, squad, enemy)
            _check_eq([main.activation.active_squad, squad.board_position, main.turn_manager.active_player,
                main.activation.get_activated_squads(), enemy.get_model_count()], before, "nothing was ordered")
    main.queue_free()
    await process_frame


func test_computer_waits_for_a_person_to_remove_casualties() -> void:
    var main := _computer_match(FIXED_SCENARIO, Seat.PERSON, Seat.AGGRESSIVE)
    var person := RandomBot.new()
    var stop := func() -> bool:
        return main.casualties.is_pending() and main.casualties.get_pending_result().target_squad.get_player() == P1 \
            and main.activation.active_squad != null and main.activation.active_squad.get_player() == P2
    await _run_computer_match(main, person, stop)
    _check(stop.call(), "the computer shot a person's squad")
    if not stop.call():
        main.queue_free()
        return
    var orders := [0]
    main.computer.order_given.connect(func(_d: BotDecision, _o: Dictionary) -> void: orders[0] += 1)
    var left := main.casualties.get_wounds_left()
    for i in 50:
        main.computer._process(1.0)
    _check_eq([orders[0], main.casualties.get_wounds_left()], [0, left], "it gives no order meanwhile")
    var id: int = main.casualties.get_eligible_model_ids()[0]
    var button := main.hud.allocation_panel.get_button(id)
    _check(not button.disabled, "the person can choose")
    button.pressed.emit()
    _check(not main.casualties.is_pending() or main.casualties.get_wounds_left() < left, "their choice counts")
    main.queue_free()
    await process_frame


func test_computer_removes_its_own_casualties() -> void:
    var main := _computer_match(FIXED_SCENARIO, Seat.OBJECTIVE, Seat.OBJECTIVE)
    var stop := func() -> bool: return main.casualties.is_pending()
    await _run_computer_match(main, RandomBot.new(), stop)
    _check(stop.call(), "a squad has casualties to remove")
    for button in main.hud.allocation_panel.get_children():
        _check(button.disabled, "a person cannot choose them")
    var left := main.casualties.get_wounds_left()
    main.computer._process(0.0)
    _check(not main.casualties.is_pending() or main.casualties.get_wounds_left() < left, "the computer does")
    main.queue_free()
    await process_frame


func test_computer_paces_its_orders() -> void:
    var main := _computer_match(FIXED_SCENARIO, Seat.OBJECTIVE, Seat.AGGRESSIVE)
    main.computer.instant = false
    var orders := [0]
    main.computer.order_given.connect(func(_d: BotDecision, _o: Dictionary) -> void: orders[0] += 1)
    # Thinking takes a few calls, which pass no time here.
    var think := func() -> void:
        for i in 200:
            main.computer._process(0.0)
    think.call()
    main.computer._process(0.9)
    _check_eq(orders[0], 0, "Normal: nothing before a second has passed")
    main.computer._process(0.2)
    _check_eq(orders[0], 1, "then its first order")
    main.computer._process(0.0)  # the wait for the second begins
    main.seats.speed = Speed.FAST
    think.call()
    main.computer._process(0.3)
    _check_eq(orders[0], 1, "the wait already begun keeps its speed")
    main.computer._process(0.8)
    _check_eq(orders[0], 2, "the second order")
    think.call()
    main.computer._process(0.3)
    _check_eq(orders[0], 3, "Fast from the next order")
    var token := main.squad_layer.get_tokens()[0]
    token.target_position += Vector2(50, 0)
    think.call()
    main.computer._process(5.0)
    _check_eq(orders[0], 3, "it waits for models to finish moving")
    token.snap_to_target()
    main.computer._process(0.0)
    _check_eq(orders[0], 4, "and then goes on")
    main.queue_free()
    await process_frame


## The other matches here skip the computer's waits; this one keeps them.
func test_computer_finishes_a_match_with_its_waits() -> void:
    var main := _computer_match(OFFSET_FRONT, Seat.AGGRESSIVE, Seat.OBJECTIVE, 2)
    main.computer.instant = false
    main.seats.speed = Speed.FAST
    var idle := [0]
    main.computer.order_given.connect(func(_d: BotDecision, _o: Dictionary) -> void: idle[0] = 0)
    # A minute of match time without an order is a match that is stuck.
    while not main.turn_manager.is_game_over() and idle[0] < 1200:
        idle[0] += 1
        main.computer._process(0.05)
        for token in main.squad_layer.get_tokens():
            token.advance(0.05)
        main.hud.results.advance(0.05)
        if not main.computer.is_choosing():
            await process_frame
    _check(main.turn_manager.is_game_over(), "the match reaches its end")
    main.queue_free()
    await process_frame


func test_leaving_a_match_while_the_computer_thinks() -> void:
    var main := _computer_match(FIXED_SCENARIO, Seat.AGGRESSIVE, Seat.OBJECTIVE)
    await _run_computer_match(main, RandomBot.new(), func() -> bool: return main.turn_manager.turn_number > 0)
    main.computer.instant = false
    main.computer.set_process(true)
    await process_frame
    main.hud.leave_match_button.pressed.emit()
    _check(main.hud.leave_match_dialog.visible, "it asks first")
    _check(main.is_inside_tree(), "and has not left yet")
    var orders := [0]
    main.computer.order_given.connect(func(_d: BotDecision, _o: Dictionary) -> void: orders[0] += 1)
    main.hud.leave_match_dialog.confirmed.emit()
    var selector: ScenarioSelect = _root_child("ScenarioSelect")
    _check(selector != null and _root_child("Main") == null, "the selection screen replaces the match")
    var next: Main = selector.start_match()
    next.computer.set_process(false)
    for i in 5:
        await process_frame
    _check_eq(orders[0], 0, "the match left gives no more orders")
    _check_eq(next.deployment.get_deployed().size(), 0, "none reach the next match")
    next.queue_free()
    await process_frame


func test_leave_match_gives_way_to_choose_scenario() -> void:
    var main := _computer_match(FIXED_SCENARIO, Seat.OBJECTIVE, Seat.OBJECTIVE, 1)
    await _run_computer_match(main, RandomBot.new())
    _check(not main.hud.leave_match_button.visible and not main.hud.speed_button.visible, "both buttons go at the end")
    _check(main.hud.choose_scenario_button.visible, "Choose scenario is there instead")
    _check(main.hud.phase_banner.round_label.text == "Game over", "the top strip says the game is over")
    main.queue_free()
    await process_frame


## Thinking in small steps must choose what choosing at once would.
func test_thinking_in_steps_changes_no_choice() -> void:
    var main := _computer_match(OFFSET_FRONT, Seat.AGGRESSIVE, Seat.AGGRESSIVE)
    var compared := {}
    while not main.turn_manager.is_game_over():
        var decision := main.computer.decisions.next_decision()
        if decision == null or decision.options.is_empty():
            await process_frame
            continue
        for style in [ObjectiveBot, AggressiveBot]:
            var stepped = style.new()
            var best := 0
            var best_score := -INF
            for i in decision.options.size():
                while not stepped.prepare(decision, decision.options[i]):
                    compared["steps"] = true
                var score: float = stepped.score_option(decision, decision.options[i])
                if score > best_score:
                    best = i
                    best_score = score
            var at_once: int = style.new().choose(decision)
            if best != at_once:
                _check_eq(best, at_once, BotDecision.kind_name(decision.kind))
            compared[decision.kind] = true
        main.computer.decisions.apply(decision, decision.options[AggressiveBot.new().choose(decision)])
    _check(compared.has("steps") and compared.has(BotDecision.Kind.CHARGE), "charges were planned in steps")
    main.queue_free()
    await process_frame


## Counts how often it is asked whether a charge is wanted.
class CountingBot extends "res://scripts/computer/AggressiveBot.gd":
    var asked := 0

    func wants_charge(game: Main, squad: SquadState, target: SquadState) -> bool:
        asked += 1
        return super(game, squad, target)


## With large squads, working that out again at every step took most of a turn.
func test_steps_of_a_charge_plan_do_not_judge_the_charge_again() -> void:
    var main := _computer_match(OFFSET_FRONT, Seat.AGGRESSIVE, Seat.AGGRESSIVE)
    var steps := 0
    while steps == 0 and not main.turn_manager.is_game_over():
        var decision := main.computer.decisions.next_decision()
        if decision == null or decision.options.is_empty():
            await process_frame
            continue
        for option in decision.options:
            var bot := CountingBot.new()
            var steps_here := 0
            while not bot.prepare(decision, option):
                steps_here += 1
            if steps_here:
                steps += steps_here
                _check(bot.asked <= main.battle.get_squads().size(), "asked once per target: %d in %d steps" % [bot.asked, steps_here])
        main.computer.decisions.apply(decision, decision.options[AggressiveBot.new().choose(decision)])
    _check(steps > 20, "a charge was planned in %d steps" % steps)
    main.queue_free()
    await process_frame


## TerrainMap passes over pieces whose bounds a path misses: the answers must
## be those of checking every piece.
func test_terrain_bounds_change_no_answer() -> void:
    var rng := RandomNumberGenerator.new()
    rng.seed = 5
    var wrong := 0
    var crossed := 0
    var slowed := 0
    for path in [FIXED_SCENARIO, OFFSET_FRONT]:
        var map := TerrainMap.new(load(path).terrain_setups)
        for n in 3000:
            var from := Vector2(rng.randf_range(0.0, BOARD.x), rng.randf_range(0.0, BOARD.y))
            var to := from + Vector2(rng.randf_range(0.0, [0.2, 6.0][n % 2]), 0.0).rotated(rng.randf_range(0.0, TAU))
            var radius: float = [0.5, 1.5][n / 2 % 2]
            var crosses := false
            var inside: Array[Vector2] = []
            for placed in map.get_placed():
                crosses = crosses or TerrainGeometry.swept_circle_overlaps(from, to, radius, placed.impassable_area, 0.0)
                if placed.piece.difficult:
                    inside.append_array(TerrainGeometry.interior_intervals(from, to, placed.footprint))
            var cost := from.distance_to(to) * (1.0 + TerrainGeometry.total_length(TerrainGeometry.merge_intervals(inside)))
            if map.base_crosses_impassable(from, to, radius, 0.0) != crosses or map.movement_cost(from, to) != cost:
                wrong += 1
            crossed += int(crosses)
            slowed += int(not inside.is_empty())
    _check_eq(wrong, 0, "every answer is the same")
    _check(crossed > 50 and slowed > 50, "with paths over both kinds of terrain: %d, %d" % [crossed, slowed])


# --- Vehicles: the armored walker ---

const WALKER := preload("res://data/forces/armored_walker.tres")
const Zone := VehicleRules.Zone
const System := VehicleSystems.System
const Severity := VehicleSystems.Severity


## A new armored walker at `position`, facing `facing` degrees.
func _walker(squad_id: StringName, player: int, position: Vector2, facing := 0.0) -> SquadState:
    var data: SquadData = WALKER.duplicate()
    data.squad_id = squad_id
    data.player = player
    var state := SquadState.new(data, position)
    state.facing_degrees = facing
    return state


## _battle_fixture with round-long engagements, so that contact restricts squads.
func _walker_fixture(squads: Array) -> Dictionary:
    var f := _battle_fixture(squads)
    f["tracker"] = EngagementTracker.new()
    f.tracker.bind(f.tm)
    f.activation.engagements = f.tracker
    return f


func _near(actual: float, expected: float, message: String, tolerance := 0.001) -> void:
    _check(absf(actual - expected) <= tolerance, "%s: expected %s, got %s" % [message, expected, actual])


func test_armored_walker_has_the_approved_numbers() -> void:
    var p := WALKER.profile
    _check_eq([p.movement, p.quality, p.toughness, p.wounds, p.armor_save], [6.0, 4, 6, 6, 3], "characteristics")
    var v := WALKER.vehicle
    _check_eq([v.degrees_per_unit, v.rear_arc_degrees, v.rear_armor_save, v.rear_toughness, v.blind_arc_degrees,
        v.counts_as_wounds], [45.0, 120.0, 5, -1, 120.0, true], "vehicle type")
    _check_eq(WALKER.models.size(), 1, "one model")
    _check_eq(WALKER.models[0].base_radius, 1.25, "base")
    _check_eq(_weapon_stats(WALKER.models[0].weapon), ["Autocannon", 24.0, 4, 5, 1], "gun")
    _check_eq(_weapon_stats(WALKER.models[0].melee_weapon), ["Power fist", 0.0, 4, 8, 3], "fist")
    _check_eq(_weapon_stats(v.fallback_melee_weapon), ["Stomp", 0.0, 2, 6, 0], "stomp, without the fist")
    _check_eq(v.blast_radius, 3.0, "blast radius")


func test_vehicle_turning_costs_movement() -> void:
    var walker := _walker(&"w", P1, Vector2(10, 10))
    for case in [[0.0, 0.0], [45.0, 1.0], [-90.0, 2.0], [180.0, 4.0], [15.0, 1.0 / 3.0]]:
        _near(VehicleRules.turn_cost(walker, case[0]), case[1], "turning %s degrees" % case[0])
    _near(VehicleRules.turn_cost_to(walker, Vector2(10, 5)), 2.0, "a point to the side")
    _near(VehicleRules.turn_cost_to(walker, Vector2(5, 10)), 4.0, "a point behind")
    walker.facing_degrees = 350.0
    _near(VehicleRules.turn_cost_to(walker, Vector2(10, 10) + Vector2.from_angle(deg_to_rad(10.0))), 20.0 / 45.0,
        "it turns the shorter way")
    var infantry := _squad(&"i", P1, Vector2(10, 10), 2)
    _check_eq(VehicleRules.turn_cost_to(infantry, Vector2(5, 10)), 0.0, "an ordinary squad turns for nothing")


func test_vehicle_moves_by_turning_then_going_straight() -> void:
    var walker := _walker(&"p1_w", P1, Vector2(10, 10))
    var f := _walker_fixture([walker, _squad(&"p2_i", P2, Vector2(40, 25), 1)])
    f.activation.activate(walker)
    _check_eq(f.movement.order_move(walker, Vector2(10, 14.5)), MovementRules.Result.OUT_OF_RANGE,
        "4.5 straight and 2 for the turn is more than 6")
    var preview = f.movement.preview_move(walker, Vector2(10, 13))
    _near(preview.turn_cost, 2.0, "the preview has the turn")
    _near(preview.cost, 5.0, "and the whole cost")
    _near(preview.plan.facing, 90.0, "and the facing")
    _check_eq(walker.facing_degrees, 0.0, "a preview turns nothing")
    _check_eq(f.movement.order_move(walker, Vector2(10, 13)), MovementRules.Result.OK, "3 straight and 2 for the turn")
    _check_eq(walker.board_position, Vector2(10, 13), "it is there")
    _near(walker.facing_degrees, 90.0, "it faces the way it went")
    _near(walker.get_remaining_movement(), 1.0, "both were paid for")
    _check_eq(f.movement.order_turn(walker, -90.0), MovementRules.Result.OUT_OF_RANGE, "2 is too much now")
    _check_eq(f.movement.order_turn(walker, -45.0), MovementRules.Result.OK, "1 is not")
    _near(walker.facing_degrees, 45.0, "turned on the spot")
    _check_eq(walker.board_position, Vector2(10, 13), "without moving")
    _check(walker.movement_complete, "nothing is left")
    _free_battle_fixture(f)


func test_vehicle_turn_costs_the_same_in_difficult_terrain() -> void:
    var walker := _walker(&"p1_w", P1, Vector2(10, 10))
    var mud := TerrainMap.new(_setups([load("res://tests/fixtures/terrain/mud_flats.tres")], [Vector2(10, 10)]))
    var straight := mud.movement_cost(Vector2(10, 10), Vector2(10, 11))
    _check(straight > 1.0, "the way there costs more than its length")
    _near(MovementRules.leader_cost(walker, Vector2(10, 11), mud), straight + 2.0, "the turn does not")


func test_vehicle_zone_edges() -> void:
    var walker := _walker(&"w", P1, Vector2(20, 16), 90.0)
    for case in [[0.0, Zone.FRONT], [119.0, Zone.FRONT], [120.0, Zone.FRONT], [-120.0, Zone.FRONT],
            [120.1, Zone.REAR], [-120.1, Zone.REAR], [180.0, Zone.REAR]]:
        var point: Vector2 = walker.board_position + Vector2.from_angle(deg_to_rad(90.0 + case[0])) * 7.0
        _check_eq(VehicleRules.zone_facing(walker, point), case[1], "from %s degrees off its front" % case[0])
        _check_eq(VehicleRules.is_in_blind_arc(walker, point), case[1] == Zone.REAR, "blind at %s" % case[0])
    _check_eq([VehicleRules.armor_save(walker, Zone.FRONT), VehicleRules.armor_save(walker, Zone.REAR)], [3, 5], "saves")
    _check_eq([VehicleRules.toughness(walker, Zone.FRONT), VehicleRules.toughness(walker, Zone.REAR)], [6, 6], "Toughness")


## The zones, what weakens, the arcs and the count are the type's, not the rules'.
func test_vehicle_traits_belong_to_its_type() -> void:
    var tank := _walker(&"t", P1, Vector2(20, 16))
    tank.data.vehicle = WALKER.vehicle.duplicate()
    var type := tank.data.vehicle
    type.degrees_per_unit = 90.0
    type.rear_arc_degrees = 60.0
    type.rear_armor_save = -1
    type.rear_toughness = 4
    type.blind_arc_degrees = 0.0
    type.counts_as_wounds = false
    var behind := Vector2(10, 16)
    var beside := tank.board_position + Vector2.from_angle(deg_to_rad(140.0)) * 5.0
    _near(VehicleRules.turn_cost(tank, 90.0), 1.0, "turning rate")
    _check_eq([VehicleRules.zone_facing(tank, behind), VehicleRules.zone_facing(tank, beside)], [Zone.REAR, Zone.FRONT],
        "zone width")
    _check_eq([VehicleRules.armor_save(tank, Zone.REAR), VehicleRules.toughness(tank, Zone.REAR)], [3, 4], "rear weakness")
    _check(not VehicleRules.is_in_blind_arc(tank, behind), "shoots all round")
    _check_eq(tank.get_counted_models(), 1, "counts as one model")


func test_shots_at_a_vehicle_meet_the_save_of_the_zone_they_strike() -> void:
    var walker := _walker(&"p2_w", P2, Vector2(20, 16))
    var gun := _make_weapon(30.0, 1)
    gun.strength = 6
    var line := _make_shooter(&"p1_line", P1, Vector2(28, 16), [["Front", gun, Vector2.ZERO], ["Rear", gun, Vector2(-16, 0)]])
    # Hits 6 6; front model: wound 6, save 4; rear model: wound 6, save 4.
    var dice := ScriptedDice.new([6, 6, 6, 4, 6, 4])
    var result := ShootingRules.resolve(line, walker, LineOfSight.new(), dice)
    DamageRules.resolve_wounds_and_saves(result, dice)
    _check_eq(result.model_results.map(func(m): return [m.zone, m.save_target, m.saves]),
        [[Zone.FRONT, 3, 1], [Zone.REAR, 5, 0]], "the same 4 saves at the front and not at the rear")
    _check_eq(ShootingRules.zones_struck(line, walker, LineOfSight.new()), {Zone.FRONT: 1, Zone.REAR: 1}, "as previewed")
    var stages := DiceView.stages_for(result)
    _check_eq(stages[2].header, "Front 1 of 1, on 3+; rear 0 of 1, on 5+", "the sidebar shows each save needed")
    _check(HUD.target_line(result).contains("armour 3+ front, 5+ rear"), "the report names both: %s" % HUD.target_line(result))


func test_vehicle_cannot_shoot_behind_itself() -> void:
    var walker := _walker(&"p1_w", P1, Vector2(20, 16))
    var behind := _squad(&"p2_behind", P2, Vector2(10, 16), 1)
    var ahead := _squad(&"p2_ahead", P2, Vector2(30, 16), 1)
    var battle := _battle_of([walker, behind, ahead])
    var verdict := func(target: SquadState) -> int:
        return ShootingRules.validate_order(walker, target, Phase.SHOOTING, true, battle)
    _check_eq(verdict.call(behind), ShootingRules.OrderResult.BLIND_ARC, "refused behind")
    _check_eq(verdict.call(ahead), ShootingRules.OrderResult.OK, "accepted ahead")
    # A squad on both sides of the line: only the model in the arc can be aimed at.
    var both := _make_shooter(&"p2_both", P2, Vector2(10, 16), [["B", null, Vector2.ZERO], ["A", null, Vector2(30, 0)]])
    battle.add_squad(both)
    _check_eq(verdict.call(both), ShootingRules.OrderResult.OK, "one model in its arc is enough")
    var result := ShootingRules.evaluate_model("w", walker.get_leader().get_weapon(), walker.board_position, 1.25,
        [[Vector2(10, 16), 0.5], [Vector2(46, 16), 0.5]], LineOfSight.new(), walker)
    _check_eq(result.eligibility, CombatResult.Eligibility.OUT_OF_RANGE,
        "the near model behind it does not bring the far one into range")


func test_system_damage_tables() -> void:
    _check_eq(range(1, 9).map(SystemDamageRules.severity_for), [Severity.MINOR, Severity.MINOR, Severity.MINOR,
        Severity.MAJOR, Severity.MAJOR, Severity.CATASTROPHIC, Severity.CATASTROPHIC, Severity.CATASTROPHIC], "severity")
    _check_eq(range(1, 7).map(SystemDamageRules.system_for), [System.LEGS, System.LEGS, System.WEAPONS, System.WEAPONS,
        System.PLATING, System.PLATING], "system")
    var walker := _walker(&"w", P1, Vector2(10, 10))
    var roll := SystemDamageRules.resolve(walker, 3, ScriptedDice.new([3, 5]))
    _check_eq([roll.bonus, roll.total(), roll.severity, roll.system], [2, 5, Severity.MAJOR, System.PLATING],
        "+1 for each wound after the first")
    _check(SystemDamageRules.resolve(walker, 0, ScriptedDice.new([])) == null, "no wound, no roll")
    _check(SystemDamageRules.resolve(_squad(&"i", P1, Vector2.ZERO, 1), 2, ScriptedDice.new([])) == null, "infantry never")


func test_every_system_damage_effect() -> void:
    for severity in [Severity.MINOR, Severity.MAJOR, Severity.CATASTROPHIC]:
        var worst: bool = severity == Severity.CATASTROPHIC
        var label: String = VehicleSystems.SEVERITY_NAMES[severity]
        var legs := _walker(&"legs", P1, Vector2(10, 10))
        legs.damage_system(System.LEGS, severity)
        _check_eq(VehicleRules.movement_factor(legs), 0.5, "%s legs: half" % label)
        _check_eq(VehicleRules.is_immobile(legs), worst, "%s legs: moving" % label)
        _check_eq(ChargeRules.charge_distance(legs, 4), 5.0, "%s legs: half of 6 + 4" % label)
        var weapons := _walker(&"weapons", P1, Vector2(10, 10))
        weapons.damage_system(System.WEAPONS, severity)
        _check_eq(CombatModifiers.hit_target(weapons, TerrainPiece.Cover.NONE, null), 4 if worst else 5, "%s weapons" % label)
        var plating := _walker(&"plating", P1, Vector2(10, 10))
        plating.damage_system(System.PLATING, severity)
        _check_eq([VehicleRules.armor_save(plating, Zone.FRONT), VehicleRules.armor_save(plating, Zone.REAR)],
            [5, 7] if worst else [4, 6], "%s plating" % label)


func test_catastrophic_weapon_damage_destroys_one_weapon_then_the_other() -> void:
    for case in [[3, "Autocannon"], [4, "Power fist"]]:
        var walker := _walker(&"w", P1, Vector2(10, 10))
        var roll := SystemDamageRules.resolve(walker, 1, ScriptedDice.new([6, 3, case[0]]))
        _check_eq(roll.destroyed_weapon.weapon_name, case[1], "a %d" % case[0])
        _check_eq([walker.get_leader().get_weapon() == null, walker.get_leader().is_using_fallback_melee()],
            [case[0] == 3, case[0] == 4], "only that one is gone")
        roll = SystemDamageRules.resolve(walker, 1, ScriptedDice.new([6, 3]))
        _check(roll.destroyed_weapon != null and roll.weapon_die == 0, "the second takes the other, with no die")
        _check(walker.get_leader().get_intact_weapons().is_empty(), "nothing is left")
        roll = SystemDamageRules.resolve(walker, 1, ScriptedDice.new([6, 3]))
        _check(roll.destroyed_weapon == null, "a third finds nothing to destroy")
        _check_eq(VehicleText.system_damage(roll), "System damage: 6, catastrophic. Die 3: weapons, none left to destroy",
            "and says so")


func test_longest_lasting_system_damage_applies() -> void:
    var systems := VehicleSystems.new()
    systems.damage(System.LEGS, Severity.MINOR)
    systems.start_round()
    _check_eq(systems.severity_of(System.LEGS), Severity.MINOR, "minor lasts all of the next round")
    systems.damage(System.LEGS, Severity.MINOR)
    systems.start_round()
    _check_eq(systems.severity_of(System.LEGS), Severity.MINOR, "a new minor result starts its time afresh")
    systems.start_round()
    _check_eq(systems.severity_of(System.LEGS), Severity.NONE, "then it ends")
    systems.damage(System.LEGS, Severity.MAJOR)
    systems.damage(System.LEGS, Severity.MINOR)
    systems.start_round()
    systems.start_round()
    _check_eq(systems.severity_of(System.LEGS), Severity.MAJOR, "major stays, whatever minor damage follows")
    _check(systems.repair(System.LEGS) and not systems.is_damaged(System.LEGS), "a repair clears it")
    systems.damage(System.PLATING, Severity.CATASTROPHIC)
    systems.damage(System.PLATING, Severity.MAJOR)
    _check(not systems.repair(System.PLATING), "catastrophic damage cannot be repaired")
    _check_eq(systems.repairable(), [] as Array[System], "or offered")


func test_vehicle_rolls_system_damage_once_per_shooting_attack() -> void:
    var walker := _walker(&"p2_w", P2, Vector2(20, 16))
    var gun := _make_weapon(30.0, 3)
    gun.strength = 12
    gun.armor_piercing = 6
    var f := _battle_fixture([_make_shooter(&"p1_a", P1, Vector2(30, 16), [["A", gun, Vector2.ZERO]]), walker])
    _complete_phase(f.activation, f.battle, f.tm)
    f.shooting.dice = ScriptedDice.new([6, 6, 1, 6, 6])  # two hits, two wounds, no save possible
    f.shooting.allocator.dice = ScriptedDice.new([4, 1])
    var results := []
    f.shooting.shot_resolved.connect(func(r: CombatResult) -> void: results.append(r))
    if f.activation.get_active_player() == P2:
        f.activation.activate(walker)
        f.activation.end_activation()
    f.activation.activate(f.battle.get_squad(&"p1_a"))
    _check_eq(f.shooting.order_shot(f.battle.get_squad(&"p1_a"), walker), ShootingRules.OrderResult.OK, "it shoots")
    _check_eq(walker.get_leader().wounds_remaining, 4, "two wounds lost, with nothing to choose")
    var roll: SystemDamageRules.Roll = results[0].system_damage
    _check_eq([roll.total(), roll.severity, roll.system], [5, Severity.MAJOR, System.LEGS], "one roll: 4 + 1 on the legs")
    _check_eq(walker.systems.severity_of(System.LEGS), Severity.MAJOR, "applied")
    _check(HUD.format_combat_result(results[0]).contains("System damage: 4+1=5, major. Die 1: legs, half movement until repaired"),
        "and reported: %s" % HUD.format_combat_result(results[0]))
    _free_battle_fixture(f)


func test_vehicle_repairs_by_standing_still() -> void:
    var walker := _walker(&"p1_w", P1, Vector2(10, 10))
    var f := _walker_fixture([walker, _squad(&"p2_i", P2, Vector2(18, 10), 1)])
    walker.damage_system(System.LEGS, Severity.MAJOR)
    walker.damage_system(System.PLATING, Severity.MAJOR)
    _check(not f.movement.repair(walker, System.LEGS), "not before it activates")
    f.activation.activate(walker)
    _check(not f.movement.repair(walker, System.WEAPONS), "not what is not damaged")
    _check(f.movement.repair(walker, System.LEGS), "it repairs its legs")
    _check_eq([walker.systems.is_damaged(System.LEGS), walker.systems.is_damaged(System.PLATING)], [false, true], "only those")
    _check(not f.movement.repair(walker, System.PLATING), "one repair a round")
    _check_eq(f.movement.order_move(walker, Vector2(11, 10)), MovementRules.Result.MOVEMENT_COMPLETE, "it may not move")
    _check_eq(f.movement.order_turn(walker, 15.0), MovementRules.Result.MOVEMENT_COMPLETE, "or turn")
    _check(not ChargeRules.can_declare_any(walker, f.battle.get_squads(), null), "or charge")
    _check_eq(ShootingRules.validate_order(walker, f.battle.get_squad(&"p2_i"), Phase.SHOOTING, true, f.battle),
        ShootingRules.OrderResult.OK, "but it may shoot")
    f.activation.end_activation()
    _complete_phase(f.activation, f.battle, f.tm)
    while f.tm.turn_number == 1:
        _complete_phase(f.activation, f.battle, f.tm)
    _check(not walker.repaired_this_turn, "next round it is free again")
    f.activation.activate(walker)
    f.movement.order_turn(walker, 15.0)
    _check(not f.movement.repair(walker, System.PLATING), "a vehicle that has turned cannot repair")
    _free_battle_fixture(f)


func test_immobile_vehicle_can_only_turn() -> void:
    var walker := _walker(&"p1_w", P1, Vector2(10, 10))
    var enemy := _squad(&"p2_i", P2, Vector2(15, 10), 1)
    walker.damage_system(System.LEGS, Severity.CATASTROPHIC)
    var f := _walker_fixture([walker, enemy])
    f.activation.activate(walker)
    _check_eq(f.movement.order_move(walker, Vector2(11, 10)), MovementRules.Result.IMMOBILE, "it cannot move")
    _check_eq(f.movement.order_turn(walker, 90.0), MovementRules.Result.OK, "it can turn")
    _near(walker.get_remaining_movement(), 1.0, "out of half its Movement")
    _check_eq(ChargeRules.validate(walker, enemy, Phase.CHARGE, true, f.battle.get_squads(), null),
        ChargeRules.Result.IMMOBILE, "it cannot charge")
    _free_battle_fixture(f)


func test_vehicle_walks_out_of_combat() -> void:
    var walker := _walker(&"p1_w", P1, Vector2(10, 10), 180.0)
    var foe := _squad(&"p2_foe", P2, Vector2(11.75, 10), 1)
    var f := _walker_fixture([walker, foe])
    _check(EngagementRules.squads_in_contact(walker, foe), "they are fighting")
    _check_eq(f.activation.can_activate(foe), ActivationController.Result.WRONG_PLAYER, "it is player 1's turn")
    _check(not f.activation.is_available(foe), "infantry cannot leave")
    _check_eq(f.activation.activate(walker), ActivationController.Result.OK, "the walker may act")
    _check_eq(f.movement.order_move(walker, Vector2(14, 10)), MovementRules.Result.BLOCKED_BY_MODEL, "not through the enemy")
    _check_eq(f.movement.order_move(walker, Vector2(6, 10)), MovementRules.Result.OK, "but away from it")
    _check(walker.left_combat_this_turn, "it left the combat")
    _check_eq(ShootingRules.validate_order(walker, foe, Phase.SHOOTING, true, f.battle),
        ShootingRules.OrderResult.LEFT_COMBAT, "no shooting")
    _check_eq(ChargeRules.validate(walker, foe, Phase.CHARGE, true, f.battle.get_squads(), f.tracker),
        ChargeRules.Result.LEFT_COMBAT, "no charging")
    f.activation.end_activation()
    _check_eq(f.activation.can_activate(foe), ActivationController.Result.OK, "the squad it left may now move")
    walker.start_vehicle_turn()
    _check(not walker.left_combat_this_turn, "it may shoot and charge again next round")
    _free_battle_fixture(f)


func test_vehicle_charge_pays_for_its_turn() -> void:
    var walker := _walker(&"p1_w", P1, Vector2(10, 10), 90.0)
    var foe := _formation(&"p2_foe", P2, [Vector2(18, 10)])
    var f := _charge_fixture([walker, foe], [1])
    _check_eq(f.activation.activate(walker), ActivationController.Result.OK, "it may charge")
    _near(ChargeRules.turn_cost_towards(walker, foe), 2.0, "a quarter turn")
    _check_eq(f.charge.declare_charge(walker, foe), ChargeRules.Result.OK, "declared")
    var result: ChargeResult = f.charge.last_result
    _check(not result.succeeded, "7 less 2 for the turn does not cover the 6.25 between them")
    _near(result.turn_cost, 2.0, "reported")
    _near(walker.facing_degrees, 0.0, "it faces its target")
    _near(walker.board_position.x, 15.0, "having gone the other 5")
    _free_charge_fixture(f)
    walker = _walker(&"p1_w", P1, Vector2(10, 10), 90.0)
    foe = _formation(&"p2_foe", P2, [Vector2(18, 10)])
    f = _charge_fixture([walker, foe], [3])
    f.activation.activate(walker)
    f.charge.declare_charge(walker, foe)
    _check(f.charge.last_result.succeeded, "9 less 2 does")
    # Behind it, a target it cannot reach even with a 6 is out of range.
    var far := _walker(&"p1_far", P1, Vector2(10, 20), 180.0)
    var target := _formation(&"p2_t", P2, [Vector2(20.5, 20)])
    _check_eq(ChargeRules.validate(far, target, Phase.CHARGE, true, [far, target], null), ChargeRules.Result.OUT_OF_RANGE,
        "8.75 and a half turn is more than 12")
    far.facing_degrees = 0.0
    _check_eq(ChargeRules.validate(far, target, Phase.CHARGE, true, [far, target], null), ChargeRules.Result.OK,
        "facing it, it is in reach")
    _free_charge_fixture(f)


func test_vehicle_that_cannot_finish_its_turn_stays_put() -> void:
    var walker := _walker(&"w", P1, Vector2(10, 10), 180.0)
    var turn := VehicleRules.turn_towards(walker, Vector2(20, 10), 1.0)
    _check(not turn.complete, "a half turn costs 4")
    _near(turn.cost, 1.0, "all it had")
    _near(absf(VehicleRules.angle_between(180.0, turn.facing)), 45.0, "it turns as far as that goes")
    var plan := SquadMover.plan_consolidate(walker, walker.get_living_models(), _formation(&"x", P2, [Vector2(20, 10)]),
        2.0, [], null, Vector2(48, 32))
    _check_eq(plan.position_of(walker.get_leader()), Vector2(10, 10), "consolidating 2 units, it does not move")
    _near(absf(VehicleRules.angle_between(180.0, plan.facing)), 90.0, "it turns 90 degrees")


func test_vehicle_consolidates_paying_for_its_turn() -> void:
    var walker := _walker(&"p1_w", P1, Vector2(10, 10), 45.0)
    var foe := _formation(&"p2_x", P2, [Vector2(16, 10)])
    var setup := _consolidation_setup([walker, foe], {&"p1_w": &"p2_x", &"p2_x": &"p1_w"})
    setup[0].consolidate([setup[3]])
    _near(walker.board_position.x, 11.0, "1 for the turn and 1 straight ahead")
    _near(walker.facing_degrees, 0.0, "facing its target")
    _free_consolidation_setup(setup)
    walker = _walker(&"p1_w", P1, Vector2(10, 10))
    walker.damage_system(System.LEGS, Severity.CATASTROPHIC)
    foe = _formation(&"p2_x", P2, [Vector2(16, 10)])
    setup = _consolidation_setup([walker, foe], {&"p1_w": &"p2_x", &"p2_x": &"p1_w"})
    setup[0].consolidate([setup[3]])
    _check_eq(walker.board_position, Vector2(10, 10), "an immobile one stays")
    _free_consolidation_setup(setup)


func test_vehicle_counts_as_its_wounds() -> void:
    var walker := _walker(&"p1_w", P1, Vector2(10, 10))
    var foes := _squad(&"p2_i", P2, Vector2(12, 8), 5)
    var objective := ObjectiveSetup.new()
    objective.objective_id = &"o"
    objective.position = Vector2(10, 10)
    objective.control_radius = 4.0
    var battle := _battle_of([walker, foes])
    _check_eq(ObjectiveRules.presence(objective, battle), {P1: 6, P2: 5}, "six wounds hold it against five models")
    walker.take_wound(0)
    walker.take_wound(0)
    _check_eq(ObjectiveRules.presence(objective, battle), {P1: 4, P2: 5}, "four do not")
    # In an engagement: two wounds lost are two models lost.
    var strike := CombatResult.new()
    strike.target_squad = walker
    for i in 2:
        strike.allocations.append(CombatResult.Allocation.new())
    var tracker := EngagementTracker.new()
    var outcome := CombatScoring.score(tracker.commit([&"p1_w", &"p2_i"]), [walker, foes], [strike])
    _check_eq([outcome.models_lost[P1], outcome.survivors[P1], outcome.survivors[P2]], [2, 4, 5], "losses and survivors")
    _check_eq(outcome.winner, P2, "2 lost and outnumbered")
    _check_eq(outcome.testing, [] as Array[SquadState], "but a vehicle never tests morale")


## System damage from strikes comes only after every strike of the engagement.
func test_vehicle_fights_with_system_damage_after_the_engagement() -> void:
    var blade := _make_melee(3, 12, 6)
    var walker := _walker(&"p1_w", P1, Vector2(10, 10))
    var front := _formation(&"p2_a", P2, [Vector2(11.75, 10)])
    var behind := _formation(&"p2_b", P2, [Vector2(8.25, 10)])
    for foe in [front, behind]:
        foe.data.models[0].melee_weapon = blade
        foe.data.profile.quality = 4
    # Turn order: walker (4 attacks, all miss), then each foe: one hit, one wound.
    var rolls: Array[int] = [1, 1, 1, 1, 6, 1, 1, 6, 6, 1, 1, 6]
    var f := _engagement_fixture([walker, front, behind], rolls)
    f.allocator.dice = ScriptedDice.new([1, 1, 5, 5])
    _finish_charge_phase(f)
    if f.engagement.get_declaring_squad():
        f.engagement.declare_target(walker, front)
    _drain_allocations(f)
    var outcome: EngagementOutcome = f.log.resolved[0]
    var by_attacker := {}
    for result in outcome.results:
        by_attacker[result.attacker_squad.squad_id] = result
    _check_eq([by_attacker[&"p2_a"].model_results[0].zone, by_attacker[&"p2_b"].model_results[0].zone],
        [Zone.FRONT, Zone.REAR], "each strike meets the zone its model stands in")
    _check_eq([walker.get_leader().wounds_remaining, outcome.models_lost[P1]], [4, 2], "two wounds, two models lost")
    _check_eq([walker.systems.severity_of(System.LEGS), walker.systems.severity_of(System.PLATING)],
        [Severity.MINOR, Severity.MAJOR], "one roll for each squad's strikes")
    _check(HUD.format_engagement_outcome(outcome).contains("System damage: 5, major"), "reported with the result")
    _check(outcome.loss_tests.is_empty(), "no morale test")
    _free_engagement_fixture(f)


func test_walker_setting_is_off_and_kept() -> void:
    for index in 2:
        var main: Main = load("res://scenes/core/Main.tscn").instantiate()
        main.scenario = load([FIXED_SCENARIO, OFFSET_FRONT][index])
        _check(not main.seats.armored_walkers, "off by default")
        main.seats.armored_walkers = true
        root.add_child(main)
        await process_frame
        for player in [P1, P2]:
            var fourth: SquadState = main.deployment.get_pending(player).back()
            _check_eq([main.deployment.get_pending(player).size(), fourth.data.display_name, fourth.get_player()],
                [4, "Armored Walker", player], "a walker for player %d in scenario %d" % [player, index])
        var again: Main = main.start_new_match()
        await process_frame
        _check_eq(again.deployment.get_pending(P1).size(), 4, "Rematch keeps it")
        again.queue_free()
        await process_frame
    _check_eq(load(FIXED_SCENARIO).forces.size(), 6, "the scenario itself is unchanged")


## A match with a walker each, in round 1's Movement phase with player 1 to act.
func _walker_match() -> Main:
    var main: Main = load("res://scenes/core/Main.tscn").instantiate()
    main.seats.armored_walkers = true
    root.add_child(main)
    await process_frame
    for at in DEPLOY_POINTS + [Vector2(44, 30.5), Vector2(4, 30.5)]:
        if main.deployment.current_player == P1 and main.deployment.get_pending(P1).size() == 1:
            main.deployment.rotate(-6)
        main.deployment.place(at)
    _check_eq(main.turn_manager.turn_number, 1, "deployed, walkers included")
    return main


func test_walker_is_deployed_turned_and_moved_on_screen() -> void:
    var main := await _walker_match()
    var walker := main.battle.get_squad(&"p1_armored_walker")
    _check_eq(walker.facing_degrees, 270.0, "the formation rotation sets its facing")
    var token := main.squad_layer.get_token(walker.squad_id)
    _check_eq(token.facing_degrees, 270.0, "shown on its token")
    main.selection.select(walker)
    var panel := main.hud.activation_panel
    _check(panel.turn_buttons[0].is_visible_in_tree(), "turning is offered")
    _check(not panel.repair_buttons[System.LEGS].is_visible_in_tree(), "repair is not, without damage")
    var key := InputEventKey.new()
    key.keycode = KEY_E
    key.pressed = true
    root.push_input(key, true)
    _near(walker.facing_degrees, 285.0, "E turns it 15 degrees")
    _check(main.activation.is_active_squad(walker), "and activates it")
    _near(token.facing_degrees, 285.0, "on its token too")
    panel.turn_buttons[2].pressed.emit()
    _near(walker.facing_degrees, 300.0, "so does the button")
    _near(walker.get_remaining_movement(), 6.0 - 2.0 / 3.0, "both paid for")
    main.move_drag.drag_started(walker, walker.board_position)
    main.move_drag.drag_moved(walker, walker.board_position + Vector2(2, 0))
    _check(_notice(main).contains("Turning 1.3, moving 2.0"), "the preview: %s" % _notice(main))
    main.move_drag.drag_released(walker, walker.board_position + Vector2(2, 0))
    _near(walker.facing_degrees, 0.0, "it faces the way it was dragged")
    main.queue_free()
    await process_frame


func test_walker_repair_is_offered_only_for_major_damage() -> void:
    var main := await _walker_match()
    var walker := main.battle.get_squad(&"p1_armored_walker")
    walker.damage_system(System.LEGS, Severity.MAJOR)
    walker.damage_system(System.PLATING, Severity.MINOR)
    main.selection.select(walker)
    var buttons := main.hud.activation_panel.repair_buttons
    _check_eq(System.values().map(func(s: int) -> bool: return buttons[s].is_visible_in_tree()), [true, false, false],
        "only for the legs")
    var info := main.hud.squad_info_panel
    _check_eq(info.systems_label.text, "Legs: major (half movement)\nPlating: minor (saves 1 worse)", "the info panel lists them")
    _check_eq(info.models_label.text, "Wounds 6/6", "and its wounds")
    _check(info.cover_label.text.contains("4+ front, 6+ rear"), "and both saves: %s" % info.cover_label.text)
    _click(buttons[System.LEGS].get_global_rect().get_center())
    _check(not walker.systems.is_damaged(System.LEGS), "clicking repairs them")
    _check(main.activation.has_activated(walker), "and spends its activation")
    main.queue_free()
    await process_frame


func test_vehicle_reach_outline_shrinks_with_the_turn() -> void:
    var walker := _walker(&"w", P1, Vector2(20, 16))
    var outline := MovementOverlay.vehicle_reach(walker, 6.0)
    _near(outline[0].distance_to(Vector2(26, 16)), 0.0, "6 straight ahead")
    var farthest_back := 20.0
    for point in outline:
        farthest_back = minf(farthest_back, point.x)
    _check(farthest_back <= 18.0 and farthest_back > 16.5, "about 2 straight back: %s" % farthest_back)
    _check(MovementOverlay.vehicle_reach(walker, 0.0).is_empty(), "nothing without movement")
    _check(not Geometry2D.triangulate_polygon(MovementOverlay.vehicle_reach(walker, 1.0)).is_empty(), "a short one can be filled")


func test_playtest_bot_plays_with_walkers() -> void:
    for path in [FIXED_SCENARIO, OFFSET_FRONT]:
        var scenario: ScenarioData = load(path).duplicate()
        scenario.round_limit = 2
        var record: Dictionary = await BotMatch.new().play(self, scenario, "test", "random", "aggressive", 3, true)
        _check_eq(record.problem, "", "%s: nothing goes wrong" % path)
        _check_eq(record.models_left.size(), 8, "%s: four squads each" % path)


## The computer turns, repairs and walks a vehicle; offered orders are legal.
func test_computer_repairs_a_vehicle_that_has_nowhere_better_to_be() -> void:
    for style in [ObjectiveBot, AggressiveBot]:
        var main := await _walker_match()
        var walker := main.battle.get_squad(&"p1_armored_walker")
        walker.damage_system(System.LEGS, Severity.MAJOR)
        main.movement._begin_squad_turn(walker)
        main.activation.activate(walker)
        var decisions := main.computer.decisions
        var decision := decisions.next_decision()
        var types := decision.options.map(func(o: Dictionary) -> String: return o.type)
        _check("repair" in types and "turn" in types and "move" in types, "all are offered: %s" % str(types))
        var option := decision.options[style.new().choose(decision)]
        _check_eq(option.type, "repair", "it repairs its legs")
        _check_eq(decisions.apply(decision, option), "", "and the game accepts it")
        main.queue_free()
        await process_frame


## Allocates every pending wound of `allocator` to the first living model.
func _allocate_all(allocator: CasualtyAllocator) -> void:
    for i in 100:
        if not allocator.is_pending():
            return
        var target: SquadState = allocator.get_pending_result().target_squad
        allocator.allocate_wound(target.get_living_models()[0].model_id)


## Frames for the boxes' contents to be laid out.
func _settle_hud() -> void:
    for i in 6:
        await process_frame


## Every box of the match screen is in its place, inside the design and clear of
## the battlefield and of each other, and nothing in it is cut off.
func _check_screen(main: Main, what: String) -> void:
    await _settle_hud()
    var hud := main.hud
    var design := Rect2(hud.frame.position, HUD.DESIGN_SIZE)
    var taken := [main.game_board.get_global_transform_with_canvas() * main.game_board.get_board_rect()]
    _check(taken[0].is_equal_approx(Rect2(design.position + HUD.BATTLEFIELD.position, HUD.BATTLEFIELD.size)),
        "%s: the battlefield is in its place: %s" % [what, taken[0]])
    for placed in [[hud.phase_banner, HUD.TOP_STRIP], [hud.move_box, HUD.MOVE_BOX], [hud.squad_info_panel, HUD.SQUAD_BOX],
            [hud.results, HUD.RESULTS_BOX], [hud.army_strip, HUD.ARMY_STRIP]]:
        var rect: Rect2 = placed[0].get_global_rect()
        _check_eq(rect, Rect2(design.position + placed[1].position, placed[1].size), "%s: %s in its place" % [what, placed[0].name])
        _check(design.encloses(rect), "%s: %s on the screen" % [what, placed[0].name])
        for other in taken:
            _check(not rect.intersects(other), "%s: %s clear of the rest" % [what, placed[0].name])
        taken.append(rect)
        if placed[0] is UiBox:
            _check_eq(placed[0].overflow(), 0.0, "%s: everything in %s fits" % [what, placed[0].name])


## The screen holds (_check_screen), and the latest result can be read whole: its
## outcome, its dice and, opened, its full report, scrolling if it must.
func _check_result_readable(main: Main, what: String) -> void:
    var results := main.hud.results
    results.show_index(results.entries.size() - 1)
    await _check_screen(main, what)
    var entry := results.latest()
    _check_eq(results.lines_label.text, "\n".join(entry.lines), "%s: its outcome is shown" % what)
    _check_eq(results.get_dice().map(func(view: DiceView) -> CombatResult: return view.result), Array(entry.attacks),
        "%s: with its own dice" % what)
    if not entry.detail.is_empty():
        results.open_detail(true)
        await _check_screen(main, "%s, opened" % what)
        _check_eq(results.detail_label.text, entry.detail, "%s: all of the report" % what)
        _check_eq(results.detail_label.get_visible_line_count(), results.detail_label.get_line_count(), "%s: every line" % what)
        _check(results.detail_label.size.x <= HUD.RESULTS_BOX.size.x, "%s: no wider than the box" % what)
        results.open_detail(false)


## The stages of dice in the latest result (four with a Damage roll).
func _dice_stages(main: Main) -> int:
    main.hud.results.show_index(main.hud.results.entries.size() - 1)
    await process_frame
    return _dice(main).stages.size()


## A new result shows at once, or once the dice on show have settled and been
## seen; the arrows step back through every result, and a new one returns to it.
func test_results_history() -> void:
    var main := await _walker_match()
    var results := main.hud.results
    var start := results.entries.size()
    var shot := _exploding_shot()
    main.hud._show_attack(shot)
    _check_eq(results.shown().title, HUD.attack_title(shot), "shown at once")
    _check(not results.is_settled(), "its dice rolling")
    main.hud._report("Next", ["Something after it"])
    _check_eq(results.latest().title, "Next", "the next result is the latest")
    _check_eq(results.shown().title, HUD.attack_title(shot), "but waits for the dice")
    results.get_dice()[0].settle()
    _check(not results.is_settled() and results.shown().title != "Next", "and until they have been seen")
    results.advance(ResultsBox.HOLD_TIME)
    _check(results.is_settled() and results.shown().title == "Next", "then takes over")
    results.older_button.pressed.emit()
    _check_eq([results.shown_index, results.shown().title], [start, HUD.attack_title(shot)], "an arrow steps back")
    _check(results.is_settled() and results.get_dice()[0].result == shot, "to the same dice, already settled")
    _check(results.caption.text.begins_with("Earlier: Round 1"), "and says when it was: %s" % results.caption.text)
    results.detail_button.pressed.emit()
    _check(results.detail_label.visible and not results.lines_label.visible, "the full report opens in its place")
    _check(results.detail_label.text.begins_with(HUD.format_combat_result(shot)), "all of it")
    for model in shot.model_results:
        _check(results.detail_label.text.contains("\n%s: " % model.model_name), "with %s's part" % model.model_name)
    results.detail_button.pressed.emit()
    _check(not results.detail_label.visible and results.lines_label.visible, "and closes")
    main.hud._report("Newest", ["Something else"])
    _check_eq(results.shown().title, "Newest", "a new result returns to the latest")
    _check(results.newer_button.disabled and not results.older_button.disabled, "with nothing after it")
    for i in range(results.entries.size() - 1, 0, -1):
        results.older_button.pressed.emit()
    _check(results.shown_index == 0 and results.older_button.disabled, "back to the very first")
    main.queue_free()
    await process_frame


## A refused order and a preview are said in the move box and leave the last
## result as it was; the next change brings the instruction back.
func test_refusals_leave_the_last_result() -> void:
    var main: Node = await _load_main()
    main.hud._report("A result", ["Its outcome"])
    var before := _latest(main)
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    main.selection.select(line)
    main.activation.activate(line)
    main.movement.order_move(line, Vector2(40.0, 30.0))
    var box: MoveBox = main.hud.move_box
    _check(_notice(main).begins_with("Out of range"), "refused: %s" % _notice(main))
    _check_eq(box.instruction.text, _notice(main), "in the instruction's place")
    _check_eq([_latest(main), main.hud.results.shown().title], [before, "A result"], "the last result stays")
    main.selection.clear_selection()
    _check_eq([_notice(main), box.instruction.text], ["", _prompt(main)], "until something changes")
    main.queue_free()
    await process_frame


## The strip under the battlefield has every squad of both sides, follows what
## happens to each, and selects it.
func test_army_strip() -> void:
    var main: Main = await _fixed_main()
    var strip := main.hud.army_strip
    _check_eq(strip.chips.map(func(chip: ArmyChip) -> int: return chip.state.get_player()), [1, 1, 1, 2, 2, 2],
        "both sides, Player 1's first, before any is placed")
    _check(strip.chips.all(func(chip: ArmyChip) -> bool: return chip.status in ["To place", "Placing"]), "still to be placed")
    var other := main.deployment.get_pending(main.deployment.current_player)[1]
    strip.chip_of(other).pressed.emit()
    _check_eq(main.deployment.get_current_squad(), other, "a chip takes its squad in hand")
    _deploy_all(main)
    var line := main.battle.get_squad(&"p1_line_squad")
    var chip := strip.chip_of(line)
    chip.pressed.emit()
    _check(main.selection.selected_squad == line and chip.selected, "a chip selects its squad")
    _check_eq([chip.count_text(), chip.status, chip.acted], ["10/10", "", false], "at full strength")
    line.take_wound(line.get_living_models()[3].model_id)
    _check_eq([chip.count_text(), chip.strength()], ["9/10", 0.9], "a model lost")
    line.morale_status = SquadState.MoraleStatus.SHAKEN
    _check_eq(chip.status, "Shaken", "its morale")
    if main.activation.get_active_player() != P1:
        main.activation.activate(main.battle.get_squad(&"p2_line_squad"))
        main.activation.end_activation()
    main.activation.activate(line)
    main.activation.end_activation()
    _check(chip.acted, "it has acted")
    main.battle.remove_squad(line.squad_id)
    _check(chip.gone and strip.chips.size() == 6, "and once gone it keeps its place, crossed out")
    main.selection.clear_selection()
    chip.pressed.emit()
    _check_eq(main.selection.selected_squad, null, "with nothing left to select")
    main.queue_free()
    await process_frame


## A strike that left a vehicle standing is still told right once a later strike
## of the engagement has destroyed it.
func test_strike_on_a_vehicle_destroyed_since() -> void:
    var walker := _walker(&"p2_w", P2, Vector2(20, 16))
    var strike := _strike(_squad(&"p1_a", P1, Vector2(21.5, 16), 1), walker, 0)
    _check(HUD.target_status_text(strike).ends_with("wounds left"), "standing: %s" % HUD.target_status_text(strike))
    strike.models_remaining = 1
    walker.get_leader().removed = true
    _check_eq(walker.get_living_models().size(), 0, "then destroyed")
    _check_eq(HUD.target_status_text(strike), "%s destroyed" % walker.data.display_name, "and said so")


## The largest squad takes its wounds from one grid, every button in the box.
func test_sixteen_models_fit_the_move_box() -> void:
    var main: Main = await _faction_match(SeatSettings.Force.TRIBES, SeatSettings.Force.ALCHEMISTS, FIXED_SCENARIO, 0)
    var levy: SquadState
    for state in main.battle.get_squads():
        if state.get_model_count() == 16:
            levy = state
    var shooter := _make_shooter(&"p2_gun", P2, levy.board_position + Vector2(3, 0), [["A", _make_weapon(24.0, 2), Vector2.ZERO]])
    var shot := ShootingRules.resolve(shooter, levy, LineOfSight.new(), ScriptedDice.new([6, 6]))
    DamageRules.resolve_wounds_and_saves(shot, ScriptedDice.new([6, 6, 1, 1]))
    main.casualties.begin(shot)
    var panel := main.hud.allocation_panel
    _check_eq(panel.get_child_count(), 16, "a button for each model")
    await _check_screen(main, "sixteen models")
    for button in panel.get_children():
        _check(main.hud.move_box.get_global_rect().encloses(button.get_global_rect()), "in the box: %s" % button.get_global_rect())
    _check_eq([main.hud.squad_info_panel.caption.text, main.hud.squad_info_panel.name_label.text],
        ["Taking wounds", levy.data.display_name], "the squad box shows the squad")
    main.queue_free()
    await process_frame


## Every unit that an army can field, at every size and with every special weapon
## or role it can take: each model's name is whole on its button, and all of the
## buttons are in the box.
func test_allocation_buttons_show_whole_names() -> void:
    var main: Main = await _faction_match(SeatSettings.Force.TRIBES, SeatSettings.Force.ALCHEMISTS)
    var panel := main.hud.allocation_panel
    var shooter := _make_shooter(&"p2_gun", P2, Vector2(20, 20), [["A", _make_weapon(24.0, 2), Vector2.ZERO]])
    var seen: Array[String] = []
    for faction in ArmyRules.FACTIONS:
        for entry: UnitEntry in faction.units:
            for models in range(entry.base_models(), entry.most_models() + 1):
                for option: UnitOption in [null] + entry.options:
                    var data := entry.squad_with(models, [String(option.option_id)] if option else [])
                    if data.models.size() < 2 or (option and option.model_name.is_empty()):
                        continue
                    data = data.duplicate()
                    data.squad_id = &"p1_wounded"
                    data.player = P1
                    var squad := SquadState.new(data, Vector2(18, 20))
                    var shot := ShootingRules.resolve(shooter, squad, LineOfSight.new(), ScriptedDice.new([6, 6]))
                    DamageRules.resolve_wounds_and_saves(shot, ScriptedDice.new([6, 6, 1, 1]))
                    main.casualties.begin(shot)
                    await _settle_hud()
                    var box := main.hud.move_box.get_global_rect()
                    _check_eq(main.hud.move_box.overflow(), 0.0, "%s, %d models: nothing cut off" % [data.display_name, models])
                    _check_eq(panel.get_child_count(), models, "%s: a button for each model" % data.display_name)
                    for button: Button in panel.get_children():
                        var room := button.size.x - button.get_theme_stylebox("normal").get_minimum_size().x
                        var words := button.text.split(" ") if button.autowrap_mode != TextServer.AUTOWRAP_OFF else PackedStringArray([button.text])
                        for word in words:
                            _check(button.get_theme_font("font").get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1,
                                button.get_theme_font_size("font_size")).x <= room, "\"%s\" is whole among %d models" % [button.text, models])
                        _check(button.size.y >= button.get_combined_minimum_size().y and box.encloses(button.get_global_rect()),
                            "\"%s\" is in the box among %d models" % [button.text, models])
                        if not seen.has(button.text):
                            seen.append(button.text)
                    while main.casualties.get_pending_result():
                        for button: Button in panel.get_children():
                            if not button.disabled:
                                button.pressed.emit()
                                break
    for text in ["Breaker with charge", "Hunter with long rifle", "Levy firebomber", "Pressure-Born harpooner (2\u00a0W)"]:
        _check(seen.has(text), "%s was shown" % text)
    main.queue_free()
    await process_frame


## The Weapon button is wholly inside the move box, whichever weapon is chosen.
func test_weapon_button_fits_the_move_box() -> void:
    var main := await _walker_match()
    var panel := main.hud.activation_panel
    _complete_phase(main.activation, main.battle, main.turn_manager)
    _check_eq(main.turn_manager.current_phase, Phase.SHOOTING, "the Shooting phase")
    var support := main.battle.get_squad(&"p%d_support_squad" % main.activation.get_active_player())
    main.selection.select(support)
    for expected in ["Choose weapon: Heavy weapon\n(no charge this round)", "Weapon: Support rifle",
            "Weapon: Heavy weapon\n(no charge this round)"]:
        if expected.begins_with("Weapon"):
            panel.weapon_button.pressed.emit()
        await _settle_hud()
        _check_eq(panel.weapon_button.text, expected, "the weapon offered")
        await _check_screen(main, expected)
        var button := panel.weapon_button.get_global_rect()
        _check(main.hud.move_box.get_global_rect().encloses(button), "%s: the button is inside the box" % expected)
    main.queue_free()
    await process_frame


## The boxes stand still through a whole match, in windows of any shape, with no
## text smaller than the smallest size.
func test_screen_holds_through_a_match() -> void:
    var window_size := root.size
    var main := _computer_match(OFFSET_FRONT, Seat.PERSON, Seat.OBJECTIVE, 2)
    var shapes := [Vector2i(1600, 900), Vector2i(1600, 1000), Vector2i(1280, 720), Vector2i(2100, 900)]
    for i in shapes.size():
        root.size = shapes[i]
        await _check_screen(main, "%s, round %d" % [shapes[i], main.turn_manager.turn_number])
        for node in main.hud.find_children("*", "Control", true, false):
            if (node is Label or node is Button) and node.is_visible_in_tree():
                _check(node.get_theme_font_size("font_size") >= UiTheme.SMALL, "%s: letters of size %d" % [
                    node.get_path(), node.get_theme_font_size("font_size")])
        var before: int = main.hud.results.entries.size()
        var stop := func() -> bool: return main.hud.results.entries.size() >= before + 12
        await _run_computer_match(main, RandomBot.new(), stop)
    root.size = window_size
    main.queue_free()
    await process_frame


## However long a walker's report, every box keeps its place, the whole report can
## be read in the results box, and the dice beside it are its own.
func test_long_vehicle_reports_fit_on_screen() -> void:
    var main := await _walker_match()
    var hud := main.hud
    var w1 := main.battle.get_squad(&"p1_armored_walker")
    var w2 := main.battle.get_squad(&"p2_armored_walker")
    var line := main.battle.get_squad(&"p1_line_squad")
    var foes := main.battle.get_squad(&"p2_line_squad")
    # The Line Squad shoots the walker from behind: 3 unsaved wounds, system damage.
    w2.board_position = Vector2(28, 18)
    w2.facing_degrees = 0.0
    line.board_position = Vector2(21, 18)
    _complete_phase(main.activation, main.battle, main.turn_manager)
    _check_eq(main.activation.get_active_player(), P1, "player 1 shoots first")
    var rolls: Array[int] = [6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 1, 6, 1, 6, 1, 1, 1, 1, 1, 1, 1, 1]
    main.shooting.dice = ScriptedDice.new(rolls)
    main.casualties.dice = ScriptedDice.new([2, 1])
    main.selection.select(line)
    _check_eq(main.shooting_input.target_clicked(w2), ShootingRules.OrderResult.OK, "it shoots")
    var report := _latest(main)
    _check(report.contains("System damage: 2+2=4, major"), "with system damage: %s" % report)
    await _check_result_readable(main, "rear shot, the shooter selected")
    main.selection.select(w2)
    await _check_result_readable(main, "rear shot, the damaged walker selected")
    _check_eq(_latest(main), report, "the same report")
    # A walker carrying damage previews a charge, the shot's dice still shown.
    w1.damage_system(System.WEAPONS, Severity.MAJOR)
    w1.damage_system(System.PLATING, Severity.MAJOR)
    w1.board_position = Vector2(20, 26)
    w1.facing_degrees = 0.0
    foes.board_position = Vector2(25, 23)
    for i in 10:
        if main.turn_manager.current_phase == Phase.CHARGE:
            break
        _complete_phase(main.activation, main.battle, main.turn_manager)
    _check_eq(main.turn_manager.current_phase, Phase.CHARGE, "the Charge phase")
    main.selection.select(w1)
    _check_eq(main.activation.activate(w1), ActivationController.Result.OK, "the walker activates")
    main._on_squad_right_clicked(foes, foes.board_position)
    _check(_notice(main).begins_with("Preview: charge"), "a charge preview: %s" % _notice(main))
    _check(_latest(main) == report or main.hud.results.entries.any(func(e): return e.text() == report), "the shot's report is kept")
    await _check_result_readable(main, "walker charge preview")
    # Close combat: the walker's power fist, and the Line Squad's strikes on it.
    var fist := AssaultRules.resolve_strike(w1, foes, [w1.get_leader()], ScriptedDice.new([6, 6, 6, 1]))
    DamageRules.resolve_wounds_and_saves(fist, ScriptedDice.new([6, 6, 2]))
    for i in fist.get_unsaved_wounds():
        fist.allocations.append(CombatResult.Allocation.new())
    hud._show_attack(fist)
    _check(_latest(main).contains("Power fist") or _latest(main).contains("Armored walker"), "a fist report")
    _check(_latest(main).contains("Damage 2: 3 hits took 3 wounds"), "with its Damage: %s" % _latest(main))
    await _check_result_readable(main, "power fist strike")
    var strikes := AssaultRules.resolve_strike(foes, w1, foes.get_living_models(), DiceRoller.new(4))
    DamageRules.resolve_wounds_and_saves(strikes, DiceRoller.new(5))
    for i in 3:
        strikes.allocations.append(CombatResult.Allocation.new())
    strikes.system_damage = SystemDamageRules.resolve(w1, 3, ScriptedDice.new([4, 3, 4]))
    var outcome := CombatScoring.score(EngagementTracker.new().commit([w1.squad_id, foes.squad_id]), [w1, foes],
        [fist, strikes])
    hud._on_engagement_resolved(outcome)
    _check(_latest(main).contains("strike on Player 1's Armored Walker. System damage: 4+2=6, catastrophic"),
        "the engagement result: %s" % _latest(main))
    _check(_latest(main).contains("Armored Walker's strike on Player 2's Line Squad. Damage 2: 3 hits took 3 wounds"),
        "with the power fist's Damage: %s" % _latest(main))
    await _check_result_readable(main, "engagement result with system damage")
    # A walker shot to destruction explodes over three squads, one a walker.
    var shot := _exploding_shot()
    hud._show_attack(shot)
    _check(_latest(main).contains("it explodes") and _latest(main).contains("Blast on"), "an explosion: %s" % _latest(main))
    main.selection.select(w1)
    await _check_result_readable(main, "explosion, a damaged walker selected")
    # A weapon that rolls its Damage: a fourth row of dice in the sidebar.
    var rolled := _exploding_shot(true)
    hud._show_attack(rolled)
    _check_eq(await _dice_stages(main), 4, "a Damage row")
    _check(_latest(main).contains("Damage 3, 1: 1 hit took 1 wound") and _latest(main).contains("Blast on"),
        "a rolled Damage explosion: %s" % _latest(main))
    await _check_result_readable(main, "rolled Damage explosion, a damaged walker selected")
    # ... shooting a walker from behind, with system damage.
    var gun := _make_weapon(24.0, 2)
    gun.weapon_name = "Melta lance"
    gun.strength = 5
    gun.armor_piercing = 1
    gun.rolls_damage = true
    w2.board_position = Vector2(28, 18)
    w2.facing_degrees = 0.0
    var lancers := _make_shooter(&"p1_lancers", P1, Vector2(21, 18), [["A", gun, Vector2.ZERO], ["B", gun, Vector2(0, 1)]])
    # Hits 6 6 6 6; A wounds 6 6, saves 1 6; B wounds 6 6, saves 1 1; Damage dice 3 1 2
    # (2, 1, 1).
    var dice := ScriptedDice.new([6, 6, 6, 6, 6, 6, 1, 6, 6, 6, 1, 1, 3, 1, 2])
    var rear := ShootingRules.resolve(lancers, w2, LineOfSight.new(), dice)
    DamageRules.resolve_wounds_and_saves(rear, dice)
    _check(dice.rolls.is_empty(), "every die of the rear shot rolled")
    for wounds in [2, 1, 1]:
        var allocation := CombatResult.Allocation.new()
        allocation.wounds_lost = wounds
        rear.allocations.append(allocation)
    rear.system_damage = SystemDamageRules.resolve(w2, 4, ScriptedDice.new([4, 3, 4]))
    rear.models_remaining = 1
    hud._show_attack(rear)
    _check_eq(await _dice_stages(main), 4, "a Damage row for the rear shot")
    _check(_latest(main).contains("Damage 2, 1, 1: 3 hits took 4 wounds") and _latest(main).contains("System damage: 4+3=7"),
        "rolled Damage from behind, with system damage: %s" % _latest(main))
    await _check_result_readable(main, "rolled Damage rear shot, a damaged walker selected")
    main.selection.select(w2)  # cancels the charge preview: the report is shown again
    await _check_result_readable(main, "rolled Damage rear shot, the target selected")
    main.queue_free()
    await process_frame


# --- Weapon Damage ---

## A melee weapon for tests with `damage`, or one that rolls it if that is 0.
func _damage_blade(damage: int) -> WeaponProfile:
    var weapon := _make_melee(1)
    weapon.weapon_name = "Test maul"
    weapon.damage = maxi(damage, 1)
    weapon.rolls_damage = damage == 0
    return weapon


## A rolled strike whose `unsaved` hits come from `weapon`; `dice` are its
## Damage dice, if it rolls them.
func _damage_strike(attacker: SquadState, target: SquadState, weapon: WeaponProfile, unsaved: int,
        dice: Array[int] = []) -> CombatResult:
    var result := _strike(attacker, target, unsaved)
    var model := result.model_results[0]
    model.weapon = weapon
    model.hits = 0  # already rolled to wound: only the Damage is resolved here
    model.damages.clear()
    DamageRules.resolve_wounds_and_saves(result, ScriptedDice.new(dice))
    model.hits = unsaved
    return result


func test_damage_values_of_weapons() -> void:
    _check_eq(range(1, 7).map(DamageRules.damage_from_die), [1, 1, 2, 2, 3, 3], "a rolled Damage is half the die, rounded up")
    _check_eq([_damage_blade(1).has_extra_damage(), _damage_blade(2).has_extra_damage(), _damage_blade(0).has_extra_damage()],
        [false, true, true], "which weapons are described with a Damage")
    _check_eq([_damage_blade(2).damage_text(), _damage_blade(0).damage_text()], ["Damage 2", "Damage 1 to 3"], "and how")
    for file in DirAccess.get_files_at("res://data/forces/weapons"):
        var weapon: WeaponProfile = load("res://data/forces/weapons/" + file)
        _check_eq([weapon.damage, weapon.rolls_damage], [2 if weapon.weapon_name in ["Power fist", "Breaker hammer",
            "Plasma gun", "Great hammer", "Leader's hammer"] else 1, weapon.weapon_name == "Alter cannon"], weapon.weapon_name)
    var stomp: WeaponProfile = load("res://data/forces/weapons/stomp.tres")
    _check_eq([stomp.damage, stomp.rolls_damage, stomp.has_extra_damage()], [1, false, false], "the walker's Stomp has Damage 1")


func test_damage_is_rolled_after_every_save() -> void:
    var gun := _make_weapon(24.0, 2)
    gun.rolls_damage = true
    var target := _make_shooter(&"p2_t", P2, Vector2(20, 10), [["A", null, Vector2.ZERO]], 4, 6)
    target.data.profile.armor_save = 4
    var shooter := _make_shooter(&"p1_a", P1, Vector2(10, 10), [["G", gun, Vector2.ZERO], ["H", gun, Vector2(0, 1)]])
    # Hits 6 6, 6 6. G wounds 6 6, saves 1 5; H wounds 6 6, saves 2 3. Then three Damage dice.
    var dice := ScriptedDice.new([6, 6, 6, 6, 6, 6, 1, 5, 6, 6, 2, 3, 6, 1, 4])
    var result := ShootingRules.resolve(shooter, target, LineOfSight.new(), dice)
    DamageRules.resolve_wounds_and_saves(result, dice)
    _check_eq(result.model_results.map(func(m): return m.damage_rolls), [[6], [1, 4]], "a die for each unsaved hit")
    _check_eq(result.get_damages(), [3, 1, 2] as Array[int], "1, 2 and 3, in the order rolled")
    _check(dice.rolls.is_empty(), "and no other dice")
    var sidebar := DiceView.new()
    root.add_child(sidebar)
    sidebar.show_result(result)
    sidebar.settle()
    _check(sidebar.is_settled(), "all four stages settle")
    _check_eq([sidebar.get_row(3).visible, sidebar.get_row(3).drawn_faces()], [true, [6, 1, 4] as Array[int]], "shown in a fourth row")
    _check(sidebar.get_header(3).text.begins_with("3, 1, 2"), sidebar.get_header(3).text)
    gun.rolls_damage = false
    gun.damage = 2
    dice = ScriptedDice.new([6, 1, 1, 1, 6, 1])
    result = ShootingRules.resolve(shooter, target, LineOfSight.new(), dice)
    DamageRules.resolve_wounds_and_saves(result, dice)
    _check_eq(result.get_damages(), [2] as Array[int], "a fixed Damage uses no die")
    sidebar.show_result(result)
    sidebar.settle()
    _check(sidebar.is_settled() and not sidebar.get_row(3).is_visible_in_tree() and not sidebar.get_header(3).is_visible_in_tree(), "and gets no row")
    sidebar.queue_free()


func test_damage_beyond_a_models_wounds_is_lost() -> void:
    var a := _squad(&"p1_a", P1, Vector2(10, 10), 1)
    var single := _squad(&"p2_s", P2, Vector2(20, 10), 3)
    var teams := _make_shooter(&"p2_t", P2, Vector2(30, 10),
        [["A", null, Vector2.ZERO], ["B", null, Vector2(1, 0)], ["C", null, Vector2(2, 0)]], 4, 2)
    var tough := _make_shooter(&"p2_u", P2, Vector2(30, 20), [["A", null, Vector2.ZERO], ["B", null, Vector2(1, 0)]], 4, 3)
    var f := _queue_fixture([a, single, teams, tough])
    var strikes: Array[CombatResult] = [_damage_strike(a, single, _damage_blade(2), 1),
        _damage_strike(a, teams, _damage_blade(2), 2), _damage_strike(a, tough, _damage_blade(0), 2, [1, 6])]
    _check(f.allocator.enqueue(strikes), "queued")
    _check_eq(f.allocator.get_next_damage(), 2, "the defender is told what the next hit takes")
    f.allocator.allocate_wound(1)
    _check_eq(_team_wounds(single), [1, 0, 1], "a Damage 2 hit removes one one-wound model")
    _check_eq(strikes[0].get_wounds_lost(), 1, "and takes one wound")
    f.allocator.allocate_wound(2)
    _check_eq(_team_wounds(teams), [2, 2, 0], "the first removes a two-wound model")
    _check(f.allocator.is_pending(), "and the second is the defender's choice again")
    f.allocator.allocate_wound(0)
    _check_eq(_team_wounds(teams), [0, 2, 0], "two hits, two models")
    _check_eq(f.allocator.get_next_damage(), 1, "rolled hits come in the order rolled")
    f.allocator.allocate_wound(1)
    _check_eq(_team_wounds(tough), [3, 0], "the wounded model takes the 3 as well; one wound of it is lost")
    _check_eq(strikes[2].get_wounds_lost(), 3, "three wounds, not four")
    _check_eq(HUD.damage_line(strikes[2]), "Damage 1, 3: 2 hits took 3 wounds", "reported apart")
    _check(HUD.format_strikes(strikes).contains("2 unsaved (Damage 1, 3)"), "and with the strikes: %s" % HUD.format_strikes(strikes))
    _free_queue_fixture(f)


func test_damage_against_a_walker() -> void:
    # [unsaved hits, wounds it has lost, wounds left, system damage bonus or -1 for no roll]
    for case in [[1, 0, 4, 1], [2, 0, 2, 3], [3, 0, 0, -1], [1, 5, 0, -1], [2, 3, 0, -1]]:
        var a := _squad(&"p1_a", P1, Vector2(10, 10), 1)
        var walker := _walker(&"p2_w", P2, Vector2(20, 10))
        if case[1] > 0:
            walker.take_wound(0, true, case[1])
        var f := _queue_fixture([a, walker])
        var dice: Array[int] = []
        if case[3] >= 0:
            dice = [1, 1]
        f.allocator.dice = ScriptedDice.new(dice)
        var strike := _damage_strike(a, walker, _damage_blade(2), case[0])
        f.allocator.enqueue([strike] as Array[CombatResult])
        var bonus := strike.system_damage.bonus if strike.system_damage else -1
        _check_eq([_team_wounds(walker)[0], bonus], [case[2], case[3]], "%d hits after %d wounds" % [case[0], case[1]])
        _check_eq(strike.get_wounds_lost(), 6 - case[1] - case[2], "only wounds it had")
        var outcome := CombatScoring.score(EngagementTracker.new().commit([&"p1_a", &"p2_w"]), [a, walker], [strike])
        _check_eq(outcome.models_lost[P2], 6 - case[1] - case[2], "each counts as a model lost")
        var report := HUD.format_engagement_outcome(outcome)
        _check(report.contains(HUD.damage_line(strike)), "hits and wounds are reported: %s" % report)
        _check_eq(report.contains("System damage:"), case[3] >= 0, "with any system damage")
        _free_queue_fixture(f)


func test_computer_values_damage_without_waste() -> void:
    var average := DamageRules.average_wounds_lost
    _near(average.call(_damage_blade(1), [6]), 1.0, "Damage 1")
    _near(average.call(_damage_blade(2), [1, 1, 1]), 1.0, "wasted on one-wound models")
    _near(average.call(_damage_blade(2), [2, 2]), 2.0, "not on two-wound models")
    _near(average.call(_damage_blade(2), [3]), 1.5, "half wasted at the end")
    _near(average.call(_damage_blade(2), [6]), 2.0, "a fresh walker")
    _near(average.call(_damage_blade(2), [6, 1]), 1.75, "a mix")
    _near(average.call(_damage_blade(0), [1]), 1.0, "rolled, on one wound")
    _near(average.call(_damage_blade(0), [2]), 1.5, "a third of the dice need a second hit")


func test_damage_is_shown_to_the_players() -> void:
    var main := await _walker_match()
    var walker := main.battle.get_squad(&"p1_armored_walker")
    main.selection.select(walker)
    var info := main.hud.squad_info_panel
    _check(info.weapons_label.is_visible_in_tree(), "the info panel")
    _check_eq(info.weapons_label.text, "Power fist: Damage 2", "names weapons above Damage 1")
    walker.get_leader().destroy_weapon(walker.get_leader().get_melee_weapon())
    walker.damage_system(System.WEAPONS, Severity.CATASTROPHIC)
    _check(not info.weapons_label.visible, "until they are destroyed")
    var line := main.battle.get_squad(&"p1_line_squad")
    main.selection.select(line)
    _check(not info.weapons_label.visible, "nothing for ordinary weapons")
    var results: Array[CombatResult] = [_damage_strike(walker, line, _damage_blade(2), 2)]
    main.casualties.enqueue(results)
    _check(main.hud.action_prompt.heading.ends_with("allocate 2 hits") and _prompt(main).ends_with("The next hit takes 2 wounds."),
        "the defender's box: %s" % _prompt(main))
    main.queue_free()
    await process_frame


## A shot that destroys a walker, which explodes: the blast reaches the firing
## squad, another squad and a walker that takes system damage.
## With `rolled`, its gun rolls its Damage: 3 then 1.
func _exploding_shot(rolled := false) -> CombatResult:
    var walker := _walker(&"p2_w", P2, Vector2(20, 16))
    walker.get_leader().wounds_remaining = 1
    var gun := _make_weapon(30.0, 1)
    gun.strength = 12
    gun.armor_piercing = 6
    gun.rolls_damage = rolled
    var shooter := _make_shooter(&"p1_a", P1, Vector2(22.5, 16), [["A", gun, Vector2.ZERO], ["B", gun, Vector2(0, 1)]])
    var near := _squad(&"p1_b", P1, Vector2(20, 18.5), 1)
    var other := _walker(&"p1_w", P1, Vector2(17, 16))
    var f := _battle_fixture([shooter, near, other, walker, _squad(&"p2_far", P2, Vector2(40, 30), 1)])
    _complete_phase(f.activation, f.battle, f.tm)
    if f.activation.get_active_player() == P2:
        f.activation.activate(f.battle.get_squad(&"p2_far"))
        f.activation.end_activation()
    var rolls: Array[int] = [6, 6, 6, 6]
    if rolled:
        rolls.append_array([5, 2])
    f.shooting.dice = ScriptedDice.new(rolls)
    # Destroyed on a 3, then a 6 to explode; the other walker's front save of
    # 3+ fails on a 2; its system damage 4, 6: plating, major.
    f.shooting.allocator.dice = ScriptedDice.new([3, 6, 2, 4, 6])
    var results := []
    f.shooting.shot_resolved.connect(func(r: CombatResult) -> void: results.append(r))
    f.activation.activate(shooter)
    f.shooting.order_shot(shooter, walker)
    _free_battle_fixture(f)
    return results[0] if not results.is_empty() else CombatResult.new()


func test_destroyed_walker_rolls_to_explode() -> void:
    # [dice, wounds lost in the attack, explodes, explosion die, catastrophic]
    for case in [[[6], 1, true, 0, true], [[4], 3, true, 0, true], [[3, 6], 2, true, 6, false],
            [[3, 5], 2, false, 5, false], [[5, 1], 1, false, 1, false]]:
        var walker := _walker(&"w", P1, Vector2(10, 10))
        walker.get_leader().wounds_remaining = 1
        walker.take_wound(0)
        var rolls: Array[int] = []
        rolls.assign(case[0])
        var dice := ScriptedDice.new(rolls)
        var destruction := ExplosionRules.resolve(walker, case[1], [], dice)
        _check_eq([destruction.exploded, destruction.explosion_die, destruction.is_catastrophic(), destruction.bonus],
            [case[2], case[3], case[4], case[1] - 1], "dice %s, %d lost" % [case[0], case[1]])
        _check(dice.rolls.is_empty(), "every die rolled: %s" % [case[0]])
    var walker := _walker(&"w", P1, Vector2(10, 10))
    _check(ExplosionRules.resolve(walker, 2, [], ScriptedDice.new([])) == null, "a walker that survives does not")
    _check(ExplosionRules.resolve(_squad(&"i", P1, Vector2.ZERO, 1), 1, [], ScriptedDice.new([])) == null,
        "nor does infantry")
    walker.get_leader().wounds_remaining = 1
    walker.take_wound(0)
    var roll := ExplosionRules.resolve(walker, 3, [], ScriptedDice.new([4]))
    _check_eq(VehicleText.destruction_lines(roll), PackedStringArray(["Destroyed: 4+2=6, catastrophic: it explodes",
        "Blast: nothing within 3.0"]), "reported")
    roll = ExplosionRules.resolve(walker, 1, [], ScriptedDice.new([3, 2]))
    _check_eq(VehicleText.destruction_lines(roll), PackedStringArray(["Destroyed: 3. Die 2: no explosion"]), "no blast")


func test_walker_explosion_wounds_every_model_within_its_blast() -> void:
    var dead := _walker(&"p2_dead", P2, Vector2(20, 16))
    dead.get_leader().wounds_remaining = 1
    dead.take_wound(0)
    # A base partly within 3 of the centre is hit; one just beyond it is not.
    var foes := _squad(&"p1_i", P1, Vector2(23.4, 16), 2)
    var friends := _squad(&"p2_i", P2, Vector2(17, 16), 2)
    friends.data.profile.armor_save = 5
    var far := _squad(&"p1_far", P1, Vector2(30, 16), 1)
    # A walker facing away: the blast strikes its rear (5+).
    var walker := _walker(&"p1_w", P1, Vector2(20, 20), 90.0)
    var squads := [foes, friends, far, walker]
    # Severity 6; friends save 5 (saved) and 1 (not); the walker's 4 fails;
    # its system damage 3, 5: plating, minor.
    var dice := ScriptedDice.new([6, 5, 1, 4, 3, 5])
    var blast := ExplosionRules.resolve(dead, 1, squads, dice)
    _check(dice.rolls.is_empty(), "every die rolled")
    _check_eq(blast.hits.map(func(h): return h.squad.squad_id), [&"p1_i", &"p2_i", &"p1_w"], "both sides, walkers too")
    var hit_foes: ExplosionRules.BlastHit = blast.hits[0]
    _check_eq([hit_foes.models_hit, hit_foes.save_targets, hit_foes.removed, foes.get_model_count()], [1, [0], 1, 1],
        "the model partly within is removed; no save without armor")
    _check(foes.lost_models_since_morale, "it counts for the Morale phase")
    var hit_friends: ExplosionRules.BlastHit = blast.hits[1]
    _check_eq([hit_friends.models_hit, hit_friends.saves, hit_friends.removed], [2, 1, 1], "each model saves its own wound")
    var hit_walker: ExplosionRules.BlastHit = blast.hits[2]
    _check_eq([hit_walker.save_targets, hit_walker.wounds_lost, walker.get_leader().wounds_remaining], [[5], 1, 5],
        "a vehicle saves with the zone facing the blast")
    _check_eq([hit_walker.system_damage.severity, hit_walker.system_damage.system], [Severity.MINOR, System.PLATING],
        "and rolls system damage")
    _check_eq(far.get_model_count(), 1, "out of reach")
    _check_eq(VehicleText.blast(blast), PackedStringArray(["Blast on Player 1's p1_i: 1 hit, 0 saved, 1 removed",
        "Blast on Player 2's p2_i: 2 hit, 1 saved, 1 removed",
        "Blast on Player 1's Armored Walker: 1 hit, 0 saved, 1 wound lost",
        "System damage: 3, minor. Die 5: plating, saves 1 worse to the end of next round"]), "reported")
    # A walker the blast destroys explodes in turn.
    var next := _walker(&"p1_next", P1, Vector2(23, 16))
    next.get_leader().wounds_remaining = 1
    var beyond := _squad(&"p2_beyond", P2, Vector2(26.5, 16), 1)
    dead = _walker(&"p2_dead", P2, Vector2(20, 16))
    dead.get_leader().wounds_remaining = 1
    dead.take_wound(0)
    dice = ScriptedDice.new([6, 1, 6])
    blast = ExplosionRules.resolve(dead, 1, [next, beyond], dice)
    _check(dice.rolls.is_empty(), "every die rolled in the chain")
    _check_eq(blast.hits.size(), 1, "the first blast reaches only the walker")
    var chained: ExplosionRules.Destruction = blast.hits[0].destruction
    _check(chained != null and chained.exploded, "which explodes")
    _check_eq(beyond.get_model_count(), 0, "and its blast reaches further")
    _check_eq(blast.destroyed_squads(), [next, beyond] as Array[SquadState], "both destroyed")
    _check_eq(blast.models_removed(), 2, "two models removed")


## A walker shot to destruction explodes after the allocation; the blast
## destroys the firing squad and another, and the phase goes on.
func test_walker_shot_to_destruction_explodes() -> void:
    var results := []
    var walker := _walker(&"p2_w", P2, Vector2(20, 16))
    walker.get_leader().wounds_remaining = 1
    var gun := _make_weapon(30.0, 1)
    gun.strength = 12
    gun.armor_piercing = 6
    var shooter := _make_shooter(&"p1_a", P1, Vector2(22.5, 16), [["A", gun, Vector2.ZERO]])
    var near := _squad(&"p1_b", P1, Vector2(20, 18.5), 1)
    var far := _squad(&"p2_far", P2, Vector2(40, 30), 1)
    var f := _battle_fixture([shooter, near, walker, far])
    _complete_phase(f.activation, f.battle, f.tm)
    _check_eq(f.activation.get_active_player(), P1, "player 1 shoots first")
    f.shooting.dice = ScriptedDice.new([6, 6])
    f.shooting.allocator.dice = ScriptedDice.new([6])
    f.shooting.shot_resolved.connect(func(r: CombatResult) -> void: results.append(r))
    var removed := []
    f.battle.squad_removed.connect(func(s: SquadState) -> void: removed.append(s.squad_id))
    f.activation.activate(shooter)
    _check_eq(f.shooting.order_shot(shooter, walker), ShootingRules.OrderResult.OK, "it shoots")
    _check_eq(results.size(), 1, "the shot resolves once")
    var result: CombatResult = results[0]
    _check(result.destruction != null and result.destruction.exploded, "the walker explodes")
    _check_eq(removed, [&"p2_w", &"p1_b", &"p1_a"], "the walker, the squad nearby, then the firing squad")
    _check_eq(f.battle.get_squads(), [far] as Array[SquadState], "only the far squad is left")
    _check_eq([f.tm.current_phase, f.activation.get_active_player(), f.activation.active_squad],
        [Phase.SHOOTING, P2, null], "the activation ended once, and player 2 acts")
    var text := HUD.format_combat_result(result)
    _check(text.contains("Destroyed: 6, catastrophic: it explodes\nBlast on Player 1's p1_a: 1 hit, 0 saved, 1 removed, destroyed"),
        "reported: %s" % text)
    var outcome := "\n".join(HUD.outcome_lines(result))
    _check(outcome.contains("explodes") and outcome.contains("p1_a"), "in the result's outcome: %s" % outcome)
    _free_battle_fixture(f)


## The explosion roll adds 1 for every wound the walker actually lost after
## the first: Damage beyond its last wound is not a wound lost. The blast
## takes one wound from each model it reaches, whatever the attack's Damage.
func test_walker_explosion_counts_wounds_actually_lost() -> void:
    # A power fist (Damage 2) strike on a walker with 3 wounds left: 2 + 1.
    var fist: WeaponProfile = load("res://data/forces/weapons/power_fist.tres")
    var a := _squad(&"p1_a", P1, Vector2(10, 10), 1)
    var walker := _walker(&"p2_w", P2, Vector2(20, 10))
    walker.take_wound(0, true, 3)
    var f := _queue_fixture([a, walker])
    # Severity 4, +2: catastrophic, so no second die.
    f.allocator.dice = ScriptedDice.new([4])
    var strike := _damage_strike(a, walker, fist, 2)
    var strikes: Array[CombatResult] = [strike]
    f.allocator.enqueue(strikes)
    f.allocator.resolve_destructions(strikes)
    _check_eq([strike.allocations.size(), strike.get_wounds_lost()], [2, 3], "two hits took 3 wounds")
    _check(strike.destruction != null, "the walker rolls to explode")
    if strike.destruction:
        _check_eq([strike.destruction.bonus, strike.destruction.total(), strike.destruction.exploded], [2, 6, true],
            "+2 for the wounds lost after the first: catastrophic")
    var outcome := CombatScoring.score(EngagementTracker.new().commit([&"p1_a", &"p2_w"]), [a, walker], [strike])
    _check(HUD.format_engagement_outcome(outcome).contains(
        "Damage 2: 2 hits took 3 wounds\nDestroyed: 4+2=6, catastrophic: it explodes"),
        "reported: %s" % HUD.format_engagement_outcome(outcome))
    _free_queue_fixture(f)
    # A rolled Damage 3 shot on its last wound counts as one wound lost, and
    # the blast takes one wound from a two-wound model.
    var target := _walker(&"p2_w", P2, Vector2(20, 16))
    target.get_leader().wounds_remaining = 1
    var gun := _make_weapon(30.0, 1)
    gun.strength = 12
    gun.armor_piercing = 6
    gun.rolls_damage = true
    var shooter := _make_shooter(&"p1_a", P1, Vector2(30, 16), [["A", gun, Vector2.ZERO], ["B", gun, Vector2(0, 1)]])
    var tough := _make_shooter(&"p1_t", P1, Vector2(20, 18.5), [["T", null, Vector2.ZERO]], 4, 2)
    var far := _squad(&"p2_far", P2, Vector2(40, 30), 1)
    var bf := _battle_fixture([shooter, tough, target, far])
    _complete_phase(bf.activation, bf.battle, bf.tm)
    _check_eq(bf.activation.get_active_player(), P1, "player 1 shoots first")
    # Two hits, two wounds, no save; Damage dice 6 (3) and 1 (1).
    bf.shooting.dice = ScriptedDice.new([6, 6, 6, 6, 6, 1])
    # Severity 5 with no bonus, then a 6 to explode.
    bf.shooting.allocator.dice = ScriptedDice.new([5, 6])
    var results := []
    bf.shooting.shot_resolved.connect(func(r: CombatResult) -> void: results.append(r))
    bf.activation.activate(shooter)
    _check_eq(bf.shooting.order_shot(shooter, target), ShootingRules.OrderResult.OK, "it shoots")
    var shot: CombatResult = results[0] if not results.is_empty() else CombatResult.new()
    _check_eq([shot.allocations.size(), shot.get_wounds_lost()], [1, 1], "the first hit takes its last wound")
    _check(shot.destruction != null and shot.destruction.exploded, "it explodes on the second die")
    if shot.destruction:
        _check_eq([shot.destruction.bonus, shot.destruction.explosion_die], [0, 6], "no bonus for Damage that was lost")
    _check_eq(_team_wounds(tough), [1], "the blast takes one wound, not the shot's Damage")
    var text := HUD.format_combat_result(shot)
    _check(text.contains("Damage 3, 1: 1 hit took 1 wound") and text.contains("Destroyed: 5. Die 6: it explodes"),
        "reported: %s" % text)
    _free_battle_fixture(bf)


## A walker destroyed in close combat explodes once the engagement is scored;
## the blast does not change the result.
func test_walker_destroyed_in_close_combat_explodes_after_the_result() -> void:
    var walker := _walker(&"p1_w", P1, Vector2(10, 10))
    walker.get_leader().wounds_remaining = 1
    var foe := _formation(&"p2_a", P2, [Vector2(11.75, 10)])
    foe.data.models[0].melee_weapon = _make_melee(1, 12, 6)
    var bystander := _formation(&"p2_b", P2, [Vector2(10, 12.5)])
    var friends := _formation(&"p1_f", P1, [Vector2(7, 10), Vector2(5, 10)])
    # Player 1 has more squads free to move, so the walker strikes first: four
    # misses. Then the foe: a hit and a wound, with no save.
    var f := _engagement_fixture([walker, foe, bystander, friends], [1, 1, 1, 1, 6, 6])
    f.allocator.dice = ScriptedDice.new([3, 6])
    _finish_charge_phase(f)
    _drain_allocations(f)
    var outcome: EngagementOutcome = f.log.resolved[0]
    _check_eq([outcome.models_lost[P1], outcome.survivors[P2], outcome.winner], [1, 1, P2],
        "scored before the blast: one wound lost, the foe survives")
    var strike: CombatResult = outcome.results.filter(func(r): return r.target_squad == walker)[0]
    _check(strike.destruction != null and strike.destruction.exploded, "then the walker explodes")
    _check_eq([f.battle.get_squad(&"p2_a"), f.battle.get_squad(&"p2_b")], [null, null], "the foe and the bystander are gone")
    _check_eq(friends.get_model_count(), 1, "one friend within reach is lost")
    _check(friends.lost_models_since_morale, "and tests in the next Morale phase")
    var text := HUD.format_engagement_outcome(outcome)
    _check(text.contains("p2_a's strike on Player 1's Armored Walker. Destroyed: 3. Die 6: it explodes"), "reported: %s" % text)
    _check(text.contains("Blast on Player 2's p2_b: 1 hit, 0 saved, 1 removed, destroyed"), "with the blast")
    _free_engagement_fixture(f)


## The last two units: a walker destroyed by the last enemy squad explodes and
## takes it too; the game still reaches its end.
func test_last_walker_explodes_and_the_game_ends() -> void:
    var main: Main = load("res://scenes/core/Main.tscn").instantiate()
    main.seats.armored_walkers = true
    main.scenario = load(FIXED_SCENARIO).duplicate()
    main.scenario.round_limit = 1
    root.add_child(main)
    await process_frame
    for at in DEPLOY_POINTS + [Vector2(44, 30.5), Vector2(4, 30.5)]:
        main.deployment.place(at)
    for state in main.battle.get_squads():
        if state.squad_id not in [&"p1_line_squad", &"p2_armored_walker"]:
            main.battle.remove_squad(state.squad_id)
    var line := main.battle.get_squad(&"p1_line_squad")
    var walker := main.battle.get_squad(&"p2_armored_walker")
    for model in line.get_living_models().slice(1):
        line.take_wound(model.model_id, false)
    walker.get_leader().wounds_remaining = 1
    walker.board_position = Vector2(24, 16)
    walker.facing_degrees = 0.0
    line.board_position = Vector2(26.5, 16)
    _complete_phase(main.activation, main.battle, main.turn_manager)
    _check_eq(main.turn_manager.current_phase, Phase.SHOOTING, "Shooting")
    if main.activation.get_active_player() == P2:
        main.activation.activate(walker)
        main.activation.end_activation()
    main.shooting.dice = ScriptedDice.new([6, 6, 1])
    main.casualties.dice = ScriptedDice.new([6, 1])
    main.activation.activate(line)
    _check_eq(main.shooting.order_shot(line, walker), ShootingRules.OrderResult.OK, "the last squad shoots")
    for i in 10:
        await process_frame
    _check(main.battle.get_squads().is_empty(), "both are gone")
    _check(main.turn_manager.is_game_over(), "the game reaches its end: round %d, %s, state %d" % [
        main.turn_manager.turn_number, TurnManager.phase_to_string(main.turn_manager.current_phase),
        main.turn_manager.state])
    _check(main.objective_scoring.result != null and main.objective_scoring.result.is_draw(), "a draw, 0 to 0")
    main.queue_free()
    await process_frame


func test_walker_without_its_fist_stomps() -> void:
    var walker := _walker(&"p1_w", P1, Vector2(10, 10))
    var model := walker.get_leader()
    var stomp: WeaponProfile = WALKER.vehicle.fallback_melee_weapon
    _check_eq(model.get_melee_weapon().weapon_name, "Power fist", "the fist first")
    _check(not model.is_using_fallback_melee(), "no stomping with it")
    model.destroy_weapon(model.get_melee_weapon())
    walker.damage_system(System.WEAPONS, Severity.CATASTROPHIC)
    _check(model.get_melee_weapon() == stomp and model.is_using_fallback_melee(), "then it stomps")
    _check(stomp not in model.get_intact_weapons(), "the stomp is not a weapon to destroy")
    _check_eq(VehicleText.systems(walker), "Weapons: catastrophic (Power fist destroyed; Stomp in close combat)",
        "the info panel says so")
    var foe := _formation(&"p2_a", P2, [Vector2(11.75, 10)])
    var eligible := AssaultRules.engagement_eligible(walker, [foe])
    _check_eq(eligible, [model] as Array[ModelState], "it may strike")
    var result := AssaultRules.resolve_strike(walker, foe, eligible, ScriptedDice.new([6, 6]))
    _check_eq([result.model_results[0].weapon, result.model_results[0].rolls.size()], [stomp, 2], "two stomps")
    _check(_squad(&"i", P1, Vector2.ZERO, 1).get_leader().get_melee_weapon() == null, "infantry has no fallback")


## Melee has no arc: a walker strikes what touches it behind it, and does not
## turn.
func test_walker_strikes_behind_itself_without_turning() -> void:
    var walker := _walker(&"p1_w", P1, Vector2(10, 10))
    var behind := _formation(&"p2_b", P2, [Vector2(8.25, 10)])
    # Player 1 first: four hits, four wounds, no save; the foe's one attack misses.
    var f := _engagement_fixture([walker, behind], [6, 6, 6, 6, 6, 6, 6, 6, 1])
    _finish_charge_phase(f)
    _drain_allocations(f)
    var outcome: EngagementOutcome = f.log.resolved[0]
    var strike: CombatResult = outcome.results.filter(func(r): return r.attacker_squad == walker)[0]
    _check_eq([strike.model_results[0].eligibility, strike.get_hits()], [CombatResult.Eligibility.ELIGIBLE, 4],
        "it strikes the foe behind it")
    _check_eq(behind.get_model_count(), 0, "which falls")
    _check_eq(walker.facing_degrees, 0.0, "it never turned")
    _free_engagement_fixture(f)


func test_vehicles_deploy_facing_the_enemy_zone() -> void:
    _check_eq(DeploymentRules.default_vehicle_steps(Rect2(0, 0, 8, 32), Rect2(40, 0, 8, 32)), 0, "east")
    _check_eq(DeploymentRules.default_vehicle_steps(Rect2(40, 0, 8, 32), Rect2(0, 0, 8, 32)), 12, "west")
    _check_eq(DeploymentRules.default_vehicle_steps(Rect2(0, 0, 8, 8), Rect2(40, 24, 8, 8)), 2,
        "about 31 degrees: the nearest step, 30")
    for path in [FIXED_SCENARIO, OFFSET_FRONT]:
        var main: Main = load("res://scenes/core/Main.tscn").instantiate()
        main.seats.armored_walkers = true
        main.scenario = load(path)
        root.add_child(main)
        await process_frame
        var deployment := main.deployment
        for at in DEPLOY_POINTS:
            _check_eq(deployment.get_facing_degrees(), 0, "%s: a formation starts unrotated" % path)
            deployment.place(at)
        _check(deployment.get_current_squad().is_vehicle(), "%s: then player 2's walker" % path)
        _check_eq(deployment.get_facing_degrees(), 180, "%s: facing player 1's zone" % path)
        var decision := main.computer.decisions.next_decision()
        _check(decision.options.any(func(o: Dictionary) -> bool: return o.steps == 12),
            "%s: the computer considers that facing" % path)
        deployment.rotate(1)
        _check_eq(deployment.get_facing_degrees(), 195, "%s: it may still be rotated" % path)
        deployment.place(Vector2(44, 30.5))
        _check_eq(main.battle.get_squad(&"p2_armored_walker").facing_degrees, 195.0, "%s: and keeps it" % path)
        _check_eq(deployment.get_facing_degrees(), 0, "%s: player 1's walker faces player 2's zone" % path)
        deployment.place(Vector2(4, 30.5))
        _check_eq(main.battle.get_squad(&"p2_line_squad").facing_degrees, 0.0, "%s: formations are not turned" % path)
        main.queue_free()
        await process_frame


## Leaving combat has to end clear of the enemy, but a vehicle may turn on the
## spot, or repair, beside one.
func test_vehicle_beside_an_enemy_turns_but_must_leave_clear() -> void:
    var walker := _walker(&"p1_w", P1, Vector2(20, 16))
    var foe := _squad(&"p2_foe", P2, Vector2(21.75, 16), 1)
    var f := _walker_fixture([walker, foe])
    f.activation.activate(walker)
    _check_eq(f.movement.order_move(walker, Vector2(20, 16.75)), MovementRules.Result.TOO_CLOSE_TO_ENEMY,
        "no shuffling along the enemy")
    _check_eq([walker.board_position, walker.facing_degrees, walker.left_combat_this_turn],
        [Vector2(20, 16), 0.0, false], "a refused move changes nothing")
    _check_eq(f.movement.order_turn(walker, 90.0), MovementRules.Result.OK, "it may turn in contact")
    _check(not walker.left_combat_this_turn, "which is not leaving")
    _check_eq(f.movement.order_move(walker, Vector2(20, 19)), MovementRules.Result.OK, "and then walk away")
    _check(walker.left_combat_this_turn, "which is")
    _free_battle_fixture(f)
    # Close to an enemy without touching it.
    walker = _walker(&"p1_w", P1, Vector2(20, 16))
    f = _walker_fixture([walker, _squad(&"p2_foe", P2, Vector2(22.25, 16), 1)])
    f.activation.activate(walker)
    _check_eq(f.movement.order_turn(walker, 90.0), MovementRules.Result.OK, "it may turn within 1 of an enemy")
    _free_battle_fixture(f)
    # Half movement: facing the enemy it cannot get clear; facing away it can.
    walker = _walker(&"p1_w", P1, Vector2(20, 16))
    walker.damage_system(System.LEGS, Severity.MAJOR)
    f = _walker_fixture([walker, _squad(&"p2_foe", P2, Vector2(21.75, 16), 1)])
    f.activation.activate(walker)
    var clear := 0
    for degrees in range(0, 360, 5):
        for step in range(1, 13):
            var to := walker.board_position + Vector2.from_angle(deg_to_rad(degrees)) * step * 0.25
            clear += int(f.movement.check_move(walker, to) == MovementRules.Result.OK)
    _check_eq(clear, 0, "damaged legs cannot turn and get clear in one round")
    _check_eq(f.movement.order_turn(walker, 135.0), MovementRules.Result.OK, "but can turn away")
    walker.facing_degrees = 180.0
    walker.begin_turn_movement(3.0)
    _check_eq(f.movement.order_move(walker, Vector2(17.5, 16)), MovementRules.Result.OK, "and leave from there")
    _free_battle_fixture(f)
    walker = _walker(&"p1_w", P1, Vector2(20, 16))
    walker.damage_system(System.LEGS, Severity.MAJOR)
    f = _walker_fixture([walker, _squad(&"p2_foe", P2, Vector2(21.75, 16), 1)])
    f.activation.activate(walker)
    _check(f.movement.repair(walker, System.LEGS), "or repair in contact")
    _free_battle_fixture(f)


# --- Heavy weapons and charging ---

## A battle in the Shooting phase, with charges and round-long engagements.
## Free with _free_heavy_fixture.
func _heavy_fixture(squads: Array, shot_rolls: Array[int] = []) -> Dictionary:
    var f := _walker_fixture(squads)
    var charge := ChargeController.new()
    charge.bind(f.tm, f.activation, f.battle, f.tracker, Vector2(48.0, 32.0))
    charge.dice = ScriptedDice.new([])
    f["charge"] = charge
    f.shooting.dice = ScriptedDice.new(shot_rolls)
    _complete_phase(f.activation, f.battle, f.tm)
    return f


func _free_heavy_fixture(f: Dictionary) -> void:
    f.charge.free()
    _free_battle_fixture(f)


func _support_squad(player: int, position: Vector2) -> SquadState:
    var scenario: ScenarioData = load(FIXED_SCENARIO)
    return SquadState.new(scenario.forces[2 if player == P1 else 5].create_squad_data(), position)


func _misses(count: int) -> Array[int]:
    var rolls: Array[int] = []
    rolls.resize(count)
    rolls.fill(1)
    return rolls


## `firing` shoots `target` with `weapon` (null: its main weapon), then every
## other squad holds, which starts the Charge phase.
func _shoot_then_charge_phase(f: Dictionary, firing: SquadState, target: SquadState, weapon: WeaponProfile = null) -> void:
    _check(_activate_squad(f, firing), "%s activates to shoot" % firing.squad_id)
    if weapon:
        _check(f.shooting.select_weapon(firing, weapon), "%s chosen" % weapon.weapon_name)
    _check_eq(f.shooting.order_shot(firing, target), ShootingRules.OrderResult.OK, "the shot is accepted")
    if f.tm.current_phase == Phase.SHOOTING:
        _complete_phase(f.activation, f.battle, f.tm)


func _may_charge(f: Dictionary, squad: SquadState) -> bool:
    return f.activation.is_squad_eligible(squad, Phase.CHARGE)


func test_which_weapons_are_heavy() -> void:
    for file in DirAccess.get_files_at("res://data/forces/weapons"):
        if file.ends_with(".tres"):
            var weapon: WeaponProfile = load("res://data/forces/weapons/" + file)
            _check_eq(weapon.is_heavy, file in ["heavy_weapon.tres", "suppression_gun.tres", "acid_mortar.tres", "breach_cannon.tres"], weapon.weapon_name)


func test_firing_a_heavy_weapon_stops_the_squad_charging_that_round() -> void:
    var support := _support_squad(P1, Vector2(10.0, 16.0))
    var friend := _formation(&"p1_f", P1, [Vector2(10.0, 25.0)])
    var foe := _formation(&"p2_x", P2, [Vector2(18.0, 16.0)])
    var f := _heavy_fixture([support, friend, foe], _misses(9))
    _shoot_then_charge_phase(f, support, foe)
    _check_eq(f.tm.current_phase, Phase.CHARGE, "Charge phase")
    _check(not _may_charge(f, support), "it cannot be selected to charge")
    _check(f.activation.can_activate(support) != ActivationController.Result.OK, "nor activated")
    _check_eq(ChargeRules.validate(support, foe, Phase.CHARGE, true, f.battle.get_squads(), f.tracker),
        ChargeRules.Result.FIRED_HEAVY, "a charge order is refused for that reason")
    _check(ChargeRules.valid_targets(support, f.battle.get_squads(), f.tracker).is_empty(), "no target is offered")
    _check(_may_charge(f, friend), "a friendly squad is not affected")
    _check_eq(ChargeRules.validate(foe, support, Phase.CHARGE, true, f.battle.get_squads(), f.tracker),
        ChargeRules.Result.OK, "and it can be charged")
    _complete_phase(f.activation, f.battle, f.tm)
    _check_eq([f.tm.turn_number, f.tm.current_phase], [2, Phase.MOVEMENT], "next round")
    _check(_may_charge(f, support), "the restriction is over")
    _complete_phase(f.activation, f.battle, f.tm)
    _complete_phase(f.activation, f.battle, f.tm)
    _check_eq(f.tm.current_phase, Phase.CHARGE, "its Charge phase")
    _check(_activate_squad(f, support), "having held its fire, it may charge")
    _free_heavy_fixture(f)


func test_squad_that_fired_no_heavy_weapon_may_charge() -> void:
    var support := _support_squad(P1, Vector2(10.0, 16.0))
    var foe := _formation(&"p2_x", P2, [Vector2(18.0, 16.0)])
    var rifle: WeaponProfile = support.get_living_models()[0].get_ranged_weapons()[1]
    var f := _heavy_fixture([support, foe], _misses(6))
    _shoot_then_charge_phase(f, support, foe, rifle)
    _check(f.tm.current_phase == Phase.CHARGE and _may_charge(f, support), "after its Support rifle")
    _free_heavy_fixture(f)

    support = _support_squad(P1, Vector2(10.0, 16.0))
    foe = _formation(&"p2_x", P2, [Vector2(18.0, 16.0)])
    f = _heavy_fixture([support, foe])
    _complete_phase(f.activation, f.battle, f.tm)
    _check(f.tm.current_phase == Phase.CHARGE and _may_charge(f, support), "after holding its fire")
    _free_heavy_fixture(f)

    support = _support_squad(P1, Vector2(3.0, 16.0))
    foe = _formation(&"p2_x", P2, [Vector2(45.0, 16.0)])
    f = _heavy_fixture([support, foe])
    _shoot_then_charge_phase(f, support, foe)
    _check(f.tm.current_phase == Phase.CHARGE and _may_charge(f, support), "after a Heavy shot out of range: no model fired")
    _free_heavy_fixture(f)


func test_one_heavy_weapon_stops_the_whole_squad_charging() -> void:
    var foe_at := Vector2(18.0, 16.0)
    for heavy_range in [24.0, 5.0]:
        var heavy := _make_weapon(heavy_range, 1)
        heavy.is_heavy = true
        var mixed := _make_shooter(&"p1_m", P1, Vector2(10.0, 16.0), [["Rifle", _make_weapon(24.0, 1), Vector2.ZERO],
            ["Heavy", heavy, Vector2(0.0, 1.0)], ["Unarmed", null, Vector2(0.0, 2.0)]])
        var foe := _formation(&"p2_x", P2, [foe_at])
        var fires: bool = heavy_range == 24.0
        var f := _heavy_fixture([mixed, foe], _misses(2 if fires else 1))
        _shoot_then_charge_phase(f, mixed, foe)
        _check_eq(_may_charge(f, mixed), not fires,
            "one model fires a Heavy weapon" if fires else "the model with the Heavy weapon was out of range")
        _free_heavy_fixture(f)


func test_vehicle_may_charge_after_firing_a_heavy_weapon() -> void:
    var data: SquadData = WALKER.duplicate()
    data.squad_id = &"p1_w"
    data.player = P1
    var model: SquadModel = WALKER.models[0].duplicate()
    model.weapon = model.weapon.duplicate()
    model.weapon.is_heavy = true
    data.models = [model] as Array[SquadModel]
    var walker := SquadState.new(data, Vector2(10.0, 16.0))
    var foe := _formation(&"p2_x", P2, [Vector2(18.0, 16.0)])
    var f := _heavy_fixture([walker, foe], _misses(4))
    _shoot_then_charge_phase(f, walker, foe)
    _check(walker.fired_heavy_this_turn, "it fired a Heavy weapon")
    _check(_may_charge(f, walker), "and may still charge")
    _check_eq(ChargeRules.validate(walker, foe, Phase.CHARGE, true, f.battle.get_squads(), f.tracker),
        ChargeRules.Result.OK, "its order is accepted")
    _free_heavy_fixture(f)


func test_charge_phase_passes_when_every_squad_fired_heavy_weapons() -> void:
    var a := _support_squad(P1, Vector2(10.0, 16.0))
    var x := _support_squad(P2, Vector2(20.0, 16.0))
    var f := _heavy_fixture([a, x], _misses(18))
    _activate_squad(f, a)
    f.shooting.order_shot(a, x)
    _activate_squad(f, x)
    f.shooting.order_shot(x, a)
    _check_eq([f.tm.turn_number, f.tm.current_phase], [2, Phase.MOVEMENT], "nobody can charge, so play goes on")
    _free_heavy_fixture(f)


## On screen: the warning, the refusals, and fighting back when charged.
func test_heavy_weapon_charge_restriction_in_main_scene() -> void:
    var main: Node = await _fixed_main()
    _deploy_all(main)
    var support: SquadState = main.battle.get_squad(&"p1_support_squad")
    var foe: SquadState = main.battle.get_squad(&"p2_assault_squad")
    var parked := 0
    for squad in main.battle.get_squads():
        if squad != support and squad != foe:
            _shift_squad(squad, Vector2(4.0 if squad.get_player() == P1 else 44.0, 5.0 + 20.0 * (parked % 2)))
            parked += 1
    _shift_squad(support, Vector2(20.0, 18.0))
    _shift_squad(foe, Vector2(28.0, 18.0))
    _complete_phase(main.activation, main.battle, main.turn_manager)
    var f := {"activation": main.activation, "battle": main.battle}
    main.shooting.dice = ScriptedDice.new(_misses(9))
    _check(_activate_squad(f, support), "the Support Squad activates")
    main.selection.select(support)
    var button: Button = main.hud.activation_panel.weapon_button
    _check_eq(button.text, "Weapon: Heavy weapon\n(no charge this round)", "the Weapon button warns")
    button.pressed.emit()
    _check_eq(button.text, "Weapon: Support rifle", "but not for the rifle")
    button.pressed.emit()
    _check_eq(main.shooting.order_shot(support, foe), ShootingRules.OrderResult.OK, "it fires")
    _complete_phase(main.activation, main.battle, main.turn_manager)
    _check_eq(main.turn_manager.current_phase, Phase.CHARGE, "Charge phase")
    while main.activation.get_active_player() != P1:
        var other: SquadState = main.battle.get_squads().filter(func(s): return s != foe \
            and main.activation.can_activate(s) == ActivationController.Result.OK)[0]
        main.activation.activate(other)
        main.activation.end_activation()
    main.selection.select(support)
    var reason := "Support Squad fired a Heavy weapon this round: it cannot charge"
    _check(main.hud.move_box.instruction.text.begins_with(reason), "the move box says why")
    _check(main.hud.activation_panel.action_button.disabled, "it cannot be activated")
    _check(_prompt(main).begins_with(reason), "so does the prompt: %s" % _prompt(main))
    _check_eq(main.charge_input.target_clicked(foe), ChargeInteraction.Outcome.REFUSED, "a charge click is refused")
    _check_eq(_notice(main), reason, "with the reason")
    main.charge.report_rejection(support, foe, ChargeRules.Result.FIRED_HEAVY)
    _check_eq(_notice(main), reason, "as is an order")
    # Charged, it fights back.
    main.charge.dice = ScriptedDice.new([6])
    main.engagement.dice = DiceRoller.new(4)
    main.morale.dice = DiceRoller.new(4)
    var strikers := []
    main.engagement.strikes_rolled.connect(func(_e, results): strikers.append_array(
        results.map(func(r): return r.attacker_squad.squad_id)))
    _check(_activate_squad(f, foe), "the Assault Squad activates")
    _check_eq(main.charge.declare_charge(foe, support), ChargeRules.Result.OK, "and charges it")
    _check(main.charge.last_result.succeeded, "in contact")
    if main.turn_manager.current_phase == Phase.CHARGE:
        _complete_phase(main.activation, main.battle, main.turn_manager)
    _check(strikers.has(support.squad_id), "the Support Squad strikes back: %s" % [strikers])
    main.queue_free()
    await process_frame


func test_computer_follows_the_heavy_weapon_rule() -> void:
    for style in ["objective", "aggressive"]:
        var scenario: ScenarioData = load(FIXED_SCENARIO).duplicate()
        scenario.round_limit = 3
        var seen := {"fired": false, "broken": false}
        var bot := BotMatch.new()
        bot.after_order = func(game: Main) -> void:
            for squad in game.battle.get_squads():
                seen.fired = seen.fired or squad.fired_heavy_this_turn
            var active := game.activation.active_squad
            if game.turn_manager.current_phase == Phase.CHARGE and active and active.fired_heavy_this_turn:
                seen.broken = true
        var record: Dictionary = await bot.play(self, scenario, "test", style, style, 5)
        _check_eq(record.problem, "", "%s: nothing goes wrong" % style)
        _check(seen.fired, "%s: Heavy weapons were fired" % style)
        _check(not seen.broken, "%s: no squad that fired one was selected to charge" % style)


# --- Faction forces ---

const FORCES := "res://data/forces/"


## [M, Q, T, W, Sv, Ld], models, leader's bonus and base radius of squad `file`.
func _roster_line(file: String) -> Array:
    var data: SquadData = load(FORCES + file + ".tres")
    _check(data.models.slice(1).all(func(m: SquadModel) -> bool: return m.leadership_bonus == 0), "%s: one leader" % file)
    _check(data.models.all(func(m: SquadModel) -> bool: return m.base_radius == data.models[0].base_radius), "%s: one base size" % file)
    return [_profile_of(data), data.models.size(), data.models[0].leadership_bonus, data.models[0].base_radius]


## [ranged, melee] weapon names of squad `file`, the same for every model.
func _arms(file: String) -> Array:
    var names := {}
    for m in load(FORCES + file + ".tres").models:
        names[[m.weapon.weapon_name if m.weapon else "", m.melee_weapon.weapon_name if m.melee_weapon else ""]] = true
        _check(m.alternate_weapons.is_empty(), "%s: one gun at most" % file)
    _check_eq(names.size(), 1, "%s: all armed alike" % file)
    return names.keys()[0]


## [range, attacks, S, AP, Damage, rolls Damage, Heavy, Rending] of weapon `file`.
func _arm_stats(file: String) -> Array:
    var w: WeaponProfile = load(FORCES + "weapons/" + file + ".tres")
    return [w.range, w.attacks, w.strength, w.armor_piercing, w.damage, w.rolls_damage, w.is_heavy, w.is_rending]


func test_tribes_and_alchemists_match_the_approved_tables() -> void:
    _check_eq(_roster_line("tribal_levy"), [[6.0, 5, 3, 1, 6, 6], 12, 1, 0.5], "Tribal Levy")
    _check_eq(_roster_line("machine_breakers"), [[7.0, 4, 3, 1, 6, 7], 6, 1, 0.5], "Machine-Breakers")
    _check_eq(_roster_line("hunters"), [[6.0, 4, 3, 1, 6, 6], 5, 1, 0.5], "Hunters")
    _check_eq(_roster_line("pressure_born"), [[5.0, 4, 4, 2, 6, 6], 6, 1, 0.5], "Pressure-Born")
    _check_eq(_roster_line("acid_gardeners"), [[5.0, 4, 4, 2, 6, 6], 3, 1, 0.75], "Acid Gardeners")
    _check_eq(_roster_line("chrysalids"), [[7.0, 4, 4, 3, 0, 6], 3, 1, 0.75], "Chrysalids")
    _check_eq(_arms("tribal_levy"), ["Scrap gun", "Club"], "Tribal Levy arms")
    _check_eq(_arms("machine_breakers"), ["", "Breaker hammer"], "Machine-Breaker arms")
    _check_eq(_arms("hunters"), ["Hunting gun", "Club"], "Hunter arms")
    _check_eq(_arms("pressure_born"), ["Dart gun", "Pressure claws"], "Pressure-Born arms")
    _check_eq(_arms("acid_gardeners"), ["Acid sprayer", "Pressure claws"], "Acid Gardener arms")
    _check_eq(_arms("chrysalids"), ["", "Chrysalid limbs"], "Chrysalid arms")
    _check_eq(_arm_stats("scrap_gun"), [12.0, 1, 3, 0, 1, false, false, false], "Scrap gun")
    _check_eq(_arm_stats("hunting_gun"), [24.0, 1, 4, 1, 1, false, false, false], "Hunting gun")
    _check_eq(_arm_stats("club"), [0.0, 1, 3, 0, 1, false, false, false], "Club")
    _check_eq(_arm_stats("breaker_hammer"), [0.0, 1, 6, 2, 2, false, false, true], "Breaker hammer")
    _check_eq(_arm_stats("dart_gun"), [12.0, 1, 4, 0, 1, false, false, false], "Dart gun")
    _check_eq(_arm_stats("acid_sprayer"), [18.0, 2, 3, 2, 1, false, false, false], "Acid sprayer")
    _check_eq(_arm_stats("pressure_claws"), [0.0, 1, 4, 0, 1, false, false, false], "Pressure claws")
    _check_eq(_arm_stats("chrysalid_limbs"), [0.0, 3, 5, 0, 1, false, false, false], "Chrysalid limbs")


func test_faction_forces_are_complete() -> void:
    var tribes := SeatSettings.FORCE_DATA[SeatSettings.Force.TRIBES].entries_for(P2) as Array[ForceEntry]
    _check_eq(tribes.map(func(e: ForceEntry) -> Array: return [String(e.squad_id), e.create_squad_data().display_name, e.player]),
        [["p2_tribal_levy_1", "Tribal Levy 1", P2], ["p2_tribal_levy_2", "Tribal Levy 2", P2],
        ["p2_machine_breakers", "Machine-Breakers", P2], ["p2_hunters", "Hunters", P2]], "the Tribes, their Levies numbered")
    var alchemists := SeatSettings.FORCE_DATA[SeatSettings.Force.ALCHEMISTS].entries_for(P1) as Array[ForceEntry]
    _check_eq(alchemists.map(func(e: ForceEntry) -> String: return e.create_squad_data().display_name),
        ["Pressure-Born", "Acid Gardeners", "Chrysalids", "Armored Walker"], "the Alchemists, with a walker")
    _check(alchemists.back().squad == load(FORCES + "armored_walker.tres"), "the walker is today's")
    _check_eq(load(FORCES + "tribal_levy.tres").display_name, "Tribal Levy", "the squad itself is unchanged")
    for entry in tribes:
        _check_eq(entry.squad.rules.rule_name, "Last Tribe Standing", "%s's rule" % entry.squad_id)
    for entry in alchemists.slice(0, 3):
        _check_eq(entry.squad.rules.rule_name, "Bioadaptation", "%s's rule" % entry.squad_id)
    _check(alchemists.back().squad.rules == null, "the walker does not adapt")


func _rending_blade() -> WeaponProfile:
    var hammer := _make_melee(3, 6, 2)
    hammer.is_rending = true
    return hammer


func test_rending_changes_the_ap_of_natural_sixes_only() -> void:
    var target := _make_shooter(&"p2_t", P2, Vector2(10, 11), [["A", null, Vector2.ZERO]], 4, 9)
    target.data.profile.toughness = 3
    target.data.profile.armor_save = 2
    var hammers := _make_shooter(&"p1_a", P1, Vector2(10, 10), [["H", null, Vector2.ZERO, _rending_blade()]])
    # Three hits; wounds 6, 2 and 1 (S6 against T3: 2+). Saves: 6+ against the 6, 4+ against the 2.
    var dice := ScriptedDice.new([4, 4, 4, 6, 2, 1, 5, 4])
    var result := _melee_strike(hammers, target, dice)
    DamageRules.resolve_wounds_and_saves(result, dice)
    var model: CombatResult.ModelResult = result.model_results[0]
    _check_eq([model.wounds, model.rending_wounds, model.save_target, model.rending_save_target], [2, 1, 4, 6],
        "AP -4 in place of AP -2, not added to it, on the 6 alone")
    _check_eq([model.save_rolls, model.save_targets, model.save_success], [[5, 4], [6, 4], [false, true]],
        "each save meets its own wound's target, in the order wounded")
    _check(dice.rolls.is_empty(), "no other dice")
    _check(HUD.format_combat_result(result).contains("Wounds 2 (1 Rending): 1 saved, 1 unsaved"), "reported")
    _check(HUD.format_combat_result(result).contains("1 Rending (6+)"), "with the save it left")
    _check(HUD.format_strikes([result]).contains("1 unsaved, 1 Rending"), "and among an engagement's strikes")
    hammers.get_leader().get_melee_weapon().is_rending = false
    dice = ScriptedDice.new([4, 4, 4, 6, 2, 1, 5, 4])
    result = _melee_strike(hammers, target, dice)
    DamageRules.resolve_wounds_and_saves(result, dice)
    _check_eq([result.get_rending_wounds(), result.get_saves()], [0, 2], "other weapons are unchanged")


func test_rending_with_cover_and_saves_that_cannot_be_made() -> void:
    var gun := _make_weapon(24.0, 2)
    gun.strength = 4
    gun.is_rending = true
    var target := _make_shooter(&"p2_t", P2, Vector2(20, 10), [["A", null, Vector2.ZERO]], 4, 9)
    target.data.profile.toughness = 4
    target.data.profile.armor_save = 4
    var shooter := _make_shooter(&"p1_a", P1, Vector2(10, 10), [["G", gun, Vector2.ZERO]])
    # Two hits; wounds 4 and 6; one save, for the 4: 8+ cannot be rolled against the 6.
    var dice := ScriptedDice.new([4, 4, 4, 6, 4])
    var result := ShootingRules.resolve(shooter, target, LineOfSight.new(), dice)
    DamageRules.resolve_wounds_and_saves(result, dice)
    var model: CombatResult.ModelResult = result.model_results[0]
    _check(dice.rolls.is_empty(), "no save die for the Rending wound")
    _check_eq([model.saves, model.get_unsaved(), model.get_unsavable(), model.rending_save_target], [1, 1, 1, 8], "it is unsaved")
    var saves: Dictionary = DiceView.stages_for(result)[2]
    _check_eq([saves.faces, saves.header], [[4] as Array[int], "1 of 1, on 4+; 1 had no save"], "the sidebar says so")
    # In light cover a 2+ save meets a Rending wound on 5+.
    target.data.profile.armor_save = 2
    dice = ScriptedDice.new([4, 4, 4, 6, 2, 5])
    result = ShootingRules.resolve(shooter, target, LineOfSight.new(), dice)
    result.target_cover = TerrainPiece.Cover.LIGHT
    DamageRules.resolve_wounds_and_saves(result, dice)
    _check_eq([result.model_results[0].save_targets, result.get_saves()], [[2, 5], 2], "cover helps against both")
    _check(DiceView.stages_for(result)[2].header.ends_with("on 2+/5+"), "each save's number is shown")


func test_computer_counts_rending() -> void:
    var main: Main = await _faction_match(SeatSettings.Force.TRIBES, SeatSettings.Force.ALCHEMISTS)
    var breakers := main.battle.get_squad(&"p1_machine_breakers")
    var walker := main.battle.get_squad(&"p2_armored_walker")
    var hammer: WeaponProfile = breakers.get_leader().get_melee_weapon()
    var bot := ObjectiveBot.new()
    var front := walker.board_position + Vector2.from_angle(deg_to_rad(walker.facing_degrees)) * 3.0
    # Hits on 4+, wounds on 4+ (S6, T6), save 3+: 5+ at AP -2, none at AP -4; Damage 2.
    _near(bot._expected_wounds(breakers, hammer, walker, front), 0.5 * (2.0 / 6.0 * 4.0 / 6.0 + 1.0 / 6.0) * 2.0,
        "sixes are never saved")
    var plain: WeaponProfile = hammer.duplicate()
    plain.is_rending = false
    _near(bot._expected_wounds(breakers, plain, walker, front), 0.5 * 3.0 / 6.0 * 4.0 / 6.0 * 2.0, "without Rending")
    main.queue_free()
    await process_frame


func _alchemist(file: String, player := P2, at := Vector2(20, 10)) -> SquadState:
    var data: SquadData = load(FORCES + file + ".tres").duplicate()
    data.player = player
    return SquadState.new(data, at)


func test_bioadaptation_improves_the_save_once() -> void:
    var born := _alchemist("pressure_born")
    born.take_wound(0)
    _check_eq([born.adapted, TerrainRules.majority_armor_save(born)], [false, 6], "a wound alone changes nothing")
    born.take_wound(0)
    _check_eq([born.adapted, TerrainRules.majority_armor_save(born)], [true, 5], "its first lost model improves the save")
    born.take_wound(1, false, 2)
    _check_eq(TerrainRules.majority_armor_save(born), 5, "the second does not")
    var limbs := _alchemist("chrysalids")
    _check_eq(TerrainRules.majority_armor_save(limbs), 0, "Chrysalids start without a save")
    limbs.take_wound(2, false, 3)
    _check_eq(TerrainRules.majority_armor_save(limbs), 6, "and gain a 6+, in close combat too")
    var walker := _walker(&"w", P2, Vector2(30, 10))
    walker.data.rules = load(FORCES + "rules/bioadaptation.tres")
    walker.take_wound(0, true, 6)
    _check(not walker.adapted, "a vehicle never adapts")
    var line := _squad(&"p2_l", P2, Vector2(30, 20), 3)
    line.take_wound(0)
    _check(not line.adapted, "nor does a squad without the rule")
    var best := _alchemist("pressure_born")
    best.data.profile = best.data.profile.duplicate()
    best.data.profile.armor_save = 2
    best.take_wound(0, true, 2)
    _check_eq(TerrainRules.majority_armor_save(best), 2, "never better than 2+")


func test_bioadaptation_waits_for_the_next_attack() -> void:
    var born := _alchemist("pressure_born")
    var attacker := _squad(&"p1_a", P1, Vector2(10, 10), 1)
    var f := _queue_fixture([attacker, born])
    var strikes: Array[CombatResult] = [_damage_strike(attacker, born, _damage_blade(2), 2)]
    f.allocator.enqueue(strikes)
    f.allocator.allocate_wound(0)
    _check(born.adapted, "adapted between the two hits")
    f.allocator.allocate_wound(1)
    _check_eq(born.get_model_count(), 4, "the second hit, already unsaved, still counts")
    _check(strikes[0].target_adapted, "recorded")
    _check(HUD.format_combat_result(strikes[0]).contains("Pressure-Born adapt: armor save now 5+"), "and reported")
    # A blast: every model in it saves as the squad stood when it went off.
    var dead := _walker(&"p1_dead", P1, Vector2(20, 13))
    dead.take_wound(0, true, 6)
    var gardeners := _alchemist("acid_gardeners", P2, Vector2(20, 12))
    for model in gardeners.get_living_models():
        model.wounds_remaining = 1
    var dice := ScriptedDice.new([6, 1, 5, 6])
    var blast := ExplosionRules.resolve(dead, 1, [gardeners], dice)
    _check_eq([blast.hits[0].save_targets, blast.hits[0].saves, blast.hits[0].adapted], [[6, 6, 6], 1, true],
        "all save on 6+, the first model's loss notwithstanding")
    _check("Acid Gardeners adapt: armor save now 5+" in VehicleText.blast(blast), "the blast's report says so")
    _free_queue_fixture(f)


func test_last_tribe_standing_raises_leadership() -> void:
    var hunters := SquadState.new(load(FORCES + "machine_breakers.tres").duplicate(true), Vector2(20, 10))
    for id in [1, 2, 3]:
        hunters.take_wound(id)
    _check_eq([hunters.is_below_half_strength(), MoraleRules.effective_leadership(hunters)], [false, 8], "half strength: no change")
    hunters.take_wound(4)
    _check_eq(MoraleRules.effective_leadership(hunters), 9, "below half: +1, not -1")
    hunters.take_wound(0)
    _check_eq(MoraleRules.effective_leadership(hunters), 8, "the leader's bonus is lost separately")
    var f := _morale_fixture([hunters], [4, 4, 4, 5])
    var result: MoraleResult = f.morale.resolve_assault_loss(hunters)
    _check_eq([result.leadership, result.below_half_modifier, result.passed], [8, 1, true], "in every kind of test")
    _check(HUD.format_morale_result(result).contains("Ld 8 (7, +1 below half)"), "shown: %s" % HUD.format_morale_result(result))
    _free_morale_fixture(f)
    var line := _squad(&"p2_l", P2, Vector2(30, 20), 3)
    line.take_wound(0)
    line.take_wound(1)
    _check_eq(MoraleRules.below_half_modifier(line), -1, "other squads still lose 1")


## A match between two forces, deployed by the computer's own placements.
## With `ready_made`, they are each faction's ready-made army of that size (an
## index into ArmyRules.SIZES) instead of its fixed force.
func _faction_match(force1: SeatSettings.Force, force2: SeatSettings.Force, path := FIXED_SCENARIO, ready_made := -1) -> Main:
    var main: Main = load("res://scenes/core/Main.tscn").instantiate()
    main.scenario = load(path)
    main.seats.set_force(P1, force1)
    main.seats.set_force(P2, force2)
    if ready_made >= 0:
        for player in [P1, P2]:
            main.seats.set_army(player, main.seats.get_force_data(player).ready_made[ready_made])
    root.add_child(main)
    await process_frame
    var decisions := main.computer.decisions
    decisions.sampler.seed = 11
    var bot := ObjectiveBot.new()
    while main.deployment.is_deploying():
        var decision := decisions.next_decision()
        if decision == null or decision.options.is_empty():
            _check(false, "nowhere left to deploy")
            break
        _check_eq(decisions.apply(decision, decision.options[bot.choose(decision)]), "", "a legal placement")
    return main


func test_every_force_deploys_in_both_zones_on_both_maps() -> void:
    for path in [FIXED_SCENARIO, OFFSET_FRONT]:
        for force in SeatSettings.Force.values():
            var main: Main = await _faction_match(force, force, path)
            _check_eq(main.turn_manager.turn_number, 1, "%s against itself starts on %s" % [SeatSettings.force_name(force), path])
            var expected: int = main.seats.get_force_data(P1).squads.size() if main.seats.get_force_data(P1) else 3
            for player in [P1, P2]:
                _check_eq(main.battle.get_squads().filter(func(s: SquadState) -> bool: return s.get_player() == player).size(),
                    expected, "player %d's squads" % player)
            main.queue_free()
            await process_frame


## Each card's map is its scenario's battlefield, and everything has its place on
## the screen whatever the window's shape.
func test_selection_screen_maps_and_layout() -> void:
    var window_size := root.size
    for shape in [Vector2i(1600, 900), Vector2i(1280, 720), Vector2i(1600, 1200)]:
        root.size = shape
        var selector := await _open_selector()
        await process_frame
        var screen := Rect2(selector.frame.position, HUD.DESIGN_SIZE)
        _check(selector.get_viewport_rect().encloses(screen), "%s: on the screen: %s" % [shape, screen])
        var parts: Array = [selector.entries_box] + selector.player_boxes.values() + [selector.size_option, selector.builder_button, selector.music_button, selector.start_button]
        for i in parts.size():
            var rect: Rect2 = parts[i].get_global_rect()
            _check(screen.encloses(rect), "%s: part %d inside it: %s" % [shape, i, rect])
            for j in i:
                _check(not rect.intersects(parts[j].get_global_rect()), "%s: parts %d and %d apart" % [shape, i, j])
        for i in selector.scenarios.size():
            var map: ScenarioMap = selector.get_entry(i).find_child("Map", true, false)
            _check_eq(map.board.board_size, selector.scenarios[i].board_size, "its battlefield")
            _check_eq(map.board.ground, [GameBoard.Ground.DUST, GameBoard.Ground.ASH][i], "on its own ground")
            _check(selector.get_entry(i).get_global_rect().encloses(Rect2(map.global_position, map.board.get_board_rect().size)), "in its card")
            var layers := map.board.get_children()
            _check_eq(layers.filter(func(n: Node) -> bool: return n is ObjectiveLayer)[0].get_objectives(),
                selector.scenarios[i].objective_setups, "its objectives")
        selector.queue_free()
        await process_frame
    root.size = window_size


func test_music_follows_the_screens() -> void:
    var music := MusicPlayer.instance
    var selector := await _open_selector()
    _check_eq(music.tracks, MusicPlayer.MENU, "the menu's music on the selection screen")
    var builder := selector.open_army_builder()
    await process_frame
    _check_eq(music.tracks, MusicPlayer.MENU, "which plays on in the army builder")
    selector = builder.close()
    await process_frame
    var main: Main = selector.start_match()
    await process_frame
    _check_eq(music.tracks, MusicPlayer.MATCH, "the match has its own")
    music._start(0)
    for i in MusicPlayer.MATCH.size():
        _check_eq(music.player.stream.resource_path, MusicPlayer.MATCH[i], "track %d in turn" % i)
        music.player.finished.emit()
    _check_eq(music.track, 0, "then the first again")
    main.queue_free()
    await process_frame


func test_music_volume() -> void:
    var music := MusicPlayer.instance
    music.set_level(MusicPlayer.DEFAULT_LEVEL)
    var selector := await _open_selector()
    _check_eq(selector.music_button.text, "Music: Medium", "Medium to begin with")
    _click(selector.music_button.get_global_rect().get_center())
    _check_eq(selector.music_button.text, "Music: High", "a click makes it louder")
    _click(selector.music_button.get_global_rect().get_center())
    _check_eq([selector.music_button.text, music.player.stream_paused], ["Music: Off", true], "then turns it off")
    music.level = MusicPlayer.DEFAULT_LEVEL
    music.load_level()
    _check_eq(music.level, 0, "the choice is kept")
    var main: Main = selector.start_match()
    await process_frame
    var button: Button = main.hud.phase_banner.right_side.get_node("MusicButton")
    _check_eq(button.text, "Music: Off", "and the match shows it")
    var strip := main.hud.phase_banner.get_global_rect()
    _check(strip.encloses(button.get_global_rect()), "inside the top strip: %s in %s" % [button.get_global_rect(), strip])
    _click(button.get_global_rect().get_center())
    _check_eq([music.level, music.player.stream_paused], [1, false], "and turns it on again")
    var file := FileAccess.open(MusicPlayer.path, FileAccess.WRITE)
    file.store_string("[music]\nlevel=\"loud\"")
    file.close()
    music.load_level()
    _check_eq(music.level, MusicPlayer.DEFAULT_LEVEL, "a value it cannot use is Medium")
    main.queue_free()
    await process_frame


func test_faction_squads_in_the_panels() -> void:
    var main: Main = await _faction_match(SeatSettings.Force.TRIBES, SeatSettings.Force.ALCHEMISTS)
    var info := main.hud.squad_info_panel
    var breakers := main.battle.get_squad(&"p1_machine_breakers")
    main.selection.select(breakers)
    _check_eq([info.rule_label.text, info.leadership_value.text], ["Last Tribe Standing: +1 Leadership below half strength", "8"],
        "the rule, not yet active")
    _check_eq(info.weapons_label.text, "Breaker hammer: Damage 2, Rending", "the hammer is marked")
    for id in [2, 3, 4, 5]:
        breakers.take_wound(id)
    _check_eq([info.rule_label.text.ends_with("(active)"), info.leadership_value.text], [true, "9"], "then active, with its Leadership")
    var limbs := main.battle.get_squad(&"p2_chrysalids")
    main.selection.select(limbs)
    _check_eq([info.save_value.text, info.rule_label.text], ["-", "Bioadaptation: +1 armor save after its first loss"], "no save yet")
    limbs.take_wound(1, true, 3)
    _check_eq([info.save_value.text, info.rule_label.text.ends_with("(active)")], ["6+", true], "a 6+ once adapted")
    main.selection.select(main.battle.get_squad(&"p2_armored_walker"))
    _check(not info.rule_label.visible, "the walker has no rule")
    # The longest allocation: a full Levy, wounded by a Damage 2 strike in a larger fight.
    var levy := main.battle.get_squad(&"p1_tribal_levy_2")
    var walker := main.battle.get_squad(&"p2_armored_walker")
    var strikes: Array[CombatResult] = [_damage_strike(walker, levy, _damage_blade(2), 2), _damage_strike(walker, levy, _damage_blade(2), 1)]
    main.casualties.enqueue(strikes)
    await process_frame
    await process_frame
    var panel := main.hud.allocation_panel
    _check_eq(panel.get_child_count(), 12, "every model is offered")
    await _check_screen(main, "a full Levy's allocation")
    main.queue_free()
    await process_frame


func test_playtest_bot_plays_the_factions() -> void:
    for pair in [[FIXED_SCENARIO, SeatSettings.Force.TRIBES, SeatSettings.Force.ALCHEMISTS],
            [OFFSET_FRONT, SeatSettings.Force.HTO, SeatSettings.Force.TRUE_SONS]]:
        var path: String = pair[0]
        var forces: Array = pair.slice(1)
        var scenario: ScenarioData = load(path).duplicate()
        scenario.round_limit = 3
        var record: Dictionary = await BotMatch.new().play(self, scenario, "test", "aggressive", "objective", 4, false, forces)
        _check_eq(record.problem, "", "%s: nothing goes wrong" % path)
        _check_eq(record.forces, forces.map(func(f: int) -> String: return SeatSettings.Force.keys()[f].to_lower()), "the record names the forces")
        _check_eq(record.models_left.size(), SeatSettings.FORCE_DATA[forces[0]].squads.size()
            + SeatSettings.FORCE_DATA[forces[1]].squads.size(), "every squad")


## Squad `file` of the faction forces with its own data and profile, leader at `at`.
func _unit(file: String, player: int, at: Vector2, facing := 0.0) -> SquadState:
    var data: SquadData = load(FORCES + file + ".tres").duplicate()
    data.squad_id = StringName("p%d_%s" % [player, file])
    data.player = player
    data.profile = data.profile.duplicate()
    var state := SquadState.new(data, at)
    state.facing_degrees = facing
    return state


func test_hto_and_true_sons_match_the_approved_tables() -> void:
    _check_eq(_roster_line("compliance_troopers"), [[6.0, 4, 3, 1, 4, 6], 3, 1, 0.5], "Compliance Troopers")
    _check_eq(_roster_line("suppression_team"), [[4.0, 4, 3, 2, 4, 6], 3, 1, 0.75], "Suppression Team")
    _check_eq(_roster_line("enclave_warband"), [[7.0, 5, 3, 1, 5, 6], 8, 1, 0.5], "Enclave Warband")
    _check_eq(_roster_line("dust_riders"), [[10.0, 4, 3, 2, 5, 6], 3, 1, 0.75], "Dust Riders")
    _check_eq(_arms("compliance_troopers"), ["Compliance carbine", "Shock baton"], "Trooper arms")
    _check_eq(_arms("suppression_team"), ["Suppression gun", "Shock baton"], "Suppression arms")
    _check_eq(_arms("enclave_warband"), ["Clan rifle", "Knife"], "Warband arms")
    _check_eq(_arms("dust_riders"), ["Rider pistol", "Dust lance"], "Rider arms")
    _check_eq(_arm_stats("compliance_carbine"), [18.0, 2, 3, 0, 1, false, false, false], "Compliance carbine")
    _check_eq(_arm_stats("suppression_gun"), [30.0, 3, 4, 1, 1, false, true, false], "Suppression gun")
    _check_eq(_arm_stats("shock_baton"), [0.0, 1, 3, 0, 1, false, false, false], "Shock baton")
    _check_eq(_arm_stats("rotary_cannon"), [18.0, 4, 5, 0, 1, false, false, false], "Rotary cannon")
    _check_eq(_arm_stats("plasma_gun"), [24.0, 1, 6, 3, 2, false, false, false], "Plasma gun")
    _check_eq(_arm_stats("frame_fist"), [0.0, 3, 5, 0, 1, false, false, false], "Frame fist")
    _check_eq(_arm_stats("clan_rifle"), [18.0, 1, 3, 0, 1, false, false, false], "Clan rifle")
    _check_eq(_arm_stats("knife"), [0.0, 1, 3, 0, 1, false, false, false], "Knife")
    _check_eq(_arm_stats("rider_pistol"), [12.0, 2, 3, 0, 1, false, false, false], "Rider pistol")
    _check_eq(_arm_stats("dust_lance"), [0.0, 2, 4, 1, 1, false, false, false], "Dust lance")
    _check_eq(_arm_stats("alter_cannon"), [24.0, 2, 6, 2, 1, true, false, false], "Alter cannon")
    _check_eq(_arm_stats("alter_blade"), [0.0, 4, 6, 2, 1, false, false, false], "Alter blade")
    var walker: VehicleProfile = load(FORCES + "armored_walker.tres").vehicle
    for spec in [["iso_frame", 7.0, 4, ["Rotary cannon", "Plasma gun"], "Frame fist", false, true],
            ["alter_frame", 8.0, 6, ["Alter cannon"], "Alter blade", true, false]]:
        var data: SquadData = load(FORCES + spec[0] + ".tres")
        var body := data.profile
        var model := data.models[0]
        var type := data.vehicle
        _check_eq([body.movement, body.quality, body.toughness, body.wounds, body.armor_save, type.rear_armor_save,
            model.base_radius, data.models.size()], [spec[1], 3, 5, spec[2], 3, 4, 1.0, 1], "%s's body" % spec[0])
        _check_eq(ModelState.new(0, model, body.wounds, Vector2.ZERO).get_ranged_weapons().map(
            func(w: WeaponProfile) -> String: return w.weapon_name), spec[3], "its guns")
        _check_eq(model.melee_weapon.weapon_name, spec[4], "its melee weapon")
        _check_eq([type.is_agile, type.has_breakaway, data.has_speed_burst], [true, spec[5], spec[6]], "its traits")
        _check_eq([type.rear_arc_degrees, type.blind_arc_degrees, type.blast_radius, type.counts_as_wounds,
            type.fallback_melee_weapon], [walker.rear_arc_degrees, walker.blind_arc_degrees, walker.blast_radius,
            walker.counts_as_wounds, walker.fallback_melee_weapon], "the rest is as the walker")
    var names := func(force: SeatSettings.Force) -> Array:
        return SeatSettings.FORCE_DATA[force].entries_for(P1).map(func(e: ForceEntry) -> String: return e.create_squad_data().display_name)
    _check_eq(names.call(SeatSettings.Force.HTO), ["Compliance Troopers 1", "Compliance Troopers 2", "Compliance Troopers 3",
        "Suppression Team", "ISO Frame"], "HTO's line-up")
    _check_eq(names.call(SeatSettings.Force.TRUE_SONS), ["Enclave Warband", "Dust Riders 1", "Dust Riders 2",
        "Nilen's Alter Frame"], "the True Sons' line-up")
    for file in DirAccess.get_files_at(FORCES):
        var data := load(FORCES + file)
        if data is SquadData:
            _check_eq(data.has_speed_burst, file == "iso_frame.tres", "%s: only the ISO Frame has Speed Burst" % file)


func test_command_net_reaches_six() -> void:
    var frame := _unit("iso_frame", P1, Vector2(10, 10))
    var troopers := _unit("compliance_troopers", P1, Vector2(17.5, 10))
    var enemy := _unit("compliance_troopers", P2, Vector2(12, 10))
    var line := _squad(&"p1_l", P1, Vector2(10, 13), 1)
    var battle := BattleState.new()
    for squad in [troopers, frame, enemy, line]:  # whichever comes first
        battle.add_squad(squad)
    _check_eq(MoraleRules.effective_leadership(troopers), 8, "6, +1 leader, +1 for a base exactly 6 away")
    troopers.place_formation(Vector2(17.6, 10))
    _check_eq(MoraleRules.effective_leadership(troopers), 7, "none beyond it")
    troopers.get_living_models()[2].position = Vector2(17.4, 10)
    _check_eq(MoraleRules.effective_leadership(troopers), 8, "any one model is enough")
    _check_eq([MoraleRules.command_modifier(enemy), MoraleRules.command_modifier(line)], [0, 0], "nobody else gains")
    troopers.take_wound(2)
    troopers.place_formation(Vector2(17.0, 10))
    troopers.take_wound(0)
    _check_eq(MoraleRules.effective_leadership(troopers), 6, "it adds up with the losses: 6, -1 below half, +1")
    frame.take_wound(0, true, 4)
    _check_eq(MoraleRules.effective_leadership(troopers), 5, "a destroyed Frame gives nothing")


func test_losing_the_commander_makes_every_squad_test() -> void:
    var frame := _unit("iso_frame", P1, Vector2(10, 10))
    var near := _unit("compliance_troopers", P1, Vector2(14, 10))
    var far := _unit("suppression_team", P1, Vector2(40, 10))
    var broken := _unit("compliance_troopers", P1, Vector2(40, 25))
    broken.data.squad_id = &"p1_broken"
    broken = SquadState.new(broken.data, Vector2(40, 25))
    var other := _unit("compliance_troopers", P2, Vector2(30, 25))
    # near passes on 8 (7 with its leader), far fails on 9.
    var f := _morale_fixture([frame, near, far, broken, other], [4, 4, 4, 5])
    broken.morale_status = SquadState.MoraleStatus.BROKEN
    near.take_wound(2)  # it lost a model as well: still one test
    _check_eq(f.morale.ordinary_test_order(), [near] as Array[SquadState], "only the squad with losses, so far")
    frame.take_wound(0, true, 4)
    f.battle.remove_squad(frame.squad_id)
    var results: Array[MoraleResult] = f.morale.run_ordinary_tests()
    _check_eq(results.map(func(r: MoraleResult) -> SquadState: return r.squad), [near, far], "each once; the Broken squad skips it")
    _check_eq(results.map(func(r: MoraleResult) -> Array: return [r.passed, r.command_modifier, r.commander_lost]),
        [[true, 0, true], [false, 0, true]], "without the Frame's bonus")
    _check_eq(far.morale_status, SquadState.MoraleStatus.SHAKEN, "a failure shakes it, as any ordinary test")
    _check(HUD.format_morale_phase(results).contains("Passed, Steady (commander lost)"), "the report says why")
    _check(f.morale.ordinary_test_order().is_empty(), "and only in the next Morale phase")
    _free_morale_fixture(f)
    # The report of the shot that destroys it says what is coming.
    var destroyed := ExplosionRules.Destruction.new()
    destroyed.vehicle = frame
    _check("ISO Frame lost: its squads test in the next Morale phase" in VehicleText.destruction_lines(destroyed),
        "announced: %s" % str(VehicleText.destruction_lines(destroyed)))
    destroyed.vehicle = _unit("alter_frame", P1, Vector2.ZERO)
    _check_eq(VehicleText.destruction_lines(destroyed).size(), 1, "not for a vehicle that commands nobody")


func test_agile_vehicle_moves_any_way_and_turns_free() -> void:
    var frame := _unit("iso_frame", P1, Vector2(10, 10), 90.0)
    var far := _squad(&"p2_i", P2, Vector2(40, 10), 1)
    var f := _walker_fixture([frame, far])
    f.activation.activate(frame)
    _check_eq(f.movement.order_turn(frame, 90.0), MovementRules.Result.OK, "it turns")
    _check(not f.movement.can_repair(frame) and frame.get_remaining_movement() == 7.0, "for nothing")
    _check_eq(f.movement.order_move(frame, Vector2(13, 10)), MovementRules.Result.OK, "it moves backwards")
    _check_eq([frame.facing_degrees, frame.get_remaining_movement()], [180.0, 4.0], "keeping its facing, at the plain cost")
    _check_eq(f.movement.order_move(frame, Vector2(13, 14)), MovementRules.Result.OK, "then sideways, all the way")
    _check_eq([frame.facing_degrees, frame.get_remaining_movement(), frame.movement_complete], [180.0, 0.0, false],
        "with nothing left, it is not finished")
    _check_eq(f.movement.order_turn(frame, 180.0), MovementRules.Result.OK, "since it may still turn")
    _check_eq(frame.facing_degrees, 0.0, "to face the enemy")
    _check_eq(f.movement.order_move(frame, Vector2(14, 14)), MovementRules.Result.OUT_OF_RANGE, "but not move")
    _check(f.activation.end_activation(), "until the player ends it")
    _check_eq(VehicleRules.zone_facing(frame, Vector2(5, 14)), VehicleRules.Zone.REAR, "it has a rear")
    _check(VehicleRules.is_in_blind_arc(frame, Vector2(5, 14)), "and cannot shoot there")
    _free_battle_fixture(f)
    # Damaged, it repairs instead of moving or turning.
    frame = _unit("iso_frame", P1, Vector2(10, 10))
    frame.damage_system(System.LEGS, Severity.MAJOR)
    f = _walker_fixture([frame, _squad(&"p2_i", P2, Vector2(40, 10), 1)])
    f.activation.activate(frame)
    _check(f.movement.can_repair(frame), "it may repair before it turns")
    f.movement.order_turn(frame, 15.0)
    _check(not f.movement.repair(frame, System.LEGS), "not after")
    _free_battle_fixture(f)


func test_agile_vehicle_faces_what_it_charges() -> void:
    var frame := _unit("iso_frame", P1, Vector2(10, 10), 180.0)
    var foe := _formation(&"p2_foe", P2, [Vector2(20, 10)])
    var f := _charge_fixture([frame, foe], [2])
    f.activation.activate(frame)
    _check_eq(f.charge.declare_charge(frame, foe), ChargeRules.Result.OK, "10 away, turned the other way")
    var result: ChargeResult = f.charge.last_result
    _check_eq([result.succeeded, result.turn_cost, frame.facing_degrees], [true, 0.0, 0.0], "it turns for nothing and arrives")
    _free_charge_fixture(f)


func test_speed_burst_rolls_a_short_charge_again() -> void:
    # 10.5 apart, edge to edge: Movement 7 needs a 4.
    for case in [[[1, 5], true, 1, 5], [[2, 3], false, 2, 3], [[3, 1], false, 3, 1], [[4], true, 0, 4]]:
        var frame := _unit("iso_frame", P1, Vector2(10, 10))
        var foe := _formation(&"p2_foe", P2, [Vector2(22, 10)])
        var rolls: Array[int] = []
        rolls.assign(case[0])
        var f := _charge_fixture([frame, foe], rolls)
        f.activation.activate(frame)
        _check_eq(f.charge.declare_charge(frame, foe), ChargeRules.Result.OK, "declared")
        var result: ChargeResult = f.charge.last_result
        _check_eq([result.succeeded, result.short_roll, result.roll], [case[1], case[2], case[3]], "rolls %s" % str(case[0]))
        _check(f.charge.dice.rolls.is_empty(), "no more than two rolls, and one if it arrives")
        _near(result.distance, 7.0 + result.roll, "the second roll stands")
        if case[2] == 1:
            _check(HUD.format_charge_result(result).contains("Rolled 1: up to 8.0, too short\nSpeed Burst rolls 5: up to 12.0"),
                "both are reported: %s" % HUD.format_charge_result(result))
        _free_charge_fixture(f)
    var nilen := _unit("alter_frame", P1, Vector2(10, 10))
    var far := _formation(&"p2_foe", P2, [Vector2(25, 10)])
    var g := _charge_fixture([nilen, far], [1])
    g.activation.activate(nilen)
    g.charge.declare_charge(nilen, far)
    _check_eq([g.charge.last_result.succeeded, g.charge.last_result.short_roll], [false, 0], "others roll once")
    _free_charge_fixture(g)


func test_breakaway_shoots_and_charges_after_leaving_combat() -> void:
    var nilen := _unit("alter_frame", P1, Vector2(10, 10), 0.0)
    var foe := _squad(&"p2_foe", P2, Vector2(11.5, 10), 1)
    var f := _walker_fixture([nilen, foe])
    f.activation.activate(nilen)
    _check_eq(f.movement.order_move(nilen, Vector2(9.5, 10)), MovementRules.Result.TOO_CLOSE_TO_ENEMY,
        "it must still end more than 1 away")
    _check_eq(f.movement.order_move(nilen, Vector2(6, 10)), MovementRules.Result.OK, "it leaves")
    _check_eq([nilen.left_combat_this_turn, nilen.broke_away_this_turn], [false, true], "with Breakaway")
    _check_eq(ShootingRules.validate_order(nilen, foe, Phase.SHOOTING, true, f.battle), ShootingRules.OrderResult.OK, "it may shoot")
    _check_eq(ChargeRules.validate(nilen, foe, Phase.CHARGE, true, f.battle.get_squads(), f.tracker), ChargeRules.Result.OK,
        "and charge the squad it left")
    nilen.start_vehicle_turn()
    _check(not nilen.broke_away_this_turn, "it is over with the round")
    _free_battle_fixture(f)
    var frame := _unit("iso_frame", P1, Vector2(10, 10))
    foe = _squad(&"p2_foe", P2, Vector2(11.5, 10), 1)
    f = _walker_fixture([frame, foe])
    f.activation.activate(frame)
    f.movement.order_move(frame, Vector2(6, 10))
    _check_eq(frame.left_combat_this_turn, true, "the ISO Frame gives up both, as a walker does")
    _free_battle_fixture(f)


func test_dust_born_ignore_difficult_ground() -> void:
    var rough := _terrain([_piece(_rect_poly(12.0, 0.0, 18.0, 32.0), PackedVector2Array(), TerrainPiece.Cover.LIGHT, true)])
    var riders := _unit("dust_riders", P1, Vector2(10, 10))
    var nilen := _unit("alter_frame", P1, Vector2(10, 20))
    var line := _squad(&"p1_l", P1, Vector2(10, 28), 1)
    _near(MovementRules.leader_cost(riders, Vector2(18, 10), rough), 8.0, "the Riders pay the plain distance")
    _near(MovementRules.leader_cost(nilen, Vector2(18, 20), rough), 14.0, "the Alter Frame pays double in it")
    _near(MovementRules.leader_cost(line, Vector2(18, 28), rough), 14.0, "as does everyone else")
    var plan := SquadMover.plan_move(riders, Vector2(18, 10), [riders], rough, Vector2(48, 32))
    _check(riders.get_living_models().all(func(m: ModelState) -> bool: return plan.cost_of(m) < 9.0), "every model, not just the leader")
    var foe := _formation(&"p2_foe", P2, [Vector2(22, 10)])
    _check(ChargePlan.compute(riders, foe, 11.0, [riders, foe], rough, Vector2(48, 32)).succeeds(), "charges too")
    riders.data.rules = null
    _check(not ChargePlan.compute(riders, foe, 11.0, [riders, foe], rough, Vector2(48, 32)).succeeds(), "which others could not make")
    riders.data.rules = load(FORCES + "rules/dust_born.tres")
    riders.place_formation(Vector2(15, 10))
    _check_eq(TerrainRules.squad_cover(riders, rough), TerrainPiece.Cover.LIGHT, "they still gain cover")
    var wall := _terrain([_piece(PackedVector2Array(), PackedVector2Array(), TerrainPiece.Cover.NONE, false,
        _rect_poly(12.0, 0.0, 18.0, 32.0))])
    riders.place_formation(Vector2(10, 10))
    _check_eq(MovementRules.validate(riders, Vector2(20, 10), Phase.MOVEMENT, Vector2(48, 32), true,
        wall, [riders]), MovementRules.Result.IMPASSABLE, "impassable terrain still blocks them")


func test_computer_plays_the_frames() -> void:
    var bot := ObjectiveBot.new()
    var main: Main = await _faction_match(SeatSettings.Force.HTO, SeatSettings.Force.TRUE_SONS)
    var decisions := main.computer.decisions
    var frame := main.battle.get_squad(&"p1_iso_frame")
    var riders := main.battle.get_squad(&"p2_dust_riders_1")
    var nilen := main.battle.get_squad(&"p2_alter_frame")
    _check_eq([bot._fair_roll(main, frame), bot._fair_roll(main, nilen)], [5, 4], "Speed Burst counts when judging a charge")
    # Both guns are offered; the better one is picked against each target.
    # All in the open, north of the terrain.
    frame.place_formation(Vector2(20, 2.5))
    riders.place_formation(Vector2(27, 2))
    nilen.place_formation(Vector2(31, 4.5))
    nilen.facing_degrees = 180.0
    var best := func(target: SquadState) -> String:
        var values := {}
        for weapon in frame.get_leader().get_ranged_weapons():
            values[bot.ranged_damage(main, frame, weapon, target)] = weapon.weapon_name
        return values[values.keys().max()]
    _check_eq([best.call(riders), best.call(nilen)], ["Rotary cannon", "Plasma gun"], "by expected damage")
    # Out of movement, the Frame is still offered its free turns.
    main.activation.activate(frame)
    if main.activation.active_squad == frame:
        frame.get_leader().movement_used = frame.movement_allowance
        var types := decisions.next_decision().options.map(func(o: Dictionary) -> String: return o.type)
        _check("turn" in types and not "move" in types, "turns, no moves: %s" % str(types))
    else:
        _check_eq(main.turn_manager.active_player, P2, "player 2 acts first")
    # Nothing but position keeps Nilen in a fight; a walker's fight has a value.
    nilen.place_formation(Vector2(40, 8))
    var foe := main.battle.get_squad(&"p1_compliance_troopers_1")
    foe.place_formation(Vector2(38.5, 8))
    _check(ChargeRules.in_enemy_contact(nilen, main.battle.get_squads()), "in combat")
    _near(bot._vehicle_move_score(main, nilen, Vector2(43, 8)), 0.0, "leaving costs Nilen nothing")
    main.queue_free()
    await process_frame


func test_frames_in_the_panels() -> void:
    var main: Main = await _faction_match(SeatSettings.Force.HTO, SeatSettings.Force.TRUE_SONS)
    var info := main.hud.squad_info_panel
    var frame := main.battle.get_squad(&"p1_iso_frame")
    var troopers := main.battle.get_squad(&"p1_compliance_troopers_1")
    frame.place_formation(Vector2(10, 16))
    troopers.place_formation(Vector2(14, 16))
    main.selection.select(troopers)
    _check_eq([info.leadership_value.text, info.rule_label.text], ["8", "Command Net: +1 Leadership within 6 of a commander (active)"],
        "in reach")
    frame.place_formation(Vector2(4, 4))
    _check_eq([info.leadership_value.text, info.rule_label.text.ends_with("(active)")], ["7", false], "the panel follows the Frame")
    _check_eq(main.movement_overlay.command_radius(), 0.0, "no reach is drawn for the squad")
    main.selection.select(frame)
    _near(main.movement_overlay.command_radius(), 7.0, "the Frame's is: 6 from its base")
    _check(info.rule_label.text.contains("within 6; all test when the last commander falls\nAgile (free turns), Speed Burst (charge reroll), Ruin Walker (enters ruins)"),
        "its rule and traits: %s" % info.rule_label.text)
    _check_eq(info.weapons_label.text, "Plasma gun: Damage 2", "its special gun")
    main.selection.select(main.battle.get_squad(&"p2_enclave_warband"))
    _check_eq(info.rule_label.text, "Dust-Born: no extra cost for difficult ground", "the Warband's rule")
    var nilen := main.battle.get_squad(&"p2_alter_frame")
    main.selection.select(nilen)
    _check_eq(info.rule_label.text, "Agile (free turns), Breakaway (leaves combat, still shoots and charges), Ruin Walker (enters ruins)", "Nilen's traits")
    nilen.broke_away_this_turn = true
    main.hud._on_move_ordered(nilen, Vector2.ZERO, Vector2.ZERO)
    _check(_latest(main).contains("it can still shoot and charge this round"), "said when it leaves combat")
    main.queue_free()
    await process_frame


## The longest reports the Alter cannon and a dying Frame can give are all there
## to read, with their dice.
func test_frame_reports_can_be_read() -> void:
    var main: Main = await _faction_match(SeatSettings.Force.TRUE_SONS, SeatSettings.Force.HTO)
    var nilen := main.battle.get_squad(&"p1_alter_frame")
    var frame := main.battle.get_squad(&"p2_iso_frame")
    nilen.facing_degrees = 0.0
    nilen.place_formation(Vector2(20, 3))
    frame.place_formation(Vector2(32, 3))
    main.battle.get_squad(&"p2_compliance_troopers_1").place_formation(Vector2(33.5, 3))
    main.battle.get_squad(&"p2_compliance_troopers_2").place_formation(Vector2(32, 0.5))
    main.battle.get_squad(&"p2_suppression_team").place_formation(Vector2(32, 5.5))
    # Two hits, two wounds, no saves possible or made; Damage dice 5 and 3 (3 and 2).
    var dice := ScriptedDice.new([6, 6, 6, 6, 1, 1, 5, 3])
    var shot := ShootingRules.resolve(nilen, frame, main.shooting.line_of_sight, dice)
    DamageRules.resolve_wounds_and_saves(shot, dice)
    main.casualties.dice = ScriptedDice.new([6, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1])
    main.selection.select(nilen)
    main.casualties.begin(shot)
    var report := _latest(main)
    _check(report.contains("Damage 3, 2: 2 hits took 4 wounds"), "each Damage roll: %s" % report)
    _check(report.contains("ISO Frame lost") and report.contains("Blast on"), "the loss and the blast")
    await _check_result_readable(main, "a Frame shot to pieces by the Alter cannon")
    _dice(main).settle()
    _check(_dice(main).get_header(3).text.begins_with("3, 2"), "each Damage die beside it: %s" % _dice(main).get_header(3).text)
    main.queue_free()
    await process_frame


# --- Terrain: cover from a shot, ruins and vehicles, pieces and maps ---

const TERRAIN_DIR := "res://data/terrain/"


## A terrain map of [piece file, position] pairs, with optional rotation in degrees.
func _placed_terrain(entries: Array) -> TerrainMap:
    var terrain := TerrainMap.new()
    for entry in entries:
        terrain.add(load(TERRAIN_DIR + entry[0] + ".tres"), entry[1], deg_to_rad(entry[2]) if entry.size() > 2 else 0.0)
    return terrain


## The cover one model at `to` has from a one-model squad at `from`.
func _cover_between(from: Vector2, to: Vector2, terrain: TerrainMap) -> TerrainPiece.Cover:
    return TerrainRules.shot_cover(_squad_at(&"t", P2, [to]), _squad_at(&"f", P1, [from]), terrain)


func test_each_piece_does_what_was_approved() -> void:
    # [name, cover, behind, difficult, bars vehicles, blocks sight, impassable, has footprint]
    var expected := {
        "barricade": ["Barricade", TerrainPiece.Cover.LIGHT, true, true, false, false, false, true],
        "ruins": ["Ruins", TerrainPiece.Cover.HEAVY, true, true, true, true, false, true],
        "solid": ["Solid Block", TerrainPiece.Cover.NONE, false, false, false, true, true, false],
        "crater": ["Crater", TerrainPiece.Cover.LIGHT, false, true, false, false, false, true],
        "scrubland": ["Scrubland", TerrainPiece.Cover.LIGHT, true, true, false, false, false, true],
        "rough": ["Rough Ground", TerrainPiece.Cover.NONE, false, true, false, false, false, true],
    }
    var seen := {}
    for file in DirAccess.get_files_at(TERRAIN_DIR):
        var piece: TerrainPiece = load(TERRAIN_DIR + file)
        var type: String = file.get_basename().split("_")[0]
        seen[type] = true
        _check_eq([piece.terrain_name, piece.cover, piece.covers_behind, piece.difficult, piece.bars_vehicles,
            not piece.los_blocker.is_empty(), not piece.impassable_area.is_empty(), not piece.footprint.is_empty()],
            expected.get(type), file)
        _check(piece.kind != TerrainPiece.Kind.PLAIN and not piece.summary.is_empty(), "%s is drawn and described" % file)
    _check_eq(seen.size(), 6, "six pieces")


func test_cover_behind_a_piece() -> void:
    var from := Vector2(10, 10)
    for case in [["barricade", 90.0, TerrainPiece.Cover.LIGHT], ["scrubland", 0.0, TerrainPiece.Cover.LIGHT],
            ["ruins", 0.0, TerrainPiece.Cover.HEAVY], ["crater", 0.0, TerrainPiece.Cover.NONE],
            ["rough_ground", 0.0, TerrainPiece.Cover.NONE], ["solid_block_wide", 0.0, TerrainPiece.Cover.NONE]]:
        var terrain := _placed_terrain([[case[0], Vector2(20, 10), case[1]]])
        _check_eq(_cover_between(from, Vector2(28, 10), terrain), case[2], "behind %s" % case[0])
        _check_eq(_cover_between(from, Vector2(28, 25), terrain), TerrainPiece.Cover.NONE, "%s: a shot past it" % case[0])
        _check_eq(_cover_between(Vector2(28, 2), Vector2(28, 10), terrain), TerrainPiece.Cover.NONE,
            "%s: the same spot, shot at from another side" % case[0])
    var crater := _placed_terrain([["crater", Vector2(20, 10)]])
    _check_eq(_cover_between(from, Vector2(20, 10), crater), TerrainPiece.Cover.LIGHT, "inside a crater")
    var ruins := _placed_terrain([["ruins", Vector2(20, 10)]])
    _check_eq(_cover_between(from, Vector2(20, 10), ruins), TerrainPiece.Cover.HEAVY, "inside ruins")
    _check_eq(_cover_between(from, Vector2(16, 10), ruins), TerrainPiece.Cover.NONE, "in front of them")


## A barricade 0.5 thick across the shot, its near edge at x 20, with the
## shooter's base (radius 0.5) at different distances from it.
func test_a_piece_beside_the_shooter_covers_nobody_behind_it() -> void:
    var terrain := _placed_terrain([["barricade", Vector2(20.25, 10), 90.0]])
    var to := Vector2(28, 10)
    _check_eq(_cover_between(Vector2(18.4, 10), to, terrain), TerrainPiece.Cover.LIGHT, "1.1 from the base: cover")
    _check_eq(_cover_between(Vector2(18.5, 10), to, terrain), TerrainPiece.Cover.NONE, "exactly 1: fired over")
    _check_eq(_cover_between(Vector2(19.5, 10), to, terrain), TerrainPiece.Cover.NONE, "touching it")
    _check_eq(_cover_between(Vector2(20.25, 10), to, terrain), TerrainPiece.Cover.NONE, "standing in it")
    _check_eq(_cover_between(Vector2(18.5, 10), Vector2(20.25, 10), terrain), TerrainPiece.Cover.LIGHT,
        "a model in it keeps its cover, however near the shooter")
    var ruins := _placed_terrain([["ruins", Vector2(20, 10)]])
    _check_eq(_cover_between(Vector2(20, 10), to, ruins), TerrainPiece.Cover.NONE, "a shot out of ruins")
    # The leader decides, wherever the others stand.
    var firing := _squad_at(&"f", P1, [Vector2(10, 10), Vector2(19.5, 10)])
    var target := _squad_at(&"t", P2, [to])
    _check_eq(TerrainRules.shot_cover(target, firing, terrain), TerrainPiece.Cover.LIGHT, "the shot is traced from the leader")
    firing.get_leader().removed = true
    _check_eq(TerrainRules.shot_cover(target, firing, terrain), TerrainPiece.Cover.NONE, "or from whoever leads after it")


func test_covers_do_not_add_up() -> void:
    var from := Vector2(10, 10)
    var two_light := _placed_terrain([["barricade", Vector2(16, 10), 90.0], ["barricade", Vector2(20, 10), 90.0]])
    _check_eq(_cover_between(from, Vector2(28, 10), two_light), TerrainPiece.Cover.LIGHT, "two light pieces: still light")
    var mixed := _placed_terrain([["barricade", Vector2(16, 10), 90.0], ["ruins", Vector2(22, 10)], ["crater", Vector2(28, 10)]])
    _check_eq(_cover_between(from, Vector2(28, 10), mixed), TerrainPiece.Cover.HEAVY, "the best single piece counts")


func test_squad_cover_from_a_shot_is_the_majority() -> void:
    # The barricade spans y 8 to 12; models level with it are behind it.
    var terrain := _placed_terrain([["barricade", Vector2(20, 10), 90.0]])
    var firing := _squad_at(&"f", P1, [Vector2(5, 10)])
    var target := _squad_at(&"t", P2, [Vector2(21, 9), Vector2(21, 11), Vector2(21, 20), Vector2(21, 22)])
    _check_eq(TerrainRules.shot_cover(target, firing, terrain), TerrainPiece.Cover.NONE, "2 of 4: a tie goes to no cover")
    target.get_model(3).removed = true
    _check_eq(TerrainRules.shot_cover(target, firing, terrain), TerrainPiece.Cover.LIGHT, "2 of the 3 living")
    _check_eq(TerrainRules.squad_cover(target, terrain), TerrainPiece.Cover.NONE, "though it stands in none")
    var result := ShootingRules.resolve(firing, target, LineOfSight.new(terrain), ScriptedDice.new([4]), terrain)
    _check_eq([result.target_cover, result.hit_target], [TerrainPiece.Cover.LIGHT, 4], "and the shot is resolved with it")


func test_vehicles_have_light_cover_at_most() -> void:
    var ruins := _placed_terrain([["ruins", Vector2(20, 10)]])
    var firing := _squad_at(&"f", P1, [Vector2(5, 10)])
    for at in [Vector2(20, 10), Vector2(26, 10)]:
        for file in ["armored_walker", "iso_frame", "alter_frame"]:
            _check_eq(TerrainRules.shot_cover(_unit(file, P2, at), firing, ruins), TerrainPiece.Cover.LIGHT,
                "%s at %s: +1 save, no harder to hit" % [file, at])
        _check_eq(TerrainRules.shot_cover(_squad_at(&"t", P2, [at]), firing, ruins), TerrainPiece.Cover.HEAVY, "infantry there")


func test_only_ruin_walkers_enter_ruins() -> void:
    var ruins := _placed_terrain([["ruins", Vector2(20, 10)]])
    _check(ruins.vehicle_view().base_crosses_impassable(Vector2(20, 10), Vector2(20, 10), 1.0)
        and not ruins.base_crosses_impassable(Vector2(20, 10), Vector2(20, 10), 1.0), "impassable to vehicles only")
    for case in [["armored_walker", false], ["iso_frame", true], ["alter_frame", true]]:
        var vehicle := _unit(case[0], P1, Vector2(16, 10))
        vehicle.data.profile.movement = 8.0
        _check_eq(vehicle.data.vehicle.is_ruin_walker, case[1], "%s: the trait" % case[0])
        var f := _walker_fixture([vehicle])
        f.movement.terrain = ruins
        f.activation.activate(vehicle)
        var result: MovementRules.Result = f.movement.order_move(vehicle, Vector2(19, 10))
        _check_eq(result == MovementRules.Result.OK and vehicle.board_position.is_equal_approx(Vector2(19, 10)), case[1],
            "%s: a move into ruins gives %s, at %s" % [case[0], MovementRules.Result.keys()[result], vehicle.board_position])
        _check_eq(ModelPlacement.layout_errors([_unit(case[0], P1, Vector2(20, 10))], Vector2(48, 32), ruins).is_empty(), case[1],
            "%s: standing in ruins" % case[0])
        _free_battle_fixture(f)
        # A charge at a squad in the ruins (a roll of 6).
        var charger := _unit(case[0], P1, Vector2(14, 10))
        var prey := _formation(&"p2_x", P2, [Vector2(19, 10)])
        var c := _charge_fixture([charger, prey], [6], ruins)
        _activate_squad(c, charger)
        c.charge.declare_charge(charger, prey)
        _check_eq(c.charge.last_result.succeeded, case[1], "%s: a charge into ruins" % case[0])
        _check(case[1] or charger.board_position.x <= 16.5 + 0.001, "%s stops at their edge: %s" % [case[0], charger.board_position])
        _free_charge_fixture(c)
        # Consolidating towards an enemy inside them.
        var winner := _unit(case[0], P1, Vector2(16, 10))
        var foe := _formation(&"p2_x", P2, [Vector2(20.5, 10)])
        var setup := _consolidation_setup([winner, foe], {winner.squad_id: &"p2_x"}, ruins)
        setup[0].consolidate([setup[3]])
        _check_eq(winner.board_position.x > 16.5 + 0.001, case[1], "%s: consolidation ends at %s" % [case[0], winner.board_position])
        _free_consolidation_setup(setup)
    var walker := _unit("armored_walker", P1, Vector2(16, 10))
    _check(HUD.barred_from_ruins(walker) and not HUD.barred_from_ruins(_unit("iso_frame", P1, Vector2(16, 10))),
        "the refusal can say why")


func test_pointing_at_terrain_names_it() -> void:
    var main: Main = await _fixed_main()
    _deploy_all(main)
    var info := main.pointer_info
    info.point_at(Vector2(13.5, 28.6), Vector2(400, 700))
    _check_eq([main.hud.pointer_label.visible, main.hud.pointer_label.text], [true,
        "Ruins\nHeavy cover from shots. Slow to cross, blocks sight. Vehicles need Ruin Walker."], "ruins")
    _check(HUD.BATTLEFIELD.encloses(Rect2(main.hud.pointer_label.position, main.hud.pointer_label.size)), "on the battlefield")
    info.point_at(Vector2(18.0, 16.5))
    _check(main.hud.pointer_label.text.begins_with("Solid Block\n"), "a block, which has no footprint")
    info.point_at(Vector2(24.0, 12.0))
    _check(not main.hud.pointer_label.visible, "nothing on open ground")
    main.battle.get_squad(&"p1_line_squad").place_formation(Vector2(13.5, 28.6))
    main.squad_layer.get_token(&"p1_line_squad").snap_to_target()
    info.point_at(Vector2(13.5, 28.6))
    _check(not main.hud.pointer_label.visible, "a squad standing there comes first")
    info.point_at(null)
    _check(not main.hud.pointer_label.visible, "nor off the battlefield")
    main.queue_free()
    await process_frame


func test_cover_is_shown_before_the_shot() -> void:
    var main: Main = await _fixed_main()
    _deploy_all(main)
    var line := main.battle.get_squad(&"p1_line_squad")
    var target := main.battle.get_squad(&"p2_support_squad")
    # Across the barricade at x 18.6, y 22 to 26.
    line.place_formation(Vector2(10, 24))
    target.place_formation(Vector2(21, 24))
    main.squad_layer.get_token(&"p2_support_squad").snap_to_target()
    var cover := main.hud.move_box.cover_line
    main.selection.select(line)
    main.pointer_info.point_at(target.board_position)
    _check(not cover.visible, "not in the Movement phase")
    _complete_phase(main.activation, main.battle, main.turn_manager)
    _check_eq(main.turn_manager.current_phase, Phase.SHOOTING, "the Shooting phase")
    main.selection.select(line)
    main.pointer_info.point_at(target.board_position)
    _check(target in main.shootable_by(line), "a target")
    _check_eq([cover.visible, cover.text], [true, "Support Squad: light cover from Line Squad (saves +1)"], "behind the barricade")
    main.pointer_info.point_at(Vector2(24, 3))
    _check(not cover.visible, "gone once the mouse leaves it")
    var terrain := _placed_terrain([["ruins", Vector2(20, 10)]])
    var firing := _unit("line_squad", P1, Vector2(5, 10))
    _check_eq(PointerInfo.cover_text(_unit("support_squad", P2, Vector2(20, 10)), firing, terrain),
        "Support Squad: heavy cover from Line Squad (saves +1, harder to hit)", "heavy cover")
    _check_eq(PointerInfo.cover_text(_unit("support_squad", P2, Vector2(5, 20)), firing, terrain),
        "Support Squad: no cover from Line Squad", "none")
    main.queue_free()
    await process_frame


## The computer judges a shot by the cover its target has from that shooter, and
## close combat without any.
func test_computer_judges_cover_by_the_shot() -> void:
    var main: Main = await _fixed_main()
    var bot := ObjectiveBot.new()
    var firing := _squad_at(&"p1_f", P1, [Vector2(10, 24)])
    var behind := _squad_at(&"p2_t", P2, [Vector2(21, 24)])
    var open := _squad_at(&"p2_o", P2, [Vector2(10, 31)])
    for target in [behind, open]:
        target.data.profile.armor_save = 5
    var gun := firing.get_leader().get_ranged_weapons()[0]
    # Hits on 4+ and wounds on 2+; the save is 4+ behind the barricade, 5+ without it.
    _near(bot.ranged_damage(main, firing, gun, behind), 0.5 * 5.0 / 6.0 * 3.0 / 6.0, "behind a barricade")
    _near(bot.ranged_damage(main, firing, gun, open), 0.5 * 5.0 / 6.0 * 4.0 / 6.0, "in the open")
    _near(bot.melee_damage(main, firing, behind), bot.melee_damage(main, firing, open), "the same in close combat")
    main.queue_free()
    await process_frame


## Every piece is drawn within the battlefield, to its rules outline, on both maps.
func test_terrain_is_drawn_to_its_outline() -> void:
    for path in [FIXED_SCENARIO, OFFSET_FRONT]:
        var scenario: ScenarioData = load(path)
        var terrain := TerrainMap.new(scenario.terrain_setups)
        for placed in terrain.get_placed():
            var outline := TerrainLayer.outline_of(placed)
            _check(outline == (placed.impassable_area if placed.footprint.is_empty() else placed.footprint),
                "%s: %s" % [scenario.scenario_name, placed.piece.terrain_name])
            for point in outline:
                _check(Rect2(Vector2.ZERO, scenario.board_size).grow(0.001).has_point(point), "on the board: %s" % point)


# --- Army building ---

const UnitType := UnitEntry.Type


## `units`: [id, models] or [id, models, option ids] each.
func _army(faction: StringName, units: Array, size := 500) -> ArmyData:
    var army := ArmyData.new()
    army.army_name = "Test army"
    army.faction = faction
    army.size = size
    for unit in units:
        army.units.append({"unit": unit[0], "models": unit[1]})
        if unit.size() > 2:
            army.set_options(army.units.size() - 1, unit[2])
    return army


## [type, base cost, extra model's cost, base models, most models] of every unit.
func test_army_units_match_the_approved_table() -> void:
    var table := {}
    var slots := {}
    for faction in ArmyRules.FACTIONS:
        slots[faction.faction_id] = [faction.least_slots, faction.most_slots]
        for entry in faction.units:
            table[String(entry.id())] = [entry.type, entry.base_cost, entry.extra_model_cost, entry.base_models(), entry.most_models()]
            _check_eq(entry.max_in_army, 1 if entry.id() in [&"alter_frame", &"blade_frame", &"long_range_frame"] else 0, "%s: how many an army may have" % entry.id())
    _check_eq(table, {
        "lone_hero": [UnitType.HQ, 80, 0, 1, 1], "council_of_elders": [UnitType.HQ, 70, 0, 3, 3],
        "command_squad": [UnitType.HQ, 70, 0, 3, 3], "perfected_body": [UnitType.HQ, 130, 0, 1, 1],
        "kill_team_officer": [UnitType.HQ, 90, 0, 3, 3], "elite_iso_frame": [UnitType.ELITE, 100, 0, 1, 1],
        "linked_cyborg": [UnitType.HQ, 110, 0, 1, 1], "blade_frame": [UnitType.SUPPORT, 130, 0, 1, 1], "long_range_frame": [UnitType.SUPPORT, 135, 0, 1, 1],
        "elite_alter_frame": [UnitType.ELITE, 140, 0, 1, 1],
        "tribal_levy": [UnitType.TROOP, 90, 7, 12, 16], "machine_breakers": [UnitType.ELITE, 110, 18, 6, 10],
        "hunters": [UnitType.ELITE, 100, 20, 5, 8], "pressure_born": [UnitType.TROOP, 115, 19, 6, 8],
        "chrysalids": [UnitType.ELITE, 75, 25, 3, 5], "acid_gardeners": [UnitType.SUPPORT, 60, 22, 3, 5],
        "armored_walker": [UnitType.SUPPORT, 130, 0, 1, 1], "iso_frame": [UnitType.HQ, 140, 0, 1, 1],
        "compliance_troopers": [UnitType.TROOP, 65, 20, 3, 5], "suppression_team": [UnitType.SUPPORT, 100, 32, 3, 4],
        "alter_frame": [UnitType.HQ, 210, 0, 1, 1], "enclave_warband": [UnitType.TROOP, 100, 12, 8, 12],
        "dust_riders": [UnitType.SUPPORT, 95, 31, 3, 5]}, "types, costs and sizes")
    # HQ, Troop, Elite, Support.
    _check_eq(slots, {&"tribes": [[1, 2, 0, 0], [2, 5, 3, 1]], &"alchemists": [[1, 1, 0, 0], [2, 3, 3, 2]],
        &"hto": [[1, 2, 0, 0], [2, 4, 2, 2]], &"true_sons": [[1, 1, 0, 0], [2, 3, 1, 3]]}, "slots")


func test_larger_units_keep_their_formation() -> void:
    for faction in ArmyRules.FACTIONS:
        for entry in faction.units:
            _check(entry.squad_with(entry.base_models()) == entry.squad, "%s: its own squad at base size" % entry.id())
            for i in entry.base_models():
                _check(entry.squad.models[i].formation_offset.is_equal_approx(
                    FormationRules.slot(i, FormationRules.spacing_for(entry.squad.models[i].base_radius))), "%s: place %d follows the pattern" % [entry.id(), i])
            var before := entry.base_models()
            var largest := SquadState.new(entry.squad_with(entry.most_models()), Vector2(20, 15))
            _check_eq(largest.get_model_count(), entry.most_models(), "%s at its largest" % entry.id())
            _check_eq(entry.squad.models.size(), before, "%s: the unit itself is unchanged" % entry.id())
            _check(ModelPlacement.find_overlaps([largest] as Array[SquadState]).is_empty() and CohesionRules.is_coherent(largest),
                "%s: no overlaps, in cohesion" % entry.id())
            _check_eq(largest.data.models.filter(func(m: SquadModel) -> bool: return m.leadership_bonus > 0).size(),
                entry.squad.models.filter(func(m: SquadModel) -> bool: return m.leadership_bonus > 0).size(), "%s: one leader" % entry.id())


func test_army_cost_and_problems() -> void:
    var army := _army(&"true_sons", [["alter_frame", 1], ["enclave_warband", 10], ["dust_riders", 3]])
    _check_eq(ArmyRules.cost(army), 210 + 124 + 95, "base costs and two extra models")
    _check_eq(ArmyRules.slots_filled(army), [1, 1, 0, 1] as Array[int], "a slot each, whatever its size")
    _check(ArmyRules.is_legal(army, 500), "legal")
    _check_eq(ArmyRules.problems(army, 350), PackedStringArray(["79 points over the limit of 350."]), "too large for a Small match")
    army.units = [{"unit": "alter_frame", "models": 1}, {"unit": "alter_frame", "models": 1}, {"unit": "dust_riders", "models": 6}]
    _check_eq(ArmyRules.problems(army, 1000), PackedStringArray(["Needs 1 more Troop unit.", "Only 1 Nilen's Alter Frame in an army.",
        "Dust Riders: 3 to 5 models, not 6."]), "every rule broken, in words")
    var tribes := _army(&"tribes", [["hunters", 5], ["hunters", 5], ["hunters", 5], ["hunters", 5]], 750)
    _check_eq(ArmyRules.problems(tribes, 750), PackedStringArray(["Needs 1 more HQ unit.", "Needs 2 more Troop units.",
        "1 Elite unit too many: the most is 3."]), "slots")
    _check_eq(ArmyRules.problems(_army(&"hto", []), 500).size(), 3, "an empty army needs an HQ and Troops")
    _check(not ArmyRules.is_legal(_army(&"martians", [["hunters", 5]]), 500), "an unknown faction")
    var later := _army(&"tribes", [["tribal_levy", 12], ["tribal_levy", 12], ["council_of_elders", 3, ["mark"]], ["war_bear", 1]])
    _check_eq(ArmyRules.problems(later, 500), PackedStringArray(["1 unit this version of the game does not know."]), "an unknown unit")


func test_ready_made_armies_are_legal() -> void:
    var names := {}
    for faction in ArmyRules.FACTIONS:
        var sizes: Array = faction.ready_made.map(func(a: ArmyData) -> int: return a.size)
        _check_eq(sizes.slice(0, 3), ArmyRules.SIZES.values(), "%s: one of each size first" % faction.force_name)
        for size: int in ArmyRules.SIZES.values():
            _check(sizes.count(size) > 1, "%s: a choice for the computer at %d" % [faction.force_name, size])
        for army in faction.ready_made:
            _check_eq([army.faction, ArmyRules.problems(army, army.size)], [faction.faction_id, PackedStringArray()], army.army_name)
            names[army.army_name] = true
    _check_eq(names.size(), 24, "all named differently")


func test_army_entries_are_numbered() -> void:
    var entries := ArmyRules.entries_for(_army(&"tribes", [["tribal_levy", 12], ["hunters", 6], ["tribal_levy", 16]]), P2)
    _check_eq(entries.map(func(e: ForceEntry) -> Array:
        return [String(e.squad_id), e.create_squad_data().display_name, e.player, e.create_squad_data().models.size()]),
        [["p2_tribal_levy_1", "Tribal Levy 1", P2, 12], ["p2_hunters", "Hunters", P2, 6],
        ["p2_tribal_levy_2", "Tribal Levy 2", P2, 16]], "of whatever size")


func _empty_store() -> ArmyStore:
    for file in [ArmyStore.path, ArmyStore.path + ".damaged"]:
        DirAccess.remove_absolute(file)
    return ArmyStore.new()


func test_saved_armies_come_back_unchanged() -> void:
    var store := _empty_store()
    _check(store.armies.is_empty() and store.problem.is_empty(), "none to begin with")
    var army := _army(&"tribes", [["tribal_levy", 14], ["lone_hero", 1]], 750)
    army.units[1]["role"] = "Killer"  # as a later version might save it
    _check(store.save(army), "saved, legal or not")
    army.units[0].models = 12
    var again := ArmyStore.new()
    _check_eq(again.armies.size(), 1, "it survives closing the game")
    _check_eq(again.armies[0].units, [{"unit": "tribal_levy", "models": 14}, {"unit": "lone_hero", "models": 1, "role": "Killer"}] as Array[Dictionary],
        "as it was when saved, with what this version does not know")
    _check_eq([again.armies[0].army_name, again.armies[0].faction, again.armies[0].size], ["Test army", &"tribes", 750], "and the rest")
    _check(not again.save(_army(&"hto", [])), "another army may not take its name")
    _check(again.problem.contains("already called"), "and it says so")
    army.army_name = "  "
    _check(not again.save(army), "nor may an army have no name")
    army.army_name = "Renamed"
    _check(again.save(army, "Test army"), "saving in its place, renamed")
    again = ArmyStore.new()
    _check_eq(again.armies.map(func(a: ArmyData) -> String: return a.army_name), ["Renamed"], "leaves one")
    _check_eq(again.free_name("renamed"), "renamed 2", "a free name")
    _check(again.delete("Renamed") and ArmyStore.new().armies.is_empty(), "deleted for good")


func test_damaged_army_file_is_kept() -> void:
    _empty_store()
    var file := FileAccess.open(ArmyStore.path, FileAccess.WRITE)
    file.store_string("not an army {")
    file.close()
    var store := ArmyStore.new()
    _check(store.armies.is_empty() and store.problem.contains("could not be read"), "it says so: %s" % store.problem)
    _check_eq(FileAccess.get_file_as_string(ArmyStore.path + ".damaged"), "not an army {", "and keeps a copy")
    _check(store.save(_army(&"tribes", [])), "and works from then on")
    file = FileAccess.open(ArmyStore.path, FileAccess.WRITE)
    file.store_string('{"version": 9, "armies": [{"odd": 1}, {"name": "Good", "faction": "hto", "units": []}]}')
    file.close()
    store = ArmyStore.new()
    _check_eq(store.armies.map(func(a: ArmyData) -> String: return a.army_name), ["Good"], "one entry it cannot read costs no other")
    store.save(_army(&"tribes", []))
    _check(FileAccess.get_file_as_string(ArmyStore.path).contains("odd"), "nor is it thrown away")
    _empty_store()


func _press(button: Button) -> void:
    _click(button.get_global_rect().get_center())


func test_army_screen_builds_saves_and_deletes() -> void:
    _empty_store()
    var selector := await _open_selector()
    _press(selector.builder_button)
    var screen: ArmyScreen = root.get_children().filter(func(n: Node) -> bool: return n is ArmyScreen)[0]
    _check(not selector.is_inside_tree(), "it takes the scenario screen's place")
    await process_frame
    screen.open_new(ArmyRules.FACTIONS[0])
    await process_frame
    _check(not screen.has_unsaved_changes(), "nothing to lose yet")
    _check(screen.problems_label.text.contains("Needs 2 more Troop units."), "it says what is missing: %s" % screen.problems_label.text)
    var adds := screen.unit_rows.find_children("Add", "Button", true, false)
    _check_eq(adds.size(), 5, "every unit of the Tribes")
    _press(adds[2])
    await process_frame
    _press(screen.unit_rows.find_children("Add", "Button", true, false)[2])
    await process_frame
    _check_eq([screen.army.units.size(), screen.points_label.text, screen.problems_label.text], [2, "180 of 500 points", "Needs 1 more HQ unit."], "two Levies")
    for i in 4:
        _press(screen.options_rows.find_child("More", true, false))
        await process_frame
    _check_eq([screen.army.units[1].models, screen.points_label.text], [16, "208 of 500 points"], "the second grown to its largest")
    _check(screen.options_rows.find_child("More", true, false).disabled, "and no further")
    _press(screen.save_button)
    _check(screen.notice_label.text.contains("name"), "it needs a name")
    _press(screen.unit_rows.find_children("Add", "Button", true, false)[0])
    await process_frame
    _check_eq([screen.army.units[2], screen.points_label.text, screen.problems_label.text], [{"unit": "lone_hero", "models": 1, "options": ["killer"]},
        "308 of 500 points", "Ready to field."], "a hero, with a role to begin with")
    screen.name_edit.text = "Dust walkers"
    screen.name_edit.text_changed.emit("Dust walkers")
    _press(screen.save_button)
    await process_frame
    _check_eq(ArmyStore.new().armies.map(func(a: ArmyData) -> Array: return [a.army_name, a.units[1].models]), [["Dust walkers", 16]], "saved")
    _check(not screen.has_unsaved_changes() and screen.save_button.disabled, "nothing left to save")
    _press(screen.options_rows.find_child("Remove", true, false))
    await process_frame
    _check(screen.has_unsaved_changes(), "a change")
    _press(screen.back_button)
    _check(screen.unsaved_dialog.visible and screen.is_inside_tree(), "leaving asks first")
    screen.unsaved_dialog.hide()
    screen.open_saved(screen.store.armies[0])
    _press(screen.copy_button)
    _check_eq([screen.store.armies.size(), screen.army.army_name], [2, "Dust walkers copy"], "copied")
    _press(screen.delete_button)
    _check(screen.delete_dialog.visible and screen.store.armies.size() == 2, "deleting asks first")
    screen.delete_dialog.hide()
    screen.delete_dialog.confirmed.emit()
    _check_eq([ArmyStore.new().armies.size(), screen.army.army_name], [1, "Dust walkers"], "deleted")
    screen.open_ready_made(ArmyRules.FACTIONS[3].ready_made[0])
    _check_eq([screen.saved_name, screen.problems_label.text], ["", "Ready to field."], "a ready-made army starts a new one")
    screen.army.units[1].models = 12
    _check_eq(ArmyRules.FACTIONS[3].ready_made[0].units[1].models, 9, "and stays as it is")
    selector = screen.close()
    await process_frame
    _check(selector is ScenarioSelect and selector.is_inside_tree(), "Back returns to the scenario screen")
    _check("Dust walkers (308)" in range(selector.army_options[P1].item_count).map(func(i: int) -> String:
        return selector.army_options[P1].get_item_text(i)), "where the army is offered")
    selector.queue_free()
    _empty_store()
    await process_frame


func test_army_strip_keeps_squad_numbers() -> void:
    _check_eq(ArmyChip.fitted_title("Hunters 2", 200.0, 13), "Hunters 2", "a name that fits")
    for title in ["Compliance Troopers 4", "Nilen's Alter Frame"]:
        var short := ArmyChip.fitted_title(title, 62.0, 13)
        _check(UiTheme.HEADING_FONT.get_string_size(short, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x <= 62.0, "%s fits" % short)
        _check(short.contains("…") and short.begins_with(title.left(4)) and (title.right(1) != "4" or short.ends_with(" 4")), "cut, its number kept: %s" % short)


func test_army_screen_layout() -> void:
    _empty_store()
    var window_size := root.size
    for shape in [Vector2i(1600, 900), Vector2i(1280, 720)]:
        root.size = shape
        var screen := ArmyScreen.new()
        root.add_child(screen)
        await process_frame
        for faction in ArmyRules.FACTIONS:
            screen.open_ready_made(faction.ready_made[2])
            for i in screen.army.units.size():
                screen.choose(i)
                await process_frame
                _check(screen.options_rows.size.x <= ArmyScreen.OPTIONS_RECT.size.x and
                    screen.options_rows.get_parent().get_rect().size.y >= screen.options_rows.size.y, "%s: unit %d's options fit" % [faction.force_name, i])
            _check(screen.army_rows.get_parent().size.y >= screen.army_rows.size.y, "%s: its army fits" % faction.force_name)
        # The most that can go wrong at once.
        screen.army.units.append_array(screen.army.units.duplicate(true))
        screen.choose(0)
        await process_frame
        for box in screen.frame.get_children():
            if box is UiBox:
                _check_eq(box.overflow(), 0.0, "%s: nothing cut off in %s" % [shape, box.caption.text])
        screen.queue_free()
        await process_frame
    root.size = window_size


## The builder stands in the middle of a window of any shape, as the screen it
## opens from does, and stays there when the window changes.
func test_army_screen_is_centred() -> void:
    _empty_store()
    var window_size := root.size
    root.size = Vector2i(1600, 874)
    var selector := await _open_selector()
    selector.open_army_builder()
    await process_frame
    await process_frame
    var screen: ArmyScreen = root.get_children().filter(func(n: Node) -> bool: return n is ArmyScreen)[0]
    for shape in [Vector2i(1600, 874), Vector2i(1600, 1000), Vector2i(2100, 900), Vector2i(1600, 900)]:
        root.size = shape
        await process_frame
        await process_frame
        var visible_size := root.get_visible_rect().size
        _check(screen.size.is_equal_approx(visible_size), "%s: it fills the window: %s of %s" % [shape, screen.size, visible_size])
        _check(screen.frame.position.is_equal_approx((visible_size - UiTheme.DESIGN_SIZE) / 2.0),
            "%s: in the middle: %s" % [shape, screen.frame.position])
    screen.queue_free()
    await process_frame
    root.size = window_size


## Each player's box offers the armies that are legal at the match size, and
## lists the squads the match would deploy.
func test_selection_screen_offers_armies() -> void:
    var store := _empty_store()
    var mine := _army(&"tribes", [["lone_hero", 1, ["killer"]], ["tribal_levy", 16], ["tribal_levy", 12], ["hunters", 5]])
    mine.army_name = "Mine"
    store.save(mine)
    var selector := await _open_selector()
    var pick := func(option: OptionButton, index: int) -> void:
        option.select(index)
        option.item_selected.emit(index)
    var listed := func(player: int) -> Array:
        return selector.squad_lists[player].get_children().map(func(row: Node) -> Array:
            return ["Name", "Strength"].map(func(part: String) -> String: return row.find_child(part, true, false).text))
    _check_eq(selector.seats.match_size, 500, "Standard to begin with")
    _check_eq([selector.faction_of(P1).faction_id, selector.faction_of(P2).faction_id], [&"tribes", &"alchemists"], "two factions")
    _check_eq(selector.armies_for(P1).map(func(a: ArmyData) -> String: return a.army_name), ["Tribal host", "Hunting pack", "Mine"], "ready-made, then saved")
    pick.call(selector.army_options[P1], 2)
    _check_eq(listed.call(P1), [["Lone Hero", "1 model"], ["Tribal Levy 1", "16 models"], ["Tribal Levy 2", "12 models"], ["Hunters", "5 models"]], "its squads")
    _check_eq(selector.points_labels[P1].text, "408 of 500 points", "its cost")
    pick.call(selector.size_option, 0)
    _check(selector.army_options[P1].is_item_disabled(2), "too large for a Small match")
    _check_eq(selector.army_options[P1].get_item_tooltip(2), "58 points over the limit of 350.", "and why")
    _check_eq(selector.seats.get_army(P1).army_name, "Raiding party", "so the ready-made one takes its place")
    for size in 3:
        pick.call(selector.size_option, size)
        for index in 4:
            pick.call(selector.faction_options[P1], index)
            pick.call(selector.faction_options[P2], 3 - index)
            await process_frame
            for player in [P1, P2]:
                _check(ArmyRules.is_legal(selector.seats.get_army(player), selector.seats.match_size), "always a legal army")
                _check_eq(selector.player_boxes[player].overflow(), 0.0, "which fits its box")
    pick.call(selector.faction_options[P1], 0)
    pick.call(selector.faction_options[P2], 3)
    pick.call(selector.army_options[P1], 2)
    var names := [listed.call(P1).map(func(r: Array) -> String: return r[0]), listed.call(P2).map(func(r: Array) -> String: return r[0])]
    var main: Main = selector.start_match()
    await process_frame
    for i in 2:
        _check_eq([P1, P2].map(func(p: int) -> Array: return main.deployment.get_pending(p).map(func(s: SquadState) -> String: return s.data.display_name)),
            names, "the match deploys the armies listed")
        if i == 0:
            main = main.start_new_match()  # and Rematch keeps them
            await process_frame
    store.delete("Mine")
    selector = main.return_to_scenario_selection()
    await process_frame
    _check_eq([selector.seats.get_army(P1).army_name, selector.seats.get_army(P2).army_name, selector.seats.match_size],
        ["Gathering of the tribes", "Red dust rising", 750], "Choose scenario keeps them, except one deleted since")
    selector.queue_free()
    _empty_store()
    await process_frame


## The largest Levies crowd a deployment zone: the computer still finds room for
## every squad, which it did not when it placed them in any order.
func test_computer_deploys_the_most_crowded_armies() -> void:
    var levies := _army(&"tribes", [["council_of_elders", 3, ["ward"]], ["tribal_levy", 16], ["tribal_levy", 16], ["tribal_levy", 16], ["tribal_levy", 16], ["tribal_levy", 16]], 750)
    var hto := _army(&"hto", [["iso_frame", 1], ["compliance_troopers", 3], ["compliance_troopers", 3], ["compliance_troopers", 4],
        ["compliance_troopers", 5], ["suppression_team", 3], ["suppression_team", 3]], 750)
    for army in [levies, hto]:
        _check(ArmyRules.is_legal(army, 750), "a legal army: %s" % ArmyRules.problems(army, 750))
    for path in [FIXED_SCENARIO, OFFSET_FRONT]:
        for armies in [[levies, hto], [hto, levies], [levies, levies]]:
            var main: Main = load("res://scenes/core/Main.tscn").instantiate()
            main.scenario = load(path)
            main.seats.set_army(P1, armies[0])
            main.seats.set_army(P2, armies[1])
            root.add_child(main)
            main.computer.decisions.sampler.seed = 5
            var bot := ObjectiveBot.new()
            while main.deployment.is_deploying():
                var decision := main.computer.decisions.next_decision()
                if decision.options.is_empty():
                    _check(false, "no room left for %s" % [main.deployment.get_pending(decision.player)[0].squad_id])
                    break
                _check_eq(main.computer.decisions.apply(decision, decision.options[bot.choose(decision)]), "", "a legal placement")
            main.queue_free()
            await process_frame


## An order given after a preview or a check takes the plan already made, but
## never one made for another place or another state of the battlefield.
func test_a_move_plan_is_kept_only_while_it_holds() -> void:
    var main: Node = await _main_with_raiders_ahead()
    var line: SquadState = main.battle.get_squad(&"p1_line_squad")
    main.activation.activate(line)
    var to := line.board_position + Vector2(1.5, 0.0)
    var plan: SquadMover.Plan = main.movement.preview_move(line, to).plan
    _check(main.movement._plan_move(line, to) == plan, "the same move: the plan is kept")
    _check(main.movement._plan_move(line, to + Vector2(0.1, 0.0)) != plan, "another place")
    main.movement.preview_move(line, to)
    plan = main.movement._plan_move(line, to)
    main.battle.get_squad(&"p2_raider_squad").get_living_models()[1].position += Vector2(0.5, 0.0)
    _check(main.movement._plan_move(line, to) != plan, "another squad has moved")
    main.queue_free()
    await process_frame


# --- Unit options and abilities ---

const Ability := SquadModel.Ability


func _entry(faction: int, id: StringName) -> UnitEntry:
    return ArmyRules.FACTIONS[faction].units.filter(func(e: UnitEntry) -> bool: return e.id() == id)[0]


func test_new_hq_units_match_the_approved_table() -> void:
    _check_eq(_roster_line("lone_hero").slice(0, 2), [[7.0, 3, 4, 4, 5, 8], 1], "Lone Hero")
    _check_eq(_roster_line("council_of_elders").slice(0, 3), [[6.0, 4, 3, 2, 6, 7], 3, 1], "Council of Elders")
    _check_eq(_roster_line("command_squad").slice(0, 3), [[5.0, 3, 4, 2, 6, 7], 3, 1], "Command Squad")
    _check_eq(_roster_line("perfected_body")[0].slice(0, 5), [8.0, 3, 5, 5, 0], "Perfected Body")
    _check_eq(_arms("lone_hero"), ["Scrap gun", "Chain-axe"], "hero's arms")
    _check_eq(_arms("council_of_elders"), ["", "Club"], "elders' arms")
    _check_eq(_arms("command_squad"), ["Dart gun", "Pressure claws"], "command squad's arms")
    _check_eq(_arms("perfected_body"), ["", "Great claws"], "the body's arms")
    var hero: SquadData = load(FORCES + "lone_hero.tres")
    var body: SquadData = load(FORCES + "perfected_body.tres")
    _check_eq([hero.is_lone_hero, hero.is_fearless, body.is_lone_hero, body.is_fearless, body.adapts_to_wounds, body.vehicle],
        [true, false, false, true, true, null], "their traits")


func test_option_weapons_match_the_approved_table() -> void:
    for row in [["harpoon_gun", 18.0, 1, 5, 2, 1, false, false], ["acid_spitter", 12.0, 2, 3, 2, 1, false, false],
            ["acid_mortar", 24.0, 1, 4, 1, 1, true, false], ["hooked_talons", 0.0, 3, 5, 1, 1, false, false],
            ["heavy_claws", 0.0, 3, 5, 1, 1, false, false], ["great_claws", 0.0, 5, 6, 1, 1, false, false],
            ["firebombs", 12.0, 3, 4, 0, 1, false, false], ["long_rifle", 30.0, 1, 6, 2, 1, false, false],
            ["wrecking_charge", 6.0, 1, 6, 2, 1, false, false], ["chain_axe", 0.0, 3, 4, 1, 1, false, false],
            ["leaders_hammer", 0.0, 2, 6, 2, 2, false, true], ["great_hammer", 0.0, 4, 6, 2, 2, false, true],
            ["plasma_carbine", 18.0, 1, 5, 2, 1, false, false], ["breach_cannon", 24.0, 1, 7, 2, 1, true, false],
            ["heavy_carbine", 18.0, 2, 4, 1, 1, false, false], ["power_baton", 0.0, 3, 4, 1, 1, false, false],
            ["rail_rifle", 24.0, 1, 5, 2, 1, false, false], ["rider_carbine", 18.0, 1, 4, 1, 1, false, false],
            ["saber", 0.0, 3, 4, 1, 1, false, false], ["heavy_tools", 0.0, 2, 5, 1, 1, false, false],
            ["light_alter_cannon", 24.0, 2, 6, 2, 1, false, false]]:
        _check_eq(_arm_stats(row[0]), [row[1], row[2], row[3], row[4], row[5], false, row[6], row[7]], row[0])
    var mark: WeaponProfile = load(FORCES + "weapons/marking.tres")
    _check_eq([mark.is_mark, mark.range], [true, 18.0], "the elders' mark")


## Every option: its cost, and what the squad that takes it carries or gains.
func test_every_option_reaches_the_squad() -> void:
    var costs := {}
    for faction in 4:
        for entry in ArmyRules.FACTIONS[faction].units:
            for option in entry.options:
                var id_text := String(option.option_id)
                costs["%s %s" % [entry.id(), id_text]] = option.cost
                _check_eq(entry.cost(entry.base_models(), [id_text]), entry.base_cost + option.cost, "%s %s: its cost" % [entry.id(), id_text])
                var made := entry.squad_with(entry.base_models(), [id_text])
                var changed := range(made.models.size()).filter(func(i: int) -> bool:
                    var m: SquadModel = made.models[i]
                    return option.weapon and m.weapon == option.weapon or option.melee_weapon and m.melee_weapon == option.melee_weapon \
                        or option.ability != Ability.NONE and m.ability == option.ability)
                var last := made.models.size() - 1
                var expected := []
                match option.kind:
                    UnitOption.Kind.SPECIAL: expected = [last]
                    UnitOption.Kind.SWAP: expected = range(last + 1)
                    UnitOption.Kind.LEADER: expected = [] if option.weapon == null and option.melee_weapon == null else [0]
                    UnitOption.Kind.ROLE: expected = range(last + 1) if entry.roles_are_shared else [maxi(last + 1 - entry.roles, 0)]
                _check_eq(changed, expected, "%s %s: who has it" % [entry.id(), id_text])
                _check_eq([made.charge_bonus, made.adaptation_bonus, made.charge_strength, made.ignores_light_cover],
                    [option.charge_bonus, option.adaptation_bonus, option.charge_strength, option.ignores_light_cover], "and the squad's bonus")
                _check(made != entry.squad and entry.squad.charge_bonus + entry.squad.adaptation_bonus == 0, "the unit itself is unchanged")
    # What each costs, by its name; every other option costs 10.
    var other_costs := {"killer": 20, "ward": 15, "aura": 5, "strategist": 5, "mark": 5, "war_drum": 15, "deeper_adaptation": 15,
        "acid_mortars": 15, "acid_spitter": 15, "plasma_carbine": 5, "breach_cannons": 5, "momentum": 15, "rider_carbines": 15}
    for key: String in costs:
        _check_eq(costs[key], 0 if key.begins_with("elite_iso_frame") else other_costs.get(key.get_slice(" ", 1), 10), key)
    _check_eq(costs.size(), 41, "all counted")
    var hunters := _entry(0, &"hunters").squad_with(6, ["chain_axe", "long_rifle", "long_rifle"])
    _check_eq(hunters.models.map(func(m: SquadModel) -> String: return m.weapon.weapon_name).count("Long rifle"), 2, "two long rifles")
    _check_eq([hunters.models[0].weapon.weapon_name, hunters.models[0].melee_weapon.weapon_name], ["Hunting gun", "Chain-axe"], "none the leader's")
    var command := _entry(1, &"command_squad").squad_with(3, ["surgeon", "surgeon"])
    _check_eq(command.models.map(func(m: SquadModel) -> int: return m.ability), [Ability.NONE, Ability.SURGEON, Ability.SURGEON], "both attendants")


func test_option_limits() -> void:
    var problems := func(faction: StringName, unit: Array) -> Array:
        return Array(ArmyRules.problems(_army(faction, [unit]), 2000)).filter(func(p: String) -> bool: return not p.begins_with("Needs"))
    for fine in [["hunters", 6, ["long_rifle", "long_rifle", "war_drum"]], ["tribal_levy", 12, ["firebombs", "chain_axe"]], ["lone_hero", 1, ["aura"]]]:
        _check_eq(problems.call(&"tribes", fine), [], "legal: %s" % [fine])
    _check_eq(problems.call(&"alchemists", ["command_squad", 3, ["surgeon", "surgeon"]]), [], "a role twice")
    for wrong in [["hunters", 5, ["long_rifle", "long_rifle"]], ["tribal_levy", 16, ["firebombs", "firebombs"]],
            ["tribal_levy", 12, ["chain_axe", "war_drum"]], ["lone_hero", 1], ["lone_hero", 1, ["aura", "killer"]],
            ["council_of_elders", 3, ["ward", "mark"]], ["tribal_levy", 12, ["jet_pack"]]]:
        _check_eq(problems.call(&"tribes", wrong).size(), 1, "refused, in words: %s %s" % [wrong, problems.call(&"tribes", wrong)])
    _check_eq(problems.call(&"alchemists", ["command_squad", 3, ["warden"]]).size(), 1, "each attendant needs a role")
    _check_eq(problems.call(&"alchemists", ["acid_gardeners", 3, ["acid_mortars", "acid_mortars"]]).size(), 1, "one swap")


func test_options_are_saved() -> void:
    var store := _empty_store()
    var army := _army(&"alchemists", [["command_squad", 3, ["warden", "surgeon"]], ["pressure_born", 6]])
    store.save(army)
    var again := ArmyStore.new().armies[0]
    _check(again.matches(army), "as they were")
    _check_eq(again.units[0].options, ["surgeon", "warden"], "in one order")
    _check(not again.units[1].has("options"), "none, none saved")
    _check(ArmyRules.is_legal(again, 500), "and legal")
    _check_eq(ArmyRules.entries_for(again, P1)[0].create_squad_data().models.map(func(m: SquadModel) -> String: return m.model_name).slice(1),
        ["Surgeon", "Warden"], "the match fields them")
    _empty_store()


## A match between armies of `units1` and `units2` (see _army), deployed, with
## player 1 first each round. Tests then place the squads they need.
func _ability_match(faction1: StringName, units1: Array, faction2: StringName, units2: Array) -> Main:
    var main: Main = load("res://scenes/core/Main.tscn").instantiate()
    main.scenario = load(FIXED_SCENARIO)
    main.seats.set_army(P1, _army(faction1, units1))
    main.seats.set_army(P2, _army(faction2, units2))
    root.add_child(main)
    await process_frame
    main.turn_manager.dice = FirstPlayerDice.new(P1)
    main.computer.decisions.sampler.seed = 11
    var bot := ObjectiveBot.new()
    while main.deployment.is_deploying():
        var decision := main.computer.decisions.next_decision()
        _check_eq(main.computer.decisions.apply(decision, decision.options[bot.choose(decision)]), "", "a legal placement")
    return main


## Puts squads at open places in the north, clear of terrain.
func _place(main: Main, places: Dictionary) -> void:
    for id: StringName in places:
        main.battle.get_squad(id).place_formation(places[id])


func _go_to(main: Main, phase: Phase) -> void:
    for i in 8:
        if main.turn_manager.current_phase == phase:
            return
        if main.activation.active_squad:
            main.activation.end_activation()
        _complete_phase(main.activation, main.battle, main.turn_manager)
    _check(false, "phase %d is reached" % phase)


func test_surgeon_heals_once_a_round() -> void:
    var main: Main = await _ability_match(&"alchemists", [["command_squad", 3, ["surgeon", "warden"]], ["pressure_born", 6], ["chrysalids", 3]],
        &"tribes", [["tribal_levy", 12]])
    var command := main.battle.get_squad(&"p1_command_squad")
    var born := main.battle.get_squad(&"p1_pressure_born")
    var limbs := main.battle.get_squad(&"p1_chrysalids")
    _place(main, {&"p1_command_squad": Vector2(10, 3), &"p1_pressure_born": Vector2(15, 3), &"p1_chrysalids": Vector2(30, 3)})
    var menu := main.hud.ability_panel.surgeon_menu
    main.selection.select(command)
    main.hud.ability_panel.refresh()
    _check(main.abilities.uses_for(command).is_empty() and not menu.visible, "nobody is wounded")
    born.take_wound(2)
    limbs.take_wound(1)
    main.hud.ability_panel.refresh()
    var uses := main.abilities.uses_for(command)
    _check_eq(uses.map(func(u: AbilityController.Use) -> SquadState: return u.target), [born], "only the squad in reach")
    _check(menu.is_visible_in_tree(), "offered")
    _check_eq(menu.get_popup().get_item_text(0), "Pressure-Born (11 of 12 wounds)", "with its wounds")
    menu.get_popup().index_pressed.emit(0)
    _check_eq(born.get_model(2).wounds_remaining, 2, "healed")
    _check(main.activation.is_active_squad(command) and command.get_remaining_movement() > 0.0, "activated by it, and still free to move")
    _check(not menu.visible, "no second use")
    born.take_wound(2)
    _check(main.abilities.uses_for(command).is_empty() and not main.abilities.apply(uses[0]), "once a round")
    _complete_round(main)
    born.take_wound(3, false, 2)
    uses = main.abilities.uses_for(command)
    _check_eq(uses.size(), 1, "again the next round")
    _check(main.abilities.apply(uses[0]), "used")
    _check_eq([born.get_model(2).wounds_remaining, born.get_model_count()], [2, 5], "a lost model stays lost")
    command.take_wound(1, false, 2)
    born.take_wound(2)
    _complete_round(main)
    _check(main.abilities.uses_for(command).is_empty(), "no Surgeon, no healing")
    main.queue_free()
    await process_frame


func _complete_round(main: Main) -> void:
    var turn := main.turn_manager.turn_number
    for i in 12:
        if main.turn_manager.turn_number != turn:
            return
        if main.activation.active_squad:
            main.activation.end_activation()
        _complete_phase(main.activation, main.battle, main.turn_manager)
    _check(false, "the round ends")


func test_catalyst_adapts_a_squad_once_a_match() -> void:
    var main: Main = await _ability_match(&"alchemists", [["command_squad", 3, ["catalyst", "sprayer"]],
        ["pressure_born", 6, ["deeper_adaptation"]], ["chrysalids", 3], ["armored_walker", 1]], &"tribes", [["tribal_levy", 12]])
    var command := main.battle.get_squad(&"p1_command_squad")
    var born := main.battle.get_squad(&"p1_pressure_born")
    var limbs := main.battle.get_squad(&"p1_chrysalids")
    _place(main, {&"p1_command_squad": Vector2(12, 3), &"p1_pressure_born": Vector2(16, 3), &"p1_chrysalids": Vector2(8, 3), &"p1_armored_walker": Vector2(12, 7)})
    var uses := main.abilities.uses_for(command)
    var targets := uses.map(func(u: AbilityController.Use) -> SquadState: return u.target)
    _check(command in targets and born in targets and limbs in targets and targets.size() == 3, "its own squad too, no vehicle")
    _check(main.abilities.apply(uses[targets.find(born)]), "used")
    _check_eq([born.adapted, TerrainRules.majority_armor_save(born)], [true, 4], "6+ improves by 2 at once")
    _check(main.abilities.uses_for(command).is_empty(), "spent")
    _complete_round(main)
    _check(main.abilities.uses_for(command).is_empty(), "for the match")
    born.take_wound(0, false, 2)
    _check_eq(TerrainRules.majority_armor_save(born), 4, "losses then add nothing")
    main.queue_free()
    await process_frame


func test_abilities_wait_for_their_moment() -> void:
    var main: Main = await _ability_match(&"alchemists", [["command_squad", 3, ["surgeon", "catalyst"]], ["pressure_born", 6]],
        &"tribes", [["tribal_levy", 12]])
    var command := main.battle.get_squad(&"p1_command_squad")
    _place(main, {&"p1_command_squad": Vector2(12, 3), &"p1_pressure_born": Vector2(16, 3), &"p2_tribal_levy": Vector2(12, 14)})
    command.take_wound(0)
    var count := func() -> int: return main.abilities.uses_for(command).size()
    _check_eq(count.call(), 3, "itself healed, two squads to adapt")
    main.activation.activate(main.battle.get_squad(&"p1_pressure_born"))
    _check_eq(count.call(), 0, "not in another squad's activation")
    main.activation.end_activation()
    _check_eq(count.call(), 0, "nor the enemy's turn")
    main.activation.activate(main.battle.get_squad(&"p2_tribal_levy"))
    main.activation.end_activation()
    command.morale_status = SquadState.MoraleStatus.BROKEN
    _check_eq(count.call(), 0, "nor while Broken")
    command.morale_status = SquadState.MoraleStatus.STEADY
    main.activation.activate(command)
    main.activation.end_activation()
    _go_to(main, Phase.SHOOTING)
    _check_eq(count.call(), 3, "in the Shooting phase too")
    main.shooting.auto_pass = false
    _go_to(main, Phase.CHARGE)
    _check_eq(count.call(), 0, "not in the Charge phase")
    main.queue_free()
    await process_frame


## A squad with an ability to use is not passed for want of a target.
func test_ability_holds_off_the_automatic_pass() -> void:
    var main: Main = await _ability_match(&"alchemists", [["command_squad", 3, ["surgeon", "warden"]]], &"tribes", [["machine_breakers", 6]])
    var command := main.battle.get_squad(&"p1_command_squad")
    _place(main, {&"p1_command_squad": Vector2(6, 3), &"p2_machine_breakers": Vector2(42, 28)})
    command.take_wound(0)
    _go_to(main, Phase.SHOOTING)
    _check_eq([main.turn_manager.current_phase, main.activation.can_activate(command)], [Phase.SHOOTING, ActivationController.Result.OK], "it waits")
    main.abilities.apply(main.abilities.uses_for(command)[0])
    main.activation.end_activation()
    _check(main.turn_manager.current_phase != Phase.SHOOTING, "then the phase ends by itself")
    main.queue_free()
    await process_frame


func test_strategist_acts_twice() -> void:
    var main: Main = await _ability_match(&"tribes", [["lone_hero", 1, ["strategist"]], ["tribal_levy", 12], ["hunters", 5]],
        &"alchemists", [["pressure_born", 6], ["chrysalids", 3]])
    var hero := main.battle.get_squad(&"p1_lone_hero")
    var button := main.hud.ability_panel.strategist_button
    var tm := main.turn_manager
    _check(button.is_visible_in_tree() and not button.button_pressed, "offered to the player whose turn it is")
    _check(not main.abilities.can_ask_strategist(P2), "not to the other")
    main.hud.ability_panel._on_strategist_pressed()
    _check(button.button_pressed and tm.hold_for == P1, "asked for")
    main.hud.ability_panel._on_strategist_pressed()
    _check(not button.button_pressed and tm.hold_for == TurnManager.NO_PLAYER, "and taken back")
    main.abilities.ask_strategist(P1)
    main.activation.activate(main.battle.get_squad(&"p1_hunters"))
    main.activation.end_activation()
    _check_eq(tm.active_player, P1, "player 1 acts again")
    _check(not button.visible and not main.abilities.can_ask_strategist(P1), "used")
    main.activation.activate(main.battle.get_squad(&"p1_tribal_levy"))
    main.activation.end_activation()
    _check_eq(tm.active_player, P2, "then player 2")
    _go_to(main, Phase.SHOOTING)
    _check(not main.abilities.can_ask_strategist(P1), "once a round, not a phase")
    _complete_round(main)
    _check(main.abilities.can_ask_strategist(P1), "ready the next round")
    main.abilities.ask_strategist(P1)
    main.battle.remove_squad(hero.squad_id)
    _check_eq(tm.hold_for, TurnManager.NO_PLAYER, "lost with the hero")
    main.queue_free()
    await process_frame


func test_strategist_needs_two_squads_and_an_opponent() -> void:
    var main: Main = await _ability_match(&"tribes", [["lone_hero", 1, ["strategist"]], ["tribal_levy", 12]],
        &"alchemists", [["pressure_born", 6]])
    main.abilities.ask_strategist(P1)
    _check(main.abilities.is_strategist_asked(P1), "two squads each may act")
    _go_to(main, Phase.SHOOTING)
    _check_eq(main.turn_manager.hold_for, TurnManager.NO_PLAYER, "nothing is left over in the next phase")
    main.queue_free()
    main = await _ability_match(&"tribes", [["lone_hero", 1, ["strategist"]]], &"alchemists", [["pressure_born", 6]])
    _check(not main.abilities.can_ask_strategist(P1), "with one squad there is no second activation")
    main.queue_free()
    await process_frame


func test_mark_helps_every_attack() -> void:
    var main: Main = await _ability_match(&"tribes", [["council_of_elders", 3, ["mark"]], ["hunters", 5]],
        &"alchemists", [["pressure_born", 6], ["chrysalids", 3]])
    var elders := main.battle.get_squad(&"p1_council_of_elders")
    var hunters := main.battle.get_squad(&"p1_hunters")
    var born := main.battle.get_squad(&"p2_pressure_born")
    var limbs := main.battle.get_squad(&"p2_chrysalids")
    _place(main, {&"p1_council_of_elders": Vector2(8, 3), &"p1_hunters": Vector2(12, 3), &"p2_pressure_born": Vector2(22, 3), &"p2_chrysalids": Vector2(44, 3)})
    var turn := main.turn_manager.turn_number
    _go_to(main, Phase.SHOOTING)
    var refused := []
    main.shooting.shot_rejected.connect(func(_f, _t, why: ShootingRules.OrderResult) -> void: refused.append(why))
    main.activation.activate(elders)
    _check_eq(main.shooting.valid_targets(elders), [born] as Array[SquadState], "those within 18")
    main.shooting.order_shot(elders, limbs)
    _check_eq(refused, [ShootingRules.OrderResult.OUT_OF_MARK_RANGE], "too far")
    _check_eq(main.shooting.order_shot(elders, born), ShootingRules.OrderResult.OK, "marked")
    _check(born.is_marked and main.activation.active_squad == null, "which ends their activation")
    _check_eq(main.hud.army_strip.chip_of(born).status, "Marked", "the strip says so")
    _check_eq([CombatModifiers.hit_target(hunters, TerrainPiece.Cover.NONE, born), CombatModifiers.hit_target(hunters, TerrainPiece.Cover.NONE, limbs)],
        [3, 4], "1 less to hit it")
    _check_eq(AssaultRules.resolve_strike(hunters, born, [], DiceRoller.new(1)).hit_target, 3, "in close combat too")
    _check_eq(ShootingRules.validate_order(elders, born, Phase.SHOOTING, true, main.battle), ShootingRules.OrderResult.ALREADY_MARKED, "once is enough")
    _complete_round(main)
    _check(main.turn_manager.turn_number > turn and not born.is_marked, "gone the next round")
    main.queue_free()
    await process_frame


func test_mark_reaches_a_fight() -> void:
    var main: Main = await _ability_match(&"tribes", [["council_of_elders", 3, ["mark"]], ["hunters", 5]],
        &"alchemists", [["pressure_born", 6]])
    var elders := main.battle.get_squad(&"p1_council_of_elders")
    var born := main.battle.get_squad(&"p2_pressure_born")
    _place(main, {&"p1_council_of_elders": Vector2(8, 3), &"p2_pressure_born": Vector2(20, 3)})
    var hunters := main.battle.get_squad(&"p1_hunters")
    hunters.place_formation(born.get_leader().position + Vector2(-1.0, 0.0))
    _check(ChargeRules.in_enemy_contact(born, main.battle.get_squads()), "they fight")
    _check_eq(ShootingRules.validate_order(elders, born, Phase.SHOOTING, true, main.battle), ShootingRules.OrderResult.OK, "and can be marked")
    main.queue_free()
    await process_frame


func test_ward_prevents_one_hit_a_phase() -> void:
    var main: Main = await _ability_match(&"alchemists", [["pressure_born", 6]],
        &"tribes", [["council_of_elders", 3, ["ward"]], ["hunters", 5], ["tribal_levy", 12]])
    var elders := main.battle.get_squad(&"p2_council_of_elders")
    var hunters := main.battle.get_squad(&"p2_hunters")
    var levy := main.battle.get_squad(&"p2_tribal_levy")
    var born := main.battle.get_squad(&"p1_pressure_born")
    _place(main, {&"p2_council_of_elders": Vector2(20, 3), &"p2_hunters": Vector2(25, 3), &"p2_tribal_levy": Vector2(40, 3), &"p1_pressure_born": Vector2(8, 14)})
    var hit := func(target: SquadState, wounds: int) -> CombatResult:
        var strike := _strike(born, target, wounds)
        main.casualties.begin(strike)
        while main.casualties.is_pending():
            main.casualties.allocate_wound(target.get_living_models()[-1].model_id)
        return strike
    var strike: CombatResult = hit.call(hunters, 3)
    _check_eq([strike.warded_by, strike.get_wounds_to_place(), hunters.get_model_count()], [elders, 2, 3], "one of three prevented")
    _check(HUD.format_combat_result(strike).contains("Council of Elders ward off 1 unsaved hit"), "the report says so")
    strike = hit.call(elders, 1)
    _check_eq([strike.warded_by, elders.get_living_models().size()], [null, 3], "one a phase in all")
    _check(elders.get_living_models().any(func(m: ModelState) -> bool: return m.wounds_remaining == 1), "so this one counts")
    _go_to(main, Phase.SHOOTING)
    _check(not elders.ward_used, "back in the next phase")
    strike = hit.call(levy, 1)
    _check_eq([strike.warded_by, levy.get_model_count()], [null, 11], "out of reach")
    strike = hit.call(elders, 1)
    _check_eq(strike.warded_by, elders, "the elders guard themselves")
    main.queue_free()
    await process_frame


## A Ward stops a hit whole, whatever its Damage, and the first to be placed.
func test_ward_stops_a_hit_whole() -> void:
    var result := CombatResult.new()
    var row := CombatResult.ModelResult.new()
    row.damages = [2, 1] as Array[int]
    result.model_results.append(row)
    result.warded_by = _squad(&"p2_e", P2, Vector2(10, 10), 1)
    _check_eq(result.get_damages(), [1] as Array[int], "the hit of Damage 2 is gone")
    # Nothing is left to describe once the only hit is warded off.
    var strike := _strike(_squad(&"p1_a", P1, Vector2(10, 12), 1), _squad(&"p2_b", P2, Vector2(10, 11), 1), 1)
    strike.model_results[0].weapon = _damage_blade(2)
    strike.warded_by = result.warded_by
    var line := HUD.format_strikes([strike])
    _check(line.ends_with("1 unsaved, 1 warded off"), "no Damage is named: %s" % line)


func test_aura_rerolls_a_failed_charge() -> void:
    var main: Main = await _ability_match(&"tribes", [["lone_hero", 1, ["aura"]], ["hunters", 5, ["war_drum"]]],
        &"alchemists", [["pressure_born", 6]])
    var hero := main.battle.get_squad(&"p1_lone_hero")
    var hunters := main.battle.get_squad(&"p1_hunters")
    var born := main.battle.get_squad(&"p2_pressure_born")
    _go_to(main, Phase.SHOOTING)
    _place(main, {&"p1_lone_hero": Vector2(8, 5), &"p1_hunters": Vector2(12, 3), &"p2_pressure_born": Vector2(24, 3)})
    main.shooting.auto_pass = false
    _check_eq([AbilityRules.rerolls_charge(hunters, main.battle.get_squads()), AbilityRules.rerolls_charge(hero, main.battle.get_squads())],
        [true, false], "others, not the hero")
    _check_eq([ChargeRules.charge_distance(hunters, 1), ChargeRules.max_charge_distance(hunters)], [8.0, 13.0], "the war drum adds 1")
    _go_to(main, Phase.CHARGE)
    var preview := HUD.format_charge_preview(hunters, born, main.charge.preview(hunters, born), hero)
    _check(preview.contains("+ 1") and preview.contains("Aura of"), "the preview tells both: %s" % preview)
    main.charge.dice = ScriptedDice.new([1, 6])
    main.activation.activate(hunters)
    _check_eq(main.charge.declare_charge(hunters, born), ChargeRules.Result.OK, "declared")
    var outcome := main.charge.last_result
    _check_eq([outcome.short_roll, outcome.roll, outcome.aura, outcome.succeeded], [1, 6, hero, true], "rolled again")
    hero.place_formation(Vector2(40, 3))
    _check(not AbilityRules.rerolls_charge(hunters, main.battle.get_squads()), "out of reach")
    main.queue_free()
    await process_frame


func test_lone_hero_is_shielded() -> void:
    var hero := _unit("lone_hero", P1, Vector2(20, 10))
    var levy := _unit("tribal_levy", P1, Vector2(16, 14))
    var foe := _unit("pressure_born", P2, Vector2(20, 24))
    var squads := [hero, levy, foe]
    var edge := ChargeRules.closest_edge_distance(hero, levy)
    levy.place_formation(levy.board_position + (hero.board_position - levy.board_position).normalized() * (edge - 2.9))
    _check_eq(AbilityRules.shield_of(hero, foe, squads), levy, "within 3 of a squad that is nearer")
    _check_eq(AbilityRules.shield_of(levy, foe, squads), null, "only a hero is shielded")
    foe.place_formation(Vector2(24, 2))
    _check_eq(AbilityRules.shield_of(hero, foe, squads), null, "the hero is the closest")
    foe.place_formation(Vector2(20, 24))
    levy.place_formation(Vector2(13, 14))
    _check_eq(AbilityRules.shield_of(hero, foe, squads), null, "more than 3 away")
    var small := _formation(&"p1_s", P1, [Vector2(20, 12), Vector2(21.2, 12)])
    _check_eq(AbilityRules.shield_of(hero, foe, [hero, small, foe]), null, "two models are too few")
    var walker := _walker(&"p1_w", P1, Vector2(20, 13))
    _check_eq(AbilityRules.shield_of(hero, foe, [hero, walker, foe]), null, "nor does a vehicle shield")


func test_shielded_hero_is_refused_as_a_target() -> void:
    var main: Main = await _ability_match(&"tribes", [["lone_hero", 1, ["killer"]], ["tribal_levy", 12]], &"tribes", [["hunters", 5]])
    var hero := main.battle.get_squad(&"p1_lone_hero")
    var hunters := main.battle.get_squad(&"p2_hunters")
    _place(main, {&"p1_lone_hero": Vector2(12, 3), &"p1_tribal_levy": Vector2(16, 3), &"p2_hunters": Vector2(30, 3)})
    _go_to(main, Phase.SHOOTING)
    _check(_activate_squad({"activation": main.activation, "battle": main.battle}, hunters), "the Hunters shoot")
    _check_eq(main.shooting.valid_targets(hunters), [main.battle.get_squad(&"p1_tribal_levy")] as Array[SquadState], "the hero is not offered")
    _check_eq(main.shooting.order_shot(hunters, hero), ShootingRules.OrderResult.SHIELDED, "nor may it be shot")
    _check(main.hud.move_box.find_children("*", "Label", true, false).any(func(l: Label) -> bool:
        return l.text.contains("Lone Hero is shielded by Tribal Levy")), "and the screen says why")
    main.queue_free()
    await process_frame


func test_perfected_body() -> void:
    var body := _unit("perfected_body", P1, Vector2(20, 10))
    _check_eq([body.is_vehicle(), body.tests_morale(), TerrainRules.majority_armor_save(body)], [false, false, 0], "no vehicle, no morale, no save")
    body.take_wound(0)
    _check_eq([body.adapted, TerrainRules.majority_armor_save(body), body.get_model_count()], [true, 6, 1], "a wound is enough")
    body.restore_wound(0)
    _check_eq([body.get_leader().wounds_remaining, body.adapted], [5, true], "healed, still adapted")
    var main: Main = await _ability_match(&"alchemists", [["perfected_body", 1], ["pressure_born", 6]], &"tribes", [["tribal_levy", 12]])
    body = main.battle.get_squad(&"p1_perfected_body")
    body.take_wound(0, true, 4)
    _check(body not in main.morale.ordinary_test_order(), "it is never tested")
    main.selection.select(body)
    _check_eq(main.hud.squad_info_panel.leadership_value.text, "-", "and shows no Leadership")
    main.queue_free()
    await process_frame


func test_computer_uses_abilities() -> void:
    var bot := ObjectiveBot.new()
    var main: Main = await _ability_match(&"alchemists", [["command_squad", 3, ["surgeon", "catalyst"]], ["pressure_born", 6]],
        &"tribes", [["council_of_elders", 3, ["mark"]], ["hunters", 5], ["tribal_levy", 12]])
    var decisions := main.computer.decisions
    var command := main.battle.get_squad(&"p1_command_squad")
    _place(main, {&"p1_command_squad": Vector2(8, 3), &"p1_pressure_born": Vector2(13, 3), &"p2_council_of_elders": Vector2(26, 3),
        &"p2_hunters": Vector2(29, 3), &"p2_tribal_levy": Vector2(36, 3)})
    main.battle.get_squad(&"p1_pressure_born").take_wound(0)
    main.activation.activate(command)
    for i in 2:
        var decision := decisions.next_decision()
        var option: Dictionary = decision.options[bot.choose(decision)]
        _check_eq(option.type, "ability", "it uses what it has")
        _check_eq(decisions.apply(decision, option), "", "allowed")
    _check(decisions.next_decision().options.all(func(o: Dictionary) -> bool: return o.type != "ability"), "then both are spent")
    main.shooting.auto_pass = false
    _go_to(main, Phase.SHOOTING)
    main.activation.activate(command)
    main.activation.end_activation()
    var decision := decisions.next_decision()
    var option: Dictionary = decision.options[bot.choose(decision)]
    _check_eq([option.type, option.squad.squad_id], ["activate", &"p2_council_of_elders"], "the elders act first")
    decisions.apply(decision, option)
    decision = decisions.next_decision()
    option = decision.options[bot.choose(decision)]
    _check_eq([option.type, option.weapon.is_mark if option.type == "shoot" else false], ["shoot", true], "and mark")
    _check_eq(decisions.apply(decision, option), "", "allowed")
    _check(main.battle.get_squads().any(func(s: SquadState) -> bool: return s.is_marked), "an enemy")
    main.queue_free()
    await process_frame


func test_computer_keeps_helpers_near() -> void:
    var main: Main = await _ability_match(&"tribes", [["lone_hero", 1, ["aura"]], ["tribal_levy", 12]], &"alchemists", [["pressure_born", 6]])
    var hero := main.battle.get_squad(&"p1_lone_hero")
    var levy := main.battle.get_squad(&"p1_tribal_levy")
    _place(main, {&"p1_tribal_levy": Vector2(20, 5)})
    for bot: RefCounted in [ObjectiveBot.new(), AggressiveBot.new()]:
        _check(bot.position_score(main, hero, Vector2(22, 5)) > bot.position_score(main, hero, Vector2(32, 5)), "near the squad it helps")
        _check_eq(bot.helper_score(main, levy, Vector2(22, 5)), INF, "others go where they like")
    main.queue_free()
    await process_frame


func test_army_screen_offers_options() -> void:
    _empty_store()
    var screen := ArmyScreen.new()
    root.add_child(screen)
    await process_frame
    screen.open_new(ArmyRules.FACTIONS[0])
    for id in [&"hunters", &"lone_hero"]:
        screen.army.add_unit(_entry(0, id))
    screen.set_models(0, 6)
    screen.choose(0)
    await process_frame
    for i in 2:
        _press(screen.options_rows.find_child("Special", true, false).get_child(2))
        await process_frame
    _check_eq(screen.army.options_of(0), ["long_rifle", "long_rifle"], "two special weapons for six models")
    _check(screen.options_rows.find_child("Special", true, false).get_child(2).disabled, "no more")
    screen.set_models(0, 5)
    await process_frame
    _check_eq(screen.army.options_of(0), ["long_rifle"], "one fewer model, one fewer weapon")
    var list: OptionButton = screen.options_rows.find_child("Leader", true, false).get_node("List")
    _check_eq(list.item_count, 3, "nothing, a weapon or the squad's bonus")
    list.item_selected.emit(2)
    await process_frame
    _check_eq([screen.army.options_of(0), screen.points_label.text], [["long_rifle", "war_drum"], "225 of 500 points"], "chosen and paid for")
    screen.choose(1)
    await process_frame
    list = screen.options_rows.find_child("Role", true, false).get_node("List")
    _check_eq([list.item_count, list.selected], [3, 0], "a role is a must")
    list.item_selected.emit(1)
    await process_frame
    _check_eq(screen.army.options_of(1), ["aura"], "one in place of the other")
    screen.queue_free()
    await process_frame


# --- HTO and the True Sons in the army builder ---

const CommandLost := "Kill-Team Officer lost: its squads test in the next Morale phase"


func test_hto_and_true_sons_new_units_match_the_approved_table() -> void:
    _check_eq(_roster_line("kill_team_officer"), [[6.0, 3, 3, 2, 4, 7], 3, 1, 0.5], "Kill-Team Officer")
    _check_eq(_roster_line("frame_crew"), [[7.0, 4, 3, 1, 5, 6], 3, 1, 0.5], "Frame Crew")
    _check_eq(_arms("frame_crew"), ["", "Heavy tools"], "crew's arms")
    _check_eq(_roster_line("linked_cyborg"), [[7.0, 3, 4, 4, 4, 8], 1, 0, 0.5], "Linked Cyborg")
    _check_eq(_arms("linked_cyborg"), ["Link carbine", "Cyborg fist"], "cyborg's arms")
    _check(load(FORCES + "linked_cyborg.tres").is_lone_hero, "a lone hero")
    var team: SquadData = load(FORCES + "kill_team_officer.tres")
    _check_eq(team.models.map(func(m: SquadModel) -> Array: return [m.weapon.weapon_name, m.melee_weapon.weapon_name]),
        [["Heavy carbine", "Power baton"], ["Heavy carbine", "Shock baton"], ["Heavy carbine", "Shock baton"]], "kill team's arms")
    for spec in [["elite_iso_frame", "iso_frame", 7.0, 3, "Rotary cannon", "Frame fist"],
            ["elite_alter_frame", "alter_frame", 8.0, 4, "Light Alter cannon", "Alter blade"],
            ["blade_frame", "alter_frame", 8.0, 4, "Scatter gun", "Great blade"],
            ["long_range_frame", "alter_frame", 8.0, 4, "Rail cannon", "Stomp"]]:
        var data: SquadData = load(FORCES + spec[0] + ".tres")
        var hero: SquadData = load(FORCES + spec[1] + ".tres")
        var model := data.models[0]
        _check_eq([data.profile.movement, data.profile.quality, data.profile.toughness, data.profile.wounds, data.profile.armor_save,
            data.vehicle.rear_armor_save, model.base_radius], [spec[2], 4, 5, spec[3], 3, 4, 1.0], "%s's body" % spec[0])
        _check_eq([model.weapon.weapon_name, model.melee_weapon.weapon_name, model.alternate_weapons.size()], [spec[4], spec[5], 0], "one gun")
        _check_eq([data.vehicle.is_agile, data.vehicle.is_ruin_walker, data.vehicle.is_frame], [true, true, true], "a Frame")
        _check_eq([data.vehicle.has_breakaway, data.has_speed_burst, data.is_commander, data.rules], [false, false, false, null], "and no more than that")
        _check(hero.vehicle.is_frame, "as the hero's is")
    _check(not load(FORCES + "armored_walker.tres").vehicle.is_frame, "the Alchemists' walker is none")
    var plasma := _entry(2, &"elite_iso_frame").squad_with(1, ["plasma_gun"])
    _check_eq(plasma.models[0].weapon.weapon_name, "Plasma gun", "the gun is chosen in the builder")
    _check_eq(ArmyRules.problems(_army(&"hto", [["elite_iso_frame", 1]]), 500).has("Elite ISO Frame: needs 1 gun, not 0."), true, "and must be")


func test_officer_commands_on_foot() -> void:
    var team := _unit("kill_team_officer", P1, Vector2(10, 10))
    var troopers := _unit("compliance_troopers", P1, Vector2(17, 10))
    var frame := _unit("iso_frame", P1, Vector2(24, 10))
    var elite := _unit("elite_iso_frame", P1, Vector2(30, 10))
    var f := _morale_fixture([team, troopers, frame, elite], [6, 6])
    _check_eq(MoraleRules.command_modifier(troopers), 1, "two commanders in reach, one bonus")
    frame.place_formation(Vector2(40, 10))
    _check_eq(MoraleRules.command_modifier(troopers), 1, "the officer is enough")
    troopers.place_formation(Vector2(17.6, 10))
    _check_eq(MoraleRules.command_modifier(troopers), 0, "6 and no farther")
    elite.place_formation(Vector2(19, 13))
    _check_eq(MoraleRules.command_modifier(troopers), 0, "an Elite Frame commands nobody")
    team.place_formation(Vector2(38, 14))
    _check_eq([MoraleRules.command_modifier(team), MoraleRules.effective_leadership(team)], [1, 9], "one commander helps the other")
    _check(not team.is_last_commander(), "two are left")
    # The first loss alarms nobody, the last everyone.
    frame.take_wound(0, true, 4)
    f.battle.remove_squad(frame.squad_id)
    _check(f.morale.ordinary_test_order().is_empty(), "the officer still commands")
    var destroyed := ExplosionRules.Destruction.new()
    destroyed.vehicle = frame
    _check(team.is_last_commander(), "alone now")
    for i in 3:
        team.take_wound(i, true, 2)
    f.battle.remove_squad(team.squad_id)
    _check_eq(f.morale.ordinary_test_order(), [troopers] as Array[SquadState], "the last HQ has fallen")
    var report := _strike(_squad(&"p2_a", P2, Vector2(38, 15), 1), team, 1)
    _check(HUD.format_combat_result(report).contains(CommandLost), "and the report says so")
    _free_morale_fixture(f)


func test_frame_loss_is_quiet_beside_an_officer() -> void:
    var team := _unit("kill_team_officer", P1, Vector2(10, 10))
    var frame := _unit("iso_frame", P1, Vector2(24, 10))
    var f := _morale_fixture([team, frame], [])
    frame.take_wound(0, true, 4)
    var destroyed := ExplosionRules.Destruction.new()
    destroyed.vehicle = frame
    _check_eq(VehicleText.destruction_lines(destroyed).size(), 1, "no alarm while the officer lives")
    _free_morale_fixture(f)


func test_frame_crew_repairs() -> void:
    var main: Main = await _ability_match(&"true_sons", [["frame_crew", 3], ["alter_frame", 1], ["enclave_warband", 8]], &"hto", [["compliance_troopers", 3]])
    var crew := main.battle.get_squad(&"p1_frame_crew")
    var frame := main.battle.get_squad(&"p1_alter_frame")
    _place(main, {&"p1_frame_crew": Vector2(12, 3), &"p1_alter_frame": Vector2(16.4, 3), &"p2_compliance_troopers": Vector2(44, 28)})
    frame.take_wound(0)
    frame.damage_system(System.LEGS, Severity.MAJOR)
    frame.damage_system(System.WEAPONS, Severity.CATASTROPHIC)
    frame.damage_system(System.PLATING, Severity.MINOR)
    _check(main.abilities.uses_for(crew).is_empty(), "not in the Movement phase")
    _go_to(main, Phase.SHOOTING)
    var uses := main.abilities.uses_for(crew)
    _check_eq(uses.map(AbilityText.target_item), ["Nilen's Alter Frame: repair legs", "Nilen's Alter Frame (5 of 6 wounds)"], "major damage or a wound")
    main.selection.select(crew)
    main.hud.ability_panel.refresh()
    _check(main.hud.ability_panel.repair_menu.is_visible_in_tree(), "offered")
    frame.place_formation(Vector2(20, 3))
    _check(main.abilities.uses_for(crew).is_empty(), "beyond 3")
    frame.place_formation(Vector2(16.4, 3))
    var used := []
    main.abilities.ability_used.connect(func(use: AbilityController.Use) -> void: used.append(AbilityText.used(use)))
    _check(main.abilities.apply(uses[0]), "repaired")
    _check_eq([used, frame.systems.severity_of(System.LEGS), frame.repaired_this_turn], [["Nilen's Alter Frame: legs repaired"], Severity.NONE, false], "at no cost to the Frame")
    _check(main.activation.active_squad == null and main.activation.can_activate(crew) != ActivationController.Result.OK, "that was the crew's activation")
    _complete_round(main)
    _go_to(main, Phase.SHOOTING)
    uses = main.abilities.uses_for(crew)
    _check(uses.size() == 1 and main.abilities.apply(uses[0]), "the next round a wound")
    _check_eq(frame.get_leader().wounds_remaining, 6, "whole again")
    _complete_round(main)
    _go_to(main, Phase.SHOOTING)
    _check(main.abilities.uses_for(crew).is_empty(), "nothing more it can mend")
    main.queue_free()
    await process_frame


func test_crew_without_a_frame_is_pointed_out() -> void:
    var lone := _army(&"true_sons", [["frame_crew", 3], ["enclave_warband", 8]])
    _check_eq(ArmyRules.warnings(lone).size(), 1, "a crew alone is odd")
    for id in ["alter_frame", "elite_alter_frame"]:
        _check(ArmyRules.warnings(_army(&"true_sons", [["frame_crew", 3], [id, 1]])).is_empty(), "%s is one to repair" % id)


func test_a_unit_set_aside_is_kept_but_not_fielded() -> void:
    var sons := ArmyRules.faction_of(&"true_sons")
    _check_eq(sons.set_aside.map(func(entry: UnitEntry) -> StringName: return entry.id()), [&"frame_crew"], "the Frame Crew")
    _check(not sons.units.any(func(entry: UnitEntry) -> bool: return entry.id() == &"frame_crew"), "is not offered")
    var army := _army(&"true_sons", [["alter_frame", 1], ["frame_crew", 3], ["enclave_warband", 8]])
    _check_eq(ArmyRules.cost(army), 380, "a saved army still knows it")
    _check_eq(Array(ArmyRules.problems(army, 500)), ["Frame Crew is not available for now."], "but cannot be fielded")


func test_targeting_link_ignores_light_cover() -> void:
    var linked := _unit("compliance_troopers", P1, Vector2(10, 10))
    var target := _unit("tribal_levy", P2, Vector2(20, 10))
    for cover in [TerrainPiece.Cover.LIGHT, TerrainPiece.Cover.HEAVY]:
        var ground := _terrain([_piece(_rect_poly(12.0, 2.0, 30.0, 18.0), PackedVector2Array(), cover)])
        linked.data.ignores_light_cover = false
        _check_eq(TerrainRules.shot_cover(target, linked, ground), cover, "without the link")
        linked.data.ignores_light_cover = true
        _check_eq(TerrainRules.shot_cover(target, linked, ground), TerrainPiece.Cover.NONE if cover == TerrainPiece.Cover.LIGHT else cover, "light only")
        _check_eq(TerrainRules.squad_cover(target, ground), cover, "the ground is what it was")


func test_momentum_needs_a_charge() -> void:
    var charger := _unit("enclave_warband", P1, Vector2(10, 10))
    charger.data.charge_strength = 1
    var target := _unit("pressure_born", P2, Vector2(11, 10))
    var wound_on := func() -> int:
        var strike := _strike(charger, target, 1)
        strike.model_results[0].weapon = load(FORCES + "weapons/knife.tres")
        DamageRules.resolve_wounds_and_saves(strike, ScriptedDice.new([1]))
        return strike.model_results[0].wound_target
    _check_eq(wound_on.call(), 5, "Strength 3 against 4")
    charger.charged_this_turn = true
    _check_eq(wound_on.call(), 4, "Strength 4 in a round when it charged")
    _check_eq(CombatModifiers.strength(charger, load(FORCES + "weapons/rail_rifle.tres"), false), 5, "never for shooting")


func test_a_charge_gives_momentum_for_the_round() -> void:
    var main: Main = await _ability_match(&"true_sons", [["enclave_warband", 8, ["momentum"]]], &"alchemists", [["pressure_born", 6]])
    var band := main.battle.get_squad(&"p1_enclave_warband")
    var born := main.battle.get_squad(&"p2_pressure_born")
    _place(main, {&"p1_enclave_warband": Vector2(10, 5), &"p2_pressure_born": Vector2(20, 5)})
    main.shooting.auto_pass = false
    _go_to(main, Phase.SHOOTING)
    _go_to(main, Phase.CHARGE)
    main.charge.dice = ScriptedDice.new([6])
    main.activation.activate(band)
    main.charge.declare_charge(band, born)
    _check(main.charge.last_result.succeeded and band.charged_this_turn and not born.charged_this_turn, "the charger has it")
    main.shooting._on_turn_started(9)
    _check(not band.charged_this_turn, "until the next round")
    main.queue_free()
    await process_frame


func test_computer_repairs_a_frame() -> void:
    var bot := ObjectiveBot.new()
    var main: Main = await _ability_match(&"true_sons", [["frame_crew", 3], ["elite_alter_frame", 1], ["enclave_warband", 8]], &"hto", [["compliance_troopers", 3]])
    var crew := main.battle.get_squad(&"p1_frame_crew")
    var frame := main.battle.get_squad(&"p1_elite_alter_frame")
    _place(main, {&"p1_frame_crew": Vector2(12, 3), &"p1_elite_alter_frame": Vector2(16, 3), &"p2_compliance_troopers": Vector2(44, 28)})
    _check(bot.position_score(main, crew, Vector2(17, 5)) > bot.position_score(main, crew, Vector2(30, 5)), "it keeps by its Frame")
    frame.take_wound(0)
    _go_to(main, Phase.SHOOTING)
    main.activation.activate(crew)
    var decision := main.computer.decisions.next_decision()
    var option: Dictionary = decision.options[bot.choose(decision)]
    _check_eq(option.type, "ability", "and repairs it")
    _check_eq(main.computer.decisions.apply(decision, option), "", "allowed")
    _check_eq(frame.get_leader().wounds_remaining, 4, "whole")
    main.queue_free()
    await process_frame


func test_cyborg_links_to_one_frame_a_round() -> void:
    var main: Main = await _ability_match(&"true_sons", [["linked_cyborg", 1], ["elite_alter_frame", 1], ["blade_frame", 1], ["enclave_warband", 8]], &"hto", [["compliance_troopers", 3]])
    var cyborg := main.battle.get_squad(&"p1_linked_cyborg")
    var frame := main.battle.get_squad(&"p1_elite_alter_frame")
    var blade := main.battle.get_squad(&"p1_blade_frame")
    _place(main, {&"p1_linked_cyborg": Vector2(12, 3), &"p1_elite_alter_frame": Vector2(19.6, 3), &"p1_blade_frame": Vector2(5, 3),
        &"p2_compliance_troopers": Vector2(44, 28)})
    _check_eq(main.abilities.uses_for(cyborg).map(AbilityText.target_item), ["Blade Frame"], "a Frame within 6, in the Movement phase too")
    frame.place_formation(Vector2(18, 3))
    var uses := main.abilities.uses_for(cyborg)
    _check_eq(uses.size(), 2, "either of two")
    main.selection.select(cyborg)
    main.hud.ability_panel.refresh()
    _check(main.hud.ability_panel.link_menu.is_visible_in_tree(), "offered")
    var use: AbilityController.Use = uses.filter(func(u: AbilityController.Use) -> bool: return u.target == frame)[0]
    _check(main.abilities.apply(use), "linked")
    _check_eq([frame.is_linked, blade.is_linked, main.activation.active_squad == cyborg], [true, false, true], "one Frame, and the cyborg may still act")
    _check(main.abilities.uses_for(cyborg).is_empty(), "once a round")
    _complete_round(main)
    _check(not frame.is_linked, "it ends with the round")
    main.queue_free()
    await process_frame


func test_a_linked_frame_rerolls_ones_to_hit() -> void:
    var frame := _unit("blade_frame", P1, Vector2(10, 10))
    var target := _unit("compliance_troopers", P2, Vector2(12, 10))
    var eligible: Array = frame.get_living_models()
    var plain := AssaultRules.resolve_strike(frame, target, eligible, ScriptedDice.new([1, 1, 3, 4, 6]))
    _check_eq([plain.model_results[0].rolls, plain.model_results[0].hits, plain.get_rerolled()], [[1, 1, 3, 4, 6] as Array[int], 2, 0], "no link, no reroll")
    frame.is_linked = true
    var linked := AssaultRules.resolve_strike(frame, target, eligible, ScriptedDice.new([1, 1, 3, 4, 6, 5, 1]))
    _check_eq([linked.model_results[0].rolls, linked.model_results[0].hits, linked.get_rerolled()], [[5, 1, 3, 4, 6] as Array[int], 3, 2], "each 1 once, and a second 1 stands")
    _check(HUD.target_line(linked).ends_with("hits on 4+, 2 rolls of 1 rerolled"), HUD.target_line(linked))
    var shot := CombatResult.ModelResult.new()
    shot.weapon = load(FORCES + "weapons/rail_cannon.tres")
    ShootingRules.roll_hits(shot, 4, true, ScriptedDice.new([2, 1, 4]))
    _check_eq([shot.rolls, shot.hits, shot.rerolled], [[2, 4] as Array[int], 1, 1], "and in shooting")


func test_computer_links_the_frame_in_the_fight() -> void:
    var main: Main = await _ability_match(&"true_sons", [["linked_cyborg", 1], ["elite_alter_frame", 1], ["blade_frame", 1], ["enclave_warband", 8]], &"hto", [["compliance_troopers", 3]])
    _place(main, {&"p1_linked_cyborg": Vector2(12, 3), &"p1_elite_alter_frame": Vector2(5, 3), &"p1_blade_frame": Vector2(18, 3),
        &"p2_compliance_troopers": Vector2(26, 3)})
    main.activation.activate(main.battle.get_squad(&"p1_linked_cyborg"))
    var decision := main.computer.decisions.next_decision()
    var option: Dictionary = decision.options[main.computer.decisions.choose_confirmed(decision, ObjectiveBot.new())]
    _check_eq(option.type, "ability", "it links at once")
    _check_eq(option.use.target.squad_id, &"p1_blade_frame", "to the Frame that will do most")
    main.queue_free()
    await process_frame


# --- The computer's army ---

func test_computer_gets_a_random_ready_made_army() -> void:
    var store := _empty_store()
    var mine := _army(&"alchemists", [["perfected_body", 1], ["pressure_born", 6]])
    mine.army_name = "Mine"
    store.save(mine)
    var selector := await _open_selector()
    var pick := func(option: OptionButton, index: int) -> void:
        option.select(index)
        option.item_selected.emit(index)
    var army := func() -> ArmyData: return selector.seats.get_army(P2)
    _check(not selector.army_options[P2].get_item_text(0).begins_with("Random"), "a person has no random pick")
    var persons: ArmyData = selector.seats.get_army(P1)
    pick.call(selector.seat_options[P2], SeatSettings.Seat.OBJECTIVE)
    _check(selector.seats.has_random_army(P2) and not selector.seats.has_random_army(P1), "the computer has one")
    for size in 3:
        pick.call(selector.size_option, size)
        for faction in 4:
            pick.call(selector.faction_options[P2], faction)
            var got := {}
            for i in 40:
                pick.call(selector.army_options[P2], 0)
                got[army.call()] = true
                _check(ArmyRules.is_legal(army.call(), selector.seats.match_size), "always legal")
            var ready: Array = ArmyRules.FACTIONS[faction].ready_made.filter(func(a: ArmyData) -> bool: return a.size == selector.seats.match_size)
            _check(ready.size() > 1 and got.size() == ready.size() and ready.all(func(a: ArmyData) -> bool: return a in got),
                "each ready-made army of the size, and no saved one")
            _check_eq(selector.army_options[P2].text, "Random: %s (%d)" % [army.call().army_name, ArmyRules.cost(army.call())], "the screen names it")
    pick.call(selector.size_option, 1)
    _check(selector.seats.get_army(P1) == persons, "the person's army is left alone")
    # A person may choose for the computer.
    pick.call(selector.faction_options[P2], 1)
    var last: int = selector.army_options[P2].item_count - 1
    pick.call(selector.army_options[P2], last)
    _check_eq([army.call().army_name, selector.seats.has_random_army(P2)], ["Mine", false], "a saved one, say")
    pick.call(selector.seat_options[P2], SeatSettings.Seat.AGGRESSIVE)
    _check_eq([army.call().army_name, selector.army_options[P2].selected], ["Mine", last], "which it keeps")
    pick.call(selector.army_options[P2], 0)
    var given: ArmyData = army.call()
    var main: Main = selector.start_match()
    await process_frame
    _check(main.seats.get_army(P2) == given, "the match fields the army shown")
    main.queue_free()
    await process_frame
    store.delete("Mine")
