extends RefCounted
class_name DeploymentController
## Runs the deployment stage before round 1, and the arrival of squads that come later: whose turn it is to place, which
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
##   - Each player has their own formation rotation (in DeploymentRules steps),
##     which starts facing the opponent's zone (DeploymentRules.default_steps),
##     applies to whichever of their squads is in hand and carries over to
##     their next one. Rotating is always allowed; models it takes out of
##     the zone or onto terrain are flagged and block placement until fixed.
##     A placed squad keeps the rotation as its facing, and so does one that
##     starts inside a transport.
##   - Vehicles have a rotation of their own per player, which starts the same
##     way and carries over to the player's next vehicle. It applies, and
##     rotating changes it, while a vehicle is in hand; the formation rotation is left as it was.
##   - While a transport is in hand, its player may have one of their squads still
##     to be placed that fits (TransportRules) start inside it. The two are then
##     one placement.
##   - Squads that arrive later (SquadData.arrival_round) wait here. Main asks
##     before every round whether any arrive (begin_arrivals); they are then placed in
##     the same way, and arrivals_completed lets the round begin. One with nowhere to
##     stand is passed over (arrival_delayed) and waits for the next round.

signal deployment_changed
signal squad_deployed(state: SquadState)
signal placement_rejected(state: SquadState, point: Vector2, result: DeploymentRules.Result)
signal deployment_completed
## `state` found nowhere to arrive this round and waits for the next.
signal arrival_delayed(state: SquadState)
signal arrivals_completed

## The player placing now, or TurnManager.NO_PLAYER outside deployment.
var current_player := TurnManager.NO_PLAYER

var _battle: BattleState
var _terrain: TerrainMap
var _board_size := Vector2.ZERO
var _zones := {}
var _pending := {TurnManager.PLAYER_ONE: [], TurnManager.PLAYER_TWO: []}
## The squads that arrive in a later round.
var _waiting := {TurnManager.PLAYER_ONE: [], TurnManager.PLAYER_TWO: []}
var _first_player := TurnManager.NO_PLAYER
## The round whose arrivals are being placed; 0 in deployment.
var _arrival_round := 0
var _selected := {}
## The squad that will start inside the transport in hand, or null.
var _loaded: SquadState
var _deployed: Array[SquadState] = []
var _started := false
## Rotation steps per player (see DeploymentRules.ROTATION_STEP_DEGREES).
var _rotation := {TurnManager.PLAYER_ONE: 0, TurnManager.PLAYER_TWO: 0}
## Rotation steps per player for vehicles (see the header).
var _vehicle_rotation := {TurnManager.PLAYER_ONE: 0, TurnManager.PLAYER_TWO: 0}


## `squads` (not yet on `battle`) are deployed by their players into `zones`
## (player -> Rect2), `first_player` first.
func setup(battle: BattleState, squads: Array[SquadState], zones: Dictionary, first_player: int,
        board_size: Vector2, terrain: TerrainMap) -> void:
    _battle = battle
    _terrain = terrain
    _board_size = board_size
    _zones = zones
    for state in squads:
        (_waiting if DeploymentRules.arrives_later(state) else _pending)[state.get_player()].append(state)
    for player in _rotation:
        _rotation[player] = default_steps(player)
        _vehicle_rotation[player] = default_steps(player)
    _first_player = first_player
    current_player = first_player


## The rotation, in steps, `player`'s squads and vehicles start with: facing the
## other player's zone (DeploymentRules.default_steps).
func default_steps(player: int) -> int:
    var enemy := TurnManager.other_player(player)
    if not _zones.has(player) or not _zones.has(enemy):
        return 0
    return DeploymentRules.default_steps(_zones[player], _zones[enemy])


## Begins deployment (emits deployment_completed at once if nothing is to be
## placed).
func start() -> void:
    _started = true
    if not _pending.has(current_player) or _pending[current_player].is_empty():
        current_player = _next_player()
    deployment_changed.emit()
    if current_player == TurnManager.NO_PLAYER:
        deployment_completed.emit()


