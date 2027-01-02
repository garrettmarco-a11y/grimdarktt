extends RefCounted
class_name ProbePieces
## What a piece of the Probe does in a campaign's match, and what it asks for, as data
## and pure functions. Campaign holds the pieces; ProbeController keeps count in a match.
##
## Rules (approved by the project lead):
##   - A piece's age is how many matches it has been held for, brought or not. The player
##     brings one piece at most to a match.
##   - Power: one of the player's vehicles repairs a system with major damage or regains a
##     lost wound, or a squad on foot rolls the misses of its next shooting attack again.
##     Once a match at age 0, twice later.
##   - Price: after each use a D6; on failing_roll or less the unit it was used on cannot
##     act in the next round. It still fights if it is in close combat.
##   - The Tribes use it otherwise: one squad carries the piece, and once a match an enemy
##     vehicle within RANGE of it suffers minor damage to a rolled system, or an enemy
##     squad there hits on JAM_PENALTY more in its next shooting. There is no roll; from age 1 the
##     squad that carries it has -1 Leadership for the whole match, and from age 2 all do.
##   - Between matches a piece can be sold, or given up the faction's own way for more.

enum Stage { QUIET, HELPFUL, WRONG }

const STAGE_NAMES := ["Quiet", "Helpful", "Wrong"]
const USES: Array[int] = [1, 2, 2]
const FAILING: Array[int] = [0, 1, 3]
const RANGE := 12.0
const JAM_PENALTY := 1
## What each faction wishes to do with a piece.
const WISHES := {&"tribes": "Destroy it", &"alchemists": "Study it", &"hto": "Lock it away", &"true_sons": "Trade it"}
const CARRYING_FACTION := &"tribes"


static func stage_of(age: int) -> Stage:
    return mini(age, Stage.WRONG) as Stage


static func is_carried(faction: StringName) -> bool:
    return faction == CARRYING_FACTION


static func uses(faction: StringName, age: int) -> int:
    return 1 if is_carried(faction) else USES[stage_of(age)]


## The highest roll that keeps the unit from acting; 0 if nothing does.
static func failing_roll(faction: StringName, age: int) -> int:
    return 0 if is_carried(faction) else FAILING[stage_of(age)]


## "on a 1", "on 1 to 3".
static func risk_text(failing: int) -> String:
    return "on a 1" if failing == 1 else "on 1 to %d" % failing


## What a piece of `age` does in the next match, for the campaign screen.
static func about(faction: StringName, age: int) -> String:
    if is_carried(faction):
        var price: String = ["It asks for nothing yet.", "The squad that carries it has -1 Leadership for the match.",
            "All your squads have -1 Leadership for the match."][stage_of(age)]
        return "Once a match, an enemy vehicle within %d of the squad that carries it takes minor system damage, or an enemy squad there " % int(RANGE) \
            + "hits on 1 more in its next shooting. " + price
    var failing := failing_roll(faction, age)
    return "%s a match, a vehicle repairs a system or regains 1 wound, or a squad rolls its misses again in one shooting attack. " \
        % ["Once", "Twice"][uses(faction, age) - 1] \
        + ("It asks for nothing yet." if failing == 0 else "After each use roll a D6: %s, that unit can't act in the next round." % risk_text(failing))


## Takes from the Leadership of `force` what a carried piece of `age` costs, and notes on
## its squad who carries it.
static func burden(force: Array[ForceEntry], age: int, bearer: StringName) -> void:
    for entry in force:
        var carries := entry.squad_id == bearer
        var suffers := stage_of(age) == Stage.WRONG or carries and stage_of(age) == Stage.HELPFUL
        if not carries and not suffers:
            continue
        entry.squad = entry.squad.duplicate()
        entry.squad.probe_note = "%s%s" % ["Carries a Probe piece" if carries else "A Probe piece is near",
            " (-1 Leadership)" if suffers else ""]
        if suffers:
            entry.squad.profile = entry.squad.profile.duplicate()
            entry.squad.profile.leadership -= 1
