extends RefCounted
class_name ExplosionRules
## What happens when a vehicle is destroyed: whether it explodes, and what its
## blast does. Dice come from an injected DiceRoller. Like SystemDamageRules,
## it applies what it rolls (the blast's wounds and the system damage they
## cause); removing destroyed squads is left to the caller (CasualtyAllocator).
##
## Rules (approved by the project lead):
##   - When the attack that destroys a vehicle resolves, it rolls severity as
##     for system damage: a D6, +1 for every wound it lost in that attack after
##     the first (Damage beyond its last wound is not a wound lost: callers
##     pass CombatResult.get_wounds_lost, not the hits). 6 or more is a
##     catastrophic destruction: it explodes. Otherwise a second D6 makes it
##     explode on a 6.
##   - The blast: every other model, either player's and vehicles included,
##     whose base is wholly or partly within the vehicle type's blast_radius
##     of the vehicle's centre takes exactly one wound (Damage 1, whatever the
##     attack's). It may save it with its own armor save, AP 0, with no cover;
##     a vehicle saves with the zone that faces the exploding vehicle's centre.
##   - The blast is one damaging attack on each squad it wounds: a vehicle that
##     loses wounds to it and survives rolls system damage, and one it destroys
##     rolls to explode in turn. A model it removes counts for the squad's
##     Morale-phase test, as a shooting casualty does.

## The explosion die explodes the vehicle on this or more.
const EXPLODES_ON := 6
## Tolerance for "partly within", in board units.
const EPSILON := 0.001


## A destroyed vehicle's roll and, if it exploded, its blast.
class Destruction:
    extends RefCounted
    var vehicle: SquadState
    ## The blast's centre (the vehicle's) and reach.
    var centre := Vector2.ZERO
    var radius := 0.0
    var severity_die := 0
    ## Added to severity_die: wounds lost in the attack after the first.
    var bonus := 0
    ## The second die, rolled only when the destruction is not catastrophic.
    var explosion_die := 0
    var exploded := false
    ## One entry per squad with a model in the blast, in battle order.
    var hits: Array = []

    func total() -> int:
        return severity_die + bonus

    func is_catastrophic() -> bool:
        return total() >= SystemDamageRules.CATASTROPHIC_FROM

    ## Every squad this blast, or a blast it set off, destroyed.
    func destroyed_squads() -> Array[SquadState]:
        var squads: Array[SquadState] = []
        for hit in hits:
            if hit.destroyed:
                squads.append(hit.squad)
            if hit.destruction:
                squads.append_array(hit.destruction.destroyed_squads())
        return squads

    ## Models removed by this blast and any blast it set off.
    func models_removed() -> int:
        var total_removed := 0
        for hit in hits:
            total_removed += hit.removed
            if hit.destruction:
                total_removed += hit.destruction.models_removed()
        return total_removed


## What one blast did to one squad.
class BlastHit:
    extends RefCounted
    var squad: SquadState
    ## Models within the blast, each taking one wound.
    var models_hit := 0
    ## The save each needed (0: none), and the rolls of those that had one.
    var save_targets: Array[int] = []
    var save_rolls: Array[int] = []
    var saves := 0
    ## True if a Ward prevented one of the wounds (AbilityRules).
    var warded := false
    var wounds_lost := 0
    ## Models removed.
    var removed := 0
    var destroyed := false
    ## True if the squad survived and its faction rule improved its armor save.
    var adapted := false
    ## A vehicle's system damage from the blast, or null.
    var system_damage: SystemDamageRules.Roll
    ## A vehicle the blast destroyed: its own roll (and blast), or null.
    var destruction: Destruction


## True if `result` is the attack that destroyed its target vehicle: it took
## the vehicle's last wound.
static func destroyed_by(result: CombatResult) -> bool:
    var target := result.target_squad
    return target != null and target.is_vehicle() and target.is_destroyed() and not result.allocations.is_empty() \
        and result.allocations.back().removed


## Rolls for vehicle `vehicle`, just destroyed by an attack in which it lost
## `wounds_lost` wounds, and applies its blast to the models of `squads`.
## Null (and no dice) if it is not a destroyed vehicle or lost no wounds.
static func resolve(vehicle: SquadState, wounds_lost: int, squads: Array, dice: DiceRoller) -> Destruction:
    if wounds_lost <= 0 or not vehicle.is_vehicle() or not vehicle.is_destroyed():
        return null
    var destruction := Destruction.new()
    destruction.vehicle = vehicle
    destruction.centre = vehicle.get_models()[0].position
    destruction.radius = vehicle.data.vehicle.blast_radius
    destruction.severity_die = dice.roll_d6()
    destruction.bonus = wounds_lost - 1
    if destruction.is_catastrophic():
        destruction.exploded = true
    else:
        destruction.explosion_die = dice.roll_d6()
        destruction.exploded = destruction.explosion_die >= EXPLODES_ON
    if destruction.exploded:
        _blast(destruction, squads, dice)
    return destruction


## Living models of `squad` whose bases are wholly or partly within `radius`
## of `centre`, in model order.
static func models_within(squad: SquadState, centre: Vector2, radius: float) -> Array[ModelState]:
    return squad.get_living_models().filter(func(model: ModelState) -> bool:
        return model.position.distance_to(centre) - model.get_base_radius() <= radius + EPSILON)


## The save `model` of `squad` needs against a blast from `centre`: its armor
## save, AP 0, no cover (0: none).
static func save_against(squad: SquadState, model: ModelState, centre: Vector2) -> int:
    var save := TerrainRules.model_armor_save(squad, model)
    if squad.is_vehicle():
        save = VehicleRules.armor_save(squad, VehicleRules.zone_facing(squad, centre))
    return DamageRules.save_target(save, 0)


static func _blast(destruction: Destruction, squads: Array, dice: DiceRoller) -> void:
    for squad: SquadState in squads:
        if squad == destruction.vehicle:
            continue
        var models := models_within(squad, destruction.centre, destruction.radius)
        if models.is_empty():
            continue
        var hit := BlastHit.new()
        hit.squad = squad
        hit.models_hit = models.size()
        # Every save is set before the blast removes anyone, as for any attack.
        for model in models:
            hit.save_targets.append(save_against(squad, model, destruction.centre))
        var had_adapted := squad.adapted
        for i in models.size():
            var target := hit.save_targets[i]
            if DamageRules.can_be_saved(target):
                var roll := dice.roll_d6()
                hit.save_rolls.append(roll)
                if DamageRules.is_saved(roll, target):
                    hit.saves += 1
                    continue
            var ward := AbilityRules.ward_over(squad, squads)
            if ward:
                ward.ward_used = true
                hit.warded = true
                continue
            hit.wounds_lost += 1
            if squad.take_wound(models[i].model_id, true, 1):
                hit.removed += 1
        hit.destroyed = squad.is_destroyed()
        hit.adapted = squad.adapted and not had_adapted and not hit.destroyed
        destruction.hits.append(hit)
    for hit in destruction.hits:
        if hit.wounds_lost == 0 or not hit.squad.is_vehicle():
            continue
        if hit.destroyed:
            hit.destruction = resolve(hit.squad, hit.wounds_lost, squads, dice)
        else:
            hit.system_damage = SystemDamageRules.resolve(hit.squad, hit.wounds_lost, dice)
