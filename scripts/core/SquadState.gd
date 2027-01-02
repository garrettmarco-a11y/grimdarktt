extends RefCounted
class_name SquadState
## A squad's current condition on the battlefield (runtime only, never saved).
##
## SquadData describes what the squad is; SquadState describes where it is now.
## Statistics are read from `data` and never copied here. Together with its
## ModelStates this is the authoritative source for model positions, movement
## tracking and casualties; visual tokens follow it. Movement rules live in
## MovementRules / SquadMover / MovementController, damage rules in
## DamageRules / ShootingController.
##
## Every model has its own authoritative position (ModelState.position). The
## squad's anchor (board_position) is the current leader's position: the first
## surviving model in the original model order.

signal position_changed(state: SquadState)
## Emitted when movement tracking (turn start, allowance or completion) changes.
signal movement_changed(state: SquadState)
## Emitted when a model takes damage, is removed, or the leader changes.
signal models_changed(state: SquadState)
## Emitted when morale_status, a per-turn morale restriction or its mark changes.
signal morale_changed(state: SquadState)
## Emitted when a vehicle's system damage changes.
signal systems_changed(state: SquadState)
## Emitted when the squad gets into or out of a transport, and by that transport.
signal carrying_changed(state: SquadState)

## Morale condition. Broken takes precedence over Shaken; they never stack.
enum MoraleStatus { STEADY, SHAKEN, BROKEN }
## How the squad got out of a transport this round (TransportRules): not at all,
## before the transport moved, after it moved, or because it was destroyed.
enum Exit { NONE, FREE, LATE, WRECKED }

## Stable identifier, taken from the squad's data at creation.
var squad_id: StringName:
    get:
        return _squad_id
    set(_value):
        push_error("SquadState.squad_id is read-only")
## The squad's persistent configuration.
var data: SquadData:
    get:
        return _data
    set(_value):
        push_error("SquadState.data is read-only")
## The squad's anchor: the current leader's position, in board units. Setting
## it places the whole squad rigidly (see place_formation); that is for
## deployment and tests only and never used by movement rules.
var board_position: Vector2:
    get:
        var leader := get_leader()
        return leader.position if leader else _anchor
    set(value):
        place_formation(value)

## Where the leader stood when the current turn's movement began.
var turn_start_position: Vector2:
    get:
        var leader := get_leader()
        return leader.turn_start_position if leader else _turn_start
## Movement allowance per model this turn, in board units of cost.
var movement_allowance := 0.0
## True once the squad may receive no further move orders this turn.
var movement_complete := false
## Movement allowance the leader has spent this turn (see ModelState).
var movement_used: float:
    get:
        var leader := get_leader()
        return leader.movement_used if leader else _movement_used
## Straight-line distance from the leader's turn-start position to its position.
var distance_moved: float:
    get:
        return turn_start_position.distance_to(board_position)
## True once the squad has lost a model to non-melee damage since its last
## Morale phase test; melee casualties never set it (see take_wound).
var lost_models_since_morale := false
## Current morale condition; changed by MoraleController.
var morale_status := MoraleStatus.STEADY:
    set(value):
        if value == morale_status:
            return
        morale_status = value
        morale_changed.emit(self)
## True for the rest of the turn after regrouping or taking a rally test:
## the squad may not shoot or charge. Reset at each turn start.
var morale_restricted_this_turn := false:
    set(value):
        if value == morale_restricted_this_turn:
            return
        morale_restricted_this_turn = value
        morale_changed.emit(self)
## True once a Broken squad has made its rally test this turn.
var rally_attempted_this_turn := false
## True for the rest of the turn once a model of the squad has fired a Heavy
## weapon; set and reset by ShootingController. Vehicles ignore it
## (ChargeRules.is_held_by_heavy_fire).
var fired_heavy_this_turn := false
## True for the rest of the turn once a model of the squad has fired double shots
## with a Rifle; as above (ChargeRules.is_held_by_double_fire).
var fired_double_this_turn := false
## The squad_ids of the enemy squads it shot with an Assault weapon this turn; as
## above (ChargeRules.assault_bonus).
var assaulted_this_turn: Array[StringName] = []
## True once the squad has made a successful charge this turn.
var charged_this_turn := false:
    set(value):
        charged_this_turn = value
        for model in _models:
            model.has_charged = value
