extends Node
class_name ChargeInteraction
## Turns a click on an enemy squad in the Charge phase into a charge,
## battlefield first, as ShootingInteraction does for shots: the player
## selects one of their squads and clicks a target, without pressing Activate.
## Interface behaviour only: who may activate stays with the
## ActivationController, what may be charged with ChargeRules (through the
## ChargeController), and where models go with ChargePlan. No drawing code.
##
## The charging squad is the activated squad if one is active, else the
## selected squad. A click on `target` (target_clicked):
##   - with nothing pending: the squad must be able to act (active, or able to
##     activate now) and the declaration must be valid
##     (ChargeController.check_declaration); otherwise the click is refused,
##     with the reason reported, and nothing changes. A valid click opens a
##     pending preview: ChargeController.preview, the maximum-reach plan
##     (Movement + 6) with every model's path. Nothing is activated, rolled or
##     moved.
##   - with a preview pending: a click on the same target by the same squad
##     confirms. Everything is checked again (refusals reported, the preview
##     dropped); the squad is activated if it is not already, and the charge
##     is declared: the ChargeController rolls its single D6 and moves the
##     models for the rolled distance. Any other click cancels the preview
##     without starting a new one.
## The preview is also dropped when the selection or the phase changes, when
## the charging squad can no longer act or the target can no longer be
## charged (with the reason reported), when either squad leaves the
## battlefield, or when the game ends. Cancelling rolls nothing and spends
## nothing.

signal preview_changed(charger: SquadState, target: SquadState, plan: ChargePlan)
## A click was refused, or a preview dropped, because `charger` cannot act.
signal activation_refused(charger: SquadState, result: ActivationController.Result)

enum Outcome { CHARGED, PREVIEW, CANCELLED, REFUSED }

var _turn_manager: TurnManager
var _activation: ActivationController
var _charge: ChargeController
var _selection: SelectionManager
var _pending_charger: SquadState
var _pending_target: SquadState
var _pending_plan: ChargePlan
## Why the last click was refused (an ActivationController.Result), for tests.
var last_activation_refusal := ActivationController.Result.OK


func bind(turn_manager: TurnManager, activation: ActivationController, charge: ChargeController,
        selection: SelectionManager, battle: BattleState, engagements: EngagementTracker = null) -> void:
    _turn_manager = turn_manager
    _activation = activation
    _charge = charge
    _selection = selection
    selection.selection_changed.connect(func(_state): cancel())
    turn_manager.phase_changed.connect(func(_phase, _turn): cancel())
    turn_manager.game_ended.connect(func(_turn): cancel())
    battle.squad_removed.connect(_on_squad_removed)
    activation.activation_changed.connect(_revalidate)
    if engagements:
        engagements.engagements_changed.connect(_revalidate)


func get_pending_charger() -> SquadState:
    return _pending_charger


func get_pending_target() -> SquadState:
    return _pending_target


## The maximum-reach preview on show, or null.
func get_pending_plan() -> ChargePlan:
    return _pending_plan


func has_pending() -> bool:
    return _pending_target != null


## The squad a target click would charge with: the active squad, else the
## selection.
func charging_squad() -> SquadState:
    if _activation.active_squad:
        return _activation.active_squad
    return _selection.selected_squad


## Drops the pending preview, if any. Rolls nothing, spends nothing.
func cancel() -> void:
    if _pending_target == null and _pending_charger == null:
        return
    _pending_charger = null
    _pending_target = null
    _pending_plan = null
    preview_changed.emit(null, null, null)


## A click on `target` in the Charge phase. See the header.
func target_clicked(target: SquadState) -> Outcome:
    last_activation_refusal = ActivationController.Result.OK
    var charger := charging_squad()
    if has_pending():
        var confirming := target == _pending_target and charger == _pending_charger
        var pending_target := _pending_target
        cancel()
        if not confirming:
            return Outcome.CANCELLED
        return _confirm(charger, pending_target)
    if _turn_manager.is_game_over() or _turn_manager.current_phase != TurnManager.Phase.CHARGE:
        return Outcome.REFUSED
    if _refuse_if_blocked(charger, target):
        return Outcome.REFUSED
    _pending_charger = charger
    _pending_target = target
    _pending_plan = _charge.preview(charger, target)
    preview_changed.emit(charger, target, _pending_plan)
    return Outcome.PREVIEW


## Re-checks, activates `charger` if needed and declares the charge (the one
## D6 is rolled there).
func _confirm(charger: SquadState, target: SquadState) -> Outcome:
    if _turn_manager.is_game_over() or _turn_manager.current_phase != TurnManager.Phase.CHARGE:
        return Outcome.REFUSED  # a preview never outlives these: both cancel it
    if _refuse_if_blocked(charger, target):
        return Outcome.REFUSED
    if not _activation.is_active_squad(charger):
        last_activation_refusal = _activation.activate(charger)
        if last_activation_refusal != ActivationController.Result.OK:
            activation_refused.emit(charger, last_activation_refusal)
            return Outcome.REFUSED
    var result := _charge.declare_charge(charger, target)
    return Outcome.CHARGED if result == ChargeRules.Result.OK else Outcome.REFUSED


## Runs the authoritative checks for `charger` charging `target` now and, if
## one refuses, reports it and returns true: no squad (the ChargeController's
## own rejection), the squad unable to act (activation_refused), or the
## declaration refused (check_declaration, reported as charge_rejected).
## Changes no game state.
func _refuse_if_blocked(charger: SquadState, target: SquadState) -> bool:
    if charger == null:
        _charge.report_rejection(charger, target, ChargeRules.Result.NO_SQUAD)
        return true
    if not _can_act(charger):
        last_activation_refusal = _activation.can_activate(charger)
        activation_refused.emit(charger, last_activation_refusal)
        return true
    var check := _charge.check_declaration(charger, target)
    if check != ChargeRules.Result.OK:
        _charge.report_rejection(charger, target, check)
        return true
    return false


## The squad is active, or could activate now.
func _can_act(charger: SquadState) -> bool:
    return _activation.is_active_squad(charger) \
        or _activation.can_activate(charger) == ActivationController.Result.OK


func _on_squad_removed(state: SquadState) -> void:
    if state == _pending_charger or state == _pending_target:
        cancel()


## Drops the preview, saying why, once the charger can no longer act or the
## target can no longer be charged.
func _revalidate() -> void:
    if _pending_charger == null:
        return
    var charger := _pending_charger
    var target := _pending_target
    if not _can_act(charger):
        cancel()
        last_activation_refusal = _activation.can_activate(charger)
        activation_refused.emit(charger, last_activation_refusal)
        return
    var check := _charge.check_declaration(charger, target)
    if check != ChargeRules.Result.OK:
        cancel()
        _charge.report_rejection(charger, target, check)
