extends RefCounted
## How a computer player (TacticalBot) picks its tactics cards and when it plays
## them. It looks only at the battlefield and both armies, never at what the other
## player holds. A card's use is worth playing if it scores above 0, and is kept
## otherwise; for a card played during the squad's own activation the score is then
## above that of every other order, so it comes first.

const BotDecision := preload("BotDecision.gd")

## More than any order is worth (TacticalBot.LINK_VALUE), but for an ability.
const FIRST := 100000.0
## How far chance moves a card's value when picking, so that the computer does not
## always bring the same three.
const PICK_CHANCE := 0.8
## The least a card must add to be played: wounds, for the cards that add or prevent
## them. In the last two rounds LATE of that will do, as it cannot be kept for long.
const WORTH_WOUNDS := 0.8
const LATE := 0.4
## Part of its models a squad must have left to spend a Morale card on.
const WORTH_STRENGTH := 0.5
## How much more a shot at a vehicle is worth with Weak Spot ready.
const WEAK_SPOT_WEIGHT := 2.0
## Field Repairs: how much nearer to where it wants to be the vehicle must get.
const WORTH_MOVE := 2.0
## Crossfire Grid adds little to any shot; Opening Volley is for round 1 or never.
const WORTH_FEW_WOUNDS := 0.35
const WORTH_OPENING := 0.15
## Through the Gaps: how much further the squad must get.
const WORTH_GROUND := 2.0
## Hardened Shells: how near an enemy must be to threaten the squad.
const THREAT_RANGE := 18.0
## Command Override: how many squads it must steady.
const WORTH_SQUADS := 0.9
## Scramble the Relays: how much better placed the computer must be at what may score
## instead (_hold_on).
const WORTH_RELAY := 0.5
## Alter Surge: what being rid of damage to each system is worth, and what is enough.
const SURGE_VALUES := {VehicleSystems.System.LEGS: 1.0, VehicleSystems.System.WEAPONS: 0.7, VehicleSystems.System.PLATING: 0.5}
const WORTH_SURGE := 0.6
## Storm the Objective: the least chance that the second roll arrives.
const WORTH_CHANCE := 0.2

## The TacticalBot it judges for, which owns it.
var _owner: WeakRef
## Each card's value for the pick being judged.
var _values := {}
var _valued_for: BotDecision


func _init(bot: RefCounted) -> void:
    _owner = weakref(bot)


func pick_score(decision: BotDecision, cards: Array) -> float:
    if decision != _valued_for:
        _valued_for = decision
        _values.clear()
        for card in decision.game.tactics.available(decision.player):
            _values[card] = card_value(decision.game, decision.player, card) + _owner.get_ref().rng.randf() * PICK_CHANCE
    return cards.reduce(func(total: float, card: Tactics.Card) -> float: return total + _values[card], 0.0)


