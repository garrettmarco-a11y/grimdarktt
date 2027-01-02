extends Node
class_name MatchSounds
## Which sounds a match makes, and when: it listens to the controllers and asks
## SoundPlayer. It changes nothing, and nothing waits for it. An attack follows
## its dice as DiceView shows them: the weapons with the Hits dice, a rattle for
## each row, and armor and losses once the Saves dice have settled. A move is
## heard while the squad glides across the board.

## Shots up to which a volley of each kind of gun sounds small, and medium.
const VOLLEYS := {"rifle": [3, 7], "carbine": [4, 9], "auto": [4, 8], "cannon": [1, 2], "scatter": [3, 9],
    "rail": [1, 3], "plasma": [1, 2], "acid": [2, 5], "blast": [3, 6], "dart": [1, 3]}
const MELEE: Array[String] = ["blade", "chain", "hammer", "claw"]
## At most this many kinds of weapon sound in one attack or fight, this far apart.
const MAX_WEAPONS := 3
const WEAPON_GAP := 0.3
const FEW_DICE := 8
## When the Saves dice have settled, from the start of an attack's dice.
const SAVES_SETTLE := 2 * DiceView.STAGE_GAP + DiceView.ROLL_TIME
## The round's bell waits this long for a horn.
const AFTER_HORN := 1.8

## Seconds until the latest attack's Saves dice have settled.
var _settling := 0.0
## Who last held each objective, by ObjectiveSetup.
var _holders := {}
var _layer: SquadLayer
## The sound of each squad on the move, by SquadState.
var _moving := {}


func bind(game: Main) -> void:
    _layer = game.squad_layer
    var follow := func(squad: SquadState) -> void:
        squad.position_changed.connect(func(_state) -> void:
            if not game.deployment.is_deploying():
                _moving[squad] = squad.data.move_sound)
    game.battle.get_squads().map(follow)
    game.battle.squad_added.connect(follow)
    game.charge.charge_resolved.connect(_on_charge_resolved)
    game.shooting.shot_rolled.connect(func(result: CombatResult) -> void: attack([result]))
    game.charge.return_fired.connect(func(result: CombatResult) -> void: attack([result]))
    game.shooting.target_marked.connect(func(_firing, _target) -> void: SoundPlayer.play("mark"))
    game.engagement.strikes_rolled.connect(func(_engagement, results: Array[CombatResult]) -> void: attack(results))
    game.engagement.blood_spilled.connect(func(result: CombatResult) -> void: attack([result]))
    game.casualties.resolved.connect(_on_allocated)
    game.casualties.strike_allocated.connect(_on_allocated)
    game.casualties.vehicle_destroyed.connect(func(destruction: ExplosionRules.Destruction) -> void:
        SoundPlayer.play("explosion" if destruction.exploded else "wreck", _settling))
    game.morale.morale_tested.connect(func(result: MoraleResult) -> void:
        if result.status_after == SquadState.MoraleStatus.BROKEN and result.status_before != SquadState.MoraleStatus.BROKEN:
            SoundPlayer.play("broken", _settling))
    game.tactics.tactic_played.connect(func(_play) -> void: SoundPlayer.play("tactic"))
    game.objective_scoring.round_scored.connect(_on_round_scored)
    game.objective_scoring.game_finished.connect(func(_result) -> void:
        SoundPlayer.cancel("objective")
        SoundPlayer.play("match_end"))
    game.turn_manager.turn_started.connect(func(_turn) -> void:
        SoundPlayer.play("round", AFTER_HORN if SoundPlayer.is_waiting("objective") else 0.0))


func _process(delta: float) -> void:
    _settling = maxf(_settling - delta, 0.0)
    for squad: SquadState in _moving.keys():
        var token := _layer.get_token(squad.squad_id)
        if token and token.is_moving():
            SoundPlayer.keep_moving(_moving[squad])
        else:
            _moving.erase(squad)


func _exit_tree() -> void:
    SoundPlayer.cancel()


## One attack, or every strike of a fight: its weapons, its dice and what its
## armor stops. Losses follow when they are allocated.
func attack(results: Array) -> void:
    var wait := 0.0
    for sound in weapon_sounds(results):
        SoundPlayer.play(sound, wait)
        wait += WEAPON_GAP
    var rows: Array[int] = []
    for result: CombatResult in results:
        var stages := DiceView.stages_for(result)
        rows.resize(maxi(rows.size(), stages.size()))
        for i in stages.size():
            rows[i] = maxi(rows[i], stages[i].faces.size())
    for i in rows.size():
        if rows[i] > 0:
            SoundPlayer.play("dice_few" if rows[i] <= FEW_DICE else "dice_many", i * DiceView.STAGE_GAP)
    _settling = SAVES_SETTLE
    if results.any(func(r: CombatResult) -> bool: return r.model_results.any(func(m: CombatResult.ModelResult) -> bool: return m.saves > 0)):
        SoundPlayer.play("armor", _settling)


## The sounds of the weapons used in `results`, those with the most attacks first.
static func weapon_sounds(results: Array) -> Array[String]:
    var attacks := {}
    for result: CombatResult in results:
        for model in result.model_results:
            if model.is_eligible() and model.weapon and model.weapon.sound != "":
                attacks[model.weapon.sound] = attacks.get(model.weapon.sound, 0) + maxi(model.attacks, 1)
    var kinds := attacks.keys()
    kinds.sort_custom(func(a: String, b: String) -> bool: return attacks[a] > attacks[b] or attacks[a] == attacks[b] and a < b)
    var sounds: Array[String] = []
    for kind: String in kinds.slice(0, MAX_WEAPONS):
        sounds.append(kind if kind in MELEE else kind + volley_size(kind, attacks[kind]))
    return sounds


## "_s", "_m" or "_l".
static func volley_size(kind: String, shots: int) -> String:
    var limits: Array = VOLLEYS[kind]
    return "_s" if shots <= limits[0] else "_m" if shots <= limits[1] else "_l"


## Marching boots run at a charge; the squad has just been moved.
func _on_charge_resolved(result: ChargeResult) -> void:
    if _moving.get(result.charger) == "march":
        _moving[result.charger] = "charge"


func _on_allocated(result: CombatResult) -> void:
    if not result.target_squad.is_vehicle() and result.allocations.any(func(a: CombatResult.Allocation) -> bool: return a.removed):
        SoundPlayer.play("fall", _settling)


## The horn sounds if an objective has a new holder. One that nobody holds now
## still counts as its last holder's.
func _on_round_scored(score: VictoryRules.RoundScore) -> void:
    var taken := false
    for entry in score.entries:
        var status: ObjectiveRules.Status = entry.status
        if status.control == ObjectiveRules.ControlState.CONTROLLED and _holders.get(entry.objective) != status.player:
            _holders[entry.objective] = status.player
            taken = true
    if taken:
        SoundPlayer.play("objective")
