extends RefCounted
class_name ShootingRules
## Shooting rules as pure functions: order validation, per-model eligibility,
## range and hit resolution. No scene, input or drawing dependencies.
##
## Rules (initial, per the project lead's brief):
##   - Only the activated squad may shoot, only in the Shooting phase, and only
##     at an enemy squad that is not currently participating in an active
##     engagement (EngagementRules: connected enemy base contact now, not
##     round-long commitment). Friendly squads are never targets. There is no
##     firing into a melee, no hit redirection and no random target.
##   - Each model is checked on its own; an ineligible model adds no shots but
##     never stops the rest of the squad firing.
##   - A model fires one ranged weapon per shot. If the order names a weapon
##     (the player's choice for a squad whose models carry several), each model
##     carrying it fires it; any other model fires its main weapon.
##   - Range is measured base edge to base edge: the shortest distance between
##     the firing model's base and the nearest target model's base (centre
##     distance minus both base radii, never below 0). A target exactly at the
##     weapon's range is in range. Line of sight is still traced between
##     model centres.
##   - A vehicle cannot shoot at models in its blind arc (VehicleRules), nor at
##     all in a round in which it moved out of an engagement.
##   - The model needs line of sight to a target model that is in range.
##   - A target squad may only be chosen if at least one living firing model
##     has line of sight to at least one of its living models.
##   - Each attack rolls one D6 and hits on a roll >= CombatModifiers.hit_target:
##     the firer's Quality, one higher while Shaken, one higher again if the
##     target squad is in heavy cover, and one lower for a Heavy weapon whose
##     squad stood still this round. A linked Frame rolls each 1 again, once.
##   - A Rifle may fire double shots, twice its attacks, at a target squad whose
##     nearest model is within half its range, measured as above; exactly half
##     counts. Each model is judged on its own. The player chooses single or double
##     shots for the squad; a vehicle always fires double, as it gives nothing up.
##   - A lone hero may be shielded by a squad near it (AbilityRules.shield_of).
##   - A squad that marks (AbilityRules.marks) takes no shot: it marks a squad
##     that one of its models can see within range, engaged or shielded or not,
##     unless that is marked already.
##   - Morale may forbid shooting this turn (MoraleRules.may_attack).
##   - A squad that was inside a transport when it was destroyed cannot shoot for
##     the rest of the round. One inside an Open Top transport shoots from it
##     (TransportRules): each model is measured from the transport's base and
##     sees from its centre.
##   - Target legality is never judged without the engagement context: every
##     validation takes the authoritative BattleState and finds engagements
##     among all of its squads, so no squad can be left out. A missing battle,
##     or a firing or target squad that is not that battle's squad of the same
##     id, is an invariant failure: refused as NO_ENGAGEMENT_CONTEXT, with an
##     error, rather than judged without the engagement check.

enum OrderResult { OK, NO_SQUAD, NO_TARGET, WRONG_PHASE, NOT_ACTIVATED, OWN_SQUAD, ALLOCATION_PENDING, MORALE_RESTRICTED, NO_VISIBLE_TARGET,
    ENGAGED_TARGET, NO_ENGAGEMENT_CONTEXT, LEFT_COMBAT, BLIND_ARC, SHIELDED, ALREADY_MARKED, OUT_OF_MARK_RANGE, WRECKED_TRANSPORT, INSIDE_TRANSPORT,
    MARCHED, HAS_RUN }

## Tolerance for range comparisons, in board units.
const EPSILON := 0.001


