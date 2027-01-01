extends Resource
class_name SquadModel
## One model in a squad's starting composition.
##
## A name, an optional ranged weapon (plus any alternatives it can fire
## instead), an optional melee weapon, a Leadership bonus, its base size and
## its formation slot. The squad's UnitProfile still supplies the model's
## characteristics.

## Base radius every model uses unless its definition says otherwise.
const DEFAULT_BASE_RADIUS := 0.5

## What a model can do for squads around it (AbilityRules).
enum Ability { NONE, AURA, STRATEGIST, WARD, SURGEON, CATALYST, REPAIR, LINK }

@export var model_name: String = ""
## The model's ranged weapon, or null if it has none. This is the weapon it
## fires unless its squad is ordered to fire one of its alternate_weapons.
@export var weapon: WeaponProfile
## Other ranged weapons the model carries. Each shot it fires one weapon: the
## one its squad's order names if it carries it, otherwise `weapon`.
@export var alternate_weapons: Array[WeaponProfile] = []
## The model's melee weapon, or null if it has none. Its range is unused.
@export var melee_weapon: WeaponProfile
## Added to the squad's Leadership while this model is alive (a sergeant).
## The bonus belongs to this model: when it is removed the bonus is lost, even
## though another model takes over as the squad's leader (movement anchor).
@export var leadership_bonus := 0
@export var ability := Ability.NONE
## The options that gave it a weapon (UnitOption.option_id), which its drawing shows. Display only.
@export var special_weapons: Array[StringName] = []
## Armour save for this model alone (e.g. different equipment); -1 uses the
## squad profile's armor_save.
@export var armor_save_override := -1
## Formation slot relative to the squad's anchor (the leader), in board units:
## where the model starts, and where it aims when the squad moves.
@export var formation_offset := Vector2.ZERO
## Radius of the model's circular base, in board units; for a model with a hull,
## of the hull's corners. Bases of living models may touch but never overlap.
@export var base_radius := DEFAULT_BASE_RADIUS
## Length and width of the vehicle's hull, a box with rounded corners that it
## stands on instead of a circular base; zero if it has none. The hull faces the
## way the vehicle does (Footprint).
@export var hull_size := Vector2.ZERO


## The ground the model takes up, a hull facing `facing_degrees`.
func get_footprint(facing_degrees := 0.0) -> Footprint:
    return Footprint.circle(base_radius) if hull_size == Vector2.ZERO \
        else Footprint.hull(hull_size, base_radius, facing_degrees)
