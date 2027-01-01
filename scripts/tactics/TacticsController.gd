extends Node
class_name TacticsController
## The match's tactics cards (Tactics): who picks, who still holds what, when
## each card may be played, and playing it. Has no input or drawing code, and
## tells nobody what a player holds: screens must ask only for the player who is
## looking (hand), and must not show one player's cards to the other.
##
## A card is played in one of two ways:
##   - During its owner's own activation, when they like (uses_for, play). A card
##     for a shot or a charge is only made ready: it can be taken back, and counts
##     as played when the shot or the charge is ordered. Ending the activation
##     without one gives it back.
##   - In answer to a question the match waits for (question, answer): the
##     controllers hand over what comes next (shot_ordered, after_shot, charge_declared,
##     charge_fell_short, after_morale_tests, before_strikes, after_strikes,
##     before_consolidation), and it is called at once when nobody can play anything, so
##     a match without cards runs as if there were none.
##
## With two people at one screen, a question that no Defense card could answer is put
## to anyone who might hold a card for it (is_shared_screen), so that the pause gives
## nothing away. Only a Defense card's pause may.

## The player who picks now is another, or nobody any more.
signal picking_changed
signal picks_completed
## A question is waiting, or no longer is.
signal question_changed
signal tactic_played(play: Play)
## A squad's card was made ready, taken back, or used.
signal readied_changed

enum Moment { SHOT, CHARGE, MORALE, CONSOLIDATION, AFTER_SHOT, SHORT_CHARGE, STRIKES, AFTER_STRIKES }

const MOMENT_TYPES := {Moment.SHOT: Tactics.Type.DEFENSE, Moment.CHARGE: Tactics.Type.DEFENSE,
    Moment.MORALE: Tactics.Type.MORALE, Moment.CONSOLIDATION: Tactics.Type.CLOSE_COMBAT,
    Moment.AFTER_SHOT: Tactics.Type.SHOOTING, Moment.SHORT_CHARGE: Tactics.Type.CLOSE_COMBAT,
    Moment.STRIKES: Tactics.Type.CLOSE_COMBAT, Moment.AFTER_STRIKES: Tactics.Type.CLOSE_COMBAT}


## One way to play a card now.
class Use:
    var card := Tactics.Card.NONE
    var player := TurnManager.NO_PLAYER
    ## The player's squad it is played on: for Command Override, a commander; null for
    ## Scramble the Relays.
    var squad: SquadState
    ## The enemy squad it answers or harms; null for most cards.
    var enemy: SquadState
    ## For Hold the Line, the test that failed.
    var test: MoraleResult
    ## For Scramble the Relays, the relay that is not to score.
    var relay: ObjectiveSetup
    ## For Command Override, the squads it steadies.
    var steadied: Array[SquadState] = []
    ## For Caustic Blood, the models the squad lost.
    var lost := 0

    func matches(other: Use) -> bool:
        return card == other.card and player == other.player and squad == other.squad and enemy == other.enemy \
            and relay == other.relay


## A card that was played: how, and when.
class Play:
    var use: Use
    var turn := 0
    ## Forced March and Snares: the roll.
    var roll := 0
    ## Scramble the Relays: the relay that scores instead.
    var replacement: ObjectiveSetup


## What the match waits for `player` to answer with one of `uses` or none of
## them. `uses` can be empty (see is_shared_screen).
class Question:
    var moment := Moment.SHOT
    var player := TurnManager.NO_PLAYER
    var uses: Array[Use] = []
    ## For a shot or a charge: who attacks whom; and how far a charge that fell short got.
    var attacker: SquadState
    var target: SquadState
    var distance := 0.0


var dice := DiceRoller.new()
var question: Question
## Every card played, in order.
var plays: Array[Play] = []
var seats := SeatSettings.new()
## For judging targets; no Shooting card can be played without it.
var shooting: ShootingController
var consolidation: ConsolidationController
var engagement: EngagementController
## Offers a card of its own, and decides where objectives are.
var scenario: ScenarioData
var relays: RelaySchedule
var objectives: Array[ObjectiveSetup] = []

