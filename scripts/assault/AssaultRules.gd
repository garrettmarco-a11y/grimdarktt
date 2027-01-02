extends RefCounted
class_name AssaultRules
## Melee rules for engagement fighting, as pure functions: which models may
## attack, and rolling one squad's strike against its declared target. Wounds,
## saves and casualties reuse DamageRules and the CasualtyAllocator; the
## EngagementController runs the Assault phase. No scene, input or drawing
## code.
##
## Rules (approved by the project lead):
##   - A model may attack if alive, armed with a melee weapon, and in base
##     contact with an enemy model of its engagement, or within
##     SUPPORT_DISTANCE edge to edge of a same-squad model that is (a Broken
##     squad: contact only). All its attacks go to its squad's declared target.
##   - Each attack rolls one D6 and hits on a roll >= CombatModifiers.hit_target
##     (the established hit rule, no automatic natural-1 miss): Quality, one
##     higher while Shaken.
##   - Neither line of sight nor cover applies to melee.
##   - In a round in which its squad charged or was charged, each model that may
##     attack and carries a Pistol makes one attack more, with the Pistol's
##     Strength and AP, however many shots the Pistol fires.

## Tolerance for distance comparisons, in board units.
const EPSILON := 0.001


static func is_melee_weapon(weapon: WeaponProfile) -> bool:
    return weapon != null and weapon.attacks > 0


## Largest edge-to-edge gap, in board units, at which a model supports a
## squad-mate that is in base contact with an enemy.
const SUPPORT_DISTANCE := 1.0


## The models of `squad` eligible to attack in an engagement against the enemy
## squads `enemies`, in model_id order. A model must be alive and have a melee
## weapon, and be in base contact with an enemy model, or (unless the squad is
## Broken) within SUPPORT_DISTANCE edge to edge of a model of its own squad
## that is. Support depends on contact within the engagement, not on the
## squad's chosen target.
static func engagement_eligible(squad: SquadState, enemies: Array) -> Array[ModelState]:
    var in_contact: Array[ModelState] = []
    for model in squad.get_living_models():
        if _touches_enemy(model, enemies):
            in_contact.append(model)
    var eligible: Array[ModelState] = []
    var broken := squad.morale_status == SquadState.MoraleStatus.BROKEN
    for model in squad.get_living_models():
        if not is_melee_weapon(model.get_melee_weapon()):
            continue
        if model in in_contact:
            eligible.append(model)
        elif not broken and _supports(model, in_contact):
            eligible.append(model)
    return eligible


## Why `model` of `squad` cannot attack, or ELIGIBLE, given the snapshot.
static func engagement_eligibility(model: ModelState, eligible: Array) -> int:
    if not is_melee_weapon(model.get_melee_weapon()):
        return CombatResult.Eligibility.NO_MELEE_WEAPON
    return CombatResult.Eligibility.ELIGIBLE if model in eligible else CombatResult.Eligibility.NOT_ENGAGED