## Checks an order by `firing` to shoot `target`. `battle` (required) is the
## authoritative battlefield: current engagements are found among all of its
## squads (EngagementRules), and `firing` and `target` must be its squads, or
## the order is refused with NO_ENGAGEMENT_CONTEXT.
static func validate_order(firing: SquadState, target: SquadState, phase: TurnManager.Phase,
        firing_is_activated: bool, battle: BattleState) -> OrderResult:
    if firing == null:
        return OrderResult.NO_SQUAD
    if target == null:
        return OrderResult.NO_TARGET
    if phase != TurnManager.Phase.SHOOTING:
        return OrderResult.WRONG_PHASE
    if not firing_is_activated:
        return OrderResult.NOT_ACTIVATED
    if not MoraleRules.may_attack(firing):
        return OrderResult.MORALE_RESTRICTED
    if firing.left_combat_this_turn:
        return OrderResult.LEFT_COMBAT
    if firing.marched > 0 and not has_assault_weapon(firing):
        return OrderResult.MARCHED
    if firing.has_run:
        return OrderResult.HAS_RUN
    if firing.exit == SquadState.Exit.WRECKED:
        return OrderResult.WRECKED_TRANSPORT
    if target.get_player() == firing.get_player():
        return OrderResult.OWN_SQUAD
    if battle == null:
        push_error("ShootingRules.validate_order: no battlefield to judge engagements by")
        return OrderResult.NO_ENGAGEMENT_CONTEXT
    for squad in [firing, target]:
        if battle.get_squad(squad.squad_id) != squad and not (squad == firing and battle.is_aboard(squad)):
            push_error("ShootingRules.validate_order: %s is not a squad of this battlefield" % squad.squad_id)
            return OrderResult.NO_ENGAGEMENT_CONTEXT
    if firing.transport and not TransportRules.can_shoot_from_inside(firing, battle.get_squads()):
        return OrderResult.INSIDE_TRANSPORT
    if AbilityRules.marks(firing):
        return OrderResult.ALREADY_MARKED if target.is_marked else OrderResult.OK
    if EngagementRules.is_in_active_engagement(target, battle.get_squads()):
        return OrderResult.ENGAGED_TARGET
    if AbilityRules.shield_of(target, firing, battle.get_squads()):
        return OrderResult.SHIELDED
    if not can_bear(firing, target):
        return OrderResult.BLIND_ARC
    return OrderResult.OK


## The ranged weapon `model` of `firing` fires when its squad's order names `choice`
## (ModelState.get_weapon_for). After a forced march, only an Assault weapon; null if
## it has none.
static func weapon_fired(firing: SquadState, model: ModelState, choice: WeaponProfile) -> WeaponProfile:
    var weapon := model.get_weapon_for(choice)
    if firing.marched == 0 or weapon and weapon.type == WeaponProfile.Type.ASSAULT:
        return weapon
    for other in model.get_ranged_weapons():
        if other.type == WeaponProfile.Type.ASSAULT:
            return other
    return null


static func has_assault_weapon(firing: SquadState) -> bool:
    return firing.get_living_models().any(func(model: ModelState) -> bool:
        return model.get_ranged_weapons().any(func(weapon: WeaponProfile) -> bool:
            return weapon.type == WeaponProfile.Type.ASSAULT))


## False if `firing` is a vehicle that has every model of `target` in its blind
## arc, or, with `weapon` given, outside the arc that gun covers.
static func can_bear(firing: SquadState, target: SquadState, weapon: WeaponProfile = null) -> bool:
    return not firing.is_vehicle() or not target_points(target).all(func(point: Vector2) -> bool:
        return VehicleRules.is_in_blind_arc(firing, point, weapon))


## True if any living firing model can see any living target model.
static func has_visible_target(firing: SquadState, target: SquadState, los: LineOfSight) -> bool:
    var shooters: Array[Vector2] = []
    for model in firing.get_living_models():
        shooters.append(firing.get_model_position(model))
    if shooters.is_empty():
        shooters.append(firing.board_position)
    for shooter in shooters:
        for point in target_points(target):
            if los.can_see(firing, shooter, point):
                return true
    return false


static func is_ranged_weapon(weapon: WeaponProfile) -> bool:
    return weapon != null and weapon.range > 0.0 and (weapon.attacks > 0 or weapon.is_mark)


static func in_range(weapon: WeaponProfile, distance: float, firing: SquadState = null) -> bool:
    return distance <= reach_of(weapon, firing) + EPSILON


