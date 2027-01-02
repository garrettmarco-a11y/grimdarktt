extends "BotPlayer.gd"
## Shared play of the Objective and Aggressive styles: scores every option and
## takes the best (the first, on a tie). Both shoot what they expect to hurt
## most; subclasses decide where to stand and when to charge or regroup.

const MatchDecisions := preload("MatchDecisions.gd")
const TacticsJudge := preload("TacticsJudge.gd")

## A charge has a fair chance if it arrives on this roll or better (4+: half).
const FAIR_CHARGE_ROLL := 4
## With a second roll (Speed Burst, or an Aura), 5+ is as good: 5 in 9.
const FAIR_BURST_ROLL := 5
## Vehicles, in units of distance to where the style wants to stand: what it is
## worth to repair each system, to face a nearby enemy squad rather than turn
## its back on it, and to stay in a fight it could walk out of.
const REPAIR_VALUES := {VehicleSystems.System.LEGS: 4.0, VehicleSystems.System.WEAPONS: 2.5,
    VehicleSystems.System.PLATING: 2.5}
const FACING_VALUE := 0.75
const FACING_RANGE := 26.0
const FIGHT_VALUE := 3.0
## How near a squad that helps others keeps to them.
const HELPER_DISTANCE := 3.0
## A squad inside a transport gets out once an objective is this many of its own
## moves away, or an enemy is; or once its transport has this many wounds left.
const EXIT_MOVES := 1.0
const EXIT_WOUNDS := 2
## What a wound more from standing still is worth to a squad with Heavy weapons, in
## units of distance to where the style wants to stand; and the part of its shots'
## wounds that it owes to standing still (4+ to hit becomes 3+).
const STILL_VALUE := 4.0
const STILL_SHARE := 0.25
## More than any move or shot is worth.
const LINK_VALUE := 10000.0
## The wounds a shot should be worth before a Probe piece is spent on it.
const PIECE_SHOT := 1.0

## Charge plans prepared for `_prepared_for`: [squad, target, the card ready for the
## squad] -> ChargePlan.
var _charge_plans := {}
var _prepared_for: BotDecision
## The option last prepared, and those of its plans still to be worked out.
var _option_planned := {}
var _plans_to_finish: Array[ChargePlan] = []
## Judges tactics cards.
var _tactics := TacticsJudge.new(self)


func choose(decision: BotDecision) -> int:
    var best := 0
    var best_score := -INF
    for i in decision.options.size():
        var score := score_option(decision, decision.options[i])
        if score > best_score:
            best = i
            best_score = score
    return best


## Only planning a charge is slow. What to plan for `option` is settled at the
## first call for it; the calls that follow only work on those plans.
func prepare(decision: BotDecision, option: Dictionary) -> bool:
    if decision != _prepared_for:
        _prepared_for = decision
        _charge_plans.clear()
        _option_planned = {}
    if not is_same(option, _option_planned):
        _option_planned = option
        _plans_to_finish = _plans_for(decision, option)
    while not _plans_to_finish.is_empty():
        if not _plans_to_finish[0].advance():
            return false
        _plans_to_finish.remove_at(0)
    return true


## The charge plans (_charge_plans, begun here if new) that judging `option`
## needs.
func _plans_for(decision: BotDecision, option: Dictionary) -> Array[ChargePlan]:
    var game := decision.game
    var squad: SquadState
    var targets: Array[SquadState] = []
    if option.type == "charge":
        squad = decision.squad
        if option.target:
            targets = [option.target]
        else:
            targets = ChargeRules.valid_targets(squad, game.battle.get_squads(), game.engagements)
    elif option.type == "activate" and game.turn_manager.current_phase == TurnManager.Phase.CHARGE:
        squad = option.squad
        targets = ChargeRules.valid_targets(squad, game.battle.get_squads(), game.engagements)
    elif option.type == "tactic" and option.use.card == Tactics.Card.ALL_OUT_CHARGE:
        var found: Array[ChargePlan] = []
        found.assign(with_card(option.use.squad, option.use.card, func() -> Array[ChargePlan]:
            return _plans_for(decision, {"type": "charge", "target": null})))
        return found
    var plans: Array[ChargePlan] = []
    for target in targets:
        if not wants_charge(game, squad, target) or not _in_fair_reach(game, squad, target):
            continue
        var key := [squad, target, squad.readied]
        if not _charge_plans.has(key):
            _charge_plans[key] = _begin_fair_charge(game, squad, target)
        plans.append(_charge_plans[key])
    return plans