## Rolls the melee hits of one squad's strike in an engagement: every model of
## `attacker` listed in `eligible` (the snapshot taken before any strike)
## attacks `target`, its squad's declared target, whether or not it is still
## alive. The target's majority armour and the hit target (Quality, +1 Shaken) are
## recorded as for any attack; cover does not count in close combat. Wounds
## and saves are rolled separately by DamageRules; nothing is applied.
static func resolve_strike(attacker: SquadState, target: SquadState, eligible: Array, dice: DiceRoller) -> CombatResult:
    var result := CombatResult.new()
    result.attack_type = CombatResult.AttackType.MELEE
    result.attacker_squad = attacker
    result.target_squad = target
    result.target_armor_save = TerrainRules.majority_armor_save(target)
    if target.is_vehicle():
        result.target_rear_armor_save = VehicleRules.armor_save(target, VehicleRules.Zone.REAR)
    result.target_marked = target.is_marked
    result.attacker_linked = attacker.is_linked
    result.had_grudge = attacker.data.holds_grudge
    result.attacker_braced = attacker.is_braced_against
    result.was_furious = attacker.is_furious
    result.hit_target = CombatModifiers.hit_target(attacker, result.target_cover, target)
    var targets := ShootingRules.target_points(target)
    var models := attacker.get_models().filter(func(m: ModelState) -> bool: return not m.removed or m in eligible)
    var clash := attacker.clashed_this_turn()
    for model in models:
        var model_result := CombatResult.ModelResult.new()
        model_result.model_name = model.get_model_name()
        model_result.weapon = model.get_melee_weapon()
        for point in targets:
            model_result.distance = minf(model_result.distance, model.position.distance_to(point))
        if target.is_vehicle():
            model_result.zone = VehicleRules.zone_facing(target, model.position)
        model_result.eligibility = engagement_eligibility(model, eligible)
        model_result.hit_target = result.hit_target
        result.model_results.append(model_result)
        if not model_result.is_eligible():
            continue
        model_result.attacks = model_result.weapon.attacks + (Tactics.FURY_ATTACKS if attacker.is_furious else 0)
        ShootingRules.roll_hits(model_result, result.hit_target, result.attacker_linked or result.had_grudge, dice)
        if clash and model.get_pistol():
            var shot := CombatResult.ModelResult.new()
            shot.model_name = model_result.model_name
            shot.weapon = model.get_pistol()
            shot.distance = model_result.distance
            shot.zone = model_result.zone
            shot.eligibility = model_result.eligibility
            shot.hit_target = result.hit_target
            shot.is_pistol_attack = true
            shot.attacks = 1
            ShootingRules.roll_hits(shot, result.hit_target, result.attacker_linked or result.had_grudge, dice)
            result.model_results.append(shot)
    return result


## The card Caustic Blood: a die for each of the `lost` models of `bleeding`, each
## a wound on `target` on Tactics.BLOOD_WOUNDS_ON or more, which the target's armor can
## save. A vehicle's save is that of the side `bleeding` is, or was, on. Nothing is applied.
static func resolve_caustic_blood(bleeding: SquadState, target: SquadState, lost: int, dice: DiceRoller) -> CombatResult:
    var result := CombatResult.new()
    result.attack_type = CombatResult.AttackType.MELEE
    result.is_caustic_blood = true
    result.attacker_squad = bleeding
    result.target_squad = target
    result.target_armor_save = TerrainRules.majority_armor_save(target)
    var blood := CombatResult.ModelResult.new()
    blood.model_name = Tactics.name_of(Tactics.Card.CAUSTIC_BLOOD)
    blood.weapon = WeaponProfile.new()
    blood.weapon.sound = "acid"
    blood.weapon.weapon_name = blood.model_name
    blood.eligibility = CombatResult.Eligibility.ELIGIBLE
    blood.wound_target = Tactics.BLOOD_WOUNDS_ON
    if target.is_vehicle():
        blood.zone = VehicleRules.zone_facing(target, bleeding.board_position)
        result.target_armor_save = VehicleRules.armor_save(target, blood.zone)
    blood.save_target = DamageRules.save_target(result.target_armor_save, 0)
    for i in lost:
        blood.wound_rolls.append(dice.roll_d6())
        blood.wound_success.append(blood.wound_rolls[-1] >= blood.wound_target)
    blood.wounds = blood.wound_success.count(true)
    for i in blood.wounds if DamageRules.can_be_saved(blood.save_target) else 0:
        blood.save_rolls.append(dice.roll_d6())
        blood.save_targets.append(blood.save_target)
        blood.save_success.append(DamageRules.is_saved(blood.save_rolls[-1], blood.save_target))
    blood.saves = blood.save_success.count(true)
    for i in blood.get_unsaved():
        blood.damages.append(1)
    result.model_results.append(blood)
    return result


static func _touches_enemy(model: ModelState, enemies: Array) -> bool:
    for enemy_squad in enemies:
        for enemy in enemy_squad.get_living_models():
            if ModelPlacement.models_in_contact(model, enemy):
                return true
    return false


static func _supports(model: ModelState, in_contact: Array) -> bool:
    for mate in in_contact:
        if mate != model and ModelPlacement.model_gap(model, mate) \
                <= SUPPORT_DISTANCE + EPSILON:
            return true
    return false