## How well `card` suits `player`'s army against the other: 0 for no use at all, 1
## for plenty.
func card_value(game: Main, player: int, card: Tactics.Card) -> float:
    var own := _army(game, player)
    var foes := _army(game, TurnManager.other_player(player))
    match card:
        Tactics.Card.FORCED_MARCH:
            return _share(own, func(s: SquadState) -> bool: return not s.is_vehicle()) * 0.6 \
                + _share(own, func(s: SquadState) -> bool: return not s.is_vehicle() and ShootingRules.has_assault_weapon(s)) * 0.4
        Tactics.Card.FIELD_REPAIRS:
            return _share(own, _is_vehicle) * 1.2
        Tactics.Card.CONCENTRATED_FIRE:
            return _share(own, _shoots)
        Tactics.Card.WEAK_SPOT:
            return _share(foes, _is_vehicle) * 1.5
        Tactics.Card.HOLD_THE_LINE, Tactics.Card.RALLY_CRY:
            return _share(own, func(s: SquadState) -> bool: return s.tests_morale())
        Tactics.Card.ALL_OUT_CHARGE:
            return _share(own, _fights)
        Tactics.Card.PRESS_THE_ADVANTAGE:
            return _share(own, _fights) * 0.7
        Tactics.Card.SMOKE:
            return _share(own, func(s: SquadState) -> bool: return not s.is_vehicle()) * _share(foes, _shoots)
        Tactics.Card.BRACE:
            return _share(foes, _fights)
        Tactics.Card.STAND_YOUR_GROUND:
            return _share(own, func(s: SquadState) -> bool: return s.tests_morale()) * 0.9
        Tactics.Card.THROUGH_THE_GAPS:
            return _share(own, func(s: SquadState) -> bool: return not s.is_vehicle() and not s.ignores_difficult_ground()) * 0.7
        Tactics.Card.OPENING_VOLLEY:
            return _share(own, _shoots) * 0.9
        Tactics.Card.STORM_THE_OBJECTIVE:
            return _share(own, _fights) * 0.9
        Tactics.Card.SCRAMBLE_THE_RELAYS:
            return 0.8
        Tactics.Card.ANCESTORS_FURY:
            return _share(own, func(s: SquadState) -> bool: return not s.is_vehicle() and s.get_starting_model_count() > 2)
        Tactics.Card.SNARES:
            return _share(foes, _fights) * 1.2
        Tactics.Card.CAUSTIC_BLOOD:
            return 0.3 + _share(foes, _fights) * 0.5
        Tactics.Card.HARDENED_SHELLS:
            return _share(own, func(s: SquadState) -> bool: return s.can_adapt() or s.data.adapts_to_wounds)
        Tactics.Card.CROSSFIRE_GRID:
            return _share(own, _shoots) * 0.9
        Tactics.Card.COMMAND_OVERRIDE:
            return _share(own, func(s: SquadState) -> bool: return s.tests_morale()) if own.any(
                func(s: SquadState) -> bool: return s.is_commander()) else 0.0
        Tactics.Card.ALTER_SURGE:
            return minf(_share(own, func(s: SquadState) -> bool: return s.is_vehicle() and s.data.vehicle.is_frame) * 2.0, 1.0)
        Tactics.Card.HIT_AND_RUN:
            return _share(own, _shoots) * 0.8
    return 0.0


## Every squad of `player`'s, deployed or not.
static func _army(game: Main, player: int) -> Array[SquadState]:
    var army: Array[SquadState] = game.deployment.get_pending(player)
    army.append_array(game.deployment.get_waiting(player))
    for squad in game.battle.get_all_squads():
        if squad.get_player() == player:
            army.append(squad)
    return army


static func _share(army: Array[SquadState], of: Callable) -> float:
    return float(army.filter(of).size()) / army.size() if not army.is_empty() else 0.0


static func _is_vehicle(squad: SquadState) -> bool:
    return squad.is_vehicle()


static func _shoots(squad: SquadState) -> bool:
    return not AbilityRules.marks(squad) and squad.get_living_models().any(func(model: ModelState) -> bool:
        return not model.get_ranged_weapons().is_empty())


## Whether close combat is what `squad` is for: most of its models strike more than once, or hard.
static func _fights(squad: SquadState) -> bool:
    var strikers := squad.get_living_models().filter(func(model: ModelState) -> bool:
        var weapon := model.get_melee_weapon()
        return AssaultRules.is_melee_weapon(weapon) and (weapon.attacks > 1 or weapon.armor_piercing != 0 or weapon.is_rending))
    return strikers.size() * 2 > squad.get_model_count()


## Above 0 to play `use` now.
func use_score(game: Main, use: TacticsController.Use) -> float:
    var worth := _use_worth(game, use)
    if game.tactics.question:
        return worth
    return FIRST + worth if worth > 0.0 else -INF


