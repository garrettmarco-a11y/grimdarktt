extends RefCounted
class_name CasualtyAllocator
## Finishes any attack (shooting or assault) once its hits, wounds and saves
## are rolled: the defender allocates each unsaved wound to a living model of
## the target squad, the damage is applied to its SquadState, a destroyed squad
## is removed through BattleState, and the attacker's activation is ended
## through the ActivationController.
##
## While wounds await allocation the attacker's activation stays open (locked).
## Shared by the ShootingController and the EngagementController (queue mode);
## has no input or drawing code.
##
## Queue mode (enqueue) serves an assault engagement's simultaneous strikes:
## every strike has already been rolled, and each result is then allocated in
## turn by the player owning its target squad. Queue mode never touches an
## activation (neither locking nor ending one), never emits `resolved`, and
## removes squads destroyed by the strikes only once the whole queue is done.
## A strike whose target was already destroyed by an earlier strike in the
## queue, or that has no unsaved wounds, needs no allocation: its wounds are
## recorded as wasted and the queue moves on.
##
## The ChargeController queues return fire too, a single attack during the charger's
## activation, and locks that activation itself.
##
## Forced wounds are allocated automatically (a UI convenience, not a rule):
## whenever exactly one living model may legally take the next unsaved wound
## (DamageRules.validate_allocation), the wound goes to it through the same
## path as a defender's choice. `allocation_required` is emitted only when the
## defender has a real choice (two or more eligible models). This never
## crosses a damage resolution: each attack, and each queued strike, starts
## afresh, so its first wound is the defender's choice whenever more than one
## model is alive.
##
## A Ward (AbilityRules) prevents an attack's first unsaved hit before any is
## placed.

## The defender must choose where the next of `wounds_left` unsaved wounds for
## `result` goes: emitted only when two or more models may legally take it.
signal allocation_required(result: CombatResult, wounds_left: int)
## The attack is fully resolved; emitted before the attacker's activation ends.
signal resolved(result: CombatResult)
## Queue mode: one queued strike's casualties are fully applied.
signal strike_allocated(result: CombatResult)
## Queue mode: every queued strike is allocated and destroyed squads removed.
signal queue_resolved(results: Array[CombatResult])
## A vehicle was destroyed and rolled to explode (ExplosionRules); emitted
## once for each attack's destruction, its chained explosions inside it.
signal vehicle_destroyed(destruction: ExplosionRules.Destruction)

## Rolls system damage for vehicles that lost wounds to an attack
## (SystemDamageRules): when a single attack is finished, and for the strikes of
## an engagement only once all its casualties are applied. Also rolls for a
## vehicle an attack destroyed, and its explosion (ExplosionRules): when a
## single attack is finished, after its allocation; for an engagement's
## strikes, when the EngagementController calls resolve_destructions once the
## engagement is scored.
var dice := DiceRoller.new()
## Whether a squad whose shot is finished may shoot again before its activation
## ends: Callable(attacker: SquadState) -> bool. Never if unset.
var may_shoot_again := Callable()
## Called once a shot is over, before its squad's activation ends: Callable(result:
## CombatResult, then: Callable), which must call `then` to go on. Not called if unset.
var after_shot := Callable()
## Places the squads that were inside destroyed transports, once the squads a blast
## destroyed are gone; none are placed if null.
var transports: TransportController

var _activation: ActivationController
var _battle: BattleState
var _pending: CombatResult
var _wounds_left := 0
## Queue mode: strikes still to allocate, and every strike in this queue.
var _queue: Array[CombatResult] = []
var _queued_all: Array[CombatResult] = []
var _queue_active := false


func bind(activation: ActivationController, battle: BattleState) -> void:
    _activation = activation
    _battle = battle


## True while wounds await allocation, from a single attack or a queue.
func is_pending() -> bool:
    return _pending != null or _queue_active


## True while a queue of simultaneous strikes is being allocated.
func is_queue_active() -> bool:
    return _queue_active


## Strikes in the current queue not yet reached (the pending one excluded).
func get_queued_count() -> int:
    return _queue.size()


