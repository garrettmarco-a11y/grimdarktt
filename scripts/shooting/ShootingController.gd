extends Node
class_name ShootingController
## Coordinates a shooting order: validates it with ShootingRules, rolls hits,
## then wounds and saves with DamageRules, and hands the result to the shared
## CasualtyAllocator, which runs the defender's allocation, applies casualties
## and ends the firing squad's activation. Has no input or drawing code.
##
## A vehicle that fires every gun (VehicleProfile.fires_every_gun) keeps its
## activation after a shot while a gun it has not fired has a target it can hit;
## that gun is then the one selected. The player may end the activation instead.
##
## Automatic passes (interface convenience, `auto_pass`; Main turns it on):
## whenever the Shooting phase waits for a player whose every waiting squad has
## no useful target (has_useful_target: none in range or visible but out of
## range), the first such squad in battle order is activated and its
## activation ended at once, through the ActivationController, and
## squad_auto_passed is emitted. This repeats while it applies, so the players
## still alternate one activation at a time and every count is spent as usual.
## A player with any useful squad left is never passed for: they choose. Never
## while an activation is open, locked, or wounds await allocation.

signal shot_resolved(result: CombatResult)
## A ranged attack's dice are all rolled (hits, wounds, saves), before the
## defender allocates any casualties. For display only (the results box).
signal shot_rolled(result: CombatResult)
## `firing` marked `target` instead of shooting (AbilityRules).
signal target_marked(firing: SquadState, target: SquadState)
signal shot_rejected(firing: SquadState, target: SquadState, result: ShootingRules.OrderResult)
## The defender must allocate `wounds_left` more unsaved wounds from a shot.
signal allocation_required(result: CombatResult, wounds_left: int)
## The player chose `weapon` for `firing`'s next shot.
signal weapon_selected(firing: SquadState, weapon: WeaponProfile)
## `state` was passed automatically: it had no useful target (see `auto_pass`).
signal squad_auto_passed(state: SquadState)

## Display feedback for a target of the activated squad (see target_feedback).
enum TargetFeedback { NONE, IN_RANGE, OUT_OF_RANGE }

var line_of_sight := LineOfSight.new()
var dice := DiceRoller.new()
## Battlefield terrain for cover; use set_terrain() so line of sight follows it.
var terrain: TerrainMap
## Shared with the EngagementController; created here if none is supplied.
var allocator: CasualtyAllocator

var _turn_manager: TurnManager
var _activation: ActivationController
var _battle: BattleState
## When true, squads with no useful target pass automatically (see the header).
var auto_pass := false
## Whether a squad with no target has an ability to use, so that it is not
## passed: Callable(state: SquadState) -> bool. None if unset.
var has_ability_use := Callable()

## squad_id -> the ranged weapon chosen for that squad's next shot.
var _weapon_choices := {}
var _passing := false
## Lets players play tactics cards when a shot is ordered; none if null.
var tactics: TacticsController


func bind(turn_manager: TurnManager, activation: ActivationController, battle: BattleState,
        casualty_allocator: CasualtyAllocator = null) -> void:
    _turn_manager = turn_manager
    _activation = activation
    _battle = battle
    line_of_sight.battle = battle
    allocator = casualty_allocator
    if allocator == null:
        allocator = CasualtyAllocator.new()
        allocator.bind(activation, battle)
    allocator.allocation_required.connect(_on_allocation_required)
    allocator.resolved.connect(_on_resolved)
    allocator.may_shoot_again = _may_shoot_again
    allocator.after_shot = func(result: CombatResult, then: Callable) -> void:
        if tactics:
            tactics.after_shot(result, then)
        else:
            then.call()
    turn_manager.phase_changed.connect(func(_phase, _turn): _weapon_choices.clear())
    turn_manager.turn_started.connect(_on_turn_started)
    activation.activation_changed.connect(_auto_pass_if_due)


## The ranged weapons `firing`'s living models carry, main weapons first, in
## model order. More than one means the player chooses which the squad fires.
## Of a vehicle that fires every gun, only those it has not fired this round.
func weapon_options(firing: SquadState) -> Array[WeaponProfile]:
    var options: Array[WeaponProfile] = []
    if firing == null:
        return options
    for model in firing.get_living_models():
        if model.get_weapon() and model.get_weapon() not in options:
            options.append(model.get_weapon())
    for model in firing.get_living_models():
        for weapon in model.get_ranged_weapons():
            if weapon not in options:
                options.append(weapon)
    if firing.marched > 0:
        return options.filter(func(weapon: WeaponProfile) -> bool: return weapon.type == WeaponProfile.Type.ASSAULT)
    if _fires_every_gun(firing):
        return options.filter(func(weapon: WeaponProfile) -> bool: return weapon not in firing.fired_guns)
    return options


