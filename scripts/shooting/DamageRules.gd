extends RefCounted
class_name DamageRules
## Wound, armor-save and casualty-allocation rules as pure functions. Dice come
## from an injected DiceRoller; nothing here changes game state.
##
## Rules (approved by the project lead):
##   - Each hit rolls one D6 to wound, against Strength vs Toughness:
##     S >= 2T: 2+, S > T: 3+, S == T: 4+, S < T: 5+, S <= T/2: 6+.
##   - Each wound allows one D6 armor save against the target squad's majority
##     armor_save, plus the weapon's AP, minus 1 if the squad is in light or
##     heavy cover. The best possible save is 2+; worse than 6+ cannot be
##     saved. A squad with no save (0) gets 6+ from cover.
##   - A natural 1 always fails, both to wound and to save.
##   - A wound from a Rending weapon rolled as a natural 6 has RENDING_AP in
##     place of the weapon's AP. The attack's other wounds keep its own.
##   - Each unsaved wound (an unsaved hit, to the player) takes as many wounds
##     as its weapon's Damage from one model: a fixed number, 1 for most
##     weapons, or for a few a D6 each: 1-2 is 1, 3-4 is 2, 5-6 is 3. Those
##     dice are rolled together, after every save and before allocation, and
##     the hits are placed in the order rolled. The defender allocates each
##     one to a living model in the target squad: the first of a damage
##     resolution to any living model, the defender's choice. Once a model has
##     taken a wound in a resolution, every further wound of that resolution
##     goes to it until it is destroyed; then the defender chooses again. A
##     resolution is one attack's unsaved wounds (one shot, or one assault
##     strike): nothing carries over to the next, so a model wounded earlier
##     is a free choice again. Damage beyond a model's remaining wounds is
##     lost: one hit never harms two models.

enum AllocationResult { OK, NO_PENDING_WOUNDS, UNKNOWN_MODEL, MODEL_REMOVED, MUST_FINISH_MODEL }

## A save target above this cannot succeed.
const BEST_POSSIBLE_TARGET := 6
## No save target is better than this.
const BEST_SAVE := 2
## The AP of a Rending wound.
const RENDING_AP := 4
## The natural wound roll that makes a Rending weapon's wound Rending.
const RENDING_ROLL := 6


static func wound_target(strength: int, toughness: int) -> int:
    if strength >= 2 * toughness:
        return 2
    if strength > toughness:
        return 3
    if strength == toughness:
        return 4
    if 2 * strength <= toughness:
        return 6
    return 5


static func is_wound(roll: int, target: int) -> bool:
    return roll != 1 and roll >= target


## Save target number after AP and cover, or 0 if there is no save at all.
## No armour (0) counts as 7+, so cover alone gives 6+.
static func save_target(armor_save: int, armor_piercing: int, cover_bonus := 0) -> int:
    if armor_save <= 0 and cover_bonus <= 0:
        return 0
    var base := armor_save if armor_save > 0 else 7
    return maxi(base + maxi(armor_piercing, 0) - cover_bonus, BEST_SAVE)


static func can_be_saved(target: int) -> bool:
    return target > 0 and target <= BEST_POSSIBLE_TARGET


static func is_saved(roll: int, target: int) -> bool:
    return can_be_saved(target) and roll != 1 and roll >= target


