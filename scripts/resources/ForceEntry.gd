extends Resource
class_name ForceEntry
## One squad of a player's fixed force in a scenario: which squad template,
## whose it is, and its unique id. The template (a SquadData) is shared, so two
## players can field identical squads; create_squad_data() makes the battle's
## own copy with this entry's id and player.

## The squad's definition: profile, models and weapons. Its own squad_id and
## player are not used.
@export var squad: SquadData
@export var player := 1
## Unique in the scenario (e.g. &"p1_line_squad").
@export var squad_id: StringName = &""
## The squad's name in this battle; empty uses the template's.
@export var display_name := ""


## The SquadData for this entry: the template with this entry's id and player.
func create_squad_data() -> SquadData:
    var data: SquadData = squad.duplicate()
    data.squad_id = squad_id
    data.player = player
    if not display_name.is_empty():
        data.display_name = display_name
    return data