func _use_worth(game: Main, use: TacticsController.Use) -> float:
    var bot = _owner.get_ref()
    var squad := use.squad
    match use.card:
        Tactics.Card.FORCED_MARCH:
            return 1.0 if _march_arrives(game, squad) else 0.0
        Tactics.Card.FIELD_REPAIRS:
            return _move_gain(game, squad, MovementRules.allowance_for(squad.data) * VehicleRules.movement_factor(squad)) \
                - WORTH_MOVE * _patience(game)
        Tactics.Card.CONCENTRATED_FIRE:
            return bot.with_card(squad, use.card, func() -> float: return bot.best_shot(game, squad)) \
                - bot.best_shot(game, squad) - WORTH_WOUNDS * _patience(game)
        Tactics.Card.WEAK_SPOT:
            return _best_vehicle_shot(game, squad) - WORTH_WOUNDS * _patience(game)
        Tactics.Card.HOLD_THE_LINE, Tactics.Card.RALLY_CRY:
            # The strongest squad first, and a Broken one before a Shaken one.
            var strength := float(squad.get_model_count()) / squad.get_starting_model_count()
            return strength + _wounds(squad) / 100.0 - WORTH_STRENGTH * _patience(game) \
                + (0.5 if squad.morale_status == SquadState.MoraleStatus.BROKEN else 0.0)
        Tactics.Card.ALL_OUT_CHARGE:
            # For a charge that is good only with it.
            var best := _best_charge(game, squad)
            return bot.with_card(squad, use.card, func() -> float: return _best_charge(game, squad)) if best <= 0.01 else 0.0
        Tactics.Card.PRESS_THE_ADVANTAGE:
            if game.turn_manager.turn_number >= game.round_limit:
                return 0.0
            return float(squad.get_model_count()) / squad.get_starting_model_count() - WORTH_STRENGTH * _patience(game)
        Tactics.Card.SMOKE:
            var weapon := game.shooting.get_selected_weapon(use.enemy)
            var open: float = bot.ranged_damage(game, use.enemy, weapon, squad)
            squad.is_smoked = true
            var hidden: float = bot.ranged_damage(game, use.enemy, weapon, squad)
            squad.is_smoked = false
            return open - hidden - WORTH_WOUNDS * _patience(game)
        Tactics.Card.BRACE:
            var struck: float = bot.melee_damage(game, use.enemy, squad, true)
            use.enemy.is_braced_against = true
            var braced: float = bot.melee_damage(game, use.enemy, squad, true)
            use.enemy.is_braced_against = false
            return struck - braced - WORTH_WOUNDS * _patience(game)
        Tactics.Card.STAND_YOUR_GROUND:
            var threatened: bool = bot.enemies_of(game, squad).any(func(enemy: SquadState) -> bool:
                return ChargeRules.closest_edge_distance(enemy, squad) <= ChargeRules.max_charge_distance(enemy, squad))
            return _strength(squad) - WORTH_STRENGTH * _patience(game) if threatened else 0.0
        Tactics.Card.THROUGH_THE_GAPS:
            return _ground_gain(game, squad)
        Tactics.Card.OPENING_VOLLEY:
            return bot.with_card(squad, use.card, func() -> float: return bot.best_shot(game, squad)) \
                - bot.best_shot(game, squad) - WORTH_OPENING
        Tactics.Card.STORM_THE_OBJECTIVE:
            return _charge_chance(squad, use.enemy, Tactics.STORM_BONUS) - WORTH_CHANCE * _patience(game)
        Tactics.Card.SCRAMBLE_THE_RELAYS:
            var choices := game.relays.replacements_for(use.relay)
            var others: float = choices.reduce(func(total: float, relay: ObjectiveSetup) -> float:
                return total + _hold_on(game, use.player, relay), 0.0) / choices.size()
            return others - _hold_on(game, use.player, use.relay) - WORTH_RELAY * _patience(game)
        Tactics.Card.ANCESTORS_FURY:
            var calm: float = bot.melee_damage(game, squad, use.enemy)
            squad.is_furious = true
            var furious: float = bot.melee_damage(game, squad, use.enemy)
            squad.is_furious = false
            return furious - calm - WORTH_WOUNDS * _patience(game)
        Tactics.Card.SNARES:
            var free := _charge_chance(use.enemy, squad)
            var least := Tactics.WEAK_SNARES_MIN if squad.is_below_half_strength() else Tactics.SNARES_MIN
            var most := Tactics.WEAK_SNARES_MAX if squad.is_below_half_strength() else Tactics.SNARES_MAX
            var snared := 0.0
            for off in range(least, most + 1):
                snared += _charge_chance(use.enemy, squad, -off) / (most - least + 1)
            return (free - snared) * bot.melee_damage(game, use.enemy, squad, true) - WORTH_WOUNDS * _patience(game)
        Tactics.Card.CAUSTIC_BLOOD:
            var save := TerrainRules.majority_armor_save(use.enemy)
            var unsaved := (save - 1) / 6.0 if DamageRules.can_be_saved(save) else 1.0
            return use.lost / 2.0 * unsaved - WORTH_WOUNDS * _patience(game)
        Tactics.Card.HARDENED_SHELLS:
            var near: bool = bot.enemies_of(game, squad).any(func(enemy: SquadState) -> bool:
                return ChargeRules.closest_edge_distance(enemy, squad) <= THREAT_RANGE)
            return _strength(squad) - WORTH_STRENGTH * _patience(game) if near else 0.0
        Tactics.Card.CROSSFIRE_GRID:
            return _crossfire_gain(game, use) - WORTH_FEW_WOUNDS * _patience(game)
        Tactics.Card.COMMAND_OVERRIDE:
            return use.steadied.size() - WORTH_SQUADS * _patience(game)
        Tactics.Card.ALTER_SURGE:
            var relief := 0.0
            for system: VehicleSystems.System in SURGE_VALUES:
                if squad.systems.severity_of(system) in [VehicleSystems.Severity.MINOR, VehicleSystems.Severity.MAJOR]:
                    relief += SURGE_VALUES[system]
            return relief - WORTH_SURGE * _patience(game)
        Tactics.Card.HIT_AND_RUN:
            if squad.is_vehicle() and squad.data.vehicle.fires_every_gun and game.shooting.has_target_in_range(squad):
                return 0.0  # its other gun comes first
            return _move_gain(game, squad, MovementRules.allowance_for(squad.data) * VehicleRules.movement_factor(squad)
                * Tactics.RUN_FACTOR) - bot.charge_hope(game, squad).value - WORTH_MOVE * _patience(game)
    return 0.0