static func _fires_every_gun(firing: SquadState) -> bool:
    return firing.is_vehicle() and firing.data.vehicle.fires_every_gun


## True if `firing`, whose shot has just been resolved, has a gun left to fire at
## something it can hit. Selects that gun. True too for one that may move after its
## shot (Hit and Run).
func _may_shoot_again(firing: SquadState) -> bool:
    if firing.has_run and not firing.movement_complete:
        _activation.activation_changed.emit()
        return true
    if not _fires_every_gun(firing) or _turn_manager.current_phase != TurnManager.Phase.SHOOTING:
        return false
    for weapon in weapon_options(firing):
        select_weapon(firing, weapon)
        for target in valid_targets(firing):
            if target_feedback(firing, target) == TargetFeedback.IN_RANGE:
                _activation.activation_changed.emit()
                return true
    return false


## True if some living model of `firing` carries more than one ranged weapon,
## so the player has a real choice of what the squad fires.
func has_weapon_choice(firing: SquadState) -> bool:
    if firing == null:
        return false
    if _fires_every_gun(firing):
        return weapon_options(firing).size() > 1
    var options := weapon_options(firing)
    for model in firing.get_living_models():
        if model.get_ranged_weapons().filter(func(weapon: WeaponProfile) -> bool: return weapon in options).size() > 1:
            return true
    return false


## Chooses the weapon `firing` fires on its next shot this phase. Refused
## (false) unless it is one of weapon_options(firing).
func select_weapon(firing: SquadState, weapon: WeaponProfile) -> bool:
    if firing == null or weapon not in weapon_options(firing):
        return false
    _weapon_choices[firing.squad_id] = weapon
    weapon_selected.emit(firing, weapon)
    return true


## True if the player has chosen `firing`'s weapon this phase (select_weapon).
func has_chosen_weapon(firing: SquadState) -> bool:
    return firing != null and _weapon_choices.has(firing.squad_id)


## The weapon `firing` will fire: the one chosen this phase, else the first
## option (its models' main weapon). Null if it has no ranged weapon.
func get_selected_weapon(firing: SquadState) -> WeaponProfile:
    var options := weapon_options(firing)
    if options.is_empty():
        return null
    var chosen: WeaponProfile = _weapon_choices.get(firing.squad_id)
    return chosen if chosen in options else options[0]


## Uses `terrain_map` for line of sight and cover.
func set_terrain(terrain_map: TerrainMap) -> void:
    terrain = terrain_map
    line_of_sight = LineOfSight.new(terrain_map, _battle)


func is_allocation_pending() -> bool:
    return allocator.is_pending()


func get_pending_result() -> CombatResult:
    return allocator.get_pending_result()


func get_wounds_left() -> int:
    return allocator.get_wounds_left()


## Orders `firing` to shoot at `target`. A target no firing model can see is
## refused without spending the activation. Otherwise a valid order always
## resolves and spends the activation, even if no model can fire (e.g. out of
## range); if wounds go unsaved the activation ends once the defender has
## allocated them. With `double_shots`, its Rifles within half range fire twice;
## they do so anyway if that costs the squad nothing (has_shots_choice). The dice wait
## for the defender if they can answer with a tactics card.
func order_shot(firing: SquadState, target: SquadState, double_shots := false) -> ShootingRules.OrderResult:
    var result := ShootingRules.OrderResult.ALLOCATION_PENDING \
        if allocator.is_pending() or tactics and tactics.is_waiting() else \
        _check_target(firing, target, _turn_manager.current_phase, _activation.is_active_squad(firing))
    if result != ShootingRules.OrderResult.OK:
        shot_rejected.emit(firing, target, result)
        return result
    if AbilityRules.marks(firing):
        target.is_marked = true
        target_marked.emit(firing, target)
        _activation.end_activation()
        return result
    var fire := _fire.bind(firing, target, double_shots or not has_shots_choice(firing, target))
    if tactics:
        tactics.shot_ordered(firing, target, fire)
    else:
        fire.call()
    return result