## Whether to use a campaign's Probe piece now. The computer never holds one; bots that
## play a campaign for its player do. With even odds of losing the unit's next round it waits for a
## shot that matters, a hull that is nearly gone, or the last round.
func wants_piece(game: Main, use: ProbeController.Use) -> bool:
    var is_risky := game.probe.failing_roll >= 3 and game.turn_manager.turn_number < game.round_limit
    match use.kind:
        ProbeController.Kind.REROLL:
            return best_shot(game, use.squad) >= (PIECE_SHOT * 2.0 if is_risky else PIECE_SHOT)
        ProbeController.Kind.JAM:
            return game.turn_manager.current_phase == TurnManager.Phase.SHOOTING and game.activation.is_available(use.target)
        ProbeController.Kind.HEAL:
            return not is_risky or use.squad.get_leader().wounds_remaining == 1
    return not is_risky


func score_option(decision: BotDecision, option: Dictionary) -> float:
    var game := decision.game
    match option.type:
        "place":
            return _facing_score(option, game) - deploy_distance(game, option.squad, option.to)
        "activate":
            return _activation_score(game, option.squad)
        "move":
            return position_score(game, decision.squad, option.to) + _vehicle_move_score(game, decision.squad, option.to,
                option.get("reverse", false))
        "get_in":
            return -INF  # it only uses the transport it starts the match in
        "get_out":
            return LINK_VALUE + position_score(game, decision.squad, option.to) if wants_out(game, decision.squad) else -INF
        "turn":
            return position_score(game, decision.squad, decision.squad.board_position) + _facing_enemies(game,
                decision.squad, decision.squad.board_position, decision.squad.facing_degrees + option.degrees)
        "repair":
            return position_score(game, decision.squad, decision.squad.board_position) + REPAIR_VALUES[option.system] \
                + _facing_enemies(game, decision.squad, decision.squad.board_position, decision.squad.facing_degrees)
        "regroup":
            return INF if wants_regroup(game, decision.squad) else -INF
        "ability":
            return link_value(game, option.use.target) if option.use.ability == SquadModel.Ability.LINK else INF  # it costs nothing
        "piece":
            return INF if wants_piece(game, option.use) else -INF
        "pick":
            return _tactics.pick_score(decision, option.cards)
        "tactic":
            return _tactics.use_score(game, option.use)
        "keep":
            return 0.0
        "strategist":
            # Two shots before the enemy's next do more than two moves.
            return INF if game.turn_manager.current_phase == TurnManager.Phase.SHOOTING else -INF
        "shoot":
            if option.weapon.is_mark:
                return mark_value(game, decision.squad, option.target)
            # Double shots give up the charge, and Assault weapons help it along.
            var hope := charge_hope(game, decision.squad)
            var damage := ranged_damage(game, decision.squad, option.weapon, option.target, option.get("double", true)) \
                * target_weight(game, option.target)
            if decision.squad.readied == Tactics.Card.WEAK_SPOT and option.target.is_vehicle():
                damage *= TacticsJudge.WEAK_SPOT_WEIGHT
            if option.has("double"):
                return damage + (0.0 if option.double else hope.value)
            return damage + (hope.value / 6.0 if option.in_range and option.weapon.type == WeaponProfile.Type.ASSAULT \
                and option.target == hope.target else 0.0)
        "charge":
            return charge_score(game, decision.squad, option.target)
        "target":
            return melee_damage(game, decision.squad, option.target)
        "wound":
            # Spare the leader (the lowest id alive) for its Leadership bonus.
            return option.model_id
        "end":
            # Staying put must be beaten, not matched; so must holding fire.
            if decision.kind != BotDecision.Kind.MOVE:
                return 0.01
            return position_score(game, decision.squad, decision.squad.board_position) + 0.05 \
                + _still_value(game, decision.squad) + _facing_enemies(game,
                decision.squad, decision.squad.board_position, decision.squad.facing_degrees)
    return 0.0


# --- What a style decides ---

## How far `to` is from where this style wants to deploy `squad`.
func deploy_distance(_game: Main, _squad: SquadState, _to: Vector2) -> float:
    return 0.0


## How good it is for `squad`'s leader to stand at `at`.
func position_score(_game: Main, _squad: SquadState, _at: Vector2) -> float:
    return 0.0


## Whether Shaken `squad` should regroup rather than fight on at a penalty.
func wants_regroup(_game: Main, _squad: SquadState) -> bool:
    return true


## Whether charging `target` is worth it if the charge arrives.
func wants_charge(_game: Main, _squad: SquadState, _target: SquadState) -> bool:
    return true