## The strongest squad first.
static func _strength(squad: SquadState) -> float:
    return float(squad.get_model_count()) / squad.get_starting_model_count() + _wounds(squad) / 100.0


## The chance that `charger` would reach `target` with one roll and `more` added to it,
## in a straight line.
static func _charge_chance(charger: SquadState, target: SquadState, more := 0) -> float:
    var gap := ChargeRules.gap_once_turned(charger, target) + ChargeRules.turn_cost_towards(charger, target)
    var arrives := range(1, ChargeRules.MAX_ROLL + 1).filter(func(roll: int) -> bool:
        return ChargeRules.charge_distance(charger, roll + more, target) + MovementRules.EPSILON >= gap)
    return arrives.size() / float(ChargeRules.MAX_ROLL)


## How much further `squad` would get towards the nearest objective it is not at yet if
## difficult ground cost it nothing extra, beyond what is enough to spend a card on.
func _ground_gain(game: Main, squad: SquadState) -> float:
    if not ObjectiveRules.is_eligible(squad) or squad.morale_restricted_this_turn or game.tactics.is_at_objective(squad):
        return 0.0
    var from := squad.board_position
    var nearest: ObjectiveSetup = null
    for objective in game.relays.wanted():
        if nearest == null or from.distance_to(objective.position) < from.distance_to(nearest.position):
            nearest = objective
    if nearest == null:
        return 0.0
    var to := from + (nearest.position - from).limit_length(squad.get_remaining_movement())
    return game.movement.order_cost(squad, to) - from.distance_to(to) - WORTH_GROUND * _patience(game)