var _turn_manager: TurnManager
var _activation: ActivationController
var _battle: BattleState
var _engagements: EngagementTracker
## player -> the cards picked; missing until they have picked.
var _picks := {}
var _picking := TurnManager.NO_PLAYER
var _then := Callable()


func bind(turn_manager: TurnManager, activation: ActivationController, battle: BattleState,
        engagements: EngagementTracker) -> void:
    _turn_manager = turn_manager
    _activation = activation
    _battle = battle
    _engagements = engagements
    turn_manager.turn_started.connect(_on_turn_started)
    turn_manager.phase_changed.connect(_on_phase_changed)
    activation.activation_changed.connect(_drop_unused)


# --- Picking ---

## Has each player pick in turn, and then emits picks_completed.
func start_picking() -> void:
    _picks.clear()
    _set_picking(TurnManager.PLAYER_ONE)


## The player who must pick now, or NO_PLAYER.
func picking_player() -> int:
    return _picking


## The cards `player` may pick from.
func available(player: int) -> Array[Tactics.Card]:
    var cards := Tactics.BASE.duplicate()
    if scenario and scenario.tactic != Tactics.Card.NONE:
        cards.append(scenario.tactic)
    var faction := seats.get_faction(player)
    if faction:
        cards.append_array(faction.tactics)
    return cards


## Picks `cards` for the player whose turn it is. Returns why not, or "".
func pick(player: int, cards: Array[Tactics.Card]) -> String:
    if player != _picking or player == TurnManager.NO_PLAYER:
        return "it is not their turn to pick"
    var error := Tactics.pick_error(cards, available(player))
    if error:
        return error
    _picks[player] = cards.duplicate()
    _set_picking(TurnManager.PLAYER_TWO if player == TurnManager.PLAYER_ONE else TurnManager.NO_PLAYER)
    return ""


func _set_picking(player: int) -> void:
    _picking = player
    picking_changed.emit()
    if player == TurnManager.NO_PLAYER:
        picks_completed.emit()


# --- Hands ---

## The cards `player` has picked and not played. For their eyes only.
func hand(player: int) -> Array[Tactics.Card]:
    var held: Array[Tactics.Card] = []
    for card: Tactics.Card in _picks.get(player, []):
        if not has_played(player, card):
            held.append(card)
    return held


func has_played(player: int, card: Tactics.Card) -> bool:
    return plays.any(func(play: Play) -> bool: return play.use.player == player and play.use.card == card)


## True if two people share the screen, so that what one sees, both do.
func is_shared_screen() -> bool:
    return not seats.has_computer()


## The match waits for somebody to pick, or to answer a question.
func is_waiting() -> bool:
    return _picking != TurnManager.NO_PLAYER or question != null


## True if `player` holds a card of `type`, or if the other player, who shares the
## screen, should not learn that they do not: as far as the cards they have played tell.
func seems_to_hold(player: int, type: Tactics.Type) -> bool:
    var held := hand(player)
    if held.any(func(card: Tactics.Card) -> bool: return Tactics.type_of(card) == type):
        return true
    return is_shared_screen() and may_have_cards(player) and not plays.any(func(play: Play) -> bool:
        return play.use.player == player and Tactics.type_of(play.use.card) == type)


## Whether `player` has cards left, or with two people at the screen could have: who
## picked fewer than allowed is not given away either.
func may_have_cards(player: int) -> bool:
    return not hand(player).is_empty() or seats.tactics and is_shared_screen() and player != TurnManager.NO_PLAYER \
        and plays.filter(func(play: Play) -> bool: return play.use.player == player).size() < Tactics.MAX_PICKS


