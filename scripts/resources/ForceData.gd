extends Resource
class_name ForceData
## A faction's fixed force: the squads a player who chooses it deploys in place
## of the scenario's own (SeatSettings.set_force). Data only.

@export var force_name := ""
## In roster order. A squad listed more than once is fielded that many times.
@export var squads: Array[SquadData] = []


## The deployment entries that give this force to `player`. Copies of one squad
## are numbered, in their ids and names: "Tribal Levy 1", "Tribal Levy 2".
func entries_for(player: int) -> Array[ForceEntry]:
    var entries: Array[ForceEntry] = []
    var fielded := {}
    for squad in squads:
        var entry := ForceEntry.new()
        entry.squad = squad
        entry.player = player
        entry.squad_id = StringName("p%d_%s" % [player, squad.squad_id])
        if squads.count(squad) > 1:
            fielded[squad] = fielded.get(squad, 0) + 1
            entry.squad_id = StringName("%s_%d" % [entry.squad_id, fielded[squad]])
            entry.display_name = "%s %d" % [squad.display_name, fielded[squad]]
        entries.append(entry)
    return entries
