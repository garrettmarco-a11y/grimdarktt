extends Resource
class_name UnitOption
## Something a unit may take for points: a weapon, a leader's upgrade or a role
## (UnitEntry.options). Data only; UnitEntry applies it to the squad, and
## ArmyRules says how many a unit may take.

## SPECIAL: for one ordinary model each, up to UnitEntry.most_specials.
## LEADER: for the leader or, through it, the squad; one at most.
## SWAP: for every model; one at most.
## ROLE: the unit must take UnitEntry.roles of them, and may repeat one.
enum Kind { SPECIAL, LEADER, SWAP, ROLE }

## Names the option in saved armies, so it must never change.
@export var option_id: StringName = &""
@export var option_name := ""
## What it does, for an option that is more than a weapon.
@export var summary := ""
@export var kind := Kind.SPECIAL
@export var cost := 0
## What the models that have it carry instead of what they had; null keeps that.
@export var weapon: WeaponProfile
@export var melee_weapon: WeaponProfile
## True if they give up their gun for it.
@export var drops_gun := false
## Their name; "" keeps the one they had.
@export var model_name := ""
@export var ability := SquadModel.Ability.NONE
## Added to the squad's own (SquadData).
@export var charge_bonus := 0
@export var adaptation_bonus := 0
@export var charge_strength := 0
@export var ignores_light_cover := false


## True if it arms the models that have it. A mark is no weapon.
func gives_weapon() -> bool:
    return melee_weapon != null or weapon != null and not weapon.is_mark
