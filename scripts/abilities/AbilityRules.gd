extends RefCounted
class_name AbilityRules
## What the abilities of support units do, as pure functions. Nothing here
## changes state; AbilityController keeps count of their use.
##
## Rules (approved by the project lead):
##   - A squad has an ability while a model with it is alive (SquadModel.Ability).
##     An ability that reaches other squads does so within RANGE, measured base
##     to base between the nearest models. Two squads are of one faction if they
##     share its rule (SquadData.rules); vehicles take no part.
##   - Aura: the player's other squads of the faction in reach roll a failed
##     charge again, as with Speed Burst.
##   - Ward: the first unsaved hit of each phase on a squad of the faction in
##     reach, the warding squad included, is prevented whole. One a phase for each
##     warding squad, not for each squad it protects.
##   - Surgeon: once a round, a squad of the faction in reach, its own included,
##     regains one lost wound. Models already removed stay removed.
##   - Catalyst: once a match, a squad of the faction in reach, its own
##     included, adapts at once.
##   - Strategist: once a round, two of the player's squads act back to back
##     (AbilityController).
##   - Repair: instead of shooting, a Frame crew gives one of the player's Frames
##     (VehicleProfile.is_frame) within REPAIR_RANGE one lost wound back, or
##     repairs one of its systems with major damage.
##   - Link: once a round, one of the player's Frames within RANGE rerolls each of
##     its hit rolls of 1, once, for the rest of the round, in shooting and in
##     close combat. No Frame is linked twice in a round.
##   - Mark (a weapon, WeaponProfile.is_mark): instead of shooting, the squad
##     marks a visible enemy squad in range. For the rest of the round attacks on it
##     hit on 1 less. A mark may be put on a squad in combat or a shielded hero.
##   - A lone hero (SquadData.is_lone_hero) cannot be shot while within
##     SHIELD_RANGE of another of its player's squads with at least
##     SHIELD_MODELS models, unless no other enemy squad is nearer to the
##     squad that shoots. Vehicles do not shield. Close combat ignores this.

const RANGE := 6.0
const REPAIR_RANGE := 3.0
const SHIELD_RANGE := 3.0
const SHIELD_MODELS := 3
## Taken off the roll needed to hit a marked squad.
const MARK_BONUS := 1
const EPSILON := 0.001


static func has(squad: SquadState, ability: SquadModel.Ability) -> bool:
    return squad.get_living_models().any(func(model: ModelState) -> bool: return model.get_ability() == ability)


## True if one of the squad's abilities reaches out to other squads, or it
## commands them on foot.
static func helps_others(squad: SquadState) -> bool:
    return squad.is_commander() and not squad.is_vehicle() or squad.get_living_models().any(func(model: ModelState) -> bool:
        return model.get_ability() not in [SquadModel.Ability.NONE, SquadModel.Ability.STRATEGIST])


static func is_within(a: SquadState, b: SquadState, reach: float) -> bool:
    return ChargeRules.closest_edge_distance(a, b) <= reach + EPSILON


static func same_faction(a: SquadState, b: SquadState) -> bool:
    return a.get_player() == b.get_player() and not a.is_vehicle() and not b.is_vehicle() \
        and a.data.rules != null and a.data.rules == b.data.rules


## True if `helper` can help `squad`, which may be itself, from where they stand.
static func reaches(helper: SquadState, squad: SquadState) -> bool:
    return squad.get_model_count() > 0 and same_faction(helper, squad) \
        and (helper == squad or is_within(helper, squad, RANGE))


## True if `target` is a Frame that `crew` stands near enough to repair.
static func reaches_frame(crew: SquadState, target: SquadState) -> bool:
    return is_friendly_frame(crew, target) and is_within(crew, target, REPAIR_RANGE)


## True if `cyborg` can link to `target` from where they stand.
static func can_link(cyborg: SquadState, target: SquadState) -> bool:
    return is_friendly_frame(cyborg, target) and not target.is_linked and is_within(cyborg, target, RANGE)


static func is_friendly_frame(crew: SquadState, target: SquadState) -> bool:
    return target.get_player() == crew.get_player() and target.is_vehicle() and target.data.vehicle.is_frame \
        and target.get_model_count() > 0


## True if a charge by `squad` that falls short is rolled once more: by Speed
## Burst, or because one of `squads` lends it its Aura.
static func rerolls_charge(squad: SquadState, squads: Array) -> bool:
    return squad.data.has_speed_burst or aura_over(squad, squads) != null


## The other squad whose Aura reaches `squad`, or null.
static func aura_over(squad: SquadState, squads: Array) -> SquadState:
    for other: SquadState in squads:
        if other != squad and same_faction(other, squad) and has(other, SquadModel.Ability.AURA) and reaches(other, squad):
            return other
    return null


## The squad among `squads` that can still prevent a hit on `target` this
## phase, or null.
static func ward_over(target: SquadState, squads: Array) -> SquadState:
    for other: SquadState in squads:
        if not other.ward_used and same_faction(other, target) and has(other, SquadModel.Ability.WARD) and reaches(other, target):
            return other
    return null


## True if `squad` marks enemies instead of shooting them.
static func marks(squad: SquadState) -> bool:
    return squad.get_living_models().any(func(model: ModelState) -> bool:
        return model.get_weapon() != null and model.get_weapon().is_mark)


static func mark_bonus(target: SquadState) -> int:
    return MARK_BONUS if target != null and target.is_marked else 0


## The squad that keeps lone hero `target` from being shot by `firing`, or null
## if it may be shot (always, for any other squad).
static func shield_of(target: SquadState, firing: SquadState, squads: Array) -> SquadState:
    if not target.data.is_lone_hero:
        return null
    var shield: SquadState = null
    var is_closest := true
    var distance := ChargeRules.closest_edge_distance(firing, target)
    for other: SquadState in squads:
        if other == target or other.get_player() != target.get_player() or other.get_model_count() == 0:
            continue
        if ChargeRules.closest_edge_distance(firing, other) < distance - EPSILON:
            is_closest = false
        if shield == null and not other.is_vehicle() and other.get_model_count() >= SHIELD_MODELS \
                and is_within(other, target, SHIELD_RANGE):
            shield = other
    return null if is_closest else shield


## The model of `squad` a Surgeon would treat: the wounded one with the fewest
## wounds left, or null if none is wounded.
static func wounded_model(squad: SquadState) -> ModelState:
    var found: ModelState = null
    for model in squad.get_living_models():
        if model.wounds_remaining < squad.data.profile.wounds and (found == null or model.wounds_remaining < found.wounds_remaining):
            found = model
    return found