## True once an enemy squad has made a successful charge against it this turn; set
## by ChargeController, reset by ShootingController.
var was_charged_this_turn := false
## Vehicles that fire every gun only: the guns fired in this turn's Shooting
## phase; set and reset by ShootingController.
var fired_guns: Array[WeaponProfile] = []
## Which way the squad faces, in degrees clockwise on screen from +x (the
## direction its formation's front rank faces unrotated). Set from the
## formation rotation at deployment. Voluntary movement turns the formation
## slots to it, so an ordinary squad keeps its deployed orientation when it
## moves (SquadMover.assign_slots). A vehicle's changes whenever it turns, and
## decides its armor zones and firing arc (VehicleRules).
var facing_degrees := 0.0:
    set(value):
        facing_degrees = value
        for model in _models:
            model.face(value)
## A vehicle's system damage; null for an ordinary squad.
var systems: VehicleSystems
## Vehicles only, reset at each turn start: the vehicle moved out of an
## engagement this turn, or repaired itself this turn.
var left_combat_this_turn := false
var repaired_this_turn := false
## Vehicles only, reset at each turn start: it repaired itself this turn and may still
## act (carry_on_after_repair), but not repair itself again.
var has_used_repair := false
## Vehicles only, reset at each turn start: it turned on the spot, or walked out
## of an engagement with Breakaway, which costs it nothing.
var turned_this_turn := false
var broke_away_this_turn := false
## The transport the squad is in, or null; and for a transport, the squad in it.
## Both are set by BattleState.
var transport: SquadState
var passengers: SquadState
## Reset at each turn start by TransportController.
var exit := Exit.NONE
## The other squads that command this one (SquadData.is_commander), set by
## BattleState. Some or all may be destroyed.
var commanders: Array[SquadState] = []
## True once the last of them has been destroyed, until the squad's next
## Morale-phase opportunity.
var lost_commander_since_morale := false
## True for the rest of the match once a squad whose faction rule improves its
## armor save has lost its first model (see adapted_save).
var adapted := false
## True for the rest of the round once an enemy has marked the squad (AbilityRules).
var is_marked := false:
    set(value):
        if value == is_marked:
            return
        is_marked = value
        morale_changed.emit(self)
## True for the rest of the round once a cyborg has linked to this Frame (AbilityRules).
var is_linked := false:
    set(value):
        if value == is_linked:
            return
        is_linked = value
        morale_changed.emit(self)
## The tactics card its owner has made ready for its next shot or charge; set by
## TacticsController, and cleared when the card is used.
var readied := Tactics.Card.NONE
## What Forced March added to its move this round; 0 if it did not march. It then
## cannot charge, and shoots only Assault weapons.
var marched := 0
## Smoke: shots at it need more to hit for the rest of the phase.
var is_smoked := false:
    set(value):
        if value == is_smoked:
            return
        is_smoked = value
        morale_changed.emit(self)
## Through the Gaps and Hit and Run: difficult ground costs it nothing extra for the
## rest of the phase.
var crosses_freely := false
## Hit and Run: it shot and may still move, or did, and cannot charge this round
## (run).
var has_run := false
## Opening Volley: its guns reach further for the rest of the phase.
var is_volleying := false
## Crossfire Grid: the enemy squad whose shot makes the next one by another squad of
## the same player easier; null for none.
var crossfire_from: SquadState:
    set(value):
        if value == crossfire_from:
            return
        crossfire_from = value
        morale_changed.emit(self)
## Stand Your Ground: losing a close combat cannot break it this round.
var stands_ground := false:
    set(value):
        if value == stands_ground:
            return
        stands_ground = value
        morale_changed.emit(self)
## Hardened Shells: how many rounds its better save still lasts, this one included.
var hardened_rounds := 0:
    set(value):
        if value == hardened_rounds:
            return
        hardened_rounds = value
        models_changed.emit(self)
