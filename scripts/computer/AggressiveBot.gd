extends "TacticalBot.gd"
## Closes with the nearest enemy and charges whenever it has a fair chance of
## arriving. Long-range squads close only to STAND_OFF, except a vehicle that can
## still fight in melee. Where objectives score in pairs, it prefers enemies
## standing at a live one.

const LONG_RANGE := 24.0
const STAND_OFF := 12.0
## What an enemy at a live relay is worth: this much nearer than it is, and this
## many times the wounds.
const RELAY_DISTANCE := 6.0
const RELAY_WEIGHT := 1.5


func deploy_distance(game: Main, _squad: SquadState, to: Vector2) -> float:
    return to.distance_to(game.game_board.board_size / 2.0)


func position_score(game: Main, squad: SquadState, at: Vector2) -> float:
    var helping := helper_score(game, squad, at)
    if helping != INF:
        return helping
    # The best enemy to close with: the nearest, or one worth going further for.
    var closing := -INF
    for enemy in enemies_of(game, squad):
        var nearest := INF
        for model in enemy.get_living_models():
            nearest = minf(nearest, at.distance_to(model.position))
        closing = maxf(closing, (RELAY_DISTANCE if holds_live_relay(game, enemy) else 0.0) \
            - maxf(nearest - _wanted_distance(squad), 0.0))
    var to_objective := INF
    for objective in game.relays.wanted():
        to_objective = minf(to_objective, at.distance_to(objective.position))
    if to_objective == INF:
        to_objective = 0.0
    if closing == -INF:
        return -to_objective
    # A light pull towards objectives, so that a won fight is worth something.
    return closing - 0.2 * to_objective


func charge_score(game: Main, squad: SquadState, target: SquadState) -> float:
    return 1.0 + melee_damage(game, squad, target, true) * target_weight(game, target) if has_fair_charge(game, squad, target) else 0.0


func target_weight(game: Main, target: SquadState) -> float:
    return RELAY_WEIGHT if holds_live_relay(game, target) else 1.0


## Whether `squad` counts toward an objective that scores this round, where
## only some do.
func holds_live_relay(game: Main, squad: SquadState) -> bool:
    return game.relays.is_active() and ObjectiveRules.is_eligible(squad) \
        and game.relays.live().any(func(o: ObjectiveSetup) -> bool:
            return squad.get_living_models().any(func(m: ModelState) -> bool:
                return ObjectiveRules.in_range(o, m.position, m.get_footprint())))


func _wanted_distance(squad: SquadState) -> float:
    if squad.is_vehicle() and AssaultRules.is_melee_weapon(squad.get_leader().get_melee_weapon()):
        return 0.0
    for model in squad.get_living_models():
        for weapon in model.get_ranged_weapons():
            if weapon.range >= LONG_RANGE:
                return STAND_OFF
    return 0.0