## Above 0.01 to charge.
func charge_score(_game: Main, _squad: SquadState, _target: SquadState) -> float:
    return 0.0


## How much more than its wounds alone hurting `target` is worth.
func target_weight(_game: Main, _target: SquadState) -> float:
    return 1.0


# --- Judging the battlefield ---

## Whether `squad` should get out of its transport now.
func wants_out(game: Main, squad: SquadState) -> bool:
    var transport := squad.transport
    var from := transport.board_position
    var near := transport.get_leader().get_footprint().front_reach() + TransportRules.REACH \
        + MovementRules.allowance_for(squad.data) * EXIT_MOVES
    return VehicleRules.is_immobile(transport) or transport.get_leader().wounds_remaining <= EXIT_WOUNDS \
        or game.relays.wanted().any(func(o: ObjectiveSetup) -> bool: return from.distance_to(o.position) <= near) \
        or enemies_of(game, squad).any(func(e: SquadState) -> bool:
            return ChargeRules.closest_edge_distance(transport, e) <= near)


func enemies_of(game: Main, squad: SquadState) -> Array[SquadState]:
    return game.battle.get_squads().filter(func(s: SquadState) -> bool: return s.get_player() != squad.get_player())


## What not moving is worth to a squad with Heavy weapons that has a shot where it
## stands, and has not moved yet; 0 for any other.
func _still_value(game: Main, squad: SquadState) -> float:
    if not squad.stood_still() or not squad.get_living_models().any(func(model: ModelState) -> bool:
            return model.get_ranged_weapons().any(func(w: WeaponProfile) -> bool: return w.type == WeaponProfile.Type.HEAVY)):
        return 0.0
    return STILL_VALUE * STILL_SHARE * best_shot(game, squad)


## The best charge `squad` might still make this round: {value, target}, half the
## wounds it would cause, as about half such charges arrive; 0 and null without one.
## A rough look: the charge itself is planned only when its turn comes.
func charge_hope(game: Main, squad: SquadState) -> Dictionary:
    var hope := {"value": 0.0, "target": null}
    if not ChargeRules.can_declare_any(squad, game.battle.get_squads(), game.engagements):
        return hope
    for target in enemies_of(game, squad):
        if _in_fair_reach(game, squad, target) and wants_charge(game, squad, target):
            var value := melee_damage(game, squad, target, true) / 2.0
            if value > hope.value:
                hope = {"value": value, "target": target}
    return hope


## Wounds `firing` can expect to take, no more than `target` has left. Its Rifles
## within half range fire twice if `double_shots`. Distance matters unless `any_range`.
func ranged_damage(game: Main, firing: SquadState, weapon: WeaponProfile, target: SquadState, double_shots := true,
        any_range := false) -> float:
    var bases := ShootingRules.target_bases(target)
    var cover := TerrainRules.shot_cover(target, firing, game.terrain)
    var total := 0.0
    for model in firing.get_living_models():
        var fired := ShootingRules.weapon_fired(firing, model, weapon)
        var shot := ShootingRules.evaluate_model("", fired, model.position, model.get_footprint(), bases,
            game.shooting.line_of_sight, firing, any_range)
        if shot.is_eligible():
            total += _expected_wounds(firing, fired, target, model.position, cover) \
                * (2.0 if double_shots and ShootingRules.fires_double(fired, shot.distance) else 1.0)
    return minf(total, _wounds_left(target))


## The same for melee, as if every model of `attacker` could strike; with
## `charging`, as it would strike after charging (a vehicle's ram), and with
## `charged`, as it would after being charged: both add its Pistols.
func melee_damage(_game: Main, attacker: SquadState, target: SquadState, charging := false, charged := false) -> float:
    var total := 0.0
    for model in attacker.get_living_models():
        var weapon := model.get_charge_weapon() if charging else model.get_melee_weapon()
        if AssaultRules.is_melee_weapon(weapon):
            total += _expected_wounds(attacker, weapon, target, model.position)
            if (charging or charged or attacker.clashed_this_turn()) and model.get_pistol():
                total += _expected_wounds(attacker, model.get_pistol(), target, model.position, TerrainPiece.Cover.NONE, true)
    return minf(total, _wounds_left(target))


## What `judge` returns while `card` is ready for `squad`: what playing it would be
## worth. The squad is left as it was.
func with_card(squad: SquadState, card: Tactics.Card, judge: Callable) -> Variant:
    var before := squad.readied
    squad.readied = card
    var judged: Variant = judge.call()
    squad.readied = before
    return judged


