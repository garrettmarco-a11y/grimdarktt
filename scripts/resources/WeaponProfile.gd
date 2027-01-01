extends Resource
class_name WeaponProfile
## Statistics for one weapon type.
##
## Data only: how each stat is used is defined by the rules scripts. Defaults
## are zero and are not balance values; real profiles live in .tres files.

## What kind of gun it is. Each kind has one strength:
##   PISTOL   one extra close combat attack for its bearer in a round in which its
##            squad charged or was charged (AssaultRules)
##   ASSAULT  1 more on the charge roll against a squad shot with it this round
##            (ChargeRules.assault_bonus)
##   RIFLE    twice its attacks within half range; a squad that uses that may not
##            charge that round (ShootingRules.fires_double)
##   HEAVY    1 more to hit if its squad stood still this round; a squad that
##            fires one may not charge that round
## Vehicles may charge whatever they fired. NONE: no such rule, as for every melee
## weapon and the guns only the tests use.
enum Type { NONE, PISTOL, ASSAULT, RIFLE, HEAVY }

const TYPE_NAMES := ["", "Pistol", "Assault", "Rifle", "Heavy"]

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
@export var type := Type.NONE
## True for Rending weapons: a natural 6 to wound has DamageRules.RENDING_AP
## in place of armor_piercing.
@export var is_rending: bool = false
## True for the elders' mark, used in place of a ranged weapon: it rolls nothing
## and marks its target (AbilityRules).
@export var is_mark: bool = false
## What it sounds like: a kind in MatchSounds.VOLLEYS or MELEE, shared by every weapon
## alike; "" for the mark, which has a sound of its own.
@export var sound: String = ""


## "Rifle", or "" without a type.
func type_name() -> String:
    return TYPE_NAMES[type]


## "Long rifle (Rifle)", or only its name without a type.
func name_with_type() -> String:
    return "%s (%s)" % [weapon_name, type_name()] if type != Type.NONE else weapon_name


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
