extends SceneTree
## Plays a batch of matches between scripted players and writes a data file and
## a summary. See README.md in this folder.
##
##   godot --headless --path . -s res://tools/playtest_bot/run_bot.gd -- --matches=20
##
## Exits with 0 if every match finished, 1 if any did not, 2 on a bad option.

const BotMatch := preload("BotMatch.gd")
const BotReport := preload("BotReport.gd")
const COMMAND := "godot --headless --path . -s res://tools/playtest_bot/run_bot.gd --"
const SCENARIOS := {
    "fixed": "res://data/scenarios/fixed_scenario.tres",
    "offset": "res://data/scenarios/offset_front.tres",
    "long": "res://data/scenarios/long_front.tres",
    "corners": "res://data/scenarios/opposite_corners.tres",
    "signal": "res://data/scenarios/dead_signal.tres",
}
## Choices that stand for several scenarios.
const GROUPS := {"both": ["fixed", "offset"], "all": ["fixed", "offset", "long", "corners", "signal"]}

var _options := {"scenario": "both", "p1": "objective", "p2": "objective", "matches": "10", "seed": "1", "out": "",
    "summarize": "", "trace": "", "tactics": "", "walkers": "", "vehicles": "",
    "force1": "standard", "force2": "standard", "size": ""}


func _initialize() -> void:
    _main.call_deferred()


func _main() -> void:
    var problem := _read_options()
    if problem:
        printerr(problem)
        printerr("Options: --scenario=fixed|offset|long|corners|signal|both|all --p1=PLAYER --p2=PLAYER --matches=N --seed=N --out=FOLDER --trace --tactics --walkers --vehicles=VEHICLE,VEHICLE --force1=FORCE --force2=FORCE --size=small|standard|large")
        printerr("         --summarize=FOLDER,FOLDER --out=FOLDER")
        printerr("Players: %s" % ", ".join(PackedStringArray(BotMatch.PLAYERS.keys())))
        printerr("Vehicles: %s" % ", ".join(PackedStringArray(BotMatch.TEST_VEHICLES.keys())))
        printerr("Forces: %s" % ", ".join(PackedStringArray(SeatSettings.Force.keys())).to_lower())
        quit(2)
        return
    var records := []
    if _options.summarize:
        for folder in _options.summarize.split(","):
            var path := _absolute(folder).path_join("matches.jsonl")
            if not FileAccess.file_exists(path):
                printerr("There is no %s" % path)
                quit(2)
                return
            for line in FileAccess.get_file_as_string(path).split("\n", false):
                records.append(JSON.parse_string(line))
    else:
        records = await _play_batch()
    if records.is_empty():
        quit(2)
        return
    var summary_path := _out_folder().path_join("summary.md")
    DirAccess.make_dir_recursive_absolute(_out_folder())
    var summary := FileAccess.open(summary_path, FileAccess.WRITE)
    if summary == null:
        printerr("Cannot write %s" % summary_path)
        quit(2)
        return
    summary.store_string(BotReport.summarize(records, COMMAND))
    summary.close()
    var failed := records.filter(func(r: Dictionary) -> bool: return r.status != "finished").size()
    print("%d matches, %d stuck or failed. Summary: %s" % [records.size(), failed, summary_path])
    quit(1 if failed > 0 else 0)


