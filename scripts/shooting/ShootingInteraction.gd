extends Node
class_name ShootingInteraction
## Turns a click on an enemy squad in the Shooting phase into a shooting order,
## battlefield first: the player selects one of their squads and clicks a
## target, without pressing Activate. Interface behaviour only: every check
## stays with the ActivationController (who may activate) and the
## ShootingController (what may be shot); this node only decides what a click
## means and holds one pending confirmation. No drawing code.
##
## The firing squad is the activated squad if one is active, else the
## selected squad. A click on `target` (target_clicked):
##   - A target the firing squad may not shoot (ShootingController.check_order)
##     is refused with the usual shot_rejected feedback; nothing changes.
##   - A firing squad that is not active must be able to activate now
##     (ActivationController.can_activate); otherwise the click is refused and
##     nothing changes.
##   - A squad whose models carry a choice of weapon (has_weapon_choice) that
##     is not yet active fires only once the player has chosen its weapon this
##     phase (the Weapon button); until then the click is refused.
##   - A squad that must choose between single and double shots at the target
##     (ShootingController.has_shots_choice): the click marks the target as pending
##     and asks. A second click on it fires double shots; choose_shots fires
##     either (the buttons of the ActivationPanel).
##   - IN_RANGE: the squad is activated if it is not already, and fires.
##   - Anything else (out of range, or visible with no model able to fire): the
##     click only marks the target as pending. A second click on the same
##     target with the same firing squad confirms: the squad is activated if
##     needed and fires (the order spends the activation even if nothing can
##     fire, as before). A click on any other squad, or on open ground
##     (cancel), cancels the pending order; a new order needs a fresh click.
## The pending order is also cancelled when the selection, the phase or the
## activation state changes so the firing squad can no longer act, when either
## squad leaves the battlefield, or when the game ends. A pending target that
## has become invalid is never fired at.
## Every refusal is reported, on the first click and on confirmation alike:
## activation refusals through activation_refused, target refusals through the
## ShootingController's usual shot_rejected. A pending shot dropped because its
## squad can no longer act reports why (activation_refused) after the cancel.

signal pending_changed(firing: SquadState, target: SquadState)
## A click was refused because `firing` cannot act now (an
## ActivationController.Result), or because it must choose its weapon first.
signal activation_refused(firing: SquadState, result: ActivationController.Result)
signal weapon_choice_required(firing: SquadState)

enum Outcome { FIRED, CONFIRM_REQUIRED, CANCELLED, REFUSED, WEAPON_CHOICE_REQUIRED }

var _turn_manager: TurnManager
var _activation: ActivationController
var _shooting: ShootingController
var _selection: SelectionManager
var _pending_firing: SquadState
var _pending_target: SquadState
## True while the pending order waits for the choice of single or double shots.
var _asks_shots := false
## Why the last click was refused (an ActivationController.Result), for feedback.
var last_activation_refusal := ActivationController.Result.OK


func bind(turn_manager: TurnManager, activation: ActivationController, shooting: ShootingController,
        selection: SelectionManager, battle: BattleState) -> void:
    _turn_manager = turn_manager
    _activation = activation
    _shooting = shooting
    _selection = selection
    selection.selection_changed.connect(func(_state): cancel())
    turn_manager.phase_changed.connect(func(_phase, _turn): cancel())
    turn_manager.game_ended.connect(func(_turn): cancel())
    battle.squad_removed.connect(_on_squad_removed)
    activation.activation_changed.connect(_on_activation_changed)


func get_pending_firing() -> SquadState:
    return _pending_firing


func get_pending_target() -> SquadState:
    return _pending_target


func has_pending() -> bool:
    return _pending_target != null


## True if the pending order waits for the choice of single or double shots.
func is_asking_shots() -> bool:
    return has_pending() and _asks_shots


## Fires the pending order that waits for it with single or `double` shots.
func choose_shots(double: bool) -> Outcome:
    if not is_asking_shots():
        return Outcome.REFUSED
    var firing := _pending_firing
    var target := _pending_target
    cancel()
    return _fire(firing, target, double)


