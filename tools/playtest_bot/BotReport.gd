extends RefCounted
## Turns match records (BotMatch) into a readable Markdown summary, one section
## per scenario and pair of players.

const Z_95 := 1.96


## The 95% (Wilson) interval of `count` in `total`, as fractions [low, high].
## Unlike the simple "plus or minus" it stays sensible near 0% and 100%.
static func interval(count: int, total: int) -> Array[float]:
    if total == 0:
        return [0.0, 1.0]
    var p := float(count) / total
    var z2 := Z_95 * Z_95
    var centre := (p + z2 / (2.0 * total)) / (1.0 + z2 / total)
    var half := Z_95 * sqrt(p * (1.0 - p) / total + z2 / (4.0 * total * total)) / (1.0 + z2 / total)
    return [maxf(centre - half, 0.0), minf(centre + half, 1.0)]


## `records` as Markdown. `command` starts the bot, for replaying a failure.
static func summarize(records: Array, command: String) -> String:
    var builds := {}
    var groups := {}
    for record in records:
        builds["commit %s, Godot %s" % [record.commit, record.godot]] = true
        var key := "%s: %s (Player 1) against %s (Player 2)" % [record.scenario, record.p1, record.p2]
        if record.has("forces"):
            key += ", %s against %s" % [record.forces[0], record.forces[1]]
        if record.has("size"):
            key += ", %s armies" % record.size
        if not groups.has(key):
            groups[key] = []
        groups[key].append(record)
    var lines := PackedStringArray(["# Playtest bot summary", "",
        "**Bot evidence, not playtest evidence.** Scripted players show faults and rough numbers. They cannot show",
        "whether the game is fun, clear or balanced for people. Treat a balance pattern as worth raising only if it",
        "appears with both the objective and the aggressive players.", "",
        "- Matches: %d" % records.size(),
        "- Build: %s" % "; ".join(PackedStringArray(builds.keys())),
        "- Win rates give the likely range (95%) in brackets.", ""])
    lines.append_array(_failures(records, command))
    for key in groups:
        lines.append_array(_group(key, groups[key]))
    return "\n".join(lines) + "\n"


static func _failures(records: Array, command: String) -> PackedStringArray:
    var bad := records.filter(func(r: Dictionary) -> bool: return r.status != "finished")
    if bad.is_empty():
        return ["## Failures", "", "None. Every match finished with no stuck turn, broken rule or logged error.", ""]
    var lines := PackedStringArray(["## Failures", ""])
    for record in bad:
        lines.append("- **%s**, %s, seed %d: %s" % [String(record.status).capitalize(), record.scenario, int(record.seed),
            record.problem])
        lines.append("  - Replay: `%s --scenario=%s --p1=%s --p2=%s --matches=1 --seed=%d --trace`" % [command,
            record.scenario, record.p1, record.p2, int(record.seed)])
        if record.has("armored_walkers"):
            lines[-1] = lines[-1].trim_suffix("`") + " --walkers`"
        if record.has("vehicles"):
            lines[-1] = lines[-1].trim_suffix("`") + " --vehicles=%s`" % ",".join(record.vehicles)
        if record.has("forces"):
            lines[-1] = lines[-1].trim_suffix("`") + " --force1=%s --force2=%s`" % [record.forces[0], record.forces[1]]
        if record.has("size"):
            lines[-1] = lines[-1].trim_suffix("`") + " --size=%s`" % record.size
    lines.append("")
    return lines


static func _group(title: String, records: Array) -> PackedStringArray:
    var done := records.filter(func(r: Dictionary) -> bool: return r.status == "finished")
    var stuck := records.filter(func(r: Dictionary) -> bool: return r.status == "stuck").size()
    var lines := PackedStringArray(["## %s" % title, "",
        "%d matches: %d finished, %d stuck, %d failed. The figures below use the finished ones." % [records.size(),
            done.size(), stuck, records.size() - done.size() - stuck], ""])
    if done.is_empty():
        return lines
    var n := done.size()
    lines.append_array(["| Result | Matches | Share |", "|---|---|---|"])
    for outcome in [[1, "Player 1 wins"], [2, "Player 2 wins"], [0, "Draw"]]:
        var count := done.filter(func(r: Dictionary) -> bool: return int(r.winner) == outcome[0]).size()
        lines.append("| %s | %d | %s |" % [outcome[1], count, _rate(count, n)])
    lines.append_array(["", "Average final score: Player 1 %.1f, Player 2 %.1f." % [
        _mean(done, func(r: Dictionary) -> float: return r.score[0]),
        _mean(done, func(r: Dictionary) -> float: return r.score[1])], ""])
    var firsts := [0, 0, 0]
    for record in done:
        for player in record.get("acted_first", []):
            firsts[int(player)] += 1
    if firsts[1] + firsts[2] > 0:
        lines.append_array(["Won the roll to act first: Player 1 in %d of %d rounds, %s." % [firsts[1], firsts[1] + firsts[2],
            _rate(firsts[1], firsts[1] + firsts[2])], ""])
    lines.append_array(_rounds(done))
    lines.append_array(_squads(done))
    lines.append_array(_actions(done))
    return lines