## Queue mode: allocates `results` (already rolled, in strike order) one after
## another, each by its target squad's player. Each result is numbered
## (strike_index / strike_count) for the UI. Refused while anything else is
## pending. Emits queue_resolved once all are done; may finish at once if no
## strike needs allocating.
func enqueue(results: Array[CombatResult]) -> bool:
    if is_pending():
        push_error("CasualtyAllocator.enqueue: an allocation is already pending")
        return false
    _queue_active = true
    _queue = results.duplicate()
    _queued_all = results.duplicate()
    for i in _queued_all.size():
        if not _queued_all[i].is_return_fire:
            _queued_all[i].strike_index = i + 1
            _queued_all[i].strike_count = _queued_all.size()
    _continue()
    return true


## Whether the defender may give the next pending unsaved wound to model
## `model_id` now (DamageRules.validate_allocation).
func can_allocate(model_id: int) -> bool:
    return DamageRules.validate_allocation(_pending, model_id, _wounds_left) == DamageRules.AllocationResult.OK


## Ids of the living models that may legally take the next pending unsaved
## wound (DamageRules.validate_allocation); empty when nothing is pending.
func get_eligible_model_ids() -> Array[int]:
    var ids: Array[int] = []
    if _pending == null:
        return ids
    for model in _pending.target_squad.get_living_models():
        if can_allocate(model.model_id):
            ids.append(model.model_id)
    return ids


func get_pending_result() -> CombatResult:
    return _pending


func get_wounds_left() -> int:
    return _wounds_left


## Wounds the next pending unsaved hit takes from the model it is given to
## (its Damage); 0 when nothing is pending.
func get_next_damage() -> int:
    return _pending.get_damages()[_pending.allocations.size()] if _pending else 0


## Starts allocation for `result`, whose wounds and saves are already rolled.
## With nothing to allocate the attack is finished at once; forced wounds are
## allocated at once (see the header).
func begin(result: CombatResult) -> void:
    _apply_ward(result)
    _wounds_left = result.get_wounds_to_place()
    if _wounds_left > 0 and result.target_squad.get_model_count() > 0:
        _pending = result
        _activation.locked = true
        _continue()
    else:
        _wounds_left = 0
        _finish(result)


## A Ward in reach (AbilityRules.ward_over) prevents the first unsaved hit.
func _apply_ward(result: CombatResult) -> void:
    if result.get_unsaved_wounds() == 0 or result.target_squad.get_model_count() == 0:
        return
    result.warded_by = AbilityRules.ward_over(result.target_squad, _battle.get_squads())
    if result.warded_by:
        result.warded_by.ward_used = true


## The defender allocates one pending unsaved wound to model `model_id` of the
## target squad. Any wounds that then have only one legal recipient follow
## automatically, before the next choice (if any) is asked for.
func allocate_wound(model_id: int) -> DamageRules.AllocationResult:
    var result := DamageRules.validate_allocation(_pending, model_id, _wounds_left)
    if result != DamageRules.AllocationResult.OK:
        return result
    if not _apply_wound(model_id):
        _continue()
    return result


## Drives allocation until the defender has a real choice or nothing is left:
## allocates every forced wound, starts each queued strike in turn, and asks
## (allocation_required) only when two or more models are eligible.
## Iterative; it returns at once after finishing a single attack, whose
## `resolved` listeners may already have started something new.
func _continue() -> void:
    while true:
        if _pending == null:
            if not _queue_active or not _start_next_strike():
                return
            continue
        var eligible := get_eligible_model_ids()
        if eligible.size() != 1:
            allocation_required.emit(_pending, _wounds_left)
            return
        if _apply_wound(eligible[0]):
            return


## Gives the next pending wound to `model_id` (already validated): records it,
## applies the damage, and completes the attack or strike when no wounds are
## left. Returns true when that ended a single attack (or the whole queue), so
## the caller must stop.
func _apply_wound(model_id: int) -> bool:
    var target := _pending.target_squad
    var allocation := CombatResult.Allocation.new()
    allocation.model_id = model_id
    var model := target.get_model(model_id)
    allocation.model_name = model.get_model_name()
    var damage := get_next_damage()
    if target.ignore_wound():
        _pending.wound_ignored = true
        damage -= 1
    allocation.wounds_lost = mini(damage, model.wounds_remaining)
    # Melee casualties are settled by the assault-loss test, never by an
    # ordinary Morale-phase test: say so explicitly for each casualty.
    var counts_for_morale := _pending.attack_type != CombatResult.AttackType.MELEE
    var had_adapted := target.adapted
    allocation.removed = damage > 0 and target.take_wound(model_id, counts_for_morale, damage)
    if target.adapted and not had_adapted:
        _pending.target_adapted = true
    _pending.allocations.append(allocation)
    _wounds_left -= 1
    if target.is_destroyed():
        _pending.wasted_wounds = _wounds_left
        _wounds_left = 0
    if _wounds_left > 0:
        return false
    var outcome := _pending
    _pending = null
    if _queue_active:
        _finish_strike(outcome)
        return false
    _finish(outcome)
    return true