## The squad a target click would fire: the active squad, else the selection.
func firing_squad() -> SquadState:
    if _activation.active_squad:
        return _activation.active_squad
    return _selection.selected_squad


## Clears the pending order, if any.
func cancel() -> void:
    if _pending_target == null and _pending_firing == null:
        return
    _pending_firing = null
    _pending_target = null
    pending_changed.emit(null, null)


## A click on `target` in the Shooting phase. See the header.
func target_clicked(target: SquadState) -> Outcome:
    last_activation_refusal = ActivationController.Result.OK
    var firing := firing_squad()
    if has_pending():
        var confirming := target == _pending_target and firing == _pending_firing
        var pending_target := _pending_target
        var double := _asks_shots
        cancel()
        if not confirming:
            return Outcome.CANCELLED
        return _fire(firing, pending_target, double)
    if _turn_manager.is_game_over() or _turn_manager.current_phase != TurnManager.Phase.SHOOTING:
        return Outcome.REFUSED
    if _refuse_if_blocked(firing, target):
        return Outcome.REFUSED
    if not _activation.is_active_squad(firing) and _shooting.has_weapon_choice(firing) \
            and not _shooting.has_chosen_weapon(firing):
        weapon_choice_required.emit(firing)
        return Outcome.WEAPON_CHOICE_REQUIRED
    _asks_shots = _shooting.has_shots_choice(firing, target)
    if not _asks_shots and _shooting.target_feedback(firing, target) == ShootingController.TargetFeedback.IN_RANGE:
        return _fire(firing, target)
    _pending_firing = firing
    _pending_target = target
    pending_changed.emit(firing, target)
    return Outcome.CONFIRM_REQUIRED


## Activates `firing` if needed and orders the shot, re-checking everything
## first: a target that has become invalid is not fired at, and the reason is
## reported as on a first click.
func _fire(firing: SquadState, target: SquadState, double_shots := false) -> Outcome:
    if _turn_manager.is_game_over() or _turn_manager.current_phase != TurnManager.Phase.SHOOTING:
        return Outcome.REFUSED  # a pending shot never outlives these: both cancel it
    if _refuse_if_blocked(firing, target):
        return Outcome.REFUSED
    if not _activation.is_active_squad(firing):
        last_activation_refusal = _activation.activate(firing)
        if last_activation_refusal != ActivationController.Result.OK:
            activation_refused.emit(firing, last_activation_refusal)
            return Outcome.REFUSED
    var result := _shooting.order_shot(firing, target, double_shots)
    return Outcome.FIRED if result == ShootingRules.OrderResult.OK else Outcome.REFUSED


## Runs the authoritative checks for `firing` shooting `target` now and, if
## one refuses, reports it through the usual feedback and returns true:
## nothing to fire with or wounds pending (order_shot's own rejection), the
## squad unable to act (activation_refused), or the target refused
## (check_order, reported as shot_rejected). Changes no game state.
func _refuse_if_blocked(firing: SquadState, target: SquadState) -> bool:
    if firing == null or _shooting.is_allocation_pending():
        _shooting.order_shot(firing, target)  # refused, and reported, as before
        return true
    if not _can_act(firing):
        last_activation_refusal = _activation.can_activate(firing)
        activation_refused.emit(firing, last_activation_refusal)
        return true
    var check := _shooting.check_order(firing, target)
    if check != ShootingRules.OrderResult.OK:
        _shooting.report_rejection(firing, target, check)
        return true
    return false


## The squad is active, or could activate now.
func _can_act(firing: SquadState) -> bool:
    return _activation.is_active_squad(firing) \
        or _activation.can_activate(firing) == ActivationController.Result.OK


func _on_squad_removed(state: SquadState) -> void:
    if state == _pending_firing or state == _pending_target:
        cancel()


func _on_activation_changed() -> void:
    if _pending_firing and not _can_act(_pending_firing):
        var firing := _pending_firing
        cancel()
        last_activation_refusal = _activation.can_activate(firing)
        activation_refused.emit(firing, last_activation_refusal)
