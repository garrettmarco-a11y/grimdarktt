extends RefCounted
class_name RelaySchedule
## Which objectives score in which round, for a scenario where only a pair of
## them is live at a time (ScenarioData.scores_in_pairs). In any other scenario
## it is inactive: every objective is live in every round.
##
## Rules (approved by the project lead):
##   - Each round has one live pair, and only those two score in it.
##   - Round 1's pair is rolled before deployment. Every later round's is rolled
##     at the start of the round before it, and known to both players at once.
##     In the last round there is no next pair.
##   - Every allowed pair is equally likely. Not allowed: a pair the scenario
##     rules out (ScenarioData.never_paired), and the same pair twice running.

## The next pair was rolled or changed (the card Scramble the Relays), or the round whose pair is live changed.
signal changed

enum Standing { OFF, LIVE, NEXT, LIVE_AND_NEXT }

## Rolls the pairs. Replace it before setup() for a repeatable match.
var dice := DiceRoller.new()

var _active := false
var _objectives: Array[ObjectiveSetup] = []
var _allowed: Array[Array] = []
## The pair of each round known so far: _pairs[0] is round 1's.
var _pairs: Array[Array] = []
var _round_limit := 0
## The round being played; 1 before the match begins.
var _round := 1


## Why `scenario` cannot score in pairs; empty if it can, or does not.
static func setup_errors(scenario: ScenarioData) -> PackedStringArray:
    var errors := PackedStringArray()
    if not scenario.scores_in_pairs:
        return errors
    var ids := scenario.objective_setups.map(func(o: ObjectiveSetup) -> String: return String(o.objective_id) if o else "")
    for pair in scenario.never_paired:
        if pair.size() != 2 or pair[0] == pair[1] or not (pair[0] in ids and pair[1] in ids):
            errors.append("%s is not a pair of this scenario's objectives" % [pair])
    if allowed_pairs(scenario).size() < 2:
        errors.append("scoring in pairs needs at least two pairs of objectives to choose from")
    return errors


## Every pair of `scenario`'s objectives that may be live together, in order.
static func allowed_pairs(scenario: ScenarioData) -> Array[Array]:
    var pairs: Array[Array] = []
    var setups := scenario.objective_setups
    for i in setups.size():
        for j in range(i + 1, setups.size()):
            if setups[i] == null or setups[j] == null:
                continue
            var ruled_out := scenario.never_paired.any(func(ids: PackedStringArray) -> bool:
                return String(setups[i].objective_id) in ids and String(setups[j].objective_id) in ids)
            if not ruled_out:
                pairs.append([setups[i], setups[j]])
    return pairs


## Prepares a match of `scenario` and rolls round 1's pair.
func setup(scenario: ScenarioData) -> void:
    _active = scenario.scores_in_pairs
    _objectives = scenario.objective_setups
    _round_limit = scenario.round_limit
    _pairs.clear()
    _round = 1
    if _active:
        _allowed = allowed_pairs(scenario)
        _roll_pair()


func bind(turn_manager: TurnManager) -> void:
    turn_manager.turn_started.connect(_on_turn_started)


func is_active() -> bool:
    return _active


## The objectives that score at the end of `round`; none if not known yet.
func live_in(round: int) -> Array[ObjectiveSetup]:
    var live: Array[ObjectiveSetup] = []
    if not _active:
        live.assign(_objectives)
    elif round >= 1 and round <= _pairs.size():
        live.assign(_pairs[round - 1])
    return live


## The objectives that score this round (round 1's, before the match begins).
func live() -> Array[ObjectiveSetup]:
    return live_in(_round)


## The objectives that score next round; none before the match begins or in the
## last round.
func next() -> Array[ObjectiveSetup]:
    return live_in(_round + 1) if _active else [] as Array[ObjectiveSetup]


## The relays that may take the place of `out` in the next pair: those not due next
## round that make an allowed pair with the one that stays.
func replacements_for(out: ObjectiveSetup) -> Array[ObjectiveSetup]:
    var due := next()
    if out not in due:
        return [] as Array[ObjectiveSetup]
    return _objectives.filter(func(o: ObjectiveSetup) -> bool: return o not in due and not _pair_with(out, o).is_empty())


## The allowed pair of `replacement` and the relay due next round beside `out`; empty
## if there is none, or it is live now.
func _pair_with(out: ObjectiveSetup, replacement: ObjectiveSetup) -> Array:
    var stays: ObjectiveSetup = next().filter(func(o: ObjectiveSetup) -> bool: return o != out)[0]
    for pair in _allowed:
        if stays in pair and replacement in pair and pair != _pairs[_round - 1]:
            return pair
    return []


## Has `replacement`, one of replacements_for(out), score next round instead of `out`.
func replace_next(out: ObjectiveSetup, replacement: ObjectiveSetup) -> void:
    _pairs[_round] = _pair_with(out, replacement)
    changed.emit()


func standing_of(objective: ObjectiveSetup) -> Standing:
    var is_live := objective in live()
    if objective in next():
        return Standing.LIVE_AND_NEXT if is_live else Standing.NEXT
    return Standing.LIVE if is_live else Standing.OFF


## Those worth going to now: every one that scores this round or the next.
func wanted() -> Array[ObjectiveSetup]:
    return _objectives.filter(func(o: ObjectiveSetup) -> bool: return standing_of(o) != Standing.OFF)


func _on_turn_started(turn: int) -> void:
    _round = turn
    if not _active:
        return
    if turn < _round_limit and _pairs.size() == turn:
        _roll_pair()
    changed.emit()


func _roll_pair() -> void:
    var choices := _allowed.filter(func(pair: Array) -> bool: return _pairs.is_empty() or pair != _pairs.back())
    _pairs.append(choices[dice.pick(choices.size())])