## For the one charge: Storm the Objective was played for it, and what Snares take
## off its distance.
var is_storming := false
var snared := 0
## Ancestors' Fury: its models make one more attack in the strikes about to be rolled.
var is_furious := false
## Brace: it charged a squad that was ready for it, and needs more to hit in close
## combat for the rest of the round.
var is_braced_against := false:
    set(value):
        if value == is_braced_against:
            return
        is_braced_against = value
        morale_changed.emit(self)
## True once its Ward has prevented a hit this phase.
var ward_used := false
## In a campaign: it has used its Sharp eyes, or ignored a wound, this match.
var has_used_sharp_eyes := false
var has_ignored_wound := false
## It is slow to start and may not charge this round (SquadData.first_charge_round); set
## by ShootingController.
var is_slow_now := false
## A campaign's Probe piece (ProbePieces): its next shooting attack rolls every miss again;
## it needs more to hit in its next shooting; and the round in which it cannot act, 0 for none.
var rerolls_next_shot := false:
    set(value):
        if value == rerolls_next_shot:
            return
        rerolls_next_shot = value
        morale_changed.emit(self)
var is_jammed := false:
    set(value):
        if value == is_jammed:
            return
        is_jammed = value
        morale_changed.emit(self)
var idle_round := 0:
    set(value):
        idle_round = value
        morale_changed.emit(self)

var _squad_id: StringName
var _data: SquadData
var _models: Array[ModelState] = []
## Anchor, turn start and movement used when there is no leader (a squad with
## no models, or after the last model is removed: the last leader's position).
var _anchor := Vector2.ZERO
var _turn_start := Vector2.ZERO
var _movement_used := 0.0


func _init(squad_data: SquadData, start_position := Vector2.ZERO) -> void:
    _data = squad_data
    _squad_id = squad_data.squad_id if squad_data else &""
    _anchor = start_position
    _turn_start = start_position
    if _data and _data.vehicle:
        systems = VehicleSystems.new()
    if _data:
        var wounds := _data.profile.wounds if _data.profile else 0
        var leader_slot := _data.models[0].formation_offset if not _data.models.is_empty() else Vector2.ZERO
        for i in _data.models.size():
            var definition := _data.models[i]
            var model := ModelState.new(i, definition, wounds, start_position + definition.formation_offset - leader_slot)
            if i == 0 and _data.starts_wounded:
                model.wounds_remaining = maxi(wounds - 1, 1)
            if _data.vehicle:
                model.fallback_melee_weapon = _data.vehicle.fallback_melee_weapon
                model.ram_weapon = _data.vehicle.ram_weapon
            _models.append(model)


## Starts a new turn's movement for every model from where it stands, each
## with `allowance`.
func begin_turn_movement(allowance: float) -> void:
    for model in _models:
        model.turn_start_position = model.position
        model.movement_used = 0.0
    _turn_start = _anchor
    _movement_used = 0.0
    movement_allowance = allowance
    movement_complete = false
    movement_changed.emit(self)


## Places the whole squad rigidly so that its leader stands at `anchor`: every
## model keeps its position relative to the leader. Deployment and test setup
## only; it checks nothing and is never used for rules movement.
func place_formation(anchor: Vector2) -> void:
    var shift := anchor - board_position
    if shift == Vector2.ZERO:
        return
    for model in _models:
        model.position += shift
    _anchor += shift
    position_changed.emit(self)


## Moves living models to new positions without touching movement tracking,
## for charges and consolidation, which do not use the Movement allowance.
## `positions` maps model_id -> position, resolved by SquadMover.
func place_models(positions: Dictionary) -> void:
    for model_id in positions:
        var model := get_model(model_id)
        if model == null or model.removed:
            push_error("SquadState.place_models: model %d is not a living model" % model_id)
            continue
        model.position = positions[model_id]
    position_changed.emit(self)


