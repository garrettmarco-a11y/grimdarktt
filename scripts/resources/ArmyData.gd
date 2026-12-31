extends Resource
class_name ArmyData
## An army a player has built, or a ready-made one: its faction and its units,
## each with its number of models and its options. Data only; ArmyRules says what it costs and
## whether it is legal, and ArmyStore saves it.

@export var army_name := ""
## The faction's id (ForceData.faction_id).
@export var faction: StringName = &""
## The match size it was built for, in points (ArmyRules.SIZES).
@export var size := 500
## In the order they were added, each {"unit": UnitEntry's id, "models": int,
## "options": UnitOption ids, one for each time it is taken, "transport": true if it
## was bought with the faction's transport}. The last two are left out if it has none.
@export var units: Array[Dictionary] = []


func add_unit(entry: UnitEntry) -> void:
    units.append({"unit": String(entry.id()), "models": entry.base_models()})
    set_options(units.size() - 1, entry.starting_options())


func options_of(index: int) -> Array:
    return units[index].get("options", [])


## Kept in one order, so that armies with the same options match.
func set_options(index: int, taken: Array) -> void:
    if taken.is_empty():
        units[index].erase("options")
        return
    var sorted := taken.duplicate()
    sorted.sort()
    units[index]["options"] = sorted


func has_transport(index: int) -> bool:
    return buys_transport(units[index])


## Whether `unit`, one of an army's units, was bought with a transport.
static func buys_transport(unit: Dictionary) -> bool:
    return unit.get("transport") is bool and unit.transport


func set_transport(index: int, bought: bool) -> void:
    if bought:
        units[index]["transport"] = true
    else:
        units[index].erase("transport")


func copy() -> ArmyData:
    var made := ArmyData.new()
    made.army_name = army_name
    made.faction = faction
    made.size = size
    made.units = units.duplicate(true)
    return made


## True if the two are the same army, name included.
func matches(other: ArmyData) -> bool:
    return other != null and to_dictionary() == other.to_dictionary()


func to_dictionary() -> Dictionary:
    return {"name": army_name, "faction": String(faction), "size": size, "units": units.duplicate(true)}


## The army `data` describes, or null if it does not describe one. Units and options this
## version does not know are kept: ArmyRules reports them, and saving the
## army again loses nothing.
static func from_dictionary(data: Variant) -> ArmyData:
    if not data is Dictionary or not data.get("name") is String or not data.get("faction") is String \
            or not data.get("units") is Array:
        return null
    var made := ArmyData.new()
    made.army_name = data.name
    made.faction = StringName(data.faction)
    made.size = _whole(data.get("size"), 500)
    for unit in data.units:
        if not unit is Dictionary or not unit.get("unit") is String:
            return null
        var taken: Variant = unit.get("options", [])
        if not taken is Array or not taken.all(func(id: Variant) -> bool: return id is String):
            return null
        var kept: Dictionary = unit.duplicate(true)
        kept["models"] = _whole(unit.get("models"), 1)
        made.units.append(kept)
    return made


## JSON has only one kind of number.
static func _whole(value: Variant, otherwise: int) -> int:
    return int(value) if value is float or value is int else otherwise
