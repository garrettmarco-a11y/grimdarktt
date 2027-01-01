extends RefCounted
class_name SystemDamageRules
## System damage rules as functions: what an attack that wounded a vehicle does
## to its systems. Dice come from an injected DiceRoller.
##
## Rules (approved by the project lead):
##   - A vehicle that loses at least one wound to an attack (one squad's
##     shooting, or one squad's strikes in an engagement) and survives it rolls
##     once, however many wounds it lost.
##   - Severity: one D6, +1 for every wound lost after the first. 1-3 minor,
##     4-5 major, 6 or more catastrophic.
##   - System: one D6. 1-2 legs, 3-4 weapons, 5-6 plating.
##   - Minor damage lasts to the end of the next round, major damage until
##     repaired, and catastrophic damage for the rest of the battle. Each system
##     keeps only its longest-lasting result (VehicleSystems).
##   - Effects, minor and major alike / catastrophic (applied by VehicleRules):
##       legs     half movement and charge distance / it cannot move
##       weapons  every weapon hits on 1 higher / one weapon is destroyed
##       plating  armor saves 1 worse / 2 worse
##   - A catastrophic weapons result destroys one of its remaining weapons, a D6
##     deciding which (no roll if only one is left).

const MAJOR_FROM := 4
const CATASTROPHIC_FROM := 6


## One system damage roll and what it did, for display and tests.
class Roll:
    extends RefCounted
    var severity_die := 0
    ## Added to severity_die: wounds lost in the attack after the first, and
    ## `weak_spot`.
    var bonus := 0
    ## What the Weak Spot card added.
    var weak_spot := 0
    var system_die := 0
    var severity := VehicleSystems.Severity.NONE
    var system := VehicleSystems.System.LEGS
    ## What the interface calls that system on this vehicle.
    var system_name := ""
    ## The die that chose the destroyed weapon; 0 if none was needed.
    var weapon_die := 0
    ## The weapon destroyed, or null.
    var destroyed_weapon: WeaponProfile

    func total() -> int:
        return severity_die + bonus


static func severity_for(total: int) -> VehicleSystems.Severity:
    if total >= CATASTROPHIC_FROM:
        return VehicleSystems.Severity.CATASTROPHIC
    return VehicleSystems.Severity.MAJOR if total >= MAJOR_FROM else VehicleSystems.Severity.MINOR


static func system_for(die: int) -> VehicleSystems.System:
    return ((die - 1) / 2) as VehicleSystems.System


## Rolls for `vehicle`, which has just lost `wounds_lost` wounds to one attack,
## and applies the result. Null (and no dice) if it lost none, is destroyed or
## is not a vehicle. `weak_spot` is added to the severity roll.
static func resolve(vehicle: SquadState, wounds_lost: int, dice: DiceRoller, weak_spot := 0) -> Roll:
    if wounds_lost <= 0 or not vehicle.is_vehicle() or vehicle.is_destroyed():
        return null
    var roll := Roll.new()
    roll.severity_die = dice.roll_d6()
    roll.weak_spot = weak_spot
    roll.bonus = wounds_lost - 1 + weak_spot
    roll.severity = severity_for(roll.total())
    roll.system_die = dice.roll_d6()
    roll.system = system_for(roll.system_die)
    roll.system_name = VehicleSystems.name_of(vehicle, roll.system)
    if roll.system == VehicleSystems.System.WEAPONS and roll.severity == VehicleSystems.Severity.CATASTROPHIC:
        _destroy_weapon(vehicle, roll, dice)
    vehicle.damage_system(roll.system, roll.severity)
    return roll


static func _destroy_weapon(vehicle: SquadState, roll: Roll, dice: DiceRoller) -> void:
    var model := vehicle.get_leader()
    var weapons := model.get_intact_weapons()
    if weapons.is_empty():
        return
    var index := 0
    if weapons.size() > 1:
        roll.weapon_die = dice.roll_d6()
        index = (roll.weapon_die - 1) * weapons.size() / 6
    roll.destroyed_weapon = weapons[index]
    model.destroy_weapon(weapons[index])