## True if the activation of `squad`, which has repaired itself, should stay open
## for Field Repairs.
func may_carry_on(squad: SquadState) -> bool:
    return squad.repaired_this_turn and not VehicleRules.is_immobile(squad) \
        and seems_to_hold(squad.get_player(), Tactics.Type.MOVEMENT)


# --- During an activation ---

## The cards `squad`'s owner can play on it now. Empty unless it is activated, or
## could be.
func uses_for(squad: SquadState) -> Array[Use]:
    var uses: Array[Use] = []
    if squad == null or squad.transport or is_waiting() or _activation.locked or hand(squad.get_player()).is_empty() \
            or squad.readied != Tactics.Card.NONE or not _activation.is_active_squad(squad) \
            and (_activation.can_activate(squad) != ActivationController.Result.OK \
            or squad.morale_status == SquadState.MoraleStatus.BROKEN):
        return uses
    for card in hand(squad.get_player()):
        if _may_play(card, squad):
            uses.append(_new_use(card, squad))
    return uses


func _may_play(card: Tactics.Card, squad: SquadState) -> bool:
    match _turn_manager.current_phase:
        TurnManager.Phase.MOVEMENT:
            var starts_move := not squad.movement_complete and squad.stood_still() \
                and not _activation.is_engaged_restricted(squad, TurnManager.Phase.MOVEMENT)
            match card:
                Tactics.Card.FORCED_MARCH:
                    return starts_move and not squad.is_vehicle()
                Tactics.Card.THROUGH_THE_GAPS:
                    return starts_move and not squad.is_vehicle() and not squad.ignores_difficult_ground()
                Tactics.Card.ALTER_SURGE:
                    return starts_move and squad.is_vehicle() and squad.data.vehicle.is_frame and not VehicleRules.is_immobile(squad)
            return card == Tactics.Card.FIELD_REPAIRS and squad.repaired_this_turn and _activation.is_active_squad(squad) \
                and not VehicleRules.is_immobile(squad)
        TurnManager.Phase.SHOOTING:
            if shooting == null or AbilityRules.marks(squad):
                return false
            if card == Tactics.Card.CONCENTRATED_FIRE:
                return shooting.has_useful_target(squad)
            if card == Tactics.Card.OPENING_VOLLEY:
                return _turn_manager.turn_number == Tactics.VOLLEY_ROUND \
                    and _with_card(squad, card, shooting.has_target_in_range.bind(squad))
            return card == Tactics.Card.WEAK_SPOT and shooting.valid_targets(squad).any(
                func(target: SquadState) -> bool: return target.is_vehicle())
        TurnManager.Phase.CHARGE:
            return card == Tactics.Card.ALL_OUT_CHARGE and _with_card(squad, card, func() -> bool:
                return not ChargeRules.valid_targets(squad, _battle.get_squads(), _engagements).is_empty())
    return false


## What `judge` returns while `card` is ready for `squad`, which has none ready.
static func _with_card(squad: SquadState, card: Tactics.Card, judge: Callable) -> bool:
    squad.readied = card
    var judged: bool = judge.call()
    squad.readied = Tactics.Card.NONE
    return judged


## Plays `use`, activating its squad first if need be; a card for a shot or a
## charge is made ready. Returns false, and changes nothing, if uses_for does not
## offer it now.
func play(use: Use) -> bool:
    if use == null or not uses_for(use.squad).any(use.matches):
        return false
    var squad := use.squad
    if not _activation.is_active_squad(squad) and _activation.activate(squad) != ActivationController.Result.OK:
        return false
    match use.card:
        Tactics.Card.FORCED_MARCH:
            var roll := Tactics.MARCH_MIN + dice.pick(Tactics.MARCH_MAX - Tactics.MARCH_MIN + 1)
            squad.march(roll)
            _record(use, roll)
        Tactics.Card.FIELD_REPAIRS:
            squad.carry_on_after_repair(MovementRules.allowance_for(squad.data) * VehicleRules.movement_factor(squad))
            _record(use)
        Tactics.Card.THROUGH_THE_GAPS:
            squad.crosses_freely = true
            _record(use)
        Tactics.Card.ALTER_SURGE:
            squad.surge(MovementRules.allowance_for(squad.data))
            _record(use)
        _:
            squad.readied = use.card
            readied_changed.emit()
    return true


