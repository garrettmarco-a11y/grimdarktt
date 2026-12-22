extends "BotPlayer.gd"
## Shared play of the Objective and Aggressive styles: scores every option and
## takes the best (the first, on a tie). Both shoot what they expect to hurt
## most; subclasses decide where to stand and when to charge or regroup.

## A charge has a fair chance if it arrives on this roll or better (4+: half).
const FAIR_CHARGE_ROLL := 4

## Charge plans prepared for `_prepared_for`: [squad, target] -> ChargePlan.
var _charge_plans := {}
var _prepared_for: BotDecision


func choose(decision: BotDecision) -> int:
    var best := 0
    var best_score := -INF
    for i in decision.options.size():
        var score := score_option(decision, decision.options[i])
        if score > best_score:
            best = i
            best_score = score
    return best


## Only planning a charge is slow.
func prepare(decision: BotDecision, option: Dictionary) -> bool:
    if decision != _prepared_for:
        _prepared_for = decision
        _charge_plans.clear()
    var game := decision.game
    var squad: SquadState
    var targets: Array[SquadState] = []
    if option.type == "charge":
        squad = decision.squad
        targets = [option.target]
    elif option.type == "activate" and game.turn_manager.current_phase == TurnManager.Phase.CHARGE:
        squad = option.squad
        targets = ChargeRules.valid_targets(squad, game.battle.get_squads(), game.engagements)
    for target in targets:
        if not wants_charge(game, squad, target) or not _in_fair_reach(squad, target):
            continue
        var key := [squad, target]
        if not _charge_plans.has(key):
            _charge_plans[key] = _begin_fair_charge(game, squad, target)
        if not _charge_plans[key].advance():
            return false
    return true


func score_option(decision: BotDecision, option: Dictionary) -> float:
    var game := decision.game
    match option.type:
        "place":
            return _facing_score(option, game) - deploy_distance(game, option.squad, option.to)
        "activate":
            return _activation_score(game, option.squad)
        "move":
            return position_score(game, decision.squad, option.to)
        "regroup":
            return INF if wants_regroup(game, decision.squad) else -INF
        "shoot":
            return ranged_damage(game, decision.squad, option.weapon, option.target)
        "charge":
            return charge_score(game, decision.squad, option.target)
        "target":
            return melee_damage(game, decision.squad, option.target)
        "wound":
            # Spare the leader (the lowest id alive) for its Leadership bonus.
            return option.model_id
        "end":
            # Staying put must be beaten, not matched; so must holding fire.
            return position_score(game, decision.squad, decision.squad.board_position) + 0.05 \
                if decision.kind == BotDecision.Kind.MOVE else 0.01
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


# --- Judging the battlefield ---

func enemies_of(game: Main, squad: SquadState) -> Array[SquadState]:
    return game.battle.get_squads().filter(func(s: SquadState) -> bool: return s.get_player() != squad.get_player())


## Unsaved wounds `firing` can expect to cause, no more than `target` has left.
func ranged_damage(game: Main, firing: SquadState, weapon: WeaponProfile, target: SquadState) -> float:
    var bases := ShootingRules.target_bases(target)
    var total := 0.0
    for model in firing.get_living_models():
        var fired := model.get_weapon_for(weapon)
        if ShootingRules.evaluate_model("", fired, model.position, model.get_base_radius(), bases,
                game.shooting.line_of_sight).is_eligible():
            total += _expected_wounds(game, firing, fired, target)
    return minf(total, _wounds_left(target))


## The same for melee, as if every model of `attacker` could strike.
func melee_damage(game: Main, attacker: SquadState, target: SquadState) -> float:
    var total := 0.0
    for model in attacker.get_living_models():
        if AssaultRules.is_melee_weapon(model.get_melee_weapon()):
            total += _expected_wounds(game, attacker, model.get_melee_weapon(), target)
    return minf(total, _wounds_left(target))


## The most `squad` can expect to cause with one shot now.
func best_shot(game: Main, squad: SquadState) -> float:
    var best := 0.0
    for target in game.shooting.valid_targets(squad):
        for weapon in game.shooting.weapon_options(squad):
            best = maxf(best, ranged_damage(game, squad, weapon, target))
    return best


## Whether the charge would arrive on a roll of FAIR_CHARGE_ROLL.
func has_fair_charge(game: Main, squad: SquadState, target: SquadState) -> bool:
    if not _in_fair_reach(squad, target):
        return false
    var plan: ChargePlan = _charge_plans.get([squad, target])
    if plan == null:
        plan = _begin_fair_charge(game, squad, target)
    while not plan.advance():
        pass
    return plan.succeeds()


## Planning a charge is slow, so skip those too far even in a straight line.
func _in_fair_reach(squad: SquadState, target: SquadState) -> bool:
    return ChargeRules.closest_edge_distance(squad, target) \
        <= ChargeRules.charge_distance(squad, FAIR_CHARGE_ROLL) + 0.01


func _begin_fair_charge(game: Main, squad: SquadState, target: SquadState) -> ChargePlan:
    return ChargePlan.begin(squad, target, ChargeRules.charge_distance(squad, FAIR_CHARGE_ROLL),
        game.battle.get_squads(), game.terrain, game.game_board.board_size)


func _expected_wounds(game: Main, attacker: SquadState, weapon: WeaponProfile, target: SquadState) -> float:
    var cover := TerrainRules.squad_cover(target, game.terrain)
    var hit := _chance(CombatModifiers.hit_target(attacker, cover))
    var wound := _chance(DamageRules.wound_target(weapon.strength, target.data.profile.toughness))
    var save_target := DamageRules.save_target(TerrainRules.majority_armor_save(target), weapon.armor_piercing,
        TerrainRules.cover_save_bonus(cover))
    var save := _chance(save_target) if DamageRules.can_be_saved(save_target) else 0.0
    return weapon.attacks * hit * wound * (1.0 - save)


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


## Best-placed squads move first, out of the others' way; the biggest shots
## and most promising charges go first.
func _activation_score(game: Main, squad: SquadState) -> float:
    match game.turn_manager.current_phase:
        TurnManager.Phase.MOVEMENT:
            return position_score(game, squad, squad.board_position)
        TurnManager.Phase.SHOOTING:
            return best_shot(game, squad)
    var best := 0.0
    for target in ChargeRules.valid_targets(squad, game.battle.get_squads(), game.engagements):
        best = maxf(best, charge_score(game, squad, target))
    return best