func _play_batch() -> Array:
    DirAccess.make_dir_recursive_absolute(_out_folder())
    var data_path := _out_folder().path_join("matches.jsonl")
    var data := FileAccess.open(data_path, FileAccess.WRITE)
    if data == null:
        printerr("Cannot write %s" % data_path)
        return []
    var records := []
    var commit := _commit()
    var scenarios: Array = GROUPS.get(_options.scenario, [_options.scenario])
    for scenario in scenarios:
        for i in int(_options.matches):
            var match_seed := int(_options.seed) + i
            # Said first, so that a match that never returns names itself.
            print("%s, seed %d ..." % [scenario, match_seed])
            var bot_match := BotMatch.new()
            bot_match.test_vehicles = _options.vehicles.split(",", false)
            bot_match.tactics = _options.tactics != ""
            var record: Dictionary = await bot_match.play(self, load(SCENARIOS[scenario]), scenario, _options.p1,
                _options.p2, match_seed, _options.walkers != "",
                [SeatSettings.Force[_options.force1.to_upper()], SeatSettings.Force[_options.force2.to_upper()]],
                _options.size.capitalize())
            record["commit"] = commit
            record["godot"] = Engine.get_version_info().string
            if _options.trace:
                print("\n".join(bot_match.trace))
            print("    %s" % (record.problem if record.problem else "%d-%d" % record.score))
            records.append(record)
            data.store_line(JSON.stringify(record))
            data.flush()
    return records


## Fills _options from the command line. Returns what is wrong, or "".
func _read_options() -> String:
    for argument in OS.get_cmdline_user_args():
        var parts := argument.trim_prefix("--").split("=", true, 1)
        if not argument.begins_with("--") or not _options.has(parts[0]):
            return "Unknown option %s" % argument
        if parts[0] in ["trace", "walkers", "tactics"]:
            _options[parts[0]] = "yes"
        elif parts.size() < 2 or parts[1].is_empty():
            return "%s needs a value" % argument
        else:
            _options[parts[0]] = parts[1]
    if not GROUPS.has(_options.scenario) and not SCENARIOS.has(_options.scenario):
        return "Unknown scenario %s" % _options.scenario
    for seat in ["p1", "p2"]:
        if not BotMatch.PLAYERS.has(_options[seat]):
            return "Unknown player %s" % _options[seat]
    for force in ["force1", "force2"]:
        if not SeatSettings.Force.has(_options[force].to_upper()):
            return "Unknown force %s" % _options[force]
        if _options.size and _options[force] == "standard":
            return "--size needs two factions, as --force1 and --force2"
        if _options.vehicles and _options[force] != "standard":
            return "--vehicles are for the standard force only"
    for vehicle in _options.vehicles.split(",", false):
        if not BotMatch.TEST_VEHICLES.has(vehicle):
            return "Unknown vehicle %s" % vehicle
    if _options.size and not ArmyRules.SIZES.has(_options.size.capitalize()):
        return "Unknown size %s" % _options.size
    if not _options.matches.is_valid_int() or int(_options.matches) < 1:
        return "--matches must be a whole number above 0"
    if not _options.seed.is_valid_int() or int(_options.seed) < 0:
        return "--seed must be a whole number, 0 or more"
    if _options.summarize and _options.out.is_empty():
        return "--summarize needs --out, the folder for the combined summary"
    return ""


## --out, or a folder in build/ (which git ignores) named after the batch.
func _out_folder() -> String:
    if _options.out:
        return _absolute(_options.out)
    var forces := ""
    if _options.force1 != "standard" or _options.force2 != "standard":
        forces = "-%s-vs-%s" % [_options.force1, _options.force2]
    if _options.size:
        forces += "-" + _options.size
    return _absolute("build/playtest_bot/%s-%s-vs-%s-seed%s-x%s%s%s" % [_options.scenario, _options.p1, _options.p2,
        _options.seed, _options.matches, "-walkers" if _options.walkers else "",
        "-" + _options.vehicles.replace(",", "-") + forces if _options.vehicles else forces])


## Relative paths start at the project folder.
static func _absolute(path: String) -> String:
    return path if path.is_absolute_path() else ProjectSettings.globalize_path("res://").path_join(path)


## The commit being played, marked if files have changed since.
static func _commit() -> String:
    var folder := ProjectSettings.globalize_path("res://")
    var output := []
    if OS.execute("git", ["-C", folder, "rev-parse", "--short", "HEAD"], output) != 0:
        return "unknown"
    var commit: String = output[0].strip_edges()
    output.clear()
    if OS.execute("git", ["-C", folder, "status", "--porcelain"], output) == 0 and output[0].strip_edges():
        commit += " with local changes"
    return commit
