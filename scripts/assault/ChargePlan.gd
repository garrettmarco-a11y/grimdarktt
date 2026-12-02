extends RefCounted
class_name ChargePlan
## Where a charge by one squad against another would take each charging model
## for a given charge distance: the one calculation both the charge preview
## (at the maximum distance, Movement + 6) and the actual charge (at the rolled
## distance) use. Pure: it reads states, calls SquadMover.plan_charge (the
## authoritative charge movement) and judges contact from the planned
## positions; it moves no model, rolls no die and changes no state.

## The charge distance planned for.
var distance := 0.0
## model_id -> model_id of the target model it heads for (ChargeRules'
## nearest-model rule, fixed when the charge begins).
var assignments := {}
## model_id -> planned final position of every living charging model.
var positions := {}
## model_id -> PackedVector2Array: the model's path, start to end, as
## SquadMover steps it (only when computed with record_paths).
var paths := {}
## model_id -> true for charging models that would end in base contact with
## a living model of the target.
var contacting := {}
## The SquadMover plan itself.
var mover_plan: SquadMover.Plan


## Charging models that would end in base contact with the target.
func models_in_contact() -> int:
    return contacting.size()


## True if at least one charging model would reach base contact.
func succeeds() -> bool:
    return not contacting.is_empty()


## Plans `charger`'s charge at `target` over `charge_distance`, among `squads`
## (every squad on the battlefield), with `terrain` and the board's size.
## With `record_paths`, every intermediate position SquadMover visits is kept.
static func compute(charger: SquadState, target: SquadState, charge_distance: float, squads: Array,
        terrain: TerrainMap, board_size: Vector2, record_paths := false) -> ChargePlan:
    var plan := ChargePlan.new()
    plan.distance = charge_distance
    for model in charger.get_living_models():
        var aim := ChargeRules.nearest_target_model(model, target)
        plan.assignments[model.model_id] = aim.model_id if aim else -1
        if record_paths:
            plan.paths[model.model_id] = PackedVector2Array([model.position])
    var observer := Callable()
    if record_paths:
        observer = func(current: Dictionary) -> void:
            for model_id in current:
                var path: PackedVector2Array = plan.paths[model_id]
                if path[path.size() - 1] != current[model_id]:
                    path.append(current[model_id])
                    plan.paths[model_id] = path
    plan.mover_plan = SquadMover.plan_charge(charger, target, charge_distance, squads, terrain, board_size, observer)
    for model in charger.get_living_models():
        var end := plan.mover_plan.position_of(model)
        plan.positions[model.model_id] = end
        for enemy in target.get_living_models():
            if ModelPlacement.in_base_contact(end, model.get_base_radius(), enemy.position, enemy.get_base_radius()):
                plan.contacting[model.model_id] = true
                break
    return plan