## How far `weapon` reaches in the hands of `firing`.
static func reach_of(weapon: WeaponProfile, firing: SquadState) -> float:
    return weapon.range + (Tactics.VOLLEY_REACH if firing and (firing.is_volleying \
        or firing.readied == Tactics.Card.OPENING_VOLLEY) else 0.0)


## True if `weapon`, fired at a target `distance` away, may fire double shots.
static func fires_double(weapon: WeaponProfile, distance: float) -> bool:
    return weapon != null and weapon.type == WeaponProfile.Type.RIFLE and distance <= weapon.range / 2.0 + EPSILON


## The target's living model bases as [position, Footprint], or its anchor
## (a point) if it lists none. Used for shooting range and line of sight.
static func target_bases(target: SquadState) -> Array:
    var bases := []
    for model in target.get_living_models():
        bases.append([target.get_model_position(model), model.get_footprint()])
    if bases.is_empty():
        bases.append([target.board_position, Footprint.circle(0.0)])
    return bases


## The base `model` of `firing` shoots from: its own, or its transport's.
static func firing_base(firing: SquadState, model: ModelState) -> Footprint:
    return firing.transport.get_leader().get_footprint() if firing.transport else model.get_footprint()


## Shortest distance between two bases (0 if they touch or overlap).
static func edge_distance(a: Vector2, a_shape: Footprint, b: Vector2, b_shape: Footprint) -> float:
    return maxf(a_shape.gap(a, b_shape, b), 0.0)


## Board positions of the target's living models, or its anchor if it lists none.
static func target_points(target: SquadState) -> Array[Vector2]:
    var points: Array[Vector2] = []
    for model in target.get_living_models():
        points.append(target.get_model_position(model))
    if points.is_empty():
        points.append(target.board_position)
    return points


## Checks whether a model with `weapon`, its base `shape` centred at
## `position`, can fire at `targets` ([position, Footprint] per target base,
## as from target_bases). Fills the result's eligibility and its base-edge
## distance to the nearest target base; rolls nothing. `firing`, its squad, is
## needed for a vehicle's blind arc, for Opening Volley and for its own side's
## vehicles in the way.
static func evaluate_model(model_name: String, weapon: WeaponProfile, position: Vector2, shape: Footprint,
        targets: Array, los: LineOfSight, firing: SquadState = null, any_range := false) -> CombatResult.ModelResult:
    var result := CombatResult.ModelResult.new()
    result.model_name = model_name
    result.weapon = weapon
    result.attacks = weapon.attacks if weapon else 0
    for base in targets:
        result.distance = minf(result.distance, edge_distance(position, shape, base[0], base[1]))
    if not is_ranged_weapon(weapon):
        result.eligibility = CombatResult.Eligibility.NO_RANGED_WEAPON
        return result
    var any_in_range := false
    var any_in_arc := false
    for base in targets:
        var point: Vector2 = base[0]
        if firing and VehicleRules.is_in_blind_arc(firing, point, weapon):
            continue
        any_in_arc = true
        if any_range or in_range(weapon, edge_distance(position, shape, point, base[1]), firing):
            any_in_range = true
            if los.can_see(firing, position, point):
                result.eligibility = CombatResult.Eligibility.ELIGIBLE
                return result
    if not any_in_arc:
        result.eligibility = CombatResult.Eligibility.BLIND_ARC
        return result
    result.eligibility = CombatResult.Eligibility.NO_LINE_OF_SIGHT if any_in_range else CombatResult.Eligibility.OUT_OF_RANGE
    return result


## Rolls `attacks` D6, each hitting on `quality` or more. Returns the rolls.
static func roll_attacks(attacks: int, dice: DiceRoller) -> Array[int]:
    var rolls: Array[int] = []
    for i in attacks:
        rolls.append(dice.roll_d6())
    return rolls