## The most `squad` can expect to cause with one shot now.
func best_shot(game: Main, squad: SquadState) -> float:
    var best := 0.0
    for target in game.shooting.valid_targets(squad):
        for weapon in game.shooting.weapon_options(squad):
            best = maxf(best, ranged_damage(game, squad, weapon, target))
    return best


## What marking `target` is worth: more the more of the player's squads are near
## enough to use it.
func mark_value(game: Main, squad: SquadState, target: SquadState) -> float:
    var value := 0.1
    for friend in game.battle.get_squads():
        if friend != squad and friend.get_player() == squad.get_player():
            value += friend.get_model_count() / maxf(ChargeRules.closest_edge_distance(friend, target), 1.0)
    return value


## Linking costs nothing, so it is always worth doing: most for the Frame that
## can expect to cause the most against one enemy squad this round.
func link_value(game: Main, frame: SquadState) -> float:
    var most := 0.0
    var weapon: WeaponProfile = frame.get_leader().get_weapon()
    for enemy in game.battle.get_squads():
        if enemy.get_player() == frame.get_player():
            continue
        var gap := ChargeRules.closest_edge_distance(frame, enemy)
        if weapon and gap <= weapon.range + frame.movement_allowance:
            most = maxf(most, _expected_wounds(frame, weapon, enemy, frame.board_position))
        if gap <= FAIR_CHARGE_ROLL + frame.movement_allowance:
            most = maxf(most, melee_damage(game, frame, enemy))
    return LINK_VALUE + most


## For a squad whose abilities or marks help others: minus how far `at` is
## from beside the nearest of them. INF for any other squad, or with nobody
## left to help.
func helper_score(game: Main, squad: SquadState, at: Vector2) -> float:
    if not AbilityRules.helps_others(squad) and not AbilityRules.marks(squad):
        return INF
    var nearest := INF
    var crew := AbilityRules.has(squad, SquadModel.Ability.REPAIR) or AbilityRules.has(squad, SquadModel.Ability.LINK)
    for friend in game.battle.get_squads():
        if AbilityRules.is_friendly_frame(squad, friend) if crew else friend != squad and AbilityRules.same_faction(friend, squad) \
                and not AbilityRules.helps_others(friend) and not AbilityRules.marks(friend):
            nearest = minf(nearest, at.distance_to(friend.board_position))
    return INF if nearest == INF else -maxf(nearest - HELPER_DISTANCE, 0.0)


## The roll on which a charge by `squad` must arrive to have a fair chance.
func _fair_roll(game: Main, squad: SquadState) -> int:
    return FAIR_BURST_ROLL if AbilityRules.rerolls_charge(squad, game.battle.get_squads()) else FAIR_CHARGE_ROLL


## Whether the charge would arrive on a fair roll (_fair_roll).
func has_fair_charge(game: Main, squad: SquadState, target: SquadState) -> bool:
    if not _in_fair_reach(game, squad, target):
        return false
    var plan: ChargePlan = _charge_plans.get([squad, target, squad.readied])
    if plan == null:
        plan = _begin_fair_charge(game, squad, target)
    while not plan.advance():
        pass
    return plan.succeeds()


## Planning a charge is slow, so skip those too far even in a straight line.
func _in_fair_reach(game: Main, squad: SquadState, target: SquadState) -> bool:
    return ChargeRules.closest_edge_distance(squad, target) \
        <= ChargeRules.charge_distance(squad, _fair_roll(game, squad), target) + 0.01


func _begin_fair_charge(game: Main, squad: SquadState, target: SquadState) -> ChargePlan:
    return ChargePlan.begin(squad, target, ChargeRules.charge_distance(squad, _fair_roll(game, squad), target),
        game.battle.get_squads(), game.terrain, game.game_board.board_size)