## Resolves the shot order_shot has accepted.
func _fire(firing: SquadState, target: SquadState, double_shots: bool) -> void:
    var outcome := ShootingRules.resolve(firing, target, line_of_sight, dice, terrain, get_selected_weapon(firing),
        double_shots)
    if tactics:
        tactics.shot_fired(firing, target)
    DamageRules.resolve_wounds_and_saves(outcome, dice)
    if _fires_every_gun(firing):
        firing.fired_guns.append(get_selected_weapon(firing))
    if outcome.used_type(WeaponProfile.Type.HEAVY):
        firing.fired_heavy_this_turn = true
    if outcome.get_double_count() > 0:
        firing.fired_double_this_turn = true
    if outcome.used_type(WeaponProfile.Type.ASSAULT) and target.squad_id not in firing.assaulted_this_turn:
        firing.assaulted_this_turn.append(target.squad_id)
    shot_rolled.emit(outcome)
    allocator.begin(outcome)


## True if the player must choose between single and double shots before `firing`
## shoots `target`, with `weapon` or the one selected: some model could fire double,
## and the squad would give up a charge it could still make this round.
func has_shots_choice(firing: SquadState, target: SquadState, weapon: WeaponProfile = null) -> bool:
    return firing != null and target != null and not firing.is_vehicle() and not ChargeRules.is_held_by_transport(firing) \
        and ShootingRules.can_fire_double(firing, target, line_of_sight, weapon if weapon else get_selected_weapon(firing))


## Whether order_shot would accept `firing` shooting at `target` if `firing`
## were the activated squad (and nothing were pending). Changes nothing; for
## checking a target before an implicit activation.
func check_order(firing: SquadState, target: SquadState) -> ShootingRules.OrderResult:
    return _check_target(firing, target, TurnManager.Phase.SHOOTING, true)


## Reports a refused order (shot_rejected) found by check_order before any
## activation, so the player sees the same feedback as a refused order_shot.
func report_rejection(firing: SquadState, target: SquadState, result: ShootingRules.OrderResult) -> void:
    shot_rejected.emit(firing, target, result)


## True if `firing` has a useful target: one for which target_feedback is
## IN_RANGE or OUT_OF_RANGE. A target it cannot shoot for any other reason
## does not count.
func has_useful_target(firing: SquadState) -> bool:
    if firing != null and _fires_every_gun(firing) and _battle != null:
        # Any gun with a target will do, not only the one selected.
        for weapon in weapon_options(firing):
            for target in _battle.get_squads():
                if _check_target(firing, target, TurnManager.Phase.SHOOTING, true, weapon) == ShootingRules.OrderResult.OK \
                        and ShootingRules.shot_outlook(firing, target, line_of_sight, weapon) \
                        != ShootingRules.ShotOutlook.CANNOT_FIRE:
                    return true
        return false
    for target in valid_targets(firing):
        if target_feedback(firing, target) != TargetFeedback.NONE:
            return true
    return false


## Enemy squads `firing` may shoot at now, as the activated squad: those
## order_shot would accept (not friendly, not engaged, visible to a firing
## model). For target display; refuses nothing itself.
func valid_targets(firing: SquadState) -> Array[SquadState]:
    var targets: Array[SquadState] = []
    if firing == null or _battle == null:
        return targets
    for target in _battle.get_squads():
        if _check_target(firing, target, TurnManager.Phase.SHOOTING, true) == ShootingRules.OrderResult.OK:
            targets.append(target)
    return targets


## How the target indicator for `target` of the activated squad `firing`
## should look: NONE unless valid_targets would offer it (friendly, engaged and
## unseen squads get none); IN_RANGE if at least one firing model can actually
## shoot it with its applicable weapon (the squad's selected weapon if it
## carries it); OUT_OF_RANGE if none can but at least one is held back only by
## range; NONE if none can for other reasons (ShootingRules.shot_outlook).
## Display only: order_shot accepts or refuses orders exactly as before.
func target_feedback(firing: SquadState, target: SquadState) -> TargetFeedback:
    if firing == null or target == null \
            or _check_target(firing, target, TurnManager.Phase.SHOOTING, true) != ShootingRules.OrderResult.OK:
        return TargetFeedback.NONE
    match ShootingRules.shot_outlook(firing, target, line_of_sight, get_selected_weapon(firing)):
        ShootingRules.ShotOutlook.CAN_FIRE:
            return TargetFeedback.IN_RANGE
        ShootingRules.ShotOutlook.OUT_OF_RANGE:
            return TargetFeedback.OUT_OF_RANGE
    return TargetFeedback.NONE