## Rolls the attacks of `model_result` and counts the hits. A linked or grudging
## attacker (`rerolls_ones`) then rolls each 1 again, and with `rerolls_misses` every
## miss; no die more than once. The second roll stands.
static func roll_hits(model_result: CombatResult.ModelResult, quality: int, rerolls_ones: bool, dice: DiceRoller,
        rerolls_misses := false) -> void:
    var rolls := roll_attacks(model_result.attacks, dice)
    if rerolls_ones or rerolls_misses:
        for i in rolls.size():
            if rerolls_ones and rolls[i] == 1 or rerolls_misses and not is_hit(rolls[i], quality):
                rolls[i] = dice.roll_d6()
                model_result.rerolled += 1
                model_result.rerolled_dice.append(i)
    model_result.rolls = rolls
    for roll in rolls:
        var hit := is_hit(roll, quality)
        model_result.hit_success.append(hit)
        if hit:
            model_result.hits += 1


## Sharp eyes (SquadData.has_sharp_eyes): if at least half the hit rolls of `result` failed,
## those not rolled again yet are, once a match.
static func _use_sharp_eyes(result: CombatResult, firing: SquadState, dice: DiceRoller) -> void:
    if not firing.data.has_sharp_eyes or firing.has_used_sharp_eyes or result.rerolls_misses \
            or result.get_misses() == 0 or result.get_misses() * 2 < result.get_total_attacks():
        return
    for model_result in result.model_results:
        for i in model_result.rolls.size():
            if model_result.hit_success[i] or i in model_result.rerolled_dice:
                continue
            model_result.rolls[i] = dice.roll_d6()
            model_result.rerolled += 1
            model_result.rerolled_dice.append(i)
            model_result.hit_success[i] = is_hit(model_result.rolls[i], model_result.hit_target)
            model_result.hits += 1 if model_result.hit_success[i] else 0
            result.used_sharp_eyes = true
    if result.used_sharp_eyes:
        firing.use_sharp_eyes()


static func is_hit(roll: int, quality: int) -> bool:
    return roll >= quality


## Resolves hits from every living model in `firing` at `target`, using the
## cover `terrain` gives the target squad from this shooter (none if null). Wounds and saves are
## rolled separately by DamageRules.
## How a shot by `firing` at `target` would go, judged model by model exactly
## as resolve() judges it (range, line of sight, weapon): CAN_FIRE if at least
## one living model is eligible; OUT_OF_RANGE if none is but at least one is
## held back only by range; CANNOT_FIRE otherwise (blocked line of sight, no
## usable ranged weapon). For display only: it decides no order.
enum ShotOutlook { CAN_FIRE, OUT_OF_RANGE, CANNOT_FIRE }


## `weapon_choice` is the squad's chosen weapon, or null for each model's main
## weapon (as in resolve()).
static func shot_outlook(firing: SquadState, target: SquadState, los: LineOfSight,
        weapon_choice: WeaponProfile = null) -> ShotOutlook:
    var targets := target_bases(target)
    var range_only := false
    for model in firing.get_living_models():
        var model_result := evaluate_model(model.get_model_name(), weapon_fired(firing, model, weapon_choice),
            firing.get_model_position(model), firing_base(firing, model), targets, los, firing)
        if model_result.is_eligible():
            return ShotOutlook.CAN_FIRE
        if model_result.eligibility == CombatResult.Eligibility.OUT_OF_RANGE:
            range_only = true
    return ShotOutlook.OUT_OF_RANGE if range_only else ShotOutlook.CANNOT_FIRE


## True if some model of `firing` could fire double shots at `target` now.
static func can_fire_double(firing: SquadState, target: SquadState, los: LineOfSight,
        weapon_choice: WeaponProfile = null) -> bool:
    var targets := target_bases(target)
    for model in firing.get_living_models():
        var weapon := weapon_fired(firing, model, weapon_choice)
        if weapon == null or weapon.type != WeaponProfile.Type.RIFLE:
            continue
        var model_result := evaluate_model("", weapon, firing.get_model_position(model), firing_base(firing, model),
            targets, los, firing)
        if model_result.is_eligible() and fires_double(weapon, model_result.distance):
            return true
    return false


