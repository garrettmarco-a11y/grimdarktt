extends RefCounted
class_name ArmyRules
## Army building as pure functions: what an army costs, the slots it fills and
## why it may not be fielded. Nothing here changes an army.
##
## Rules (approved by the project lead):
##   - An army belongs to one faction, and its cost may not go over the match
##     size (SIZES), which both players share.
##   - Every unit fills one slot of its type, however many models it has. Each
##     faction has its own least and most of each type (ForceData).
##   - A unit has its base number of models for its base cost, and may grow
##     model by model up to its most, for so many points each.
##   - A unit may be limited to so many in an army (there is one Nilen).
##   - An army that breaks a rule can be saved, but not fielded.

## Points a side, by name.
const SIZES := {"Small": 350, "Standard": 500, "Large": 750}
## Every faction whose armies can be built, in the order offered.
const FACTIONS: Array[ForceData] = [
    preload("res://data/forces/tribes_of_the_last_earth.tres"),
    preload("res://data/forces/venusian_alchemists.tres"),
    preload("res://data/forces/hto_remnant.tres"),
    preload("res://data/forces/true_sons_of_aries.tres"),
]


## The faction with this id, or null.
static func faction_of(id: StringName) -> ForceData:
    for faction in FACTIONS:
        if faction.faction_id == id:
            return faction
    return null


## The faction's unit that `unit` of an army (ArmyData.units) is, or null.
static func entry_of(faction: ForceData, unit: Dictionary) -> UnitEntry:
    if faction:
        for entry in faction.units:
            if String(entry.id()) == unit.unit:
                return entry
    return null


static func cost(army: ArmyData) -> int:
    var faction := faction_of(army.faction)
    var total := 0
    for unit in army.units:
        var entry := entry_of(faction, unit)
        if entry:
            total += entry.cost(unit.models)
    return total


## How many slots of each UnitEntry.Type `army` fills.
static func slots_filled(army: ArmyData) -> Array[int]:
    var filled: Array[int] = [0, 0, 0, 0]
    for unit in army.units:
        var entry := entry_of(faction_of(army.faction), unit)
        if entry:
            filled[entry.type] += 1
    return filled


static func count_of(army: ArmyData, entry: UnitEntry) -> int:
    return army.units.filter(func(unit: Dictionary) -> bool: return unit.unit == String(entry.id())).size()


## Every rule `army` breaks in a match of `size` points, in plain words; empty
## if it may be fielded.
static func problems(army: ArmyData, size: int) -> PackedStringArray:
    var found := PackedStringArray()
    var faction := faction_of(army.faction)
    if faction == null:
        found.append("This version of the game has no such faction.")
        return found
    var over := cost(army) - size
    if over > 0:
        found.append("%d point%s over the limit of %d." % [over, "" if over == 1 else "s", size])
    var filled := slots_filled(army)
    for type in UnitEntry.TYPE_NAMES.size():
        var least := faction.least_slots[type]
        var most := faction.most_slots[type]
        if filled[type] < least:
            found.append("Needs %d more %s." % [least - filled[type], _units(type, least - filled[type])])
        elif filled[type] > most:
            found.append("%d %s too many: the most is %d." % [filled[type] - most, _units(type, filled[type] - most), most])
    for entry in faction.units:
        if entry.max_in_army > 0 and count_of(army, entry) > entry.max_in_army:
            found.append("Only %d %s in an army." % [entry.max_in_army, entry.squad.display_name])
    var unknown := 0
    for unit in army.units:
        var entry := entry_of(faction, unit)
        if entry == null:
            unknown += 1
        elif unit.models < entry.base_models() or unit.models > entry.most_models():
            found.append("%s: %d to %d models, not %d." % [entry.squad.display_name, entry.base_models(),
                entry.most_models(), unit.models])
    if unknown > 0:
        found.append("%d unit%s this version of the game does not know." % [unknown, "" if unknown == 1 else "s"])
    if army.units.is_empty():
        found.append("It has no units.")
    return found


static func is_legal(army: ArmyData, size: int) -> bool:
    return problems(army, size).is_empty()


## The deployment entries that give `army` to `player` (as
## ForceData.entries_for).
static func entries_for(army: ArmyData, player: int) -> Array[ForceEntry]:
    var faction := faction_of(army.faction)
    var squads: Array[SquadData] = []
    for unit in army.units:
        var entry := entry_of(faction, unit)
        if entry:
            squads.append(entry.squad_with(unit.models))
    return ForceData.entries(squads, player)


static func _units(type: UnitEntry.Type, count: int) -> String:
    return "%s unit%s" % [UnitEntry.TYPE_NAMES[type], "" if count == 1 else "s"]
