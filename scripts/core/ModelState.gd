extends RefCounted
class_name ModelState
## One model's condition in battle (runtime only, never saved).
##
## Battle damage lives here, never on the shared SquadModel / UnitProfile
## Resources. Created by SquadState from its SquadData.

## Stable id for the whole battle: the model's index in the squad's original
## model order.
var model_id: int:
    get:
        return _model_id
    set(_value):
        push_error("ModelState.model_id is read-only")
## The model's static definition.
var definition: SquadModel:
    get:
        return _definition
    set(_value):
        push_error("ModelState.definition is read-only")
var wounds_remaining := 0
var removed := false
## Authoritative board position of the model's centre, in board units. Visual
## tokens follow it; nothing reads positions back from them.
var position := Vector2.ZERO
## Where the model stood when the current turn's movement began.
var turn_start_position := Vector2.ZERO
## Movement allowance this model has spent this turn: the summed cost of every
## path it has actually travelled (difficult terrain counted double).
var movement_used := 0.0

## The last round in which it used its ability, for one that works once a round,
## and whether it has used one that works once a match (AbilityController).
var ability_round := 0
var ability_spent := false

## Weapons system damage has destroyed (vehicles only). The getters below leave
## them out.
var destroyed_weapons: Array[WeaponProfile] = []
## The melee weapon it strikes with once it has none of its own left (a
## vehicle's VehicleProfile.fallback_melee_weapon); null for other models. It
## is never destroyed and is not one of its intact weapons.
var fallback_melee_weapon: WeaponProfile
## A vehicle's ram (VehicleProfile.ram_weapon), which it strikes with while
## `has_charged`: in the round in which its squad charged. Null for other models.
var ram_weapon: WeaponProfile
var has_charged := false

var _model_id: int
var _definition: SquadModel
var _footprint: Footprint


func _init(id: int, model_definition: SquadModel, wounds: int, start_position: Vector2) -> void:
    _model_id = id
    _definition = model_definition
    _footprint = model_definition.get_footprint() if model_definition else Footprint.circle(SquadModel.DEFAULT_BASE_RADIUS)
    wounds_remaining = wounds
    position = start_position
    turn_start_position = start_position


## The ground the model takes up, the way it faces now. Everything that measures
## from its edge uses this.
func get_footprint() -> Footprint:
    return _footprint


## The same, if the model faced `degrees`.
func get_footprint_facing(degrees: float) -> Footprint:
    return _footprint.facing(degrees)


## Turns the model's hull, if it has one. Set by its SquadState.
func face(degrees: float) -> void:
    _footprint = _footprint.facing(degrees)


## Radius of the model's circular base, in board units (a hull's corners).
func get_base_radius() -> float:
    return _footprint.radius


## The model's formation slot: where it stands relative to the squad's other
## slots, from its definition. Used only as a movement target.
func get_formation_slot() -> Vector2:
    return _definition.formation_offset if _definition else Vector2.ZERO


func get_model_name() -> String:
    return _definition.model_name if _definition else ""


func get_weapon() -> WeaponProfile:
    return _definition.weapon if _definition and _definition.weapon not in destroyed_weapons else null


## Every ranged weapon the model carries: its main weapon first, then its
## alternates. Empty if it has none.
func get_ranged_weapons() -> Array[WeaponProfile]:
    var weapons: Array[WeaponProfile] = []
    if _definition:
        if get_weapon():
            weapons.append(get_weapon())
        for weapon in _definition.alternate_weapons:
            if weapon and weapon not in weapons and weapon not in destroyed_weapons:
                weapons.append(weapon)
    return weapons


## The ranged weapon this model fires when its squad's order names `choice`:
## `choice` if it carries it, otherwise its main weapon.
func get_weapon_for(choice: WeaponProfile) -> WeaponProfile:
    if choice and choice in get_ranged_weapons():
        return choice
    return get_weapon()


## The Pistol it strikes one more blow with when squads clash (AssaultRules), or null.
func get_pistol() -> WeaponProfile:
    for weapon in get_ranged_weapons():
        if weapon.type == WeaponProfile.Type.PISTOL:
            return weapon
    return null


func get_ability() -> SquadModel.Ability:
    return _definition.ability if _definition else SquadModel.Ability.NONE


## Leadership this model adds to its squad while alive.
func get_leadership_bonus() -> int:
    return _definition.leadership_bonus if _definition else 0


## The melee weapon it strikes with: its ram in the round it charged, else its own
## while intact, else its fallback (see fallback_melee_weapon), else null.
func get_melee_weapon() -> WeaponProfile:
    if has_charged and ram_weapon:
        return ram_weapon
    var own := _own_melee_weapon()
    return own if own else fallback_melee_weapon


## The melee weapon it would strike with if it charged now.
func get_charge_weapon() -> WeaponProfile:
    return ram_weapon if ram_weapon else get_melee_weapon()


## True if it strikes with its fallback melee weapon because its own is gone. One
## that never had its own has lost nothing.
func is_using_fallback_melee() -> bool:
    return fallback_melee_weapon != null and _definition != null and _definition.melee_weapon != null \
        and _own_melee_weapon() == null


## Every weapon of its own the model can still use: its ranged weapons, then
## its melee weapon. A fallback melee weapon is not one of them.
func get_intact_weapons() -> Array[WeaponProfile]:
    var weapons := get_ranged_weapons()
    if _own_melee_weapon():
        weapons.append(_own_melee_weapon())
    return weapons


func _own_melee_weapon() -> WeaponProfile:
    return _definition.melee_weapon if _definition and _definition.melee_weapon not in destroyed_weapons else null


func destroy_weapon(weapon: WeaponProfile) -> void:
    destroyed_weapons.append(weapon)
