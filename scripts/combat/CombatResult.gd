extends RefCounted
class_name CombatResult
## The outcome of one squad's attack, ranged (shooting) or melee (assault):
## which models attacked, why the others could not, every hit, wound and save
## roll, and where the defender allocated the unsaved wounds.

enum AttackType { RANGED, MELEE }
## Why a model could or could not attack.
enum Eligibility { ELIGIBLE, NO_RANGED_WEAPON, OUT_OF_RANGE, NO_LINE_OF_SIGHT, NO_MELEE_WEAPON, NOT_ENGAGED, BLIND_ARC }


## One model's part in the attack.
class ModelResult:
    var model_name: String
    var weapon: WeaponProfile
    var eligibility: int
    ## Distance to the nearest target model, in board units (INF if none):
    ## base edge to base edge for shooting, centre to centre for melee.
    var distance := INF
    ## Where the attack strikes a vehicle; FRONT for any other target.
    var zone := VehicleRules.Zone.FRONT
    ## The D6 roll it needed to hit.
    var hit_target := 0
    ## Attacks it makes: its weapon's, or twice that with double shots.
    var attacks := 0
    ## True if it fired double shots (a Rifle within half range).
    var fired_double := false
    ## True if it adds 1 to hit for standing still (a Heavy weapon).
    var is_steady := false
    ## True for the one attack a model adds with its Pistol when squads clash. The
    ## model has a result of its own as well, and is counted there.
    var is_pistol_attack := false
    var rolls: Array[int] = []
    var hits := 0
    ## Wound roll needed (2-6), set once the model has hits.
    var wound_target := 0
    var wound_rolls: Array[int] = []
    var wounds := 0
    ## Save target after AP, or 0 if the target has no save.
    var save_target := 0
    var save_rolls: Array[int] = []
    var saves := 0
    ## The save target each entry of save_rolls needed. A wound nothing can save
    ## has no roll.
    var save_targets: Array[int] = []
    ## How many of `wounds` were Rending (a natural 6 to wound), and the save
    ## target against those, as save_target; both 0 without any.
    var rending_wounds := 0
    var rending_save_target := 0
    ## Damage of each unsaved hit, in order, and the dice that gave it (empty
    ## unless the weapon rolls its Damage).
    var damages: Array[int] = []
    var damage_rolls: Array[int] = []
    ## Whether each roll above succeeded, recorded as it was judged, one entry
    ## per roll in the same order: hit_success for `rolls`, wound_success for `wound_rolls`,
    ## save_success for `save_rolls`. For presentation; the counts above stay
    ## the authoritative totals.
    var hit_success: Array[bool] = []
    var wound_success: Array[bool] = []
    var save_success: Array[bool] = []

    ## How many hit rolls were rolled again: 1s, for a linked attacker, and every
    ## miss with Concentrated Fire. `rolls` holds the second rolls.
    var rerolled := 0
    ## Their places in `rolls`.
    var rerolled_dice: Array[int] = []

    func is_eligible() -> bool:
        return eligibility == CombatResult.Eligibility.ELIGIBLE

    func get_unsaved() -> int:
        return wounds - saves

    ## Wounds that nothing could save, so that no die was rolled.
    func get_unsavable() -> int:
        return wounds - save_rolls.size()


## One unsaved wound placed by the defender.
class Allocation:
    var model_id: int
    var model_name: String
    var removed: bool
    ## Wounds the model lost to it: its Damage, but never more than it had left.
    var wounds_lost := 1


var attack_type := AttackType.RANGED
var attacker_squad: SquadState
var target_squad: SquadState
## Defender's squad-wide cover and majority armour save when the attack began.
var target_cover := TerrainPiece.Cover.NONE
var target_armor_save := 0
## A target vehicle's save from the rear when the attack began (its front save
## is target_armor_save); -1 for any other target.
var target_rear_armor_save := -1
## D6 roll each attack needed to hit (Quality plus Shaken and cover modifiers). If
## it differs between models, the lowest; each ModelResult has its own.
var hit_target := 0
## True if the target was marked, which made it easier to hit (AbilityRules).
var target_marked := false
## True if the attacker was linked, so it rerolled its hit rolls of 1 (AbilityRules).
var attacker_linked := false
## True if the attacker rolled its misses again (Concentrated Fire, or a campaign's Probe piece).
var rerolls_misses := false
## True if the attacker rolled its 1s again for a grudge, or its misses with Sharp eyes
## (CampaignTraits).
var had_grudge := false
var used_sharp_eyes := false
## True if the target was hard to kill and ignored a wound (CampaignTraits).
var wound_ignored := false
## True if the target's Smoke made it harder to hit.
var target_smoked := false
## True if an enemy's Probe piece made the attacker need more to hit.
var attacker_jammed := false
## True if the attacker needed more to hit because of Brace.
var attacker_braced := false
## Crossfire Grid counted for the shot.
var had_crossfire := false
## Ancestors' Fury gave the strikers one more attack each.
var was_furious := false
## Not an attack, but the blood of models the attacker lost (Caustic Blood): a die for
## each, in wound_rolls, and no roll to hit.
var is_caustic_blood := false
## Shots at a squad that has declared a charge (ReturnFire).
var is_return_fire := false
## What Weak Spot adds to the target's system damage roll.
var weak_spot := 0
## The squad whose Ward prevented the first unsaved hit; null if none did.
var warded_by: SquadState
var model_results: Array[ModelResult] = []
var allocations: Array[Allocation] = []
## Unsaved wounds left unallocated because the target squad was destroyed.
var wasted_wounds := 0
var models_remaining := 0
var target_destroyed := false
## True if this attack removed the target squad's first model and its faction
## rule improved its armor save (SquadState.adapted).
var target_adapted := false
## The target vehicle's system damage from this attack; null if none was rolled.
var system_damage: SystemDamageRules.Roll
## The target vehicle's destruction roll and blast, if this attack destroyed
## it (ExplosionRules); null otherwise.
var destruction: ExplosionRules.Destruction
## Position of this strike in an allocation queue (1-based) and the queue's
## length; 0 outside queue mode. Set by CasualtyAllocator.enqueue.
var strike_index := 0
var strike_count := 0
## The tracker engagement this strike belongs to; -1 outside an engagement.
var engagement_id := -1


