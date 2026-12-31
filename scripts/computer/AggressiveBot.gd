extends "TacticalBot.gd"
## Closes with the nearest enemy and charges whenever it has a fair chance of
## arriving. Long-range squads close only to STAND_OFF, except a vehicle that can
## still fight in melee.

const LONG_RANGE := 24.0
const STAND_OFF := 12.0


func deploy_distance(game: Main, _squad: SquadState, to: Vector2) -> float:
    return to.distance_to(game.game_board.board_size / 2.0)


func position_score(game: Main, squad: SquadState, at: Vector2) -> float:
    var helping := helper_score(game, squad, at)
    if helping != INF:
        return helping
    var nearest := INF
    for enemy in enemies_of(game, squad):
        for model in enemy.get_living_models():
            nearest = minf(nearest, at.distance_to(model.position))
    var to_objective := INF
    for objective in game.objectives:
        to_objective = minf(to_objective, at.distance_to(objective.position))
    if to_objective == INF:
        to_objective = 0.0
    if nearest == INF:
        return -to_objective
    # A light pull towards objectives, so that a won fight is worth something.
    return -maxf(nearest - _wanted_distance(squad), 0.0) - 0.2 * to_objective


func charge_score(game: Main, squad: SquadState, target: SquadState) -> float:
    return 1.0 + melee_damage(game, squad, target, true) if has_fair_charge(game, squad, target) else 0.0


func _wanted_distance(squad: SquadState) -> float:
    if squad.is_vehicle() and AssaultRules.is_melee_weapon(squad.get_leader().get_melee_weapon()):
        return 0.0
    for model in squad.get_living_models():
        for weapon in model.get_ranged_weapons():
            if weapon.range >= LONG_RANGE:
                return STAND_OFF
    return 0.0
