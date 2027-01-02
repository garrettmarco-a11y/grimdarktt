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
## What the unit may take for more points.
@export var options: Array[UnitOption] = []
## A unit may take one special weapon for each so many models (0: one in all).
@export var models_per_special := 0
## How many roles the unit must take, and whether every model has the role
## rather than one model each.
@export var roles := 0
@export var roles_are_shared := false
## What the screen calls a role.
@export var role_name := "role"


func id() -> StringName:
    return squad.squad_id


func base_models() -> int:
    return squad.models.size()


func most_models() -> int:
    return maxi(max_models, base_models())


## The option with this id, or null.
func option_of(id_text: String) -> UnitOption:
    for option in options:
        if String(option.option_id) == id_text:
            return option
    return null


func options_of_kind(kind: UnitOption.Kind) -> Array[UnitOption]:
    return options.filter(func(option: UnitOption) -> bool: return option.kind == kind)


## The most special weapons the unit may take with `models` models.
func most_specials(models: int) -> int:
    if options_of_kind(UnitOption.Kind.SPECIAL).is_empty():
        return 0
    return models / models_per_special if models_per_special > 0 else 1


## The options a unit starts with: the first role for each it must have.
func starting_options() -> Array[String]:
    var taken: Array[String] = []
    for i in roles:
        taken.append(String(options_of_kind(UnitOption.Kind.ROLE)[0].option_id))
    return taken


## What the unit costs with `models` models and the options `taken` (their ids,
## one entry for each time it is taken).
func cost(models: int, taken: Array = []) -> int:
    var total := base_cost + maxi(models - base_models(), 0) * extra_model_cost
    for id_text: String in taken:
        var option := option_of(id_text)
        total += option.cost if option else 0
    return total


## The squad with `models` models and the options `taken`: the base squad itself,
## or a copy with more of its last model, in the next places of the same
## formation (FormationRules), and the options applied. Special weapons go to
## the last models. A role goes to one of the last models too, or to them all if
## roles_are_shared. A change of weapons for the whole squad comes first, so the leader's
## own weapon and special weapons replace it.
func squad_with(models: int, taken: Array = []) -> SquadData:
    if models <= base_models() and taken.is_empty():
        return squad
    var made: SquadData = squad.duplicate()
    var list: Array[SquadModel] = []
    for i in maxi(models, base_models()):
        var model: SquadModel = squad.models[mini(i, base_models() - 1)].duplicate()
        if i >= base_models():
            model.formation_offset = FormationRules.slot(i, FormationRules.spacing_for(model.base_radius))
        list.append(model)
    var specials := 0
    var roles_given := 0
    var swaps := func(id_text: String) -> bool:
        return option_of(id_text) != null and option_of(id_text).kind == UnitOption.Kind.SWAP
    for id_text: String in taken.filter(swaps) + taken.filter(func(other: String) -> bool: return not swaps.call(other)):
        var option := option_of(id_text)
        if option == null:
            continue
        var given: Array[SquadModel] = []
        match option.kind:
            UnitOption.Kind.SPECIAL:
                specials += 1
                given = [list[maxi(list.size() - specials, 0)]]
            UnitOption.Kind.LEADER:
                given = [list[0]]
            UnitOption.Kind.SWAP:
                given = list
            UnitOption.Kind.ROLE:
                given = list
                if not roles_are_shared:
                    given = [list[maxi(list.size() - roles, 0) + roles_given]]
                roles_given += 1
        for model in given:
            _give(option, model)
        made.charge_bonus += option.charge_bonus
        made.adaptation_bonus += option.adaptation_bonus
        made.charge_strength += option.charge_strength
        made.ignores_light_cover = made.ignores_light_cover or option.ignores_light_cover
    made.models = list
    return made


static func _give(option: UnitOption, model: SquadModel) -> void:
    if option.drops_gun:
        model.weapon = null
    if option.weapon:
        model.weapon = option.weapon
    if option.melee_weapon:
        model.melee_weapon = option.melee_weapon
    if option.model_name:
        model.model_name = option.model_name
    if option.ability != SquadModel.Ability.NONE:
        model.ability = option.ability
    if option.gives_weapon():
        var carried := model.special_weapons.duplicate()
        carried.append(option.option_id)
        model.special_weapons = carried
