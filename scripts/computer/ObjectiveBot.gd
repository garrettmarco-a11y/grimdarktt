extends "TacticalBot.gd"
## Moves to take and hold objectives, spreading its squads between them, and
## charges only when it expects to come out ahead.

## A friendly squad whose leader is this near an objective is dealing with it.
const NEAR := 7.0


func deploy_distance(game: Main, squad: SquadState, to: Vector2) -> float:
    return to.distance_to(_goal(game, squad, to))


func position_score(game: Main, squad: SquadState, at: Vector2) -> float:
    var helping := helper_score(game, squad, at)
    if helping != INF:
        return helping
    var cover := 0.5 if game.terrain.cover_at(at) != TerrainPiece.Cover.NONE else 0.0
    # The goal is judged from where the squad stands, so every option of one
    # move is measured against the same objective.
    return cover - maxf(at.distance_to(_goal(game, squad, squad.board_position)) - 1.0, 0.0)


## Fights on while it has a shot; regroups otherwise.
func wants_regroup(game: Main, squad: SquadState) -> bool:
    return best_shot(game, squad) <= 0.0


func wants_charge(game: Main, squad: SquadState, target: SquadState) -> bool:
    return _charge_gain(game, squad, target) > 0.0


func charge_score(game: Main, squad: SquadState, target: SquadState) -> float:
    var gain := _charge_gain(game, squad, target)
    return gain if gain > 0.0 and has_fair_charge(game, squad, target) else 0.0


func _charge_gain(game: Main, squad: SquadState, target: SquadState) -> float:
    return melee_damage(game, squad, target, true) - melee_damage(game, target, squad, false, true)


## The objective worth going for from `from`: near, not already being held by
## friends, and not lost to a stronger enemy presence.
func _goal(game: Main, squad: SquadState, from: Vector2) -> Vector2:
    var best := game.game_board.board_size / 2.0
    var best_value := -INF
    for objective in game.objectives:
        var friends := 0
        for other in game.battle.get_squads():
            if other != squad and other.get_player() == squad.get_player() and ObjectiveRules.is_eligible(other) \
                    and other.board_position.distance_to(objective.position) <= NEAR:
                friends += other.get_counted_models()
        var foes: int = ObjectiveRules.presence(objective, game.battle)[TurnManager.other_player(squad.get_player())]
        var value := -from.distance_to(objective.position) / maxf(MovementRules.allowance_for(squad.data), 1.0)
        if friends > foes:
            value -= 2.5
        elif foes >= friends + squad.get_counted_models():
            value -= 1.0
        if value > best_value:
            best = objective.position
            best_value = value
    return best
