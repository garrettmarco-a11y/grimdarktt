extends RefCounted
class_name EngagementOutcome
## How one engagement ended: each side's losses, survivors, outnumbering bonus
## and combat score, the winner, and the assault-loss tests that followed.
## Sides are players (TurnManager.PLAYER_ONE / PLAYER_TWO).

enum Reason { SCORE, SIDE_DESTROYED, BOTH_DESTROYED }

var engagement: EngagementTracker.Engagement
## Every squad that fought, in turn order (destroyed ones included).
var squads: Array[SquadState] = []
var results: Array[CombatResult] = []
## player -> models that side lost in this engagement's strikes.
var models_lost := {}
## player -> living models that side has after casualties.
var survivors := {}
## player -> outnumbering bonus (0, 1 or 2).
var outnumbering := {}
## player -> enemy models lost + outnumbering bonus.
var scores := {}
## The winning player, or TurnManager.NO_PLAYER for a draw.
var winner := TurnManager.NO_PLAYER
var reason := Reason.SCORE
## Surviving, non-Broken squads of the losing side that take an assault-loss
## test, in test order (squad_id).
var testing: Array[SquadState] = []
## Their tests, in the same order (empty if no MoraleController is bound).
var loss_tests: Array[MoraleResult] = []


## Caustic Blood spilled after it was scored: it changes nothing above.
var spills: Array[CombatResult] = []


## Models `squad` lost to the strikes.
func lost_by(squad: SquadState) -> int:
    return results.reduce(func(total: int, result: CombatResult) -> int:
        return total + (result.get_casualties().size() if result.target_squad == squad else 0), 0)


## The enemy squads still standing that `squad` struck, or that struck it.
func fought_by(squad: SquadState) -> Array[SquadState]:
    return squads.filter(func(other: SquadState) -> bool:
        return not other.is_destroyed() and results.any(func(result: CombatResult) -> bool:
            return result.attacker_squad == squad and result.target_squad == other \
                or result.attacker_squad == other and result.target_squad == squad))


func is_draw() -> bool:
    return winner == TurnManager.NO_PLAYER


func loser() -> int:
    return TurnManager.NO_PLAYER if is_draw() else TurnManager.other_player(winner)
