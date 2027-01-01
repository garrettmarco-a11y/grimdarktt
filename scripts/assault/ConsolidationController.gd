extends Node
class_name ConsolidationController
## Runs the Consolidation phase as an automatic procedure, after every Assault
## engagement has resolved. Has no input or drawing code.
##
## Rules (approved by the project lead):
##   - Every Broken squad still on the battlefield that took part in an
##     engagement this round falls back instead of consolidating, whether it
##     was Broken before the Assault phase or became Broken during it (a
##     failed assault-loss test). Each falls back once, through the
##     MoraleController, in engagement resolution order and each engagement's
##     turn order, after the contact snapshot below and before any squad
##     consolidates. A squad already removed (for instance destroyed by its
##     charged-squad test) does nothing.
##   - Every surviving, non-Broken squad that fought in an engagement this
##     round consolidates, whether its side won, lost or drew.
##   - Squads go in engagement resolution order, each engagement's squads in
##     its turn order; models in the mover's deterministic order.
##   - Each living model may move up to DISTANCE (fixed, not a share of
##     Movement), with difficult terrain ignored and impassable terrain, the
##     board edge and bases blocking (friendly squads' models may be passed
##     through, never ended on: SquadMover). A model that was in base contact
##     with an enemy model when the phase began stays where it is; which
##     models those are is fixed once, at the start of the phase, before any
##     Broken squad falls back or any squad consolidates. A model in contact
##     with an enemy that then falls back still stays where it is, and contact
##     made by an earlier squad's consolidation never stops a later model
##     moving.
##   - The others head for the nearest living model of the squad's declared
##     attack target, if that squad is still on the battlefield; otherwise of
##     the nearest living enemy squad of the engagement (edge to edge, ties by
##     squad_id). With no enemy left, the squad stays.
##   - A vehicle pays for turning towards its target out of DISTANCE, and stays
##     where it is with catastrophic leg damage (VehicleRules).
##   - Consolidation uses no Movement allowance, grants no attack, starts no
##     assault and changes no engagement record: contacts it makes count as
##     ongoing engagements next round.

signal consolidated(entries: Array)

## Fixed consolidation distance, in board units.
const DISTANCE := 2.0

## Battlefield terrain: impassable areas block. None if null.
var terrain: TerrainMap
## Falls Broken participants back; with none bound, they simply do not
## consolidate.
var morale: MoraleController
## The last phase's fall-backs: one MoraleResult per Broken participant.
var last_fallbacks: Array[MoraleResult] = []
var board_size := Vector2.ZERO
## The last phase's report: one Dictionary per consolidating squad with
## "squad", "target", "moved" (models that moved), "held" (models that stayed
## in contact) and "paths" (model_id -> [start, end]).
var last_report: Array = []

## Lets players play tactics cards before the phase runs; none if null.
var tactics: TacticsController
## The squads that press their advantage in this phase (the card): each moves up to
## Tactics.PRESS_DISTANCE, and only its models still in contact once Broken squads
## have fallen back stay where they are.
var pressing: Array[SquadState] = []

var _turn_manager: TurnManager
var _battle: BattleState
var _tracker: EngagementTracker
var _engagements: EngagementController


func bind(turn_manager: TurnManager, battle: BattleState, tracker: EngagementTracker,
        engagements: EngagementController, board_units: Vector2) -> void:
    _turn_manager = turn_manager
    _battle = battle
    _tracker = tracker
    _engagements = engagements
    board_size = board_units
    turn_manager.register_procedure(TurnManager.Phase.CONSOLIDATION, _run)