## Moves models individually. `moves` maps a living model's id to
## [new position, cost of the path it travelled]; each cost is added to that
## model's movement_used. `complete` records whether the squad may move again
## this turn. The caller (MovementController / MoraleController) has resolved
## the paths with SquadMover, which guarantees legal positions.
func apply_model_moves(moves: Dictionary, complete: bool) -> void:
    for model_id in moves:
        var model := get_model(model_id)
        if model == null or model.removed:
            push_error("SquadState.apply_model_moves: model %d is not a living model" % model_id)
            continue
        model.position = moves[model_id][0]
        model.movement_used += moves[model_id][1]
    movement_complete = complete
    position_changed.emit(self)
    movement_changed.emit(self)


## Vehicles only: records a system damage result.
func damage_system(system: VehicleSystems.System, severity: VehicleSystems.Severity) -> void:
    systems.damage(system, severity)
    systems_changed.emit(self)


## Vehicles only: repairs `system`'s major damage. That takes the squad's whole
## movement for this turn.
func repair_system(system: VehicleSystems.System) -> void:
    if not systems.repair(system):
        push_error("SquadState.repair_system: %s has no major damage" % VehicleSystems.SYSTEM_NAMES[system])
        return
    repaired_this_turn = true
    movement_complete = true
    systems_changed.emit(self)
    movement_changed.emit(self)


## Vehicles only: others repair `system`'s major damage, which takes nothing
## from the vehicle.
func mend_system(system: VehicleSystems.System) -> void:
    if not systems.repair(system):
        push_error("SquadState.mend_system: %s has no major damage" % VehicleSystems.SYSTEM_NAMES[system])
        return
    systems_changed.emit(self)


## A new turn begins: clears what a vehicle may not do for the rest of the last
## one, and ends minor damage whose time is up.
func start_vehicle_turn() -> void:
    if not is_vehicle():
        return
    left_combat_this_turn = false
    turned_this_turn = false
    broke_away_this_turn = false
    repaired_this_turn = false
    has_used_repair = false
    systems.start_round()
    systems_changed.emit(self)


## Vehicles only: it may act after all in the turn in which it repaired itself, with
## `allowance` to move (its repair may have freed it to go further).
func carry_on_after_repair(allowance: float) -> void:
    repaired_this_turn = false
    has_used_repair = true
    movement_complete = false
    movement_allowance = allowance
    movement_changed.emit(self)


## Its legs were mended in mid-round: it may move up to `allowance` this turn after all.
func regain_movement(allowance: float) -> void:
    movement_allowance = maxf(movement_allowance, allowance)
    movement_changed.emit(self)


## A forced march: the squad may move `further` than it could this turn.
func march(further: int) -> void:
    marched = further
    movement_allowance += further
    movement_changed.emit(self)
    morale_changed.emit(self)


## Hit and Run: the squad may move up to `allowance`, whatever it moved before.
func run(allowance: float) -> void:
    has_run = true
    crosses_freely = true
    begin_turn_movement(allowance)
    morale_changed.emit(self)


## Alter Surge, for a vehicle: it works as if it had no minor or major damage until
## the round ends, and has `allowance` to move.
func surge(allowance: float) -> void:
    systems.is_surging = true
    movement_allowance = allowance
    systems_changed.emit(self)
    movement_changed.emit(self)


## Caps this turn's allowance at `allowance` (never raises it), e.g. half
## movement after regrouping or rallying. What a forced march added stays.
func limit_movement_allowance(allowance: float) -> void:
    allowance += marched
    if allowance >= movement_allowance:
        return
    movement_allowance = allowance
    movement_changed.emit(self)


func get_remaining_movement() -> float:
    return maxf(movement_allowance - movement_used, 0.0)


## True if no model of the squad has moved in this turn's Movement phase, nor turned,
## for a vehicle. Getting out of a transport is a move, and a squad inside one moves
## with it.
func stood_still() -> bool:
    return exit == Exit.NONE and not has_run and not turned_this_turn and (transport == null or transport.stood_still()) \
        and get_living_models().all(func(model: ModelState) -> bool: return model.movement_used <= 0.0)


