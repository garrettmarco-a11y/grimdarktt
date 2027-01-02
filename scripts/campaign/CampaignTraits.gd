extends RefCounted
class_name CampaignTraits
## What sets one squad of a campaign's company apart from another of its kind: the
## traits the player awards it and the scars it carries. Pure: Campaign hands them out, and
## the core rules know only the fields of SquadData that apply() sets.
##
## Rules (approved by the project lead):
##   - A squad holds at most MOST traits, and a unit at most MOST scars, none twice.
##   - Scars come only to units of a single model: heroes and vehicles. A hero keeps
##     them; a vehicle's can be repaired for salvage.
##   - The rival's commander has traits and scars by the same rules, leading a squad or not.
##   - Sharp eyes and Hard to kill work by themselves, once a match: at the first
##     shooting attack in which at least half the hit rolls fail, and the first wound lost.

const MOST := 2

const TRAITS := {
    "steady": {"name": "Steady", "about": "+1 Leadership"},
    "quick": {"name": "Quick", "about": "+1 Movement"},
    "sure_footed": {"name": "Sure-footed", "about": "Difficult ground costs it nothing extra"},
    "sharp_eyes": {"name": "Sharp eyes", "about": "Once a match, rolls its misses again, the first time at least half its shots miss"},
    "hard_to_kill": {"name": "Hard to kill", "about": "Ignores the first wound it would lose in each match"},
    "grudge": {"name": "Grudge", "about": "Rolls 1s to hit again against its rival's faction"},
    "scavengers": {"name": "Scavengers", "about": "Brings %d more salvage after each match it survives" % CampaignRules.SCAVENGED},
}
const SCARS := {
    "limp": {"name": "Limp", "about": "-1 Movement"},
    "old_wound": {"name": "Old wound", "about": "Starts each match with 1 wound fewer"},
    "bad_nerves": {"name": "Bad nerves", "about": "-1 Leadership"},
    "slow_to_start": {"name": "Slow to start", "about": "Can't charge in the first two rounds"},
}
## The first round in which a unit that is slow to start may charge.
const SLOW_CHARGE_ROUND := 3


## The traits unit `unit` of type `entry` could still be awarded, before match `next`.
static func open_traits(entry: UnitEntry, unit: Dictionary, next: int) -> Array[String]:
    var open: Array[String] = []
    var held: Array = unit.get("traits", [])
    if held.size() >= MOST:
        return open
    var squad := entry.squad_with(entry.base_models(), unit.get("options", []))
    for id: String in TRAITS:
        if id not in held and _may_have_trait(squad, id, next):
            open.append(id)
    return open


static func _may_have_trait(squad: SquadData, id: String, next: int) -> bool:
    match id:
        "steady":
            return _tests_morale(squad)
        "sure_footed":
            return squad.vehicle == null and not (squad.rules and squad.rules.ignores_difficult_ground)
        "sharp_eyes":
            return squad.models.any(func(model: SquadModel) -> bool:
                return ([model.weapon] + model.alternate_weapons).any(func(gun: WeaponProfile) -> bool: return gun != null and not gun.is_mark))
        "scavengers":
            return next < CampaignRules.MATCHES  # the last match brings no salvage
    return true


## The scars that could still befall unit `unit` of type `entry`; none for a squad, unless a
## commander leads it (`leads`).
static func open_scars(entry: UnitEntry, unit: Dictionary, leads := false) -> Array[String]:
    var open: Array[String] = []
    var held: Array = unit.get("scars", [])
    if entry.base_models() > 1 and not leads or held.size() >= MOST:
        return open
    for id: String in SCARS:
        if id not in held and (id != "old_wound" or entry.squad.profile.wounds > 1) and (id != "bad_nerves" or _tests_morale(entry.squad)):
            open.append(id)
    return open


static func _tests_morale(squad: SquadData) -> bool:
    return squad.vehicle == null and not squad.is_fearless


## Whether `held` is a list a unit can have: ids of `known`, at most MOST, none twice.
static func is_list(held: Variant, known: Dictionary) -> bool:
    return held is Array and held.size() <= MOST \
        and held.all(func(id: Variant) -> bool: return id is String and known.has(id) and held.count(id) == 1)


## `data` as it is with the traits and scars of `unit`: a copy, or `data` itself
## without any. `faces_rival`: the coming match is against the rival's faction.
static func apply(data: SquadData, unit: Dictionary, faces_rival: bool) -> SquadData:
    var traits: Array = unit.get("traits", [])
    var scars: Array = unit.get("scars", [])
    if traits.is_empty() and scars.is_empty():
        return data
    var made: SquadData = data.duplicate()
    made.profile = data.profile.duplicate()
    made.profile.movement += int("quick" in traits) - int("limp" in scars)
    made.profile.leadership += int("steady" in traits) - int("bad_nerves" in scars)
    made.is_sure_footed = "sure_footed" in traits
    made.has_sharp_eyes = "sharp_eyes" in traits
    made.is_hard_to_kill = "hard_to_kill" in traits
    made.holds_grudge = "grudge" in traits and faces_rival
    made.starts_wounded = "old_wound" in scars
    made.first_charge_round = SLOW_CHARGE_ROUND if "slow_to_start" in scars else data.first_charge_round
    made.campaign_marks.assign(traits + scars)
    return made


static func name_of(id: String) -> String:
    return (TRAITS[id] if TRAITS.has(id) else SCARS[id]).name


static func about(id: String) -> String:
    return (TRAITS[id] if TRAITS.has(id) else SCARS[id]).about


## "Quick, Sharp eyes (used), Limp": what `state` carries from its campaign, for the squad
## panel; "" outside one.
static func marks_line(state: SquadState) -> String:
    var words := PackedStringArray()
    for id in state.data.campaign_marks if state.data else []:
        var spent := id == "sharp_eyes" and state.has_used_sharp_eyes or id == "hard_to_kill" and state.has_ignored_wound
        words.append("%s (%s)" % [name_of(id), "used" if spent else about(id)])
    return "\n".join(words)
