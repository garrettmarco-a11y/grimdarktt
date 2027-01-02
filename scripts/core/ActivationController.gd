extends Node
class_name ActivationController
## Squad-level activation on top of TurnManager's player-level activation.
##
## TurnManager stays the authority for phase order, priority and which player
## is entitled to activate. This controller adds the squad identity it lacks:
## it supplies each phase's eligible squad counts to TurnManager, lets the
## entitled player activate one of their own eligible squads, and records which
## squads have activated this phase.
##
## Eligibility (approved by the project lead):
##   - Movement and Shooting: every squad on the battlefield.
##   - Charge: squads that may declare a charge, decided by `charge_rule`
##     (see ChargeRules.can_declare_any). Eligibility can be lost mid-phase,
##     e.g. by being charged, or because the last enemy squad is destroyed;
##     withdraw() then removes the squad's waiting activation.
##   - Procedure phases (Morale, Assault, Consolidation): no squad activates.
##     Morale's ordinary tests are taken automatically (MoraleController).
##   - A squad committed to an engagement this round (EngagementTracker) may
##     not activate in Movement, Shooting or Charge for the rest of the round,
##     even if it is no longer in base contact; it fights in Assault and
##     consolidates as usual. Nor may a squad that is in base contact with an
##     enemy right now (an ongoing engagement, e.g. from an earlier round):
##     it cannot walk or shoot its way out. Both apply once `engagements` is
##     bound. A waiting squad that becomes restricted mid-phase (committed by
##     a charge, or contacted by a moving enemy) loses its activation.
##   - Exception: a Broken squad blocked only by that restriction may still
##     activate in Movement if it has not yet attempted its rally this turn,
##     but only for the rally test (MoraleController): it gains no Movement,
##     Shooting or Charge action.
##   - Exception: a vehicle in base contact may activate in Movement as usual,
##     and so may move out of its engagement (VehicleRules).
##   - A squad that was engaged when the Movement phase began and is freed
##     during it (e.g. the Broken enemy it was fighting fell back) gains an
##     activation of its own in that phase. It takes no other squad's.
##   - A squad inside a transport may activate in Movement, to get out, and in
##     Shooting if it may shoot from there (TransportRules); never in Charge.
##   - A squad that a campaign's Probe piece has failed cannot activate in its idle round
##     (SquadState.idle_round); it fights in Assault and consolidates as usual.
##   With no eligible squads an activation phase passes straight away.

signal activation_changed
## A squad's activation has just started; e.g. MoraleController runs mandatory
## tests here. Emitted after activation_changed.
signal squad_activated(state: SquadState)

enum Result { OK, NO_SQUAD, NOT_IN_PHASE, ACTIVATION_IN_PROGRESS, WRONG_PLAYER, ALREADY_ACTIVATED, NOT_ELIGIBLE, ENGAGED }

## Phases in which a squad committed to an engagement may not activate.
const ENGAGED_RESTRICTED_PHASES: Array[TurnManager.Phase] = [
    TurnManager.Phase.MOVEMENT, TurnManager.Phase.SHOOTING, TurnManager.Phase.CHARGE]

## The squad currently activated, or null.
var active_squad: SquadState = null
## While true the active squad's activation cannot be ended by the player,
## e.g. while the defender allocates wounds from its shooting.
var locked := false:
    set(value):
        locked = value
        activation_changed.emit()

## Decides Charge-phase eligibility: Callable(state: SquadState) -> bool.
## No squad is eligible while it is unset.
var charge_rule := Callable()
## The round-long engagement commitments; none restrict activation if null.
var engagements: EngagementTracker:
    set(value):
        if engagements and engagements.engagements_changed.is_connected(_on_engagements_changed):
            engagements.engagements_changed.disconnect(_on_engagements_changed)
        engagements = value
        if engagements:
            engagements.engagements_changed.connect(_on_engagements_changed)

var _battle: BattleState
var _turn_manager: TurnManager
## Squad ids that have completed an activation in the current phase.
var _activated: Dictionary = {}
## Squad ids whose waiting activation was withdrawn this phase.
var _withdrawn: Dictionary = {}
## Squad ids counted as eligible when the current phase began, or freed since
## (_add_freed_squads).
var _counted: Dictionary = {}


func bind(battle: BattleState, turn_manager: TurnManager) -> void:
    _battle = battle
    _turn_manager = turn_manager
    battle.squad_removed.connect(_on_squad_removed)
    turn_manager.phase_changed.connect(_on_phase_changed)
    turn_manager.activation_ended.connect(_on_turn_manager_activation_ended)


static func is_eligible(state: SquadState, phase: TurnManager.Phase) -> bool:
    if TurnManager.is_procedure_phase(phase):
        return false  # no squad activates in a procedure phase (Morale included)
    if phase == TurnManager.Phase.CHARGE:
        return false  # Charge eligibility needs battle context: see is_squad_eligible.
    return true