## Begins placing the squads that arrive as `round` opens. False if there are none,
## or none of them has room.
func begin_arrivals(round: int) -> bool:
    for player in _waiting:
        var due: Array = _waiting[player].filter(func(state: SquadState) -> bool: return state.data.arrival_round <= round)
        _pending[player].append_array(due)
        _waiting[player] = _waiting[player].filter(func(state: SquadState) -> bool: return state not in due)
    _arrival_round = round
    current_player = TurnManager.other_player(_first_player)
    current_player = _next_player()
    if current_player == TurnManager.NO_PLAYER:
        return false
    deployment_changed.emit()
    return true


## True while squads are placed that arrive after deployment.
func is_arriving() -> bool:
    return is_deploying() and _arrival_round > 0


## `player`'s squads that are to arrive in a later round.
func get_waiting(player: int) -> Array[SquadState]:
    var squads: Array[SquadState] = []
    squads.assign(_waiting.get(player, []))
    return squads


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


## The ground `squad` must keep out of as it arrives: the opponent's zone. Of no
## meaning for other squads.
func barred_zone(squad: SquadState) -> Rect2:
    return zone_for(TurnManager.other_player(squad.get_player()))


## Whether one of `squad`'s models could arrive at `point`, as far as the edges, the
## enemy's zone and the enemy are concerned.
func is_open_to_arrivals(squad: SquadState, point: Vector2) -> bool:
    return DeploymentRules.check_arrival(squad.get_player(), point, squad.get_leader().get_footprint(), _board_size,
        barred_zone(squad), _battle.get_squads()) == DeploymentRules.Result.OK


## Where `squad` itself may deploy: its player's zone, or more; the whole battlefield
## for one that arrives later, which DeploymentRules.check_arrival then narrows down.
func zone_for_squad(squad: SquadState) -> Rect2:
    var player := squad.get_player()
    if DeploymentRules.arrives_later(squad):
        return Rect2(Vector2.ZERO, _board_size)
    return DeploymentRules.zone_for_squad(squad, zone_for(player), zone_for(TurnManager.other_player(player)))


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
    _loaded = null
    deployment_changed.emit()
    return true


## Puts the current player's next remaining squad in hand (wrapping round).
func select_next_squad() -> void:
    if not is_deploying():
        return
    var pending: Array = _pending[current_player]
    var index := pending.find(get_current_squad())
    select_squad(pending[(index + 1) % pending.size()])


## The current player's squads that could start inside the transport in hand;
## none if it is not a transport.
func get_loadable() -> Array[SquadState]:
    var transport := get_current_squad()
    if transport == null:
        return []
    return get_pending(current_player).filter(func(squad: SquadState) -> bool:
        return TransportRules.check_fit(squad, transport) == TransportRules.Result.OK)


func get_loaded() -> SquadState:
    return _loaded


## Has `squad`, one of get_loadable, start inside the transport in hand; null for
## nobody. Refused (false) for any other.
func load_squad(squad: SquadState) -> bool:
    if not is_deploying() or squad != null and squad not in get_loadable():
        return false
    _loaded = squad
    deployment_changed.emit()
    return true


## Turns the current player's formation by `steps` rotation steps (positive
## clockwise on screen): 1 for 15 degrees, 6 for 90. Never refused while
## deploying; returns false otherwise.
func rotate(steps: int) -> bool:
    if not is_deploying():
        return false
    var rotations := _rotations_for(current_player)
    rotations[current_player] = DeploymentRules.normalize_steps(rotations[current_player] + steps)
    deployment_changed.emit()
    return true


## `player`'s current rotation, in steps (0 to STEPS_PER_TURN - 1): their
## vehicle rotation while they have a vehicle in hand, else their formation
## rotation.
func get_rotation_steps(player: int) -> int:
    return _rotations_for(player).get(player, 0)


