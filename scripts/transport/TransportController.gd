extends RefCounted
class_name TransportController
## Puts squads into transports and gets them out (TransportRules), and places the
## survivors of a destroyed one. Has no input or drawing code.

## `squad` got into `transport`, or out of it.
signal got_in(squad: SquadState, transport: SquadState)
signal got_out(squad: SquadState, transport: SquadState)
signal refused(squad: SquadState, result: TransportRules.Result)

var board_size := Vector2.ZERO
var terrain: TerrainMap

var _battle: BattleState
var _turn_manager: TurnManager
var _activation: ActivationController
## The last free places worked out (TransportRules.free_places) and what for.
var _places := {}
var _places_for := []


func bind(battle: BattleState, turn_manager: TurnManager, activation: ActivationController, board_units: Vector2) -> void:
    _battle = battle
    _turn_manager = turn_manager
    _activation = activation
    board_size = board_units
    turn_manager.turn_started.connect(_on_turn_started)


## Whether `squad` may get into `transport` now.
func check_getting_in(squad: SquadState, transport: SquadState) -> TransportRules.Result:
    if squad == null or not _activation.is_active_squad(squad) or _turn_manager.current_phase != TurnManager.Phase.MOVEMENT:
        return TransportRules.Result.NOT_NOW
    return TransportRules.check_getting_in(squad, transport, _battle.get_squads())


## The transports `squad` may get into now.
func transports_for(squad: SquadState) -> Array[SquadState]:
    return _battle.get_squads().filter(func(other: SquadState) -> bool:
        return other.is_vehicle() and check_getting_in(squad, other) == TransportRules.Result.OK)


## Puts `squad` into `transport`, which ends its activation.
func get_in(squad: SquadState, transport: SquadState) -> TransportRules.Result:
    var result := check_getting_in(squad, transport)
    if result != TransportRules.Result.OK:
        refused.emit(squad, result)
        return result
    squad.movement_complete = true
    _battle.embark(squad, transport)
    got_in.emit(squad, transport)
    _activation.end_activation()
    return result


## Whether `squad` may get out in this activation, or in the one it could start
## now, if there is room.
func may_get_out(squad: SquadState) -> bool:
    return squad != null and squad.transport != null and _turn_manager.current_phase == TurnManager.Phase.MOVEMENT \
        and (_activation.is_active_squad(squad) or _activation.can_activate(squad) == ActivationController.Result.OK)


## Where `squad` would stand if it got out towards `point`. Changes nothing.
func preview_exit(squad: SquadState, point: Vector2) -> TransportRules.Exit:
    return TransportRules.plan_exit_among(squad, squad.transport, point, _free_places(squad))


## Gets `squad` out of its transport, as near to `point` as it fits, activating it
## if need be.
func get_out(squad: SquadState, point: Vector2) -> TransportRules.Result:
    if not may_get_out(squad):
        refused.emit(squad, TransportRules.Result.NOT_NOW)
        return TransportRules.Result.NOT_NOW
    var plan := preview_exit(squad, point)
    if not plan.is_complete:
        refused.emit(squad, TransportRules.Result.NO_ROOM)
        return TransportRules.Result.NO_ROOM
    if not _activation.is_active_squad(squad):
        _activation.activate(squad)
    var transport := squad.transport
    var is_late := TransportRules.has_moved(transport)
    _battle.disembark(squad, plan.positions)
    squad.exit = SquadState.Exit.LATE if is_late else SquadState.Exit.FREE
    squad.begin_turn_movement(squad.movement_allowance)
    if is_late:
        squad.apply_model_moves({}, true)
    got_out.emit(squad, transport)
    if is_late:
        _activation.end_activation()
    return TransportRules.Result.OK


## Places what is left of the squads that were inside the transports of
## `destruction` and of those its blast destroyed, away from the nearest enemy; a
## model without room is lost.
func evacuate(destruction: ExplosionRules.Destruction) -> void:
    if destruction == null:
        return
    if destruction.passengers:
        _evacuate(destruction.vehicle, destruction.passengers)
    for hit: ExplosionRules.BlastHit in destruction.hits:
        evacuate(hit.destruction)


func _evacuate(wreck: SquadState, losses: ExplosionRules.PassengerLosses) -> void:
    var squad := losses.squad
    if not squad.is_destroyed():
        var plan := TransportRules.plan_exit(squad, wreck, _away_from_enemies(squad, wreck.board_position),
            _battle.get_squads(), board_size, terrain)
        for model in squad.get_living_models():
            if not plan.positions.has(model.model_id):
                squad.take_wound(model.model_id, true, model.wounds_remaining)
                losses.without_room += 1
        if not squad.is_destroyed():
            _battle.disembark(squad, plan.positions)
            squad.exit = SquadState.Exit.WRECKED
            squad.begin_turn_movement(squad.movement_allowance)
            squad.apply_model_moves({}, true)
            return
    _battle.remove_squad(squad.squad_id)


func _away_from_enemies(squad: SquadState, from: Vector2) -> Vector2:
    var nearest := Vector2.INF
    for other in _battle.get_squads():
        if other.get_player() != squad.get_player():
            for model in other.get_living_models():
                if model.position.distance_to(from) < nearest.distance_to(from):
                    nearest = model.position
    return from + nearest.direction_to(from) * TransportRules.REACH if nearest != Vector2.INF else from


func _free_places(squad: SquadState) -> Dictionary:
    var seen := [squad, squad.transport.board_position, terrain]
    for model in squad.get_living_models():
        seen.append(model.model_id)
    for other in _battle.get_squads():
        for model in other.get_living_models():
            seen.append(model.position)
    if seen != _places_for:
        _places_for = seen
        _places = TransportRules.free_places(squad, squad.transport, _battle.get_squads(), board_size, terrain)
    return _places


func _on_turn_started(_turn: int) -> void:
    for squad in _battle.get_all_squads():
        squad.exit = SquadState.Exit.NONE
