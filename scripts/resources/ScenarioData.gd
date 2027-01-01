extends Resource
class_name ScenarioData
## Everything a battle is set up from: battlefield size, round limit, terrain,
## objectives, the squads already in place and the forces the players deploy,
## with their deployment zones. Data only; Main builds and validates the
## battle from it, and a new match is built from it afresh.

@export var scenario_name := ""
## One or two sentences for the scenario-selection screen: what the battlefield
## is like. Descriptive only; it decides nothing.
@export_multiline var description := ""
## One line for the scenario-selection screen: how the scenario is scored.
## Descriptive only, like `description`.
@export var mission := ""
## Battlefield size in board units.
@export var board_size := Vector2(48.0, 32.0)
## What the battlefield's ground looks like. Drawing only.
@export var ground := GameBoard.Ground.PLAIN
## Rounds the battle lasts: objectives are scored at the end of every round's
## Consolidation phase, and the game ends after the last round's.
@export var round_limit := 5
## Terrain placed on the battlefield; static for the battle.
@export var terrain_setups: Array[TerrainSetup] = []
## Fixed objectives; static for the battle.
@export var objective_setups: Array[ObjectiveSetup] = []
## True if only two objectives score in each round, rolled one round ahead
## (RelaySchedule); otherwise all of them score in every round.
@export var scores_in_pairs := false
## With `scores_in_pairs`: pairs of objective ids that never score together.
@export var never_paired: Array[PackedStringArray] = []
## The tactics card only this scenario offers; NONE for none.
@export var tactic := Tactics.Card.NONE
## Squads already on the battlefield when the battle starts (no deployment).
@export var squad_setups: Array[SquadSetup] = []
## Squads the players deploy before round 1, each player's in roster order.
@export var forces: Array[ForceEntry] = []
## Each player's deployment zone, in board units.
@export var player_one_zone := Rect2()
@export var player_two_zone := Rect2()
## The player who places the first squad.
@export var first_deployer := TurnManager.PLAYER_TWO


func zone_for(player: int) -> Rect2:
    return player_one_zone if player == TurnManager.PLAYER_ONE else player_two_zone