## The zones of vehicle `target` that `firing` would strike by shooting it now:
## VehicleRules.Zone -> how many of its models would. Empty for any other target.
## For display and for the computer.
static func zones_struck(firing: SquadState, target: SquadState, los: LineOfSight,
        weapon_choice: WeaponProfile = null) -> Dictionary:
    var zones := {}
    if not target.is_vehicle():
        return zones
    var targets := target_bases(target)
    for model in firing.get_living_models():
        if evaluate_model("", weapon_fired(firing, model, weapon_choice), model.position, firing_base(firing, model), targets,
                los, firing).is_eligible():
            var zone := VehicleRules.zone_facing(target, model.position)
            zones[zone] = zones.get(zone, 0) + 1
    return zones


## `weapon_choice` is the weapon the order names, or null for every model's
## main weapon. With `double_shots`, every Rifle within half range fires them. With
## `any_range`, distance does not matter (ReturnFire).
static func resolve(firing: SquadState, target: SquadState, los: LineOfSight,
        dice: DiceRoller, terrain: TerrainMap = null, weapon_choice: WeaponProfile = null,
        double_shots := false, any_range := false) -> CombatResult:
    var result := CombatResult.new()
    result.attacker_squad = firing
    result.target_squad = target
    result.target_cover = TerrainRules.shot_cover(target, firing, terrain)
    result.target_armor_save = TerrainRules.majority_armor_save(target)
    if target.is_vehicle():
        result.target_rear_armor_save = VehicleRules.armor_save(target, VehicleRules.Zone.REAR)
    result.target_marked = target.is_marked
    result.attacker_linked = firing.is_linked
    result.had_grudge = firing.data.holds_grudge
    # The worst any model needs: what its weapon takes off comes below.
    result.hit_target = CombatModifiers.hit_target(firing, result.target_cover, target) \
        - CombatModifiers.brace_penalty(firing) + CombatModifiers.smoke_penalty(target) + CombatModifiers.jam_penalty(firing) \
        - CombatModifiers.crossfire_bonus(firing, target)
    result.target_smoked = target.is_smoked
    result.attacker_jammed = firing.is_jammed
    result.had_crossfire = CombatModifiers.crossfire_bonus(firing, target) > 0
    result.rerolls_misses = firing.readied == Tactics.Card.CONCENTRATED_FIRE or firing.rerolls_next_shot
    var targets := target_bases(target)
    for model in firing.get_living_models():
        var weapon := weapon_fired(firing, model, weapon_choice)
        var model_result := evaluate_model(model.get_model_name(), weapon,
            firing.get_model_position(model), firing_base(firing, model), targets, los, firing, any_range)
        if target.is_vehicle():
            model_result.zone = VehicleRules.zone_facing(target, model.position)
        if model_result.is_eligible():
            model_result.hit_target = CombatModifiers.hit_target(firing, result.target_cover, target, weapon)
            model_result.is_steady = CombatModifiers.steady_bonus(firing, weapon) > 0
            result.hit_target = mini(result.hit_target, model_result.hit_target)
            if double_shots and fires_double(weapon, model_result.distance):
                model_result.fired_double = true
                model_result.attacks *= 2
            roll_hits(model_result, model_result.hit_target, result.attacker_linked or result.had_grudge, dice, result.rerolls_misses)
            if target.is_vehicle() and firing.readied == Tactics.Card.WEAK_SPOT:
                result.weak_spot = maxi(result.weak_spot, Tactics.WEAK_SPOT_REAR_BONUS \
                    if model_result.zone == VehicleRules.Zone.REAR else Tactics.WEAK_SPOT_BONUS)
        result.model_results.append(model_result)
    _use_sharp_eyes(result, firing, dice)
    firing.rerolls_next_shot = false
    firing.is_jammed = false
    return result