## Whether `state` may activate in `phase`, including the Charge rule.
func is_squad_eligible(state: SquadState, phase: TurnManager.Phase) -> bool:
    if _turn_manager and _turn_manager.is_procedure(phase):
        return false
    if _turn_manager and state.idle_round > 0 and state.idle_round == _turn_manager.turn_number:
        return false
    if is_engaged_restricted(state, phase) and not is_rally_only(state, phase):
        return false
    if state.transport and phase != TurnManager.Phase.MOVEMENT:
        return phase == TurnManager.Phase.SHOOTING and TransportRules.can_shoot_from_inside(state, _battle.get_squads())
    if phase == TurnManager.Phase.CHARGE:
        return charge_rule.is_valid() and charge_rule.call(state) and not _withdrawn.has(state.squad_id)
    return is_eligible(state, phase)


## True if `phase` is one in which engaged squads may not activate and
## `state` is engaged: committed to an engagement this round, or in base
## contact with an enemy now. Only with `engagements` bound.
func is_engaged_restricted(state: SquadState, phase: TurnManager.Phase) -> bool:
    if engagements == null or phase not in ENGAGED_RESTRICTED_PHASES:
        return false
    if state.transport or state.is_vehicle() and phase == TurnManager.Phase.MOVEMENT:
        return false
    if engagements.is_committed(state.squad_id):
        return true
    return _battle != null and ChargeRules.in_enemy_contact(state, _battle.get_squads())


## True while an activation phase is running (squads are activating or due to).
## Read-only, for display.
func is_in_activation_phase() -> bool:
    return _turn_manager != null and _turn_manager.state in [TurnManager.State.IN_PHASE,
        TurnManager.State.ACTIVATION_IN_PROGRESS]


## True if `state` still has an activation it can use in the current activation
## phase: it was counted eligible when the phase began, has not activated, is
## not activating now and was not withdrawn, and is still eligible
## (is_squad_eligible). Either player's squads. Read-only, for display: it
## decides nothing.
func is_available(state: SquadState) -> bool:
    if state == null or not is_in_activation_phase():
        return false
    if not _counted.has(state.squad_id) or _withdrawn.has(state.squad_id) or has_activated(state) \
            or is_active_squad(state):
        return false
    return is_squad_eligible(state, _turn_manager.current_phase)


## True if `state` may activate in `phase` only to attempt its rally: it is
## Broken, has not attempted to rally this turn, and engagement alone would
## block its Movement activation.
func is_rally_only(state: SquadState, phase: TurnManager.Phase) -> bool:
    return phase == TurnManager.Phase.MOVEMENT and state.morale_status == SquadState.MoraleStatus.BROKEN \
        and not state.rally_attempted_this_turn and is_engaged_restricted(state, phase)


## Removes the waiting activation of `state`, which has just become ineligible
## in the current phase (e.g. it was charged before it could declare). Does
## nothing if it has activated, is activating, or was already withdrawn.
func withdraw(state: SquadState) -> bool:
    if state == null or has_activated(state) or is_active_squad(state) or _withdrawn.has(state.squad_id):
        return false
    if _turn_manager.state != TurnManager.State.IN_PHASE and _turn_manager.state != TurnManager.State.ACTIVATION_IN_PROGRESS:
        return false
    if not _counted.has(state.squad_id):
        return false
    _withdrawn[state.squad_id] = true
    _turn_manager.remove_squad_activation(state.get_player())
    activation_changed.emit()
    return true


## The player entitled to activate next (or activating now), or NO_PLAYER.
func get_active_player() -> int:
    return _turn_manager.active_player if _turn_manager else TurnManager.NO_PLAYER


func get_phase() -> TurnManager.Phase:
    return _turn_manager.current_phase


func is_active_squad(state: SquadState) -> bool:
    return state != null and state == active_squad


func has_activated(state: SquadState) -> bool:
    return state != null and _activated.has(state.squad_id)


func get_activated_squads() -> Array[SquadState]:
    var squads: Array[SquadState] = []
    for state in _battle.get_all_squads():
        if _activated.has(state.squad_id):
            squads.append(state)
    return squads


## Whether `state` may be activated now. Changes nothing.
func can_activate(state: SquadState) -> Result:
    if state == null:
        return Result.NO_SQUAD
    if _turn_manager.state == TurnManager.State.ACTIVATION_IN_PROGRESS:
        return Result.ACTIVATION_IN_PROGRESS
    if _turn_manager.state != TurnManager.State.IN_PHASE:
        return Result.NOT_IN_PHASE
    if has_activated(state):
        return Result.ALREADY_ACTIVATED
    if state.get_player() != _turn_manager.active_player:
        return Result.WRONG_PLAYER
    if is_engaged_restricted(state, _turn_manager.current_phase) and not is_rally_only(state, _turn_manager.current_phase):
        return Result.ENGAGED
    if not is_squad_eligible(state, _turn_manager.current_phase):
        return Result.NOT_ELIGIBLE
    if not _counted.has(state.squad_id) or _withdrawn.has(state.squad_id):
        return Result.NOT_ELIGIBLE  # it has no activation of its own this phase
    return Result.OK