## True if the squad charged, or was charged, this turn.
func clashed_this_turn() -> bool:
    return charged_this_turn or was_charged_this_turn


func get_player() -> int:
    return _data.player if _data else 0


## True if the squad is a vehicle (see VehicleRules).
func is_vehicle() -> bool:
    return systems != null


## True if the squad takes morale tests: not a vehicle, nor fearless.
func tests_morale() -> bool:
    return not is_vehicle() and not (_data and _data.is_fearless)


## True if the squad commands its faction's other squads.
func is_commander() -> bool:
    return _data != null and _data.is_commander and _data.rules != null


## True if no other commander of its faction is left beside it.
func is_last_commander() -> bool:
    return is_commander() and commanders.all(func(other: SquadState) -> bool: return other.is_destroyed())


## True if the squad's faction rule, a campaign trait or a tactics card spares it the extra cost of
## difficult ground. The rule never spares a vehicle.
func ignores_difficult_ground() -> bool:
    return crosses_freely or not is_vehicle() and _data != null \
        and (_data.is_sure_footed or _data.rules != null and _data.rules.ignores_difficult_ground)


## Every model, removed or not, in the original model order (by model_id,
## whatever order they happen to be stored in).
func get_models() -> Array[ModelState]:
    var models := _models.duplicate()
    models.sort_custom(func(a: ModelState, b: ModelState) -> bool: return a.model_id < b.model_id)
    return models


## Surviving models, in the original model order.
func get_living_models() -> Array[ModelState]:
    return get_models().filter(func(m: ModelState) -> bool: return not m.removed)


## Number of surviving models.
func get_model_count() -> int:
    return get_living_models().size()


## How many models `model` counts as, for outnumbering and combat scoring: one,
## or a vehicle's remaining wounds if its type says so.
func get_counted_models_of(model: ModelState) -> int:
    return model.wounds_remaining if _data and _data.vehicle and _data.vehicle.counts_as_wounds else 1


## How many models `model` counts as for objectives: as above, times
## SquadData.objective_count.
func get_objective_models_of(model: ModelState) -> int:
    return get_counted_models_of(model) * (_data.objective_count if _data else 1)


func get_objective_models() -> int:
    var total := 0
    for model in get_living_models():
        total += get_objective_models_of(model)
    return total


## How many models the squad counts as now (see get_counted_models_of).
func get_counted_models() -> int:
    var total := 0
    for model in get_living_models():
        total += get_counted_models_of(model)
    return total


## The model with stable id `model_id`, removed or not, or null.
func get_model(model_id: int) -> ModelState:
    for model in _models:
        if model.model_id == model_id:
            return model
    return null


## The current leader: the first surviving model in the original order.
func get_leader() -> ModelState:
    var leader: ModelState = null
    for model in _models:
        if not model.removed and (leader == null or model.model_id < leader.model_id):
            leader = model
    return leader


## Profile governing the squad's movement: the leader's. Until models carry
## their own profiles every model shares the squad's profile.
func get_leader_profile() -> UnitProfile:
    return _data.profile if _data else null


## Original model count, removed models included.
func get_starting_model_count() -> int:
    return _models.size()


## True if fewer than half the starting models survive (exactly half is not).
func is_below_half_strength() -> bool:
    return get_model_count() * 2 < get_starting_model_count()


## The leader or, for a destroyed squad, its first model, where it last stood.
func get_leader_or_last() -> ModelState:
    var leader := get_leader()
    return leader if leader else _models[0]


func is_destroyed() -> bool:
    return not _models.is_empty() and get_leader() == null


## Authoritative board position of `model`'s centre.
func get_model_position(model: ModelState) -> Vector2:
    return model.position