## The zones of vehicle `target` that `firing` would strike with its selected
## weapon (ShootingRules.zones_struck). For display.
func zones_struck(firing: SquadState, target: SquadState) -> Dictionary:
    return ShootingRules.zones_struck(firing, target, line_of_sight, get_selected_weapon(firing))


## True if some gun `firing` may use now could hit an enemy squad from where it stands.
func has_target_in_range(firing: SquadState) -> bool:
    return weapon_options(firing).any(func(weapon: WeaponProfile) -> bool:
        return _battle.get_squads().any(func(target: SquadState) -> bool:
            return _check_target(firing, target, TurnManager.Phase.SHOOTING, true, weapon) == ShootingRules.OrderResult.OK \
                and ShootingRules.shot_outlook(firing, target, line_of_sight, weapon) == ShootingRules.ShotOutlook.CAN_FIRE))


## The one target check both order_shot and valid_targets use: the rules
## (always with the bound, authoritative battle), then visibility.
func _check_target(firing: SquadState, target: SquadState, phase: TurnManager.Phase,
        activated: bool, weapon: WeaponProfile = null) -> ShootingRules.OrderResult:
    var result := ShootingRules.validate_order(firing, target, phase, activated, _battle)
    if result == ShootingRules.OrderResult.OK and firing.is_vehicle() \
            and not ShootingRules.can_bear(firing, target, weapon if weapon else get_selected_weapon(firing)):
        result = ShootingRules.OrderResult.BLIND_ARC
    if result == ShootingRules.OrderResult.OK and not ShootingRules.has_visible_target(firing, target, line_of_sight):
        result = ShootingRules.OrderResult.NO_VISIBLE_TARGET
    if result == ShootingRules.OrderResult.OK and AbilityRules.marks(firing) \
            and ShootingRules.shot_outlook(firing, target, line_of_sight) != ShootingRules.ShotOutlook.CAN_FIRE:
        result = ShootingRules.OrderResult.OUT_OF_MARK_RANGE
    return result


## The defender allocates one pending unsaved wound to model `model_id`.
func allocate_wound(model_id: int) -> DamageRules.AllocationResult:
    return allocator.allocate_wound(model_id)


## Passes, one activation at a time, for an entitled player whose every
## waiting squad has no useful target (see the header). Iterative; re-entry
## from the activation_changed it causes is ignored.
func _auto_pass_if_due() -> void:
    if not auto_pass or _passing:
        return
    _passing = true
    while _turn_manager.current_phase == TurnManager.Phase.SHOOTING \
            and _turn_manager.state == TurnManager.State.IN_PHASE \
            and _activation.active_squad == null and not _activation.locked and not allocator.is_pending():
        var waiting: Array[SquadState] = []
        for state in _battle.get_all_squads():
            if state.get_player() == _turn_manager.active_player \
                    and _activation.can_activate(state) == ActivationController.Result.OK:
                waiting.append(state)
        if waiting.is_empty() or waiting.any(_has_use):
            break
        var passing := waiting[0]
        if _activation.activate(passing) != ActivationController.Result.OK:
            break
        _activation.end_activation()
        squad_auto_passed.emit(passing)
    _passing = false


## True if `state` has something to do in the Shooting phase: a target, or an
## ability to use (`has_ability_use`).
func _has_use(state: SquadState) -> bool:
    return has_useful_target(state) or has_ability_use.is_valid() and has_ability_use.call(state)


func _on_turn_started(turn: int) -> void:
    for state in _battle.get_all_squads():
        state.fired_heavy_this_turn = false
        state.fired_double_this_turn = false
        state.assaulted_this_turn.clear()
        state.was_charged_this_turn = false
        state.charged_this_turn = false
        state.fired_guns.clear()
        state.is_marked = false
        state.is_linked = false
        state.is_slow_now = state.data != null and turn < state.data.first_charge_round


func _on_allocation_required(result: CombatResult, wounds_left: int) -> void:
    if result.attack_type == CombatResult.AttackType.RANGED:
        allocation_required.emit(result, wounds_left)


func _on_resolved(result: CombatResult) -> void:
    if result.attack_type == CombatResult.AttackType.RANGED:
        shot_resolved.emit(result)