## `from` is where the attacking model stands, which decides the zone of a
## vehicle it strikes. `cover` is the target's, which only a shot meets.
func _expected_wounds(attacker: SquadState, weapon: WeaponProfile, target: SquadState, from: Vector2,
        cover := TerrainPiece.Cover.NONE, as_pistol := false) -> float:
    var attacks := 1 if as_pistol else weapon.attacks + (Tactics.FURY_ATTACKS if attacker.is_furious and weapon.range <= 0.0 else 0)
    var toughness := target.data.profile.toughness
    var armor_save := TerrainRules.majority_armor_save(target)
    if target.is_vehicle():
        var zone := VehicleRules.zone_facing(target, from)
        toughness = VehicleRules.toughness(target, zone)
        armor_save = VehicleRules.armor_save(target, zone)
    var hit := _chance(CombatModifiers.hit_target(attacker, cover, target, weapon)) * (7.0 / 6.0 if attacker.is_linked else 1.0)
    if attacker.readied == Tactics.Card.CONCENTRATED_FIRE and weapon.range > 0.0:
        hit += (1.0 - hit) * hit
    var wound := _chance(DamageRules.wound_target(CombatModifiers.strength(attacker, weapon, weapon.range <= 0.0 or as_pistol), toughness))
    var save_target := DamageRules.save_target(armor_save, weapon.armor_piercing,
        TerrainRules.cover_save_bonus(cover))
    var save := _chance(save_target) if DamageRules.can_be_saved(save_target) else 0.0
    var wounds_lost := DamageRules.average_wounds_lost(weapon,
        target.get_living_models().map(func(m: ModelState) -> int: return m.wounds_remaining))
    if weapon.is_rending:
        # One wound roll in six is Rending, and any 6 wounds.
        var rending_target := DamageRules.save_target(armor_save, DamageRules.RENDING_AP,
            TerrainRules.cover_save_bonus(cover))
        var rending_save := _chance(rending_target) if DamageRules.can_be_saved(rending_target) else 0.0
        return attacks * hit * ((wound - 1.0 / 6.0) * (1.0 - save) + (1.0 - rending_save) / 6.0) * wounds_lost
    return attacks * hit * wound * (1.0 - save) * wounds_lost


## Chance of a D6 rolling `target` or more.
func _chance(target: int) -> float:
    return clampf((7 - target) / 6.0, 0.0, 1.0)


func _wounds_left(squad: SquadState) -> float:
    var total := 0
    for model in squad.get_living_models():
        total += model.wounds_remaining
    return total


## Up to 1 for a formation facing the middle of the battlefield.
func _facing_score(option: Dictionary, game: Main) -> float:
    var facing := Vector2.from_angle(deg_to_rad(DeploymentRules.facing_degrees(option.steps)))
    return facing.dot(option.to.direction_to(game.game_board.board_size / 2.0))


## What moving a vehicle to `to` is worth besides the place itself: it ends
## facing that way (away from it in `reverse`), and may walk out of a fight. One
## that rams loses nothing by leaving: it fights well only when it charges. 0 for
## any other squad.
func _vehicle_move_score(game: Main, squad: SquadState, to: Vector2, reverse := false) -> float:
    if not squad.is_vehicle():
        return 0.0
    var score := _facing_enemies(game, squad, to, VehicleRules.facing_for(squad, to, reverse))
    if VehicleRules.is_agile(squad):
        # It keeps its facing, but may turn for nothing once it is there.
        score = _facing_enemies(game, squad, to, squad.facing_degrees)
        for degrees in MatchDecisions.TURNS:
            score = maxf(score, _facing_enemies(game, squad, to, squad.facing_degrees + degrees))
    if AssaultRules.is_melee_weapon(squad.get_leader().get_melee_weapon()) \
            and not squad.data.vehicle.has_breakaway and squad.data.vehicle.ram_weapon == null and ChargeRules.in_enemy_contact(squad, game.battle.get_squads()):
        score -= FIGHT_VALUE
    return score


## Minus FACING_VALUE for every nearby enemy squad that would stand behind
## vehicle `squad` at `at`, facing `facing`. 0 for any other squad.
func _facing_enemies(game: Main, squad: SquadState, at: Vector2, facing: float) -> float:
    if not squad.is_vehicle():
        return 0.0
    var score := 0.0
    for enemy in enemies_of(game, squad):
        var away := enemy.board_position - at
        if away.length() <= FACING_RANGE and absf(VehicleRules.angle_between(facing, rad_to_deg(away.angle()))) \
                > 180.0 - squad.data.vehicle.rear_arc_degrees / 2.0:
            score -= FACING_VALUE
    return score


## Best-placed squads move first, out of the others' way; the biggest shots
## and most promising charges go first.
func _activation_score(game: Main, squad: SquadState) -> float:
    match game.turn_manager.current_phase:
        TurnManager.Phase.MOVEMENT:
            if squad.transport:
                # Out before the transport moves, or wait to see where it goes.
                return LINK_VALUE if wants_out(game, squad) else -LINK_VALUE
            return position_score(game, squad, squad.board_position)
        TurnManager.Phase.SHOOTING:
            # A mark helps every shot that follows it.
            return INF if AbilityRules.marks(squad) and not game.shooting.valid_targets(squad).is_empty() \
                else best_shot(game, squad)
    var best := 0.0
    for target in ChargeRules.valid_targets(squad, game.battle.get_squads(), game.engagements):
        best = maxf(best, charge_score(game, squad, target))
    return best
