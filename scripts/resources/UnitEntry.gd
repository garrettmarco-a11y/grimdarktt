extends Resource
class_name UnitEntry
## One unit a faction can put in an army: its squad, the kind of slot it fills,
## and what it costs. Data only; ArmyRules reads it.

enum Type { HQ, TROOP, ELITE, SUPPORT }
const TYPE_NAMES := ["HQ", "Troop", "Elite", "Support"]

## The squad at its base number of models. Its squad_id also identifies the
## unit in saved armies, so it must never change.
@export var squad: SquadData
@export var type := Type.TROOP
## Points for the base number of models.
@export var base_cost := 0
## Points for each model beyond them, and the most models the unit may have
## (0: its size is fixed).
@export var extra_model_cost := 0
@export var max_models := 0
## The most of this unit one army may include (0: as many as its slots allow).
@export var max_in_army := 0


func id() -> StringName:
    return squad.squad_id


func base_models() -> int:
    return squad.models.size()


func most_models() -> int:
    return maxi(max_models, base_models())


func cost(models: int) -> int:
    return base_cost + maxi(models - base_models(), 0) * extra_model_cost


## The squad with `models` models: the base squad itself, or a copy with more
## of its last model, in the next places of the same formation (FormationRules).
func squad_with(models: int) -> SquadData:
    if models <= base_models():
        return squad
    var larger: SquadData = squad.duplicate()
    var list: Array[SquadModel] = squad.models.duplicate()
    while list.size() < models:
        var extra: SquadModel = squad.models.back().duplicate()
        extra.formation_offset = FormationRules.slot(list.size(), FormationRules.spacing_for(extra.base_radius))
        list.append(extra)
    larger.models = list
    return larger