## `squad`'s owner takes back the card made ready for it.
func take_back(squad: SquadState) -> void:
    if squad and squad.readied != Tactics.Card.NONE and not is_waiting() and not _activation.locked:
        squad.readied = Tactics.Card.NONE
        readied_changed.emit()


## A squad whose activation is over keeps no card ready.
func _drop_unused() -> void:
    for squad in _battle.get_all_squads():
        if squad.readied != Tactics.Card.NONE and not _activation.is_active_squad(squad):
            squad.readied = Tactics.Card.NONE
            readied_changed.emit()


# --- What the controllers hand over ---

## `firing`'s shot at `target` is ordered: a card ready for it is played, and its
## target's owner may answer with Smoke. Then calls `then`.
func shot_ordered(firing: SquadState, target: SquadState, then: Callable) -> void:
    if _is_for_shot(firing, target):
        _record(_new_use(firing.readied, firing))
    var uses: Array[Use] = []
    if not target.is_vehicle() and not target.is_smoked:
        uses.append(_new_use(Tactics.Card.SMOKE, target, firing))
    _ask(Moment.SHOT, target.get_player(), uses, then, firing, target)


## Whether the card ready for `firing` is used by a shot at `target`.
static func _is_for_shot(firing: SquadState, target: SquadState) -> bool:
    return firing.readied in [Tactics.Card.CONCENTRATED_FIRE, Tactics.Card.OPENING_VOLLEY] \
        or firing.readied == Tactics.Card.WEAK_SPOT and target.is_vehicle()


## The shot has used the card made ready for it, if it was one for this shot. Opening
## Volley stays for a vehicle's other guns, and Crossfire Grid is for one shot.
func shot_fired(firing: SquadState, target: SquadState) -> void:
    if CombatModifiers.crossfire_bonus(firing, target) > 0:
        target.crossfire_from = null
    if _is_for_shot(firing, target):
        firing.is_volleying = firing.readied == Tactics.Card.OPENING_VOLLEY
        firing.readied = Tactics.Card.NONE
        readied_changed.emit()


## The shot `result` is over: its squad's owner may play Crossfire Grid or Hit and Run.
## Then calls `then`, which ends the activation, or not if the squad is to move.
func after_shot(result: CombatResult, then: Callable) -> void:
    var squad := result.attacker_squad
    var target := result.target_squad
    var uses: Array[Use] = []
    if _activation.is_active_squad(squad) and squad.transport == null and result.get_total_attacks() > 0:
        if not target.is_destroyed() and _battle.get_all_squads().any(func(other: SquadState) -> bool:
                return other.get_player() == squad.get_player() and not AbilityRules.marks(other) and _activation.is_available(other)):
            uses.append(_new_use(Tactics.Card.CROSSFIRE_GRID, squad, target))
        if _run_allowance(squad) > 0.0 and not squad.repaired_this_turn and not VehicleRules.is_immobile(squad):
            uses.append(_new_use(Tactics.Card.HIT_AND_RUN, squad))
    _ask(Moment.AFTER_SHOT, squad.get_player(), uses, then, squad, target)


static func _run_allowance(squad: SquadState) -> float:
    return MovementRules.allowance_for(squad.data) * MoraleRules.movement_factor(squad) * VehicleRules.movement_factor(squad) \
        * Tactics.RUN_FACTOR


## As shot_ordered for a charge, and Brace or Snares.
func charge_declared(charger: SquadState, target: SquadState, then: Callable) -> void:
    if charger.readied == Tactics.Card.ALL_OUT_CHARGE:
        _record(_new_use(charger.readied, charger))
    _ask(Moment.CHARGE, target.get_player(), [_new_use(Tactics.Card.BRACE, target, charger),
        _new_use(Tactics.Card.SNARES, target, charger)], then, charger, target)


