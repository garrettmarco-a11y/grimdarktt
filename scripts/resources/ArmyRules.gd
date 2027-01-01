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
##   - A unit's options (UnitOption) cost points too: special weapons, at most one
##     for a Troop unit and one for every three models of an Elite one; one
##     upgrade for its leader, a weapon or a bonus for the squad; other weapons
##     for a whole Support unit; and the roles an HQ unit must take.
##   - A unit may be limited to so many in an army (there is one Nilen).
##   - A unit that is set aside (ForceData.set_aside) may not be fielded.
##   - A squad may be bought with its faction's transport (ForceData.transport) if it
##     fits inside at its size. The transport costs points but fills no slot, and an army has at
##     most MOST_TRANSPORTS. In the match it is a unit of its own.
##   - An army that breaks a rule can be saved, but not fielded.

const MOST_TRANSPORTS := 2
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
        for entry: UnitEntry in faction.units + faction.set_aside:
            if String(entry.id()) == unit.unit:
                return entry
    return null


static func cost(army: ArmyData) -> int:
    var faction := faction_of(army.faction)
    var total := 0
    for unit in army.units:
        var entry := entry_of(faction, unit)
        if entry:
            total += unit_cost(faction, entry, unit)
    return total


## What `unit`, which is `entry`, costs with its options and its transport.
static func unit_cost(faction: ForceData, entry: UnitEntry, unit: Dictionary) -> int:
    var transport := faction.transport.base_cost if faction.transport and ArmyData.buys_transport(unit) else 0
    return entry.cost(unit.models, unit.get("options", [])) + transport


static func transports_in(army: ArmyData) -> int:
    return army.units.filter(ArmyData.buys_transport).size()


## Why a unit with `models` models may not be bought with its faction's
## transport, in plain words; "" if it may.
static func transport_problem(faction: ForceData, entry: UnitEntry, models: int) -> String:
    var unit := entry.squad.display_name
    if faction.transport == null or entry.squad.vehicle:
        return "%s: can't have a transport." % unit
    if entry.squad.never_rides:
        return "%s: never rides in a transport." % unit
    var places := TransportRules.places_of(entry.squad_with(models).models)
    var capacity := faction.transport.squad.vehicle.capacity
    if places > capacity:
        return "%s: too large for a %s, needs %d of its %d places." % [unit, faction.transport.squad.display_name, places, capacity]
    return ""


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
    for entry in faction.set_aside:
        if count_of(army, entry) > 0:
            found.append("%s is not available for now." % entry.squad.display_name)
    var unknown := 0
    for unit in army.units:
        var entry := entry_of(faction, unit)
        if entry == null:
            unknown += 1
        elif unit.models < entry.base_models() or unit.models > entry.most_models():
            found.append("%s: %d to %d models, not %d." % [entry.squad.display_name, entry.base_models(),
                entry.most_models(), unit.models])
        if entry:
            found.append_array(_option_problems(entry, unit.models, unit.get("options", [])))
            if ArmyData.buys_transport(unit):
                var problem := transport_problem(faction, entry, unit.models)
                if problem:
                    found.append(problem)
    if transports_in(army) > MOST_TRANSPORTS:
        found.append("%d transports: the most is %d." % [transports_in(army), MOST_TRANSPORTS])
    if unknown > 0:
        found.append("%d unit%s this version of the game does not know." % [unknown, "" if unknown == 1 else "s"])
    if army.units.is_empty():
        found.append("It has no units.")
    return found


## What is odd about a legal `army`, in plain words.
static func warnings(army: ArmyData) -> PackedStringArray:
    var crew := false
    var frame := false
    for unit in army.units:
        var entry := entry_of(faction_of(army.faction), unit)
        if entry:
            crew = crew or entry.squad.models.any(func(m: SquadModel) -> bool: return m.ability == SquadModel.Ability.REPAIR)
            frame = frame or entry.squad.vehicle != null and entry.squad.vehicle.is_frame
    return PackedStringArray(["But its Frame crew has no Frame to repair."] if crew and not frame else [])


## The rules a unit with `models` models and the options `taken` breaks.
static func _option_problems(entry: UnitEntry, models: int, taken: Array) -> PackedStringArray:
    var found := PackedStringArray()
    var counts := {}
    var unknown := 0
    for id_text: String in taken:
        var option := entry.option_of(id_text)
        if option == null:
            unknown += 1
            continue
        counts[option.kind] = counts.get(option.kind, 0) + 1
    var unit := entry.squad.display_name
    var specials := entry.most_specials(models)
    if counts.get(UnitOption.Kind.SPECIAL, 0) > specials:
        found.append("%s: at most %d special weapon%s with %d models." % [unit, specials, "" if specials == 1 else "s", models])
    if counts.get(UnitOption.Kind.LEADER, 0) > 1:
        found.append("%s: only one upgrade for the leader." % unit)
    if counts.get(UnitOption.Kind.SWAP, 0) > 1:
        found.append("%s: only one change of weapons for the squad." % unit)
    if counts.get(UnitOption.Kind.ROLE, 0) != entry.roles:
        found.append("%s: needs %d %s%s, not %d." % [unit, entry.roles, entry.role_name, "" if entry.roles == 1 else "s",
            counts.get(UnitOption.Kind.ROLE, 0)])
    if unknown > 0:
        found.append("%s: %d option%s this version of the game does not know." % [unit, unknown, "" if unknown == 1 else "s"])
    return found


static func is_legal(army: ArmyData, size: int) -> bool:
    return problems(army, size).is_empty()


## The deployment entries that give `army` to `player` (as
## ForceData.entries_for): its units, then their transports.
static func entries_for(army: ArmyData, player: int) -> Array[ForceEntry]:
    var faction := faction_of(army.faction)
    var squads: Array[SquadData] = []
    for unit in army.units:
        var entry := entry_of(faction, unit)
        if entry:
            squads.append(entry.squad_with(unit.models, unit.get("options", [])))
    if faction and faction.transport:
        for i in transports_in(army):
            squads.append(faction.transport.squad)
    return ForceData.entries(squads, player)


static func _units(type: UnitEntry.Type, count: int) -> String:
    return "%s unit%s" % [UnitEntry.TYPE_NAMES[type], "" if count == 1 else "s"]