## The rotations (player -> steps) that apply to `player`'s squad in hand.
func _rotations_for(player: int) -> Dictionary:
    var squad := get_current_squad() if player == current_player else null
    return _vehicle_rotation if squad and squad.is_vehicle() else _rotation


## The current player's formation facing, in degrees.
func get_facing_degrees() -> int:
    return DeploymentRules.facing_degrees(get_rotation_steps(current_player))


## Where the squad in hand's models would stand for `point`, with the current
## player's rotation: model -> position. Empty outside deployment.
func preview_positions(point: Vector2) -> Dictionary:
    var squad := get_current_squad()
    if squad == null:
        return {}
    return DeploymentRules.formation_positions(squad, point, get_rotation_steps(current_player))


## The squad in hand's models that could not stand where they would for
## `point` (see DeploymentRules.flagged_models).
func flagged_models(point: Vector2) -> Dictionary:
    var squad := get_current_squad()
    if squad == null:
        return {}
    return DeploymentRules.flagged_models(squad, point, zone_for_squad(squad), _board_size, _terrain,
        _battle.get_squads(), get_rotation_steps(current_player), barred_zone(squad))


## Whether the squad in hand may be placed for `point` with the current
## player's rotation (unrotated, its leader stands at `point`).
func check(point: Vector2) -> DeploymentRules.Result:
    var squad := get_current_squad()
    if squad == null:
        return DeploymentRules.Result.NOT_DEPLOYING
    return DeploymentRules.check_placement(squad, point, zone_for_squad(squad), _board_size, _terrain,
        _battle.get_squads(), get_rotation_steps(current_player), barred_zone(squad))


## Places the squad in hand for `point` (see check), turned by the current
## player's rotation, and records that as its facing. Only an OK placement
## changes anything: the squad joins the battle and play passes on.
func place(point: Vector2) -> DeploymentRules.Result:
    var squad := get_current_squad()
    var result := check(point)
    if result != DeploymentRules.Result.OK:
        placement_rejected.emit(squad, point, result)
        return result
    var steps := get_rotation_steps(current_player)
    squad.board_position = point
    if steps != 0:
        var positions := {}
        var rotated := DeploymentRules.formation_positions(squad, point, steps)
        for model in rotated:
            positions[model.model_id] = rotated[model]
        squad.place_models(positions)
    squad.facing_degrees = DeploymentRules.facing_degrees(steps)
    _pending[current_player].erase(squad)
    _deployed.append(squad)
    _battle.add_squad(squad)
    squad_deployed.emit(squad)
    if _loaded:
        var inside := _loaded
        _loaded = null
        inside.facing_degrees = DeploymentRules.facing_degrees(_rotation[current_player])
        _pending[current_player].erase(inside)
        _deployed.append(inside)
        _battle.add_squad(inside)
        _battle.embark(inside, squad)
        squad_deployed.emit(inside)
    current_player = _next_player()
    deployment_changed.emit()
    if current_player == TurnManager.NO_PLAYER:
        if _arrival_round > 0:
            arrivals_completed.emit()
        else:
            deployment_completed.emit()
    return result


## The other player if they have squads left, else the same player if they
## do, else NO_PLAYER.
func _next_player() -> int:
    _pass_over_squads_without_room()
    var other := TurnManager.other_player(current_player) if current_player != TurnManager.NO_PLAYER \
        else TurnManager.PLAYER_TWO
    if not _pending[other].is_empty():
        return other
    if current_player != TurnManager.NO_PLAYER and not _pending[current_player].is_empty():
        return current_player
    return TurnManager.NO_PLAYER


## Arriving squads that have nowhere to stand now go back to waiting, so that
## nobody is asked to place one.
func _pass_over_squads_without_room() -> void:
    if _arrival_round == 0:
        return
    for player in _pending:
        for state: SquadState in _pending[player].duplicate():
            if not DeploymentRules.has_arrival_place(state, _board_size, barred_zone(state), _terrain, _battle.get_squads()):
                _pending[player].erase(state)
                _waiting[player].append(state)
                arrival_delayed.emit(state)