## The charge roll in `result` is too low: the charger's owner may play Storm the
## Objective, if the best it can give would do. Then calls `then`.
func charge_fell_short(charger: SquadState, target: SquadState, result: ChargeResult, then: Callable) -> void:
    var uses: Array[Use] = []
    if is_at_objective(target) and ChargeRules.gap_once_turned(charger, target) + ChargeRules.turn_cost_towards(charger, target) \
            <= ChargeRules.charge_distance(charger, ChargeRules.MAX_ROLL + Tactics.STORM_BONUS, target) + MovementRules.EPSILON:
        uses.append(_new_use(Tactics.Card.STORM_THE_OBJECTIVE, charger, target))
    _ask(Moment.SHORT_CHARGE, charger.get_player(), uses, then, charger, target, result.distance)


## True if any model of `squad` is inside an objective's circle.
func is_at_objective(squad: SquadState) -> bool:
    return objectives.any(func(objective: ObjectiveSetup) -> bool:
        return squad.get_living_models().any(func(model: ModelState) -> bool:
            return ObjectiveRules.in_range(objective, model.position, model.get_footprint())))


## Puts the question of `moment` to each player, the one who acts first this round
## before the other, with what `uses_of` (player -> Array[Use]) finds when their turn
## comes. Then calls `then`.
func _ask_both(moment: Moment, uses_of: Callable, then: Callable) -> void:
    var first := _first_player()
    var second := TurnManager.other_player(first)
    _ask(moment, first, uses_of.call(first), func() -> void:
        _ask(moment, second, uses_of.call(second), then))


## The Morale phase's `tests` are taken: each player, the one who acts first
## this round before the other, may play a Morale card. Then calls `then`.
func after_morale_tests(tests: Array[MoraleResult], then: Callable) -> void:
    _ask_both(Moment.MORALE, _morale_uses.bind(tests), then)


func _morale_uses(player: int, tests: Array[MoraleResult]) -> Array[Use]:
    var uses: Array[Use] = []
    for test in tests:
        if test.squad.get_player() == player and not test.passed and test.status_after != test.status_before \
                and test.squad.transport == null:
            var use := _new_use(Tactics.Card.HOLD_THE_LINE, test.squad)
            use.test = test
            uses.append(use)
    for squad in _battle.get_squads():
        if squad.get_player() == player and squad.morale_status != SquadState.MoraleStatus.STEADY:
            uses.append(_new_use(Tactics.Card.RALLY_CRY, squad))
    for squad in _battle.get_squads():
        if squad.get_player() != player:
            continue
        if squad.tests_morale() and squad.morale_status != SquadState.MoraleStatus.BROKEN and is_at_objective(squad):
            uses.append(_new_use(Tactics.Card.STAND_YOUR_GROUND, squad))
        if squad.adapted and _gains_from_shells(squad):
            uses.append(_new_use(Tactics.Card.HARDENED_SHELLS, squad))
    var override := _override_use(player)
    if override:
        uses.append(override)
    if relays:
        for relay in relays.next():
            if not relays.replacements_for(relay).is_empty():
                var use := Use.new()
                use.card = Tactics.Card.SCRAMBLE_THE_RELAYS
                use.player = player
                use.relay = relay
                uses.append(use)
    return uses


## False if every save of adapted `squad` is the best there is already.
static func _gains_from_shells(squad: SquadState) -> bool:
    if squad.is_vehicle():
        return [VehicleRules.Zone.FRONT, VehicleRules.Zone.REAR].any(func(zone: VehicleRules.Zone) -> bool:
            return VehicleRules.armor_save(squad, zone) > DamageRules.BEST_SAVE)
    return TerrainRules.majority_armor_save(squad) != DamageRules.BEST_SAVE