func activate(state: SquadState) -> Result:
    var result := can_activate(state)
    if result != Result.OK:
        return result
    active_squad = state
    _turn_manager.start_activation()
    activation_changed.emit()
    squad_activated.emit(state)
    return result


## Completes the active squad's activation; play passes per TurnManager.
func end_activation() -> bool:
    if active_squad == null:
        push_error("ActivationController.end_activation: no squad is activated")
        return false
    if locked:
        return false
    var phase := _turn_manager.current_phase
    var turn := _turn_manager.turn_number
    # Before the hand-over, which would end the phase if nobody else is waiting.
    _add_freed_squads()
    var ended := _turn_manager.end_activation()
    # The activation may have moved a squad into contact with a waiting enemy;
    # only act if this is still the same phase (it may have ended meanwhile).
    if _turn_manager.current_phase == phase and _turn_manager.turn_number == turn:
        _withdraw_restricted()
    # TurnManager emits activation_ended before choosing the next player, so
    # report the change only once the hand-over is complete.
    activation_changed.emit()
    return ended


func _on_turn_manager_activation_ended(_player: int, _phase: TurnManager.Phase) -> void:
    if active_squad:
        _activated[active_squad.squad_id] = true
        active_squad = null


func _on_phase_changed(phase: TurnManager.Phase, _turn: int) -> void:
    _activated.clear()
    _withdrawn.clear()
    _counted.clear()
    active_squad = null
    if _turn_manager.is_procedure(phase):
        # Procedure phases run their own procedure (TurnManager); no squad
        # activates in them.
        activation_changed.emit()
        return
    if _battle.get_all_squads().is_empty() and _turn_manager.round_limit <= 0:
        # Nothing can ever activate and no round limit ends the game: starting
        # phases would cycle forever. With a limit, the empty phases run on
        # (each ends at once) to the end of the last round.
        activation_changed.emit()
        return
    var counts := {TurnManager.PLAYER_ONE: 0, TurnManager.PLAYER_TWO: 0}
    for state in _battle.get_all_squads():
        if is_squad_eligible(state, phase) and counts.has(state.get_player()):
            counts[state.get_player()] += 1
            _counted[state.squad_id] = true
    activation_changed.emit()
    # May end the phase at once (e.g. Morale with no tests), which re-enters here.
    _turn_manager.begin_phase(counts[TurnManager.PLAYER_ONE], counts[TurnManager.PLAYER_TWO])
    activation_changed.emit()


## Gives an activation to every squad that was engaged when the Movement phase
## began and is engaged no longer. Engagements only break when an activation
## moves a squad away or off the battlefield, so end_activation is the one
## place to look.
func _add_freed_squads() -> void:
    if _turn_manager.current_phase != TurnManager.Phase.MOVEMENT:
        return
    for state in _battle.get_all_squads():
        if not _counted.has(state.squad_id) and is_squad_eligible(state, TurnManager.Phase.MOVEMENT) \
                and _turn_manager.add_squad_activation(state.get_player()):
            _counted[state.squad_id] = true


## A squad committed mid-phase (e.g. charged) can no longer act this phase.
func _on_engagements_changed() -> void:
    _withdraw_restricted()


## Withdraws every waiting squad that has become engaged-restricted.
func _withdraw_restricted() -> void:
    if _turn_manager == null or _battle == null or engagements == null:
        return
    if _turn_manager.current_phase not in ENGAGED_RESTRICTED_PHASES:
        return
    for state in _battle.get_all_squads():
        if _counted.has(state.squad_id) and is_engaged_restricted(state, _turn_manager.current_phase) \
                and not is_rally_only(state, _turn_manager.current_phase):
            withdraw(state)


func _on_squad_removed(state: SquadState) -> void:
    if is_active_squad(state):
        end_activation()
    elif not has_activated(state) and _counted.has(state.squad_id) and not _withdrawn.has(state.squad_id) \
            and (_turn_manager.state == TurnManager.State.IN_PHASE
                or _turn_manager.state == TurnManager.State.ACTIVATION_IN_PROGRESS):
        _turn_manager.remove_squad_activation(state.get_player())
    _withdraw_unable_to_charge()
    activation_changed.emit()


## Withdraws every squad waiting in the Charge phase that can no longer declare
## a charge. A squad removed from the battlefield may have been the last enemy;
## the phase would otherwise wait for activations nobody can take.
func _withdraw_unable_to_charge() -> void:
    for state in _battle.get_all_squads():
        if _turn_manager.current_phase != TurnManager.Phase.CHARGE:
            return  # withdrawing the last waiting squad may end the phase
        if _counted.has(state.squad_id) and not is_squad_eligible(state, TurnManager.Phase.CHARGE):
            withdraw(state)
