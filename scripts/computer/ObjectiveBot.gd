extends "TacticalBot.gd"
## Moves to take and hold objectives, spreading its squads between them, and
## charges only when it expects to come out ahead. Where objectives score in
## pairs, it weighs this round's against the next round's: what each would score
## if the squad got there in time.

## A friendly squad whose leader is this near an objective is dealing with it.
const NEAR := 7.0
## Where objectives score in pairs: what scoring this round and the next are
## worth, in moves of extra distance.
const LIVE_VALUE := 2.5
const NEXT_VALUE := 1.5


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
    var gain := melee_damage(game, squad, target, true) - melee_damage(game, target, squad, false, true)
    if game.charge.would_return_fire(target):
        gain -= ranged_damage(game, target, null, squad, false, true)
    return gain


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
                friends += other.get_objective_models()
        var foes: int = ObjectiveRules.presence(objective, game.battle)[TurnManager.other_player(squad.get_player())]
        var allowance := maxf(MovementRules.allowance_for(squad.data), 1.0)
        var value := -from.distance_to(objective.position) / allowance + _relay_value(game, squad, objective, from, allowance)
        if friends > foes:
            value -= 2.5
        elif foes >= friends + squad.get_objective_models():
            value -= 1.0
        if value > best_value:
            best = objective.position
            best_value = value
    return best


## What going to `objective` from `from` is worth for the rounds it scores in, if
## the squad can be there by then; 0 where every objective always scores.
func _relay_value(game: Main, squad: SquadState, objective: ObjectiveSetup, from: Vector2, allowance: float) -> float:
    if not game.relays.is_active():
        return 0.0
    var moves := maxf(from.distance_to(objective.position) - objective.control_radius, 0.0) / allowance
    # Once the squad has moved, or the phase is over, only the next round's move is left.
    var can_move := game.turn_manager.turn_number == 0 or MovementRules.moves_in(squad, game.turn_manager.current_phase) \
        and squad.get_remaining_movement() > 0.1
    var now := 1.0 if can_move else 0.0
    var value := 0.0
    if objective in game.relays.live() and moves <= now:
        value += LIVE_VALUE
    if objective in game.relays.next() and moves <= now + 1.0:
        value += NEXT_VALUE
    return value
