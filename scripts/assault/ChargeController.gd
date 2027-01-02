extends Node
class_name ChargeController
## Applies charge declarations in the Charge phase: validates them with
## ChargeRules, rolls the squad's single D6, moves the models as ChargePlan
## (SquadMover.plan_charge) plans for the rolled distance, records a successful charge in the round-long
## EngagementTracker, and ends the charging squad's activation. Has no input
## or drawing code.
##
##   - A refused declaration changes nothing and does not spend the
##     activation; the player may declare again or end the activation.
##   - An accepted declaration always spends the activation. A failed charge
##     still moves the models as far as the roll allows, but commits nobody.
##   - A squad with Speed Burst (SquadData.has_speed_burst), or near
##     a hero with an Aura (AbilityRules), whose roll does not
##     reach the target rolls once more before it moves; the second roll stands.
##   - A successful charge commits the charger and its target to one
##     engagement (joining the target's if it already has one) and locks the
##     charger's attack target. A target that had not yet activated this phase
##     loses its Charge activation: it is now engaged.
##   - A target that is Broken when successfully charged takes the charged-
##     squad morale test at once (MoraleController.resolve_charged), before the
##     charge is reported and before any Assault eligibility is decided: a pass
##     rallies it, a fail destroys it. It tests once per charge that reaches it;
##     a pass leaves it no longer Broken, so a later charge does not test it.
##   - A target with return fire (ReturnFire) shoots before the roll, and the charge
##     goes on once the losses are placed, if charger and target are still there.
##   - preview() plans the same charge at the maximum distance (Movement + 6)
##     with the same ChargePlan, for display: it rolls nothing and changes
##     nothing.

## The target of a charge has shot at `result.target_squad`; losses are not placed yet.
signal return_fired(result: CombatResult)
signal charge_resolved(result: ChargeResult)
signal charge_rejected(charger: SquadState, target: SquadState, result: ChargeRules.Result)

var dice := DiceRoller.new()
## Battlefield terrain: difficult and impassable areas. None if null.
var terrain: TerrainMap
var board_size := Vector2.ZERO
## The last accepted charge.
var last_result: ChargeResult
## Takes the charged-squad test of a Broken target; with none bound, a Broken
## target is charged but untested.
var morale: MoraleController

## Lets players play tactics cards when a charge is declared; none if null.
var tactics: TacticsController
## Places the losses of return fire, and what its guns see; nobody returns fire
## without both.
var casualties: CasualtyAllocator
var shooting: ShootingController

var _turn_manager: TurnManager
var _activation: ActivationController
var _battle: BattleState
var _tracker: EngagementTracker


func bind(turn_manager: TurnManager, activation: ActivationController, battle: BattleState,
        tracker: EngagementTracker, board_units: Vector2) -> void:
    _turn_manager = turn_manager
    _activation = activation
    _battle = battle
    _tracker = tracker
    board_size = board_units
    activation.charge_rule = func(state: SquadState) -> bool:
        return ChargeRules.can_declare_any(state, _battle.get_squads(), _tracker)


## Declares a charge by `charger` against `target`. Returns the result; only
## an OK declaration rolls, moves models and spends the activation, once the target's
## player has answered if they can play a tactics card.
func declare_charge(charger: SquadState, target: SquadState) -> ChargeRules.Result:
    var activated := _activation.is_active_squad(charger)
    var result := ChargeRules.validate(charger, target, _turn_manager.current_phase, activated,
        _battle.get_squads(), _tracker)
    if result != ChargeRules.Result.OK:
        charge_rejected.emit(charger, target, result)
        return result
    if tactics:
        tactics.charge_declared(charger, target, _charge.bind(charger, target))
    else:
        _charge(charger, target)
    return result


## The charge declare_charge has accepted: the target may shoot first.
func _charge(charger: SquadState, target: SquadState) -> void:
    var shots: CombatResult = null
    if casualties and shooting and would_return_fire(target):
        shots = ReturnFire.resolve(target, charger, shooting.line_of_sight, dice, terrain)
    if shots == null:
        _roll_charge(charger, target)
        return
    return_fired.emit(shots)
    _activation.locked = true
    casualties.queue_resolved.connect(_after_return_fire.bind(charger, target), CONNECT_ONE_SHOT)
    casualties.enqueue([shots] as Array[CombatResult])


## The charge goes on, unless the shots or an explosion destroyed either squad.
func _after_return_fire(results: Array[CombatResult], charger: SquadState, target: SquadState) -> void:
    casualties.resolve_destructions(results)
    _activation.locked = false
    if charger.get_model_count() > 0 and target.get_model_count() > 0:
        _roll_charge(charger, target)
        return
    charger.readied = Tactics.Card.NONE
    charger.snared = 0
    if _activation.is_active_squad(charger):
        _activation.end_activation()


