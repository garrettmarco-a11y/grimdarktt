extends Node
class_name AbilityController
## The abilities a player chooses to use (AbilityRules): a Surgeon's, a
## Catalyst's and a linked cyborg's, during their squad's activation in the Movement or Shooting phase,
## a Frame crew's repair, which is its activation in the Shooting phase,
## and the Strategist's. It also gives warding squads their Ward back each phase.
## Has no input or drawing code.

## `use` has been applied.
signal ability_used(use: Use)
## A Strategist was asked for, or no longer is.
signal strategist_changed

const PHASES: Array[TurnManager.Phase] = [TurnManager.Phase.MOVEMENT, TurnManager.Phase.SHOOTING]


## One thing an ability can do now: `model` of `squad` helps `target`.
class Use:
    var ability := SquadModel.Ability.NONE
    var squad: SquadState
    var model: ModelState
    var target: SquadState
    ## For a repair, the VehicleSystems.System; -1 to give back a wound.
    var system := -1

    func matches(other: Use) -> bool:
        return ability == other.ability and squad == other.squad and target == other.target and system == other.system


var _turn_manager: TurnManager
var _activation: ActivationController
var _battle: BattleState


## Bind it before the ActivationController: entering a phase can run through
## several more, and each must begin with its Wards restored.
func bind(turn_manager: TurnManager, activation: ActivationController, battle: BattleState) -> void:
    _turn_manager = turn_manager
    _activation = activation
    _battle = battle
    turn_manager.phase_changed.connect(_on_phase_changed)
    turn_manager.activation_held.connect(_on_activation_held)
    battle.squad_removed.connect(_on_squad_removed)


func _on_phase_changed(_phase: TurnManager.Phase, _turn: int) -> void:
    for squad in _battle.get_all_squads():
        squad.ward_used = false


# --- Surgeon, Catalyst, link and Frame crew ---

## Everything `squad` can do for a squad now, one entry for each ability and
## target. Empty unless it is activated, or could be.
func uses_for(squad: SquadState) -> Array[Use]:
    var uses: Array[Use] = []
    if squad == null or squad.transport or squad.has_run or _turn_manager.current_phase not in PHASES or _activation.locked \
            or squad.morale_status == SquadState.MoraleStatus.BROKEN \
            or not _activation.is_active_squad(squad) and _activation.can_activate(squad) != ActivationController.Result.OK:
        return uses
    for ability: SquadModel.Ability in [SquadModel.Ability.SURGEON, SquadModel.Ability.CATALYST, SquadModel.Ability.LINK]:
        var model := _ready_model(squad, ability)
        if model == null:
            continue
        for target in _battle.get_squads():
            var helps := AbilityRules.can_link(squad, target) if ability == SquadModel.Ability.LINK \
                else AbilityRules.reaches(squad, target) and _helps(ability, target)
            if helps:
                var use := Use.new()
                use.ability = ability
                use.squad = squad
                use.model = model
                use.target = target
                uses.append(use)
    if _turn_manager.current_phase == TurnManager.Phase.SHOOTING:
        uses.append_array(_repairs_for(squad))
    return uses


## The repairs crew `squad` can make: each system of a Frame with major damage,
## then its wounds.
func _repairs_for(squad: SquadState) -> Array[Use]:
    var uses: Array[Use] = []
    var model := _ready_model(squad, SquadModel.Ability.REPAIR)
    if model == null:
        return uses
    for target in _battle.get_squads():
        if not AbilityRules.reaches_frame(squad, target):
            continue
        var options: Array = target.systems.repairable()
        if AbilityRules.wounded_model(target):
            options.append(-1)
        for system: int in options:
            var use := Use.new()
            use.ability = SquadModel.Ability.REPAIR
            use.squad = squad
            use.model = model
            use.target = target
            use.system = system
            uses.append(use)
    return uses


## Applies `use`, activating its squad first if need be. Returns false, and
## changes nothing, if uses_for does not offer it now.
func apply(use: Use) -> bool:
    if not uses_for(use.squad).any(use.matches):
        return false
    if not _activation.is_active_squad(use.squad) and _activation.activate(use.squad) != ActivationController.Result.OK:
        return false
    match use.ability:
        SquadModel.Ability.SURGEON:
            use.model.ability_round = _turn_manager.turn_number
            use.target.restore_wound(AbilityRules.wounded_model(use.target).model_id)
        SquadModel.Ability.CATALYST:
            use.model.ability_spent = true
            use.target.adapt()
        SquadModel.Ability.LINK:
            use.model.ability_round = _turn_manager.turn_number
            use.target.is_linked = true
        SquadModel.Ability.REPAIR:
            if use.system >= 0:
                use.target.mend_system(use.system as VehicleSystems.System)
            else:
                use.target.restore_wound(AbilityRules.wounded_model(use.target).model_id)
    ability_used.emit(use)
    if use.ability == SquadModel.Ability.REPAIR:
        _activation.end_activation()
    return true


static func _helps(ability: SquadModel.Ability, target: SquadState) -> bool:
    if ability == SquadModel.Ability.SURGEON:
        return AbilityRules.wounded_model(target) != null
    return target.can_adapt()


## A living model of `squad` that can still use `ability`, or null.
func _ready_model(squad: SquadState, ability: SquadModel.Ability) -> ModelState:
    for model in squad.get_living_models():
        if model.get_ability() == ability and not model.ability_spent and model.ability_round != _turn_manager.turn_number:
            return model
    return null


# --- Strategist ---

## True if `player`, whose turn it is to act, may ask for two activations in a
## row: a Strategist has not been used this round, the player has a second
## squad to act with and the opponent one that it would act before.
func can_ask_strategist(player: int) -> bool:
    return player != TurnManager.NO_PLAYER and _turn_manager.active_player == player and not is_strategist_asked(player) \
        and _turn_manager.state in [TurnManager.State.IN_PHASE, TurnManager.State.ACTIVATION_IN_PROGRESS] \
        and _turn_manager.get_remaining_activations(player) > 1 \
        and _turn_manager.get_remaining_activations(TurnManager.other_player(player)) > 0 and _strategist(player) != null


func is_strategist_asked(player: int) -> bool:
    return player != TurnManager.NO_PLAYER and _turn_manager.hold_for == player


## `player`'s next activation will be followed by another of theirs. It counts as
## used only once that happens, and may be taken back until then.
func ask_strategist(player: int) -> bool:
    if not can_ask_strategist(player):
        return false
    _turn_manager.hold_for = player
    strategist_changed.emit()
    return true


func take_back_strategist(player: int) -> void:
    if is_strategist_asked(player):
        _turn_manager.hold_for = TurnManager.NO_PLAYER
        strategist_changed.emit()


func _on_activation_held(player: int) -> void:
    var use := Use.new()
    use.ability = SquadModel.Ability.STRATEGIST
    use.model = _strategist(player)
    for squad in _battle.get_squads():
        if use.model in squad.get_living_models():
            use.squad = squad
    use.model.ability_round = _turn_manager.turn_number
    ability_used.emit(use)


func _strategist(player: int) -> ModelState:
    for squad in _battle.get_squads():
        if squad.get_player() == player:
            var model := _ready_model(squad, SquadModel.Ability.STRATEGIST)
            if model:
                return model
    return null


func _on_squad_removed(squad: SquadState) -> void:
    if _strategist(squad.get_player()) == null:
        take_back_strategist(squad.get_player())