## Consolidates every eligible squad of `outcomes` (engagements in resolution
## order). Returns the report.
func consolidate(outcomes: Array) -> Array:
    var report := []
    # 1. Phase-start snapshot: the living models already in enemy contact.
    var held_at_start := {}
    var squads := _battle.get_squads()
    for outcome in outcomes:
        for squad in outcome.squads:
            for model in squad.get_living_models():
                if EngagementRules.model_in_enemy_contact(squad, model, squads):
                    held_at_start[model] = true
    # 2. Every Broken participant falls back, once each.
    var fallbacks: Array[MoraleResult] = []
    var fell_back := {}
    for outcome in outcomes:
        for squad in outcome.squads:
            if morale and not fell_back.has(squad) and _on_battlefield(squad) \
                    and squad.morale_status == SquadState.MoraleStatus.BROKEN:
                fell_back[squad] = true
                fallbacks.append(morale.fall_back(squad))
    last_fallbacks = fallbacks
    for squad in pressing:
        for model in squad.get_living_models():
            if not EngagementRules.model_in_enemy_contact(squad, model, _battle.get_squads()):
                held_at_start.erase(model)
    # 3. The non-Broken participants consolidate, using the snapshot.
    for outcome in outcomes:
        var enemies_of := func(squad: SquadState) -> Array:
            return outcome.squads.filter(func(s: SquadState) -> bool:
                return s.get_player() != squad.get_player() and _on_battlefield(s))
        for squad in outcome.squads:
            if not _on_battlefield(squad) or squad.morale_status == SquadState.MoraleStatus.BROKEN:
                continue
            var enemies: Array = enemies_of.call(squad)
            var target := _target_for(squad, enemies)
            if target == null:
                continue
            var moving: Array[ModelState] = []
            var held := 0
            for model in squad.get_living_models():
                if held_at_start.has(model) or VehicleRules.is_immobile(squad):
                    held += 1
                else:
                    moving.append(model)
            var entry := {"squad": squad, "target": target, "moved": 0, "held": held, "paths": {}}
            if not moving.is_empty():
                var plan := SquadMover.plan_consolidate(squad, moving, target,
                    Tactics.PRESS_DISTANCE if squad in pressing else DISTANCE, _battle.get_squads(),
                    terrain, board_size)
                var positions := {}
                for model in moving:
                    var end := plan.position_of(model)
                    entry.paths[model.model_id] = [model.position, end]
                    if end.distance_to(model.position) > ModelPlacement.CONTACT_TOLERANCE:
                        entry.moved += 1
                    positions[model.model_id] = end
                if squad.is_vehicle():
                    squad.facing_degrees = plan.facing
                squad.place_models(positions)
            report.append(entry)
    pressing.clear()
    _check_layout()
    last_report = report
    return report


func _run() -> void:
    var outcomes: Array = _engagements.outcomes if _engagements else []
    if tactics:
        tactics.before_consolidation(outcomes, _finish_phase.bind(outcomes))
    else:
        _finish_phase(outcomes)


## Whether `squad`, which fought in `outcome`, would have a model to move with the
## card Press the Advantage: one that touches no enemy but Broken ones, which fall
## back first.
func can_press(squad: SquadState, outcome: EngagementOutcome) -> bool:
    if not _on_battlefield(squad) or squad.morale_status == SquadState.MoraleStatus.BROKEN or VehicleRules.is_immobile(squad):
        return false
    if not outcome.squads.any(func(s: SquadState) -> bool: return s.get_player() != squad.get_player() and _on_battlefield(s)):
        return false
    var standing := _battle.get_squads().filter(func(s: SquadState) -> bool:
        return s == squad or s.morale_status != SquadState.MoraleStatus.BROKEN)
    return squad.get_living_models().any(func(model: ModelState) -> bool:
        return not EngagementRules.model_in_enemy_contact(squad, model, standing))


func _finish_phase(outcomes: Array) -> void:
    consolidated.emit(consolidate(outcomes))
    _turn_manager.complete_procedure_phase(TurnManager.Phase.CONSOLIDATION)


## The squad's declared target if still on the battlefield, else the nearest
## living enemy squad of the engagement.
func _target_for(squad: SquadState, enemies: Array) -> SquadState:
    var declared := _battle.get_squad(_tracker.attack_target_of(squad.squad_id)) if _tracker else null
    if declared and declared in enemies:
        return declared
    var best: SquadState = null
    var best_distance := INF
    var ordered := enemies.duplicate()
    ordered.sort_custom(func(a: SquadState, b: SquadState) -> bool: return String(a.squad_id) < String(b.squad_id))
    for enemy in ordered:
        var d := ChargeRules.closest_edge_distance(squad, enemy)
        if d < best_distance:
            best = enemy
            best_distance = d
    return best


func _on_battlefield(squad: SquadState) -> bool:
    return squad.get_model_count() > 0 and _battle.get_squad(squad.squad_id) == squad


func _check_layout() -> void:
    for pair in ModelPlacement.find_overlaps(_battle.get_squads()):
        push_error("ConsolidationController: %s overlaps %s" % [ModelPlacement.describe(pair[0], pair[1]),
            ModelPlacement.describe(pair[2], pair[3])])