## For each attacking model: rolls a wound for every hit, then a save for every
## wound, using the target squad's Toughness and the majority armour save and
## cover recorded on `result`; against a vehicle, the Toughness and save of the
## zone each model strikes. Saves come before allocation. Fills the
## per-model wound and save fields; allocation happens separately.
static func resolve_wounds_and_saves(result: CombatResult, dice: DiceRoller) -> void:
    var profile := result.target_squad.data.profile if result.target_squad.data else null
    var toughness := profile.toughness if profile else 0
    var armor_save := result.target_armor_save
    var cover_bonus := TerrainRules.cover_save_bonus(result.target_cover)
    for model in result.model_results:
        if model.hits == 0:
            continue
        if result.target_squad.is_vehicle():
            toughness = VehicleRules.toughness(result.target_squad, model.zone)
            armor_save = VehicleRules.armor_save(result.target_squad, model.zone)
        model.wound_target = wound_target(CombatModifiers.strength(result.attacker_squad, model.weapon,
            result.attack_type == CombatResult.AttackType.MELEE and result.attacker_squad.charged_this_turn), toughness)
        model.save_target = save_target(armor_save, model.weapon.armor_piercing, cover_bonus)
        # The save target of each wound, in the order the wounds were rolled.
        var targets: Array[int] = []
        for i in model.hits:
            var roll := dice.roll_d6()
            model.wound_rolls.append(roll)
            var wounded := is_wound(roll, model.wound_target)
            model.wound_success.append(wounded)
            if not wounded:
                continue
            model.wounds += 1
            targets.append(model.save_target)
            if model.weapon.is_rending and roll == RENDING_ROLL:
                model.rending_wounds += 1
                model.rending_save_target = save_target(armor_save, RENDING_AP, cover_bonus)
                targets[-1] = model.rending_save_target
        for target in targets:
            if not can_be_saved(target):
                continue
            var save := dice.roll_d6()
            model.save_rolls.append(save)
            model.save_targets.append(target)
            var saved := is_saved(save, target)
            model.save_success.append(saved)
            if saved:
                model.saves += 1
    _resolve_damage(result, dice)


## Records the Damage of every unsaved hit, rolling it for weapons that do.
static func _resolve_damage(result: CombatResult, dice: DiceRoller) -> void:
    for model in result.model_results:
        for i in model.get_unsaved():
            if model.weapon.rolls_damage:
                var die := dice.roll_d6()
                model.damage_rolls.append(die)
                model.damages.append(damage_from_die(die))
            else:
                model.damages.append(model.weapon.damage)


## Damage 1 to 3 from a D6: 1-2 is 1, 3-4 is 2, 5-6 is 3.
static func damage_from_die(die: int) -> int:
    return (die + 1) / 2


## Wounds one unsaved hit of `weapon` takes on average from a squad whose
## models have `wounds` left, not counting Damage that would be lost: all their
## wounds over the hits needed to take them. Exactly 1 for a Damage 1 weapon.
static func average_wounds_lost(weapon: WeaponProfile, wounds: Array) -> float:
    if not weapon.has_extra_damage() or wounds.is_empty():
        return 1.0
    var total := 0.0
    var hits := 0.0
    for left in wounds:
        total += left
        hits += _hits_to_remove(weapon, left)
    return total / hits


## Average unsaved hits of `weapon` that remove a model with `wounds` left.
static func _hits_to_remove(weapon: WeaponProfile, wounds: int) -> float:
    if not weapon.rolls_damage:
        return ceilf(float(wounds) / weapon.damage)
    var needed: Array[float] = [0.0]
    for left in range(1, wounds + 1):
        needed.append(1.0 + (needed[left - 1] + needed[maxi(left - 2, 0)] + needed[maxi(left - 3, 0)]) / 3.0)
    return needed[wounds]


## Whether one unsaved wound may be allocated to `model_id` in `target`.
## Whether the next of `result`'s `wounds_left` unsaved wounds may go to model
## `model_id` of its target squad. Changes nothing.
static func validate_allocation(result: CombatResult, model_id: int, wounds_left: int) -> AllocationResult:
    if wounds_left <= 0:
        return AllocationResult.NO_PENDING_WOUNDS
    var target := result.target_squad if result else null
    var model := target.get_model(model_id) if target else null
    if model == null:
        return AllocationResult.UNKNOWN_MODEL
    if model.removed:
        return AllocationResult.MODEL_REMOVED
    var continuing := continuing_model(result)
    if continuing and continuing != model:
        return AllocationResult.MUST_FINISH_MODEL
    return AllocationResult.OK


## The model that must take `result`'s next unsaved wound: the one given its
## last wound, while it is still alive. Null when the defender chooses freely
## (no wound allocated yet in this resolution, or that model was destroyed).
static func continuing_model(result: CombatResult) -> ModelState:
    if result == null or result.allocations.is_empty() or result.target_squad == null:
        return null
    var last: CombatResult.Allocation = result.allocations.back()
    var model := result.target_squad.get_model(last.model_id)
    return model if model and not model.removed else null