## How well placed `player` is to hold `relay` next round against the other: each
## squad counts for less the more moves it is away.
func _hold_on(game: Main, player: int, relay: ObjectiveSetup) -> float:
    var total := 0.0
    for squad in game.battle.get_squads():
        if ObjectiveRules.is_eligible(squad):
            var moves := maxf(squad.board_position.distance_to(relay.position) - relay.control_radius, 0.0) \
                / maxf(MovementRules.allowance_for(squad.data), 1.0)
            total += (1.0 if squad.get_player() == player else -1.0) * maxf(1.0 - moves / 2.0, 0.0)
    return total


## The most wounds Crossfire Grid would add for a squad still to shoot.
func _crossfire_gain(game: Main, use: TacticsController.Use) -> float:
    var bot = _owner.get_ref()
    var best := 0.0
    for other in game.battle.get_squads():
        if other.get_player() != use.player or not game.activation.is_available(other) or AbilityRules.marks(other):
            continue
        for weapon in game.shooting.weapon_options(other):
            var before: float = bot.ranged_damage(game, other, weapon, use.enemy)
            use.enemy.crossfire_from = use.squad
            best = maxf(best, bot.ranged_damage(game, other, weapon, use.enemy) - before)
            use.enemy.crossfire_from = null
    return best


## How much of its usual worth a card must show: less when the match is nearly over.
static func _patience(game: Main) -> float:
    return LATE if game.turn_manager.turn_number >= game.round_limit - 1 else 1.0


## Whether the least a forced march adds would take `squad` to an objective that it
## cannot reach otherwise, without giving up a good shot or charge for it.
func _march_arrives(game: Main, squad: SquadState) -> bool:
    var bot = _owner.get_ref()
    if not ObjectiveRules.is_eligible(squad) or squad.morale_restricted_this_turn \
            or bot.charge_hope(game, squad).target != null:
        return false
    if not ShootingRules.has_assault_weapon(squad) and bot.best_shot(game, squad) > WORTH_WOUNDS:
        return false
    var reach := squad.get_remaining_movement()
    var gaps := game.relays.wanted().map(func(objective: ObjectiveSetup) -> float:
        return squad.board_position.distance_to(objective.position) - objective.control_radius)
    return gaps.all(func(gap: float) -> bool: return gap > reach) \
        and gaps.any(func(gap: float) -> bool: return gap <= reach + Tactics.MARCH_MIN)


## How much better a place vehicle `squad` could drive to with `reach` than where it
## stands.
func _move_gain(game: Main, squad: SquadState, reach: float) -> float:
    var bot = _owner.get_ref()
    var from := squad.board_position
    var here: float = bot.position_score(game, squad, from)
    var best := here
    var places := game.objectives.map(func(objective: ObjectiveSetup) -> Vector2: return objective.position)
    places.append_array(bot.enemies_of(game, squad).map(func(enemy: SquadState) -> Vector2: return enemy.board_position))
    for place: Vector2 in places:
        best = maxf(best, bot.position_score(game, squad,
            from + (place - from).limit_length(maxf(reach - VehicleRules.turn_cost_to(squad, place), 0.0))))
    return best - here


func _best_vehicle_shot(game: Main, squad: SquadState) -> float:
    var best := 0.0
    for target in game.shooting.valid_targets(squad).filter(_is_vehicle):
        for weapon in game.shooting.weapon_options(squad):
            best = maxf(best, _owner.get_ref().ranged_damage(game, squad, weapon, target))
    return best


func _best_charge(game: Main, squad: SquadState) -> float:
    var best := 0.0
    for target in ChargeRules.valid_targets(squad, game.battle.get_squads(), game.engagements):
        best = maxf(best, _owner.get_ref().charge_score(game, squad, target))
    return best


static func _wounds(squad: SquadState) -> int:
    return squad.get_living_models().reduce(func(total: int, model: ModelState) -> int: return total + model.wounds_remaining, 0)
