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
    return 0.0


## Every squad of `player`'s, deployed or not.
static func _army(game: Main, player: int) -> Array[SquadState]:
    var army: Array[SquadState] = game.deployment.get_pending(player)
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
    return 0.0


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