## Whether `target` would shoot at a squad that charges it now.
func would_return_fire(target: SquadState) -> bool:
    return ReturnFire.may_fire(target, _battle.get_squads(), _tracker)


## Rolls and moves the charge.
func _roll_charge(charger: SquadState, target: SquadState) -> void:
    var outcome := ChargeResult.new()
    outcome.charger = charger
    outcome.target = target
    outcome.is_all_out = charger.readied == Tactics.Card.ALL_OUT_CHARGE
    outcome.snared = charger.snared
    outcome.assault_bonus = ChargeRules.assault_bonus(charger, target)
    outcome.roll = dice.roll_d6()
    outcome.distance = ChargeRules.charge_distance(charger, outcome.roll, target)
    var plan := ChargePlan.compute(charger, target, outcome.distance, _battle.get_squads(), terrain, board_size)
    if tactics and not plan.succeeds():
        tactics.charge_fell_short(charger, target, outcome, _finish_charge.bind(outcome, plan))
    else:
        _finish_charge(outcome, plan)


## Rolls again if the charge fell short and it may, by a card or else by a rule of the
## squad's own: never twice. Then moves it.
func _finish_charge(outcome: ChargeResult, plan: ChargePlan) -> void:
    var charger := outcome.charger
    var target := outcome.target
    if charger.is_storming:
        outcome.is_storming = true
        plan = _roll_again(outcome, Tactics.STORM_BONUS)
    elif AbilityRules.rerolls_charge(charger, _battle.get_squads()) and not plan.succeeds() and outcome.roll < ChargeRules.MAX_ROLL:
        if not charger.data.has_speed_burst:
            outcome.aura = AbilityRules.aura_over(charger, _battle.get_squads())
        plan = _roll_again(outcome)
    for model in charger.get_living_models():
        outcome.paths[model.model_id] = [model.position, plan.positions[model.model_id]]
    if charger.is_vehicle():
        outcome.turn_cost = plan.mover_plan.turn_cost
        outcome.turn_blocked = plan.mover_plan.turn_blocked
        charger.facing_degrees = plan.mover_plan.facing
    charger.place_models(plan.positions)
    _check_layout()
    outcome.models_in_contact = plan.models_in_contact()
    outcome.succeeded = plan.succeeds()
    if outcome.succeeded:
        charger.charged_this_turn = true
        target.was_charged_this_turn = true
        outcome.engagement = _tracker.record_charge(charger.squad_id, target.squad_id)
        _activation.withdraw(target)
        if morale and target.morale_status == SquadState.MoraleStatus.BROKEN:
            outcome.target_test = morale.resolve_charged(target)
    charger.readied = Tactics.Card.NONE
    charger.is_storming = false
    charger.snared = 0
    last_result = outcome
    charge_resolved.emit(outcome)
    if _activation.is_active_squad(charger):
        _activation.end_activation()


## A second roll, with `bonus` added, in place of the first. Returns the plan for it.
func _roll_again(outcome: ChargeResult, bonus := 0) -> ChargePlan:
    outcome.short_roll = outcome.roll
    outcome.short_distance = outcome.distance
    outcome.roll = dice.roll_d6()
    outcome.distance = ChargeRules.charge_distance(outcome.charger, outcome.roll + bonus, outcome.target)
    return ChargePlan.compute(outcome.charger, outcome.target, outcome.distance, _battle.get_squads(), terrain, board_size)


## Whether declare_charge would accept `charger` charging `target` if
## `charger` were the activated squad. Changes nothing; for checking a target
## before an implicit activation.
func check_declaration(charger: SquadState, target: SquadState) -> ChargeRules.Result:
    return ChargeRules.validate(charger, target, TurnManager.Phase.CHARGE, true, _battle.get_squads(), _tracker)


## Reports a refused declaration (charge_rejected) found by check_declaration
## before any activation, with the same feedback as a refused declare_charge.
func report_rejection(charger: SquadState, target: SquadState, result: ChargeRules.Result) -> void:
    charge_rejected.emit(charger, target, result)


## The maximum-reach preview of `charger` charging `target`: the ChargePlan
## for Movement + 6, with every model's path. Rolls no die and changes no
## state; it is not the charge's result, which depends on the roll.
func preview(charger: SquadState, target: SquadState) -> ChargePlan:
    return ChargePlan.compute(charger, target, ChargeRules.max_charge_distance(charger, target), _battle.get_squads(),
        terrain, board_size, true)


## Charges must never leave bases overlapping, nor touch a non-target enemy.
func _check_layout() -> void:
    for pair in ModelPlacement.find_overlaps(_battle.get_squads()):
        push_error("ChargeController: %s overlaps %s" % [ModelPlacement.describe(pair[0], pair[1]),
            ModelPlacement.describe(pair[2], pair[3])])