## Queue mode: makes the next strike needing allocation pending, finishing
## strikes that need none. When none are left, ends the queue and returns false.
func _start_next_strike() -> bool:
    while not _queue.is_empty():
        var result: CombatResult = _queue.pop_front()
        _apply_ward(result)
        var unsaved := result.get_wounds_to_place()
        if unsaved > 0 and result.target_squad.get_model_count() > 0:
            _pending = result
            _wounds_left = unsaved
            return true
        result.wasted_wounds = unsaved
        _finish_strike(result)
    _end_queue()
    return false


## Queue mode: every strike is done; removes destroyed squads and reports.
func _end_queue() -> void:
    var results := _queued_all
    _queue_active = false
    _queued_all = []
    _wounds_left = 0
    var removed := []
    for result in results:
        var target := result.target_squad
        if target.is_destroyed() and target not in removed and _battle.get_squad(target.squad_id) == target:
            removed.append(target)
            _battle.remove_squad(target.squad_id)
    for result in results:
        _roll_system_damage(result)
    queue_resolved.emit(results)


func _roll_system_damage(result: CombatResult) -> void:
    result.system_damage = SystemDamageRules.resolve(result.target_squad, result.get_wounds_lost(), dice,
        result.weak_spot)


func _finish_strike(outcome: CombatResult) -> void:
    outcome.models_remaining = outcome.target_squad.get_model_count()
    outcome.target_destroyed = outcome.target_squad.is_destroyed()
    strike_allocated.emit(outcome)


## Rolls for each vehicle destroyed by one of `results` (an engagement's
## strikes, already allocated) and applies any explosion, then removes the
## squads its blasts destroyed.
func resolve_destructions(results: Array[CombatResult]) -> void:
    var destroyed: Array[SquadState] = []
    for result in results:
        _roll_destruction(result)
        if result.destruction:
            destroyed.append_array(result.destruction.destroyed_squads())
    for squad in destroyed:
        _remove_if_present(squad)
    for result in results:
        _evacuate(result)


## Rolls for the vehicle `result` destroyed, if it did, and applies its blast
## to the squads on the battlefield (ExplosionRules). Removes nothing.
func _roll_destruction(result: CombatResult) -> void:
    if result.destruction or not ExplosionRules.destroyed_by(result):
        return
    result.destruction = ExplosionRules.resolve(result.target_squad, result.get_wounds_lost(), _battle.get_squads(), dice)
    if result.destruction:
        vehicle_destroyed.emit(result.destruction)


func _evacuate(result: CombatResult) -> void:
    if transports and result.destruction:
        transports.evacuate(result.destruction)


func _remove_if_present(squad: SquadState) -> void:
    if _battle.get_squad(squad.squad_id) == squad:
        _battle.remove_squad(squad.squad_id)


func _finish(outcome: CombatResult) -> void:
    var target := outcome.target_squad
    outcome.models_remaining = target.get_model_count()
    outcome.target_destroyed = target.is_destroyed()
    _roll_system_damage(outcome)
    _roll_destruction(outcome)
    _activation.locked = false
    if outcome.target_destroyed:
        _battle.remove_squad(target.squad_id)
    # Squads an explosion destroyed go too; the attacker last, once the attack
    # is reported, as removing it ends its activation.
    var attacker_destroyed := false
    if outcome.destruction:
        for squad in outcome.destruction.destroyed_squads():
            if squad == outcome.attacker_squad:
                attacker_destroyed = true
            else:
                _remove_if_present(squad)
        _evacuate(outcome)
    resolved.emit(outcome)
    if attacker_destroyed:
        _remove_if_present(outcome.attacker_squad)
    if after_shot.is_valid():
        after_shot.call(outcome, _end_activation.bind(outcome.attacker_squad))
    else:
        _end_activation(outcome.attacker_squad)


func _end_activation(attacker: SquadState) -> void:
    # A listener may already have removed the attacker (ending its activation
    # through BattleState); never end an activation twice.
    if _activation.is_active_squad(attacker) \
            and not (may_shoot_again.is_valid() and may_shoot_again.call(attacker)):
        _activation.end_activation()