static func _rounds(done: Array) -> PackedStringArray:
    var lines := PackedStringArray(["| Round | Player 1 points | Player 2 points |", "|---|---|---|"])
    for i in done[0].rounds.size():
        lines.append("| %d | %.2f | %.2f |" % [i + 1, _mean(done, func(r: Dictionary) -> float: return r.rounds[i].points[0]),
            _mean(done, func(r: Dictionary) -> float: return r.rounds[i].points[1])])
    lines.append_array(["", "| Objective, at round end | Player 1 holds | Player 2 holds | Nobody holds |", "|---|---|---|---|"])
    var objectives := {}  # the scenarios do not all have the same ones
    for record in done:
        objectives.merge(record.rounds[0].control)
    for objective in objectives:
        var held := [0, 0, 0]
        for record in done:
            for entry in record.rounds:
                if entry.control.has(objective):
                    held[int(entry.control[objective])] += 1
        var total: int = held[0] + held[1] + held[2]
        lines.append("| %s | %s | %s | %s |" % [objective, _percent(held[1], total), _percent(held[2], total),
            _percent(held[0], total)])
    lines.append("")
    return lines


static func _squads(done: Array) -> PackedStringArray:
    var lines := PackedStringArray([
        "| Squad | Models left (average) | Lost (destroyed or fled) | Rounds ended Shaken | Rounds ended Broken |",
        "|---|---|---|---|---|"])
    var ids: Array = done[0].models_left.keys()
    ids.sort()
    for id in ids:
        var lost := done.filter(func(r: Dictionary) -> bool: return r.lost_in_round.has(id)).size()
        var ended := func(condition: String) -> float:
            return _mean(done, func(r: Dictionary) -> float:
                return r.rounds.filter(func(e: Dictionary) -> bool: return e.conditions.get(id, "") == condition).size())
        lines.append("| %s | %.1f | %s | %.2f | %.2f |" % [id, _mean(done, func(r: Dictionary) -> float: return r.models_left[id]),
            _percent(lost, done.size()), ended.call("shaken"), ended.call("broken")])
    lines.append("")
    return lines


static func _actions(done: Array) -> PackedStringArray:
    var lines := PackedStringArray(["| Action, both players | Per match |", "|---|---|"])
    for action in [["moves", "Move orders"], ["moves_short", "Moves that stopped short"], ["regroups", "Regroups"],
            ["shooting_passes", "Shooting activations passed by choice"],
            ["auto_passes", "Shooting activations passed for lack of a target"], ["charges", "Charges attempted"],
            ["charges_successful", "Charges successful"]]:
        lines.append("| %s | %.2f |" % [action[1], _mean(done, func(r: Dictionary) -> float: return r.stats[action[0]])])
    var weapons := {}
    for record in done:
        for weapon in record.stats.shots:
            weapons[weapon] = true
    var names := weapons.keys()
    names.sort()
    for weapon in names:
        lines.append("| Shots: %s | %.2f |" % [weapon, _mean(done, func(r: Dictionary) -> float: return r.stats.shots.get(weapon, 0))])
    var abilities := {}
    for record in done:
        abilities.merge(record.stats.get("abilities", {}))
    var used := abilities.keys()
    used.sort()
    for ability in used:
        lines.append("| Ability used: %s | %.2f |" % [ability,
            _mean(done, func(r: Dictionary) -> float: return r.stats.get("abilities", {}).get(ability, 0))])
    var choices := {}
    for record in done:
        for kind in record.choices:
            choices[kind] = choices.get(kind, 0) + int(record.choices[kind])
    lines.append_array(["", "Decisions with a real choice, in total: %s." % ", ".join(PackedStringArray(
        choices.keys().map(func(kind: String) -> String: return "%s %d" % [kind.replace("_", " "), choices[kind]]))), ""])
    return lines


static func _mean(records: Array, value: Callable) -> float:
    var total := 0.0
    for record in records:
        total += value.call(record)
    return total / records.size()


static func _percent(count: int, total: int) -> String:
    return "%.0f%%" % (100.0 * count / maxi(total, 1))


static func _rate(count: int, total: int) -> String:
    var likely := interval(count, total)
    return "%s (%.0f–%.0f%%)" % [_percent(count, total), 100.0 * likely[0], 100.0 * likely[1]]