## Command Override for all it would steady, or null if that is nobody.
func _override_use(player: int) -> Use:
    var own := _battle.get_squads().filter(func(squad: SquadState) -> bool: return squad.get_player() == player)
    var use: Use = null
    for commander: SquadState in own.filter(func(squad: SquadState) -> bool: return squad.is_commander()):
        for squad: SquadState in own:
            if squad.morale_status == SquadState.MoraleStatus.SHAKEN and AbilityRules.is_within(commander, squad, Tactics.OVERRIDE_RANGE):
                if use == null:
                    use = _new_use(Tactics.Card.COMMAND_OVERRIDE, commander)
                if squad not in use.steadied:
                    use.steadied.append(squad)
    return use


## The strikes in `snapshot` ([squad, target, models that can strike], one for each
## squad) are about to be rolled: each player may play Ancestors' Fury. Then calls `then`.
func before_strikes(snapshot: Array, then: Callable) -> void:
    _ask_both(Moment.STRIKES, func(player: int) -> Array[Use]:
        var uses: Array[Use] = []
        for entry in snapshot:
            if entry[0].get_player() == player and entry[0].is_below_half_strength() and not entry[2].is_empty():
                uses.append(_new_use(Tactics.Card.ANCESTORS_FURY, entry[0], entry[1]))
        return uses, then)


## The strikes of `outcome` are over and scored: each player may play Caustic Blood, for
## a squad that lost models, be it all of them. Then calls `then`.
func after_strikes(outcome: EngagementOutcome, then: Callable) -> void:
    _ask_both(Moment.AFTER_STRIKES, func(player: int) -> Array[Use]:
        var uses: Array[Use] = []
        for squad in outcome.squads:
            if squad.get_player() != player or outcome.lost_by(squad) == 0:
                continue
            for enemy in outcome.fought_by(squad):
                var use := _new_use(Tactics.Card.CAUSTIC_BLOOD, squad, enemy)
                use.lost = outcome.lost_by(squad)
                uses.append(use)
        return uses, then)


## Consolidation is about to begin after `outcomes`: as above, for squads that won.
func before_consolidation(outcomes: Array, then: Callable) -> void:
    _ask_both(Moment.CONSOLIDATION, _consolidation_uses.bind(outcomes), then)


func _consolidation_uses(player: int, outcomes: Array) -> Array[Use]:
    var uses: Array[Use] = []
    for outcome: EngagementOutcome in outcomes:
        for squad in outcome.squads:
            if outcome.winner == player and squad.get_player() == player and consolidation.can_press(squad, outcome):
                uses.append(_new_use(Tactics.Card.PRESS_THE_ADVANTAGE, squad))
    return uses


func _first_player() -> int:
    return _turn_manager.priority_player if _turn_manager.priority_player != TurnManager.NO_PLAYER else TurnManager.PLAYER_ONE


# --- Questions ---

## Puts the question to `player` if they hold a card for one of `possible` (what
## could be done with any card), or must seem to; otherwise calls `then` at once.
## Cards nobody in their place could have picked count for nothing.
func _ask(moment: Moment, player: int, possible: Array[Use], then: Callable, attacker: SquadState = null,
        target: SquadState = null, distance := 0.0) -> void:
    var held := hand(player)
    var pool := available(player)
    possible = possible.filter(func(use: Use) -> bool: return use.card in pool)
    var uses := possible.filter(func(use: Use) -> bool: return use.card in held)
    var type: Tactics.Type = MOMENT_TYPES[moment]
    if uses.is_empty() and (type == Tactics.Type.DEFENSE or possible.is_empty() or not seems_to_hold(player, type) \
            or not is_shared_screen()):
        then.call()
        return
    question = Question.new()
    question.moment = moment
    question.player = player
    question.uses = uses
    question.attacker = attacker
    question.target = target
    question.distance = distance
    _then = then
    if _activation.active_squad:
        _activation.locked = true
    question_changed.emit()


