extends RefCounted
class_name DeploymentController
## Runs the deployment stage before round 1: whose turn it is to place, which
## of their squads is being placed, and placing it (DeploymentRules). A placed
## squad joins the BattleState; the others are kept here until placed. When
## the last squad is placed it emits deployment_completed, and Main starts the
## game. Has no input or drawing code.
##
##   - The scenario's first deployer places first; then the players alternate,
##     one squad each, and a player with nothing left to place is skipped.
##   - The player may place any of their remaining squads; the one in hand is
##     their first remaining squad in roster order until they choose another.
##   - A refused placement changes nothing; the same player tries again.

signal deployment_changed
signal squad_deployed(state: SquadState)
signal placement_rejected(state: SquadState, point: Vector2, result: DeploymentRules.Result)
signal deployment_completed

## The player placing now, or TurnManager.NO_PLAYER outside deployment.
var current_player := TurnManager.NO_PLAYER

var _battle: BattleState
var _terrain: TerrainMap
var _board_size := Vector2.ZERO
var _zones := {}
var _pending := {TurnManager.PLAYER_ONE: [], TurnManager.PLAYER_TWO: []}
var _selected := {}
var _deployed: Array[SquadState] = []
var _started := false


## `squads` (not yet on `battle`) are deployed by their players into `zones`
## (player -> Rect2), `first_player` first.
func setup(battle: BattleState, squads: Array[SquadState], zones: Dictionary, first_player: int,
        board_size: Vector2, terrain: TerrainMap) -> void:
    _battle = battle
    _terrain = terrain
    _board_size = board_size
    _zones = zones
    for state in squads:
        _pending[state.get_player()].append(state)
    current_player = first_player


## Begins deployment (emits deployment_completed at once if nothing is to be
## placed).
func start() -> void:
    _started = true
    if not _pending.has(current_player) or _pending[current_player].is_empty():
        current_player = _next_player()
    deployment_changed.emit()
    if current_player == TurnManager.NO_PLAYER:
        deployment_completed.emit()


func is_deploying() -> bool:
    return _started and current_player != TurnManager.NO_PLAYER


func is_complete() -> bool:
    return _started and current_player == TurnManager.NO_PLAYER


## Squads `player` has still to place, in roster order.
func get_pending(player: int) -> Array[SquadState]:
    var squads: Array[SquadState] = []
    squads.assign(_pending.get(player, []))
    return squads


## Squads placed so far, in placement order.
func get_deployed() -> Array[SquadState]:
    return _deployed.duplicate()


func zone_for(player: int) -> Rect2:
    return _zones.get(player, Rect2())


## The squad the current player is placing, or null.
func get_current_squad() -> SquadState:
    if not is_deploying():
        return null
    var chosen: SquadState = _selected.get(current_player)
    return chosen if chosen in _pending[current_player] else _pending[current_player][0]


## The current player chooses which of their remaining squads to place next.
## Refused (false) for any other squad.
func select_squad(state: SquadState) -> bool:
    if not is_deploying() or state not in _pending[current_player]:
        return false
    _selected[current_player] = state
    deployment_changed.emit()
    return true


## Puts the current player's next remaining squad in hand (wrapping round).
func select_next_squad() -> void:
    if not is_deploying():
        return
    var pending: Array = _pending[current_player]
    var index := pending.find(get_current_squad())
    select_squad(pending[(index + 1) % pending.size()])


## Whether the squad in hand may be placed with its leader at `point`.
func check(point: Vector2) -> DeploymentRules.Result:
    var squad := get_current_squad()
    if squad == null:
        return DeploymentRules.Result.NOT_DEPLOYING
    return DeploymentRules.check_placement(squad, point, zone_for(current_player), _board_size, _terrain,
        _battle.get_squads())


## Places the squad in hand with its leader at `point`. Only an OK placement
## changes anything: the squad joins the battle and play passes on.
func place(point: Vector2) -> DeploymentRules.Result:
    var squad := get_current_squad()
    var result := check(point)
    if result != DeploymentRules.Result.OK:
        placement_rejected.emit(squad, point, result)
        return result
    squad.board_position = point
    _pending[current_player].erase(squad)
    _deployed.append(squad)
    _battle.add_squad(squad)
    squad_deployed.emit(squad)
    current_player = _next_player()
    deployment_changed.emit()
    if current_player == TurnManager.NO_PLAYER:
        deployment_completed.emit()
    return result


## The other player if they have squads left, else the same player if they
## do, else NO_PLAYER.
func _next_player() -> int:
    var other := TurnManager.other_player(current_player) if current_player != TurnManager.NO_PLAYER \
        else TurnManager.PLAYER_TWO
    if not _pending[other].is_empty():
        return other
    if current_player != TurnManager.NO_PLAYER and not _pending[current_player].is_empty():
        return current_player
    return TurnManager.NO_PLAYER
