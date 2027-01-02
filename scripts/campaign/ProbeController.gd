extends Node
class_name ProbeController
## The Probe piece a campaign's player has brought to this match (ProbePieces): what it can
## do now, doing it, and the roll for its price. Without one it offers nothing. Like an
## ability it is used during a squad's activation in the Movement or Shooting phase. Has no
## input or drawing code.

## `use` has been applied.
signal piece_used(use: Use)

enum Kind { REPAIR, HEAL, REROLL, DAMAGE, JAM }


## One thing the piece can do now, through `squad`, which is activated.
class Use:
    var kind := Kind.REROLL
    var squad: SquadState
    ## The enemy it harms; `squad` itself for the others.
    var target: SquadState
    ## For REPAIR the system; for DAMAGE, once used, the one it hit.
    var system := -1
    ## Once used: the roll for its price, 0 if there was none, and whether it failed.
    var roll := 0
    var failed := false

    func matches(other: Use) -> bool:
        return kind == other.kind and squad == other.squad and target == other.target and (kind == Kind.DAMAGE or system == other.system)


var dice := DiceRoller.new()
var uses_left := 0
var failing_roll := 0
var shooting: ShootingController

var _player := TurnManager.NO_PLAYER
## The squad that carries the piece, for a faction that has one do so.
var _bearer := &""
var _turn_manager: TurnManager
var _activation: ActivationController
var _battle: BattleState


func bind(turn_manager: TurnManager, activation: ActivationController, battle: BattleState) -> void:
    _turn_manager = turn_manager
    _activation = activation
    _battle = battle
    turn_manager.phase_changed.connect(_on_phase_changed)
    turn_manager.turn_started.connect(_on_turn_started)


## `player` has brought a piece of `age`; `bearer` carries it, if the faction needs that.
func bring(player: int, faction: StringName, age: int, bearer := &"") -> void:
    _player = player
    _bearer = bearer if ProbePieces.is_carried(faction) else &""
    uses_left = ProbePieces.uses(faction, age)
    failing_roll = ProbePieces.failing_roll(faction, age)


## Everything the piece can do through `squad` now. Empty unless it is activated, or
## could be.
func uses_for(squad: SquadState) -> Array[Use]:
    var uses: Array[Use] = []
    if uses_left <= 0 or squad == null or squad.get_player() != _player or squad.transport or squad.has_run or _activation.locked \
            or _turn_manager.current_phase not in AbilityController.PHASES or squad.morale_status == SquadState.MoraleStatus.BROKEN \
            or not _activation.is_active_squad(squad) and _activation.can_activate(squad) != ActivationController.Result.OK:
        return uses
    if _bearer:
        if squad.squad_id == _bearer:
            for target in _battle.get_squads():
                if target.get_player() != _player and target.get_model_count() > 0 \
                        and AbilityRules.is_within(squad, target, ProbePieces.RANGE) and (target.is_vehicle() or _can_jam(target)):
                    uses.append(_new_use(Kind.DAMAGE if target.is_vehicle() else Kind.JAM, squad, target))
    elif squad.is_vehicle():
        for system in squad.systems.repairable():
            uses.append(_new_use(Kind.REPAIR, squad, squad, system))
        if AbilityRules.wounded_model(squad):
            uses.append(_new_use(Kind.HEAL, squad, squad))
    elif _turn_manager.current_phase == TurnManager.Phase.SHOOTING and not squad.rerolls_next_shot \
            and squad.readied != Tactics.Card.CONCENTRATED_FIRE and not AbilityRules.marks(squad) and shooting.has_useful_target(squad):
        uses.append(_new_use(Kind.REROLL, squad, squad))
    return uses


static func _can_jam(target: SquadState) -> bool:
    return not target.is_jammed and target.get_living_models().any(func(model: ModelState) -> bool:
        return model.get_weapon() != null and model.get_weapon().range > 0.0 and not model.get_weapon().is_mark)


static func _new_use(kind: Kind, squad: SquadState, target: SquadState, system := -1) -> Use:
    var use := Use.new()
    use.kind = kind
    use.squad = squad
    use.target = target
    use.system = system
    return use


## Applies `use`, activating its squad first if need be, and rolls for its price. Returns
## false, and changes nothing, if uses_for does not offer it now.
func apply(use: Use) -> bool:
    if not uses_for(use.squad).any(use.matches):
        return false
    if not _activation.is_active_squad(use.squad) and _activation.activate(use.squad) != ActivationController.Result.OK:
        return false
    uses_left -= 1
    match use.kind:
        Kind.REPAIR:
            use.squad.mend_system(use.system as VehicleSystems.System)
            if _turn_manager.current_phase == TurnManager.Phase.MOVEMENT:
                use.squad.regain_movement(MovementRules.allowance_for(use.squad.data) * VehicleRules.movement_factor(use.squad))
        Kind.HEAL:
            use.squad.restore_wound(AbilityRules.wounded_model(use.squad).model_id)
        Kind.REROLL:
            use.squad.rerolls_next_shot = true
        Kind.DAMAGE:
            use.system = SystemDamageRules.system_for(dice.roll_d6())
            use.target.damage_system(use.system as VehicleSystems.System, VehicleSystems.Severity.MINOR)
        Kind.JAM:
            use.target.is_jammed = true
    if failing_roll > 0:
        use.roll = dice.roll_d6()
        use.failed = use.roll <= failing_roll
        if use.failed:
            use.squad.idle_round = _turn_manager.turn_number + 1
    piece_used.emit(use)
    return true


func _on_turn_started(turn: int) -> void:
    for squad in _battle.get_all_squads():
        if squad.idle_round > 0 and squad.idle_round < turn:
            squad.idle_round = 0


func _on_phase_changed(_phase: TurnManager.Phase, _turn: int) -> void:
    for squad in _battle.get_all_squads():
        squad.rerolls_next_shot = false
