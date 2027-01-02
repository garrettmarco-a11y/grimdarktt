extends Resource
class_name ForceData
## A faction: the units its armies may include and how many of each type, its
## ready-made armies, and the fixed force of earlier versions, which tests and
## the playtest bot still field (SeatSettings.set_force). Data only.

@export var force_name := ""
## Names the faction in saved armies, so it must never change.
@export var faction_id: StringName = &""
@export var units: Array[UnitEntry] = []
## Units kept for later, and the commanders that only a campaign's enemy fields: complete,
## but not offered, and no army with one may be fielded.
@export var set_aside: Array[UnitEntry] = []
## The transport a squad may be bought with (ArmyData.has_transport), or null. It fills
## no slot, whatever its type.
@export var transport: UnitEntry
## The tactics cards only this faction's players may pick.
@export var tactics: Array[Tactics.Card] = []
## The least and most slots of each UnitEntry.Type in an army: HQ, Troop,
## Elite, Support.
@export var least_slots: Array[int] = [0, 0, 0, 0]
@export var most_slots: Array[int] = [0, 0, 0, 0]
## One legal army for every match size, smallest first, then more, in any order.
@export var ready_made: Array[ArmyData] = []
## The fixed force, in roster order. A squad listed more than once is fielded
## that many times.
@export var squads: Array[SquadData] = []


## The deployment entries that give the fixed force to `player`.
func entries_for(player: int) -> Array[ForceEntry]:
    return entries(squads, player)


## The deployment entries that give `fielded` to `player`. Several of one squad,
## whatever their sizes, are numbered in their ids and names: "Tribal Levy 1",
## "Tribal Levy 2".
static func entries(fielded: Array[SquadData], player: int) -> Array[ForceEntry]:
    var made: Array[ForceEntry] = []
    var ids := fielded.map(func(squad: SquadData) -> StringName: return squad.squad_id)
    for i in fielded.size():
        var entry := ForceEntry.new()
        entry.squad = fielded[i]
        entry.player = player
        entry.squad_id = StringName("p%d_%s" % [player, ids[i]])
        if ids.count(ids[i]) > 1:
            var number := ids.slice(0, i + 1).count(ids[i])
            entry.squad_id = StringName("%s_%d" % [entry.squad_id, number])
            entry.display_name = "%s %d" % [fielded[i].display_name, number]
        made.append(entry)
    return made