## Takes `damage` wounds from the living model `model_id`; any beyond those it
## has left are lost. A model at 0
## wounds is removed; if it was the leader, the next survivor takes over (see
## get_leader). The caller (CasualtyAllocator) validates the allocation with
## DamageRules first. Returns true if the model was removed.
## `counts_for_morale` says whether a model removed here makes the squad take
## its ordinary Morale-phase test: true for shooting and other non-melee
## damage, false for melee casualties, which are settled by the assault-loss
## test instead.
func take_wound(model_id: int, counts_for_morale := true, damage := 1) -> bool:
    var model := get_model(model_id)
    if model == null or model.removed:
        push_error("SquadState.take_wound: model %d is not a living model" % model_id)
        return false
    var was_leader := model == get_leader()
    model.wounds_remaining -= damage
    adapted = adapted or _data.adapts_to_wounds
    if model.wounds_remaining <= 0:
        model.wounds_remaining = 0
        if was_leader:
            _remember_leader(model)
        model.removed = true
        adapted = adapted or _adapts_to_losses()
        if counts_for_morale:
            lost_models_since_morale = true
    models_changed.emit(self)
    return model.removed


## True, once a match, if the squad is hard to kill: the wound it is about to lose is
## ignored. The caller takes it off the damage.
func ignore_wound() -> bool:
    if has_ignored_wound or _data == null or not _data.is_hard_to_kill:
        return false
    has_ignored_wound = true
    models_changed.emit(self)
    return true


## It rolls its misses again, which it can do once a match.
func use_sharp_eyes() -> void:
    has_used_sharp_eyes = true
    models_changed.emit(self)


## Puts the removed model `model_id` back at `at` with all its wounds (Regrowth says
## when and where). If it was the leader it leads again.
func regrow(model_id: int, at: Vector2) -> void:
    var model := get_model(model_id)
    if model == null or not model.removed:
        push_error("SquadState.regrow: model %d is not a lost model" % model_id)
        return
    model.removed = false
    model.wounds_remaining = _data.profile.wounds
    model.position = at
    model.turn_start_position = at
    model.movement_used = 0.0
    models_changed.emit(self)


## Gives the living model `model_id` back one lost wound.
func restore_wound(model_id: int) -> void:
    var model := get_model(model_id)
    if model == null or model.removed or model.wounds_remaining >= _data.profile.wounds:
        push_error("SquadState.restore_wound: model %d has no wound to regain" % model_id)
        return
    model.wounds_remaining += 1
    models_changed.emit(self)


## True if the squad's faction rule can still improve its save.
func can_adapt() -> bool:
    return not adapted and _adapts_to_losses()


## The squad's faction rule improves its save now, losses or none.
func adapt() -> void:
    adapted = true
    models_changed.emit(self)


## True if the squad's faction rule improves its save when it loses a model.
func _adapts_to_losses() -> bool:
    return not is_vehicle() and _data != null and _data.rules != null and _data.rules.first_loss_save_bonus > 0


## Armor save `save` (0: none) as the squad has it now: better once it has
## adapted, from no save to 6+ first, and better still with Hardened Shells; never
## better than DamageRules.BEST_SAVE.
func adapted_save(save: int) -> int:
    if not adapted:
        return save
    return maxi((save if save > 0 else 7) - _data.rules.first_loss_save_bonus - _data.adaptation_bonus \
        - (Tactics.SHELLS_BONUS if hardened_rounds > 0 else 0), DamageRules.BEST_SAVE)


## Removes every surviving model at once, e.g. when the squad falls back off
## the battlefield. No leader is promoted. The caller removes the squad from
## the BattleState.
func remove_all_models() -> void:
    var any := false
    var leader := get_leader()
    if leader:
        _remember_leader(leader)
    for model in _models:
        if not model.removed:
            model.removed = true
            model.wounds_remaining = 0
            any = true
    if any:
        lost_models_since_morale = true
        models_changed.emit(self)


## Clears the loss flag once the squad's Morale phase opportunity is resolved.
func clear_morale_losses() -> void:
    lost_models_since_morale = false
    lost_commander_since_morale = false


## Keeps the departing leader's position and movement as the squad's anchor
## for when no model is left. A surviving model takes over simply by being the
## first living model: no model moves, and each keeps its own turn-start
## position and movement used.
func _remember_leader(leader: ModelState) -> void:
    _anchor = leader.position
    _turn_start = leader.turn_start_position
    _movement_used = leader.movement_used