## The player who allocates this strike's unsaved wounds: the target's owner.
func get_allocating_player() -> int:
    return target_squad.get_player() if target_squad else 0


## "Line Squad's strike on Raider Squad (2 of 3)", for allocation prompts.
func describe_strike() -> String:
    var text := "%s's %s on %s" % [attacker_squad.data.display_name if attacker_squad else "?",
        "strike" if attack_type == AttackType.MELEE else "shooting", target_squad.data.display_name if target_squad else "?"]
    if strike_count > 0:
        text += " (%d of %d)" % [strike_index, strike_count]
    return text


func get_eligible_count() -> int:
    return model_results.filter(func(r): return r.is_eligible() and not r.is_pistol_attack).size()


## Hit rolls that were rolled again.
func get_rerolled() -> int:
    return model_results.reduce(func(total: int, r: ModelResult) -> int: return total + r.rerolled, 0)


## True if at least one model attacked with a weapon of `type`.
func used_type(type: WeaponProfile.Type) -> bool:
    return model_results.any(func(r): return r.is_eligible() and r.weapon.type == type)


## Models that fired double shots.
func get_double_count() -> int:
    return model_results.filter(func(r): return r.fired_double).size()


## Models that added 1 to hit for standing still.
func get_steady_count() -> int:
    return model_results.filter(func(r): return r.is_steady).size()


## Attacks made with Pistols in close combat.
func get_pistol_attacks() -> int:
    return model_results.filter(func(r): return r.is_pistol_attack).size()


func get_model_total() -> int:
    return model_results.size() - get_pistol_attacks()


func get_ineligible_count() -> int:
    return get_model_total() - get_eligible_count()


func get_total_attacks() -> int:
    var total := 0
    for r in model_results:
        total += r.rolls.size()
    return total


func get_hits() -> int:
    var total := 0
    for r in model_results:
        total += r.hits
    return total


func get_misses() -> int:
    return get_total_attacks() - get_hits()


func get_wounds() -> int:
    var total := 0
    for r in model_results:
        total += r.wounds
    return total


## How many of the wounds were Rending.
func get_rending_wounds() -> int:
    var total := 0
    for r in model_results:
        total += r.rending_wounds
    return total


func get_saves() -> int:
    var total := 0
    for r in model_results:
        total += r.saves
    return total


func get_unsaved_wounds() -> int:
    return get_wounds() - get_saves()


## Unsaved hits the defender must place: all but one that a Ward prevented.
func get_wounds_to_place() -> int:
    return get_unsaved_wounds() - (1 if warded_by else 0)


## The Damage of every unsaved hit the defender must place, in that order:
## model by model, each model's in the order they were rolled. A Ward prevents
## the first.
func get_damages() -> Array[int]:
    var all: Array[int] = []
    for r in model_results:
        all.append_array(r.damages)
    if warded_by:
        all.pop_front()
    return all


## True if any unsaved hit came from a weapon that can take more than one wound.
func has_extra_damage() -> bool:
    return model_results.any(func(r: ModelResult) -> bool: return r.get_unsaved() > 0 and r.weapon != null \
        and r.weapon.has_extra_damage())


## Wounds the target has lost to the hits placed so far.
func get_wounds_lost() -> int:
    var total := 0
    for a in allocations:
        total += a.wounds_lost
    return total


## Names of the models removed by this shooting, in the order they fell.
func get_casualties() -> PackedStringArray:
    var names := PackedStringArray()
    for a in allocations:
        if a.removed:
            names.append(a.model_name)
    return names
