extends Resource
class_name WeaponProfile
## Statistics for one weapon type.
##
## Data only: how each stat is used is defined by the rules scripts. Defaults
## are zero and are not balance values; real profiles live in .tres files.

@export var weapon_name: String = ""
## Maximum range in board distance units. A weapon with range 0 is not a
## ranged weapon.
@export var range: float = 0.0
## Number of attacks (shots) per model firing this weapon.
@export var attacks: int = 0
## Strength rating used by D6 wound resolution.
@export var strength: int = 0
## Armor Piercing (AP): added to the target's armor save target number.
@export var armor_piercing: int = 0
## Damage: the wounds each unsaved hit takes from one model. Not used if
## `rolls_damage`.
@export var damage: int = 1
## True for the few weapons that roll their Damage, 1 to 3, for every unsaved
## hit (DamageRules.damage_from_die).
@export var rolls_damage: bool = false
## For a vehicle's gun that covers only its front: the width of the arc it fires
## into, centred straight ahead. 0 for any other, which the vehicle's own blind arc
## (VehicleProfile.blind_arc_degrees) limits.
@export var front_arc_degrees: float = 0.0
## True for Heavy weapons: a squad that fires one may not charge that round,
## unless it is a vehicle (ChargeRules.is_held_by_heavy_fire).
@export var is_heavy: bool = false
## True for Rending weapons: a natural 6 to wound has DamageRules.RENDING_AP
## in place of armor_piercing.
@export var is_rending: bool = false
## True for the elders' mark, used in place of a ranged weapon: it rolls nothing
## and marks its target (AbilityRules).
@export var is_mark: bool = false


## True if an unsaved hit can take more than one wound.
func has_extra_damage() -> bool:
    return rolls_damage or damage > 1


## "Damage 2" or "Damage 1 to 3".
func damage_text() -> String:
    return "Damage 1 to 3" if rolls_damage else "Damage %d" % damage


## What sets the weapon apart, for its label: "Damage 2, Rending"; "" for most.
func special_text() -> String:
    var parts := PackedStringArray()
    if has_extra_damage():
        parts.append(damage_text())
    if is_rending:
        parts.append("Rending")
    if front_arc_degrees > 0.0:
        parts.append("fires only to the front")
    if is_mark:
        parts.append("attacks on its target hit on 1 less this round")
    return ", ".join(parts)