## Answers the question with `use`, one of its uses, or null to keep the card.
## Returns false, and changes nothing, for anything else.
func answer(use: Use) -> bool:
    if question == null or use != null and not question.uses.any(use.matches):
        return false
    var then := _then
    question = null
    _then = Callable()
    if _activation.active_squad:
        _activation.locked = false
    if use:
        _apply_answer(use)
    question_changed.emit()
    then.call()
    return true


func _apply_answer(use: Use) -> void:
    var roll := 0
    var replacement: ObjectiveSetup
    match use.card:
        Tactics.Card.SMOKE:
            use.squad.is_smoked = true
        Tactics.Card.BRACE:
            use.enemy.is_braced_against = true
        Tactics.Card.HOLD_THE_LINE:
            use.squad.morale_status = use.test.status_before
            use.test.status_after = use.test.status_before
            use.test.passed = true
        Tactics.Card.RALLY_CRY:
            use.squad.morale_status = SquadState.MoraleStatus.STEADY \
                if use.squad.morale_status == SquadState.MoraleStatus.SHAKEN else SquadState.MoraleStatus.SHAKEN
        Tactics.Card.PRESS_THE_ADVANTAGE:
            consolidation.pressing.append(use.squad)
        Tactics.Card.STAND_YOUR_GROUND:
            use.squad.stands_ground = true
        Tactics.Card.HARDENED_SHELLS:
            use.squad.hardened_rounds = 2
        Tactics.Card.COMMAND_OVERRIDE:
            for squad in use.steadied:
                squad.morale_status = SquadState.MoraleStatus.STEADY
        Tactics.Card.SCRAMBLE_THE_RELAYS:
            var choices := relays.replacements_for(use.relay)
            replacement = choices[dice.pick(choices.size())]
            relays.replace_next(use.relay, replacement)
        Tactics.Card.SNARES:
            var least := Tactics.WEAK_SNARES_MIN if use.squad.is_below_half_strength() else Tactics.SNARES_MIN
            var most := Tactics.WEAK_SNARES_MAX if use.squad.is_below_half_strength() else Tactics.SNARES_MAX
            roll = least + dice.pick(most - least + 1)
            use.enemy.snared = roll
        Tactics.Card.STORM_THE_OBJECTIVE:
            use.squad.is_storming = true
        Tactics.Card.ANCESTORS_FURY:
            use.squad.is_furious = true
        Tactics.Card.CAUSTIC_BLOOD:
            engagement.spilling.append(use)
        Tactics.Card.CROSSFIRE_GRID:
            use.enemy.crossfire_from = use.squad
        Tactics.Card.HIT_AND_RUN:
            use.squad.run(_run_allowance(use.squad))
    _record(use, roll, replacement)


func _new_use(card: Tactics.Card, squad: SquadState, enemy: SquadState = null) -> Use:
    var use := Use.new()
    use.card = card
    use.player = squad.get_player()
    use.squad = squad
    use.enemy = enemy
    return use


func _record(use: Use, roll := 0, replacement: ObjectiveSetup = null) -> void:
    var played := Play.new()
    played.use = use
    played.turn = _turn_manager.turn_number
    played.roll = roll
    played.replacement = replacement
    plays.append(played)
    tactic_played.emit(played)


func _on_phase_changed(_phase: TurnManager.Phase, _turn: int) -> void:
    for squad in _battle.get_all_squads():
        squad.is_smoked = false
        squad.crosses_freely = false
        squad.is_volleying = false
        squad.crossfire_from = null


func _on_turn_started(_turn: int) -> void:
    for squad in _battle.get_all_squads():
        squad.marched = 0
        squad.is_braced_against = false
        squad.has_run = false
        squad.stands_ground = false
        squad.hardened_rounds = maxi(squad.hardened_rounds - 1, 0)
