extends RefCounted
class_name BattleState
## The squads currently on the battlefield, keyed by their stable squad id.
##
## Owns the authoritative SquadState objects. Views (SquadLayer) and selection
## follow it through squad_added / squad_removed.
##
## A squad inside a transport (SquadState.transport) is still in the battle but not
## on the battlefield: get_squads and get_squad leave it out, so nothing can see,
## shoot, reach or bump into it. Its models are kept at the transport's centre.

signal squad_added(state: SquadState)
signal squad_removed(state: SquadState)
## `state` left the battlefield for the inside of its transport, or came back.
signal squad_embarked(state: SquadState)
signal squad_disembarked(state: SquadState)

var _squads: Dictionary = {}
## The squads inside transports, by id.
var _aboard: Dictionary = {}


## A transport and the squad in it hold on to each other: let go of them with the
## battle, or neither would ever be freed.
func _notification(what: int) -> void:
    if what == NOTIFICATION_PREDELETE:
        for state: SquadState in _aboard.values():
            state.transport.passengers = null
            state.transport = null


func add_squad(state: SquadState) -> bool:
    if state == null or state.squad_id == &"":
        push_error("BattleState.add_squad: squad has no id")
        return false
    if _squads.has(state.squad_id) or _aboard.has(state.squad_id):
        push_error("BattleState.add_squad: duplicate squad id %s" % state.squad_id)
        return false
    for other in get_all_squads():
        _link_commander(state, other)
        _link_commander(other, state)
    _squads[state.squad_id] = state
    squad_added.emit(state)
    return true


func remove_squad(squad_id: StringName) -> bool:
    var state: SquadState = _squads.get(squad_id, _aboard.get(squad_id))
    if state == null:
        push_error("BattleState.remove_squad: no squad %s" % squad_id)
        return false
    _squads.erase(squad_id)
    if state.transport:
        _leave(state)
    if state.is_destroyed() and state.is_last_commander():
        for other in get_all_squads():
            if state in other.commanders:
                other.lost_commander_since_morale = true
    squad_removed.emit(state)
    return true


func get_squad(squad_id: StringName) -> SquadState:
    return _squads.get(squad_id)


## Squads in the order they were added.
func get_squads() -> Array[SquadState]:
    var squads: Array[SquadState] = []
    squads.assign(_squads.values())
    return squads


## Those on the battlefield and those inside transports.
func get_all_squads() -> Array[SquadState]:
    var squads := get_squads()
    squads.append_array(_aboard.values())
    return squads


func is_aboard(state: SquadState) -> bool:
    return state != null and _aboard.get(state.squad_id) == state


## Puts `state`, on the battlefield, inside `transport`. The caller has checked
## that it may (TransportRules).
func embark(state: SquadState, transport: SquadState) -> void:
    _squads.erase(state.squad_id)
    _aboard[state.squad_id] = state
    state.transport = transport
    transport.passengers = state
    transport.position_changed.connect(_carry_along)
    _carry_along(transport)
    squad_embarked.emit(state)
    state.carrying_changed.emit(state)
    transport.carrying_changed.emit(transport)


## Brings `state` out of its transport, its models to `positions` (model_id ->
## position), which must be every living model's.
func disembark(state: SquadState, positions: Dictionary) -> void:
    _leave(state)
    _squads[state.squad_id] = state
    state.place_models(positions)
    squad_disembarked.emit(state)
    state.carrying_changed.emit(state)


func _leave(state: SquadState) -> void:
    var transport := state.transport
    _aboard.erase(state.squad_id)
    state.transport = null
    transport.passengers = null
    transport.position_changed.disconnect(_carry_along)
    transport.carrying_changed.emit(transport)


func _carry_along(transport: SquadState) -> void:
    var positions := {}
    for model in transport.passengers.get_living_models():
        positions[model.model_id] = transport.board_position
    transport.passengers.place_models(positions)


## Puts `squad` under `commander` if that is what they are: the same player's,
## with the same faction rule. Commanders know of each other too.
func _link_commander(squad: SquadState, commander: SquadState) -> void:
    if commander.is_commander() and (squad.is_commander() or not squad.is_vehicle()) and squad.get_player() == commander.get_player() \
            and squad.data.rules == commander.data.rules:
        squad.commanders.append(commander)
