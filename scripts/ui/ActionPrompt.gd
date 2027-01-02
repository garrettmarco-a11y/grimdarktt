extends Node
class_name ActionPrompt
## What the player can do now and which input does it: the heading and the
## instruction of the "Your move" box (MoveBox). It changes nothing and holds
## no game state of its own.
##
## Every fact comes from the authoritative controllers (gather): the phase and
## game over from the TurnManager, the selection from the SelectionManager,
## who may act and why not from the ActivationController (can_activate, and
## the HUD's activation_refusal_text for the wording), pending shots, charge
## previews and drags from their interactions, the pending declaration from
## the EngagementController, a pending wound allocation from the
## CasualtyAllocator, deployment from the DeploymentController. compose()
## turns those facts into the text and is pure, for tests.

signal changed

## Who must act and what: "Player 1: move Line Squad".
var heading := ""
## How to do it, in a sentence or two; may be empty.
var text := ""
## The player who must act, or TurnManager.NO_PLAYER.
var player := TurnManager.NO_PLAYER

## The match belongs to a campaign, which goes on after it.
var is_campaign := false

var _tm: TurnManager
var _selection: SelectionManager
var _activation: ActivationController
var _movement_drag: MovementDragInteraction
var _shooting: ShootingController
var _shooting_input: ShootingInteraction
var _charge_input: ChargeInteraction
var _engagement: EngagementController
var _casualties: CasualtyAllocator
var _deployment: DeploymentController
var _computer: ComputerController
var _scoring: ObjectiveController
var _tactics: TacticsController


func _init() -> void:
    name = "ActionPrompt"


## Connects every source whose change can change the prompt. Any may be null.
func bind(sources: Dictionary) -> void:
    _tm = sources.get("turn_manager")
    _selection = sources.get("selection")
    _activation = sources.get("activation")
    _movement_drag = sources.get("movement_drag")
    _shooting = sources.get("shooting")
    _shooting_input = sources.get("shooting_input")
    _charge_input = sources.get("charge_input")
    _engagement = sources.get("engagement")
    _casualties = sources.get("casualties")
    _deployment = sources.get("deployment")
    _computer = sources.get("computer")
    _scoring = sources.get("scoring")
    _tactics = sources.get("tactics")
    if _tactics:
        _tactics.picking_changed.connect(refresh)
        _tactics.question_changed.connect(refresh)
        _tactics.tactic_played.connect(func(_p): refresh())
        _tactics.readied_changed.connect(refresh)
    if _tm:
        _tm.phase_changed.connect(func(_p, _t): refresh())
        _tm.game_ended.connect(func(_t): refresh())
    if _selection:
        _selection.selection_changed.connect(func(_s): refresh())
    if _activation:
        _activation.activation_changed.connect(refresh)
    if _movement_drag:
        _movement_drag.reversing_changed.connect(refresh)
    if _shooting:
        _shooting.weapon_selected.connect(func(_s, _w): refresh())
    if _shooting_input:
        _shooting_input.pending_changed.connect(func(_f, _t): refresh())
    if _charge_input:
        _charge_input.preview_changed.connect(func(_c, _t, _p): refresh())
    if _engagement:
        _engagement.target_declaration_required.connect(func(_s, _o): refresh())
        _engagement.target_declared.connect(func(_s, _t): refresh())
        _engagement.strikes_rolled.connect(func(_e, _r): refresh())
        _engagement.assault_completed.connect(refresh)
    if _casualties:
        _casualties.allocation_required.connect(func(_r, _l): refresh())
        _casualties.resolved.connect(func(_r): refresh())
        _casualties.strike_allocated.connect(func(_r): refresh())
        _casualties.queue_resolved.connect(func(_r): refresh())
    if _deployment:
        _deployment.deployment_changed.connect(refresh)
        _deployment.deployment_completed.connect(refresh)
        _deployment.arrivals_completed.connect(refresh)
    if _computer:
        _computer.choosing_changed.connect(refresh)
    if _scoring:
        _scoring.game_finished.connect(func(_r): refresh())
    var movement: MovementController = sources.get("movement")
    if movement:
        movement.move_ordered.connect(func(_s, _f, _t): refresh())
        movement.turned.connect(func(_s, _d): refresh())
    refresh()


## Recomputes the prompt; `changed` is only emitted when it is different.
func refresh() -> void:
    var next := compose(gather())
    if next.heading == heading and next.text == text and next.player == player:
        return
    heading = next.heading
    text = next.text
    player = next.player
    changed.emit()


## The facts the prompt is built from, read from the controllers now.
func gather() -> Dictionary:
    var facts := {}
    if _computer and _computer.is_choosing() and not (_tm and _tm.is_game_over()):
        var choosing := _computer.decisions.choosing_player()
        facts["computer"] = choosing
        facts["computer_style"] = SeatSettings.SEAT_NAMES[_computer.seats.get_seat(choosing)]
        if _activation and _activation.active_squad and _activation.active_squad.get_player() == choosing:
            facts["computer_squad"] = _activation.active_squad.data.display_name
        return facts
    if _tactics and _tactics.picking_player() != TurnManager.NO_PLAYER:
        return {"picking_player": _tactics.picking_player()}
    if _tactics and _tactics.question:
        return {"asked_player": _tactics.question.player, "question": TacticText.question(_tactics.question)}
    if _deployment and _deployment.is_deploying():
        var squad := _deployment.get_current_squad()
        facts["deploying"] = true
        facts["arriving"] = _deployment.is_arriving()
        facts["deploy_player"] = _deployment.current_player
        facts["deploy_squad"] = squad.data.display_name if squad else ""
        facts["vehicle"] = squad != null and squad.is_vehicle()
        return facts
    if _tm == null:
        return facts
    facts["game_over"] = _tm.is_game_over()
    facts["campaign"] = is_campaign
    if _scoring and _scoring.result:
        facts["result"] = HUD.format_result(_scoring.result)
    facts["started"] = _tm.state != TurnManager.State.NOT_STARTED
    facts["phase"] = _tm.current_phase
    facts["player"] = _activation.get_active_player() if _activation else _tm.active_player
    # (In queue mode is_pending() is also true between strikes, with no result
    # awaiting a choice: only an actual pending result asks for allocation.)
    var pending := _casualties.get_pending_result() if _casualties else null
    if pending:
        facts["allocating_player"] = pending.get_allocating_player()
        facts["allocating_squad"] = pending.target_squad.data.display_name
        facts["wounds_left"] = _casualties.get_wounds_left()
        facts["attacker"] = pending.attacker_squad.data.display_name
        if pending.strike_count > 0:
            facts["strike"] = "%d of %d" % [pending.strike_index, pending.strike_count]
        if pending.has_extra_damage():
            facts["next_damage"] = _casualties.get_next_damage()
    if _engagement:
        var declarer := _engagement.get_declaring_squad()
        if declarer:
            facts["declarer"] = declarer.data.display_name
            facts["declarer_player"] = declarer.get_player()
    if _activation == null:
        return facts
    var active := _activation.active_squad
    var selected := _selection.selected_squad if _selection else null
    var squad := active if active else selected
    if squad == null:
        return facts
    facts["squad"] = squad.data.display_name
    facts["active"] = active != null
    if active == null:
        var result := _activation.can_activate(squad)
        if result != ActivationController.Result.OK:
            facts["refusal"] = HUD.activation_refusal_text(squad, result, _verb(_tm.current_phase))
    match _tm.current_phase:
        TurnManager.Phase.MOVEMENT:
            facts["movement_complete"] = squad.movement_complete
            facts["inside"] = squad.transport != null
            facts["transport_moved"] = squad.transport != null and TransportRules.has_moved(squad.transport)
            facts["movement_left"] = "%s of %s" % [_number(squad.get_remaining_movement()),
                _number(squad.movement_allowance)]
            facts["vehicle"] = squad.is_vehicle()
            facts["agile"] = VehicleRules.is_agile(squad)
            facts["can_reverse"] = VehicleRules.can_reverse(squad)
            facts["reversing"] = _movement_drag != null and _movement_drag.is_reversing(squad)
            if VehicleRules.is_immobile(squad):
                facts["broken_drive"] = VehicleText.drive_is(squad)
                facts["can_turn"] = _movement_drag != null and _can_turn(squad)
            if active == null and not facts.has("refusal") and _movement_drag \
                    and _movement_drag.refusal(squad) == MovementDragInteraction.Refusal.RALLY_FIRST:
                facts["rally_first"] = true
        TurnManager.Phase.SHOOTING when active and active.has_run:
            facts["runs"] = true
            facts["movement_left"] = "%s of %s" % [_number(squad.get_remaining_movement()), _number(squad.movement_allowance)]
        TurnManager.Phase.SHOOTING:
            facts["marks"] = AbilityRules.marks(squad)
            facts["repairs"] = _shooting != null and _shooting.has_ability_use.is_valid() \
                and AbilityRules.has(squad, SquadModel.Ability.REPAIR) and _shooting.has_ability_use.call(squad)
            facts["cannot_attack"] = not MoraleRules.may_attack(squad)
            facts["wrecked"] = squad.exit == SquadState.Exit.WRECKED
            if _shooting:
                facts["needs_weapon"] = active == null and _shooting.has_weapon_choice(squad) \
                    and not _shooting.has_chosen_weapon(squad)
                if squad.is_vehicle() and squad.data.vehicle.fires_every_gun and _shooting.get_selected_weapon(squad):
                    facts["gun"] = _shooting.get_selected_weapon(squad).weapon_name
                    facts["guns_left"] = _shooting.weapon_options(squad).size()
                facts["no_target"] = not _shooting.has_useful_target(squad)
            if _shooting_input and _shooting_input.has_pending():
                facts["pending_target"] = _owned_name(_shooting_input.get_pending_target())
                facts["asks_shots"] = _shooting_input.is_asking_shots()
        TurnManager.Phase.CHARGE:
            if _charge_input and _charge_input.has_pending():
                facts["pending_target"] = _owned_name(_charge_input.get_pending_target())
    return facts


## True if one of the turn buttons would turn vehicle `squad`, even part of the way.
func _can_turn(squad: SquadState) -> bool:
    for degrees in [-90, -15, 15, 90]:
        if _movement_drag.check_turn(squad, degrees) == MovementRules.Result.OK:
            return true
    return false


## "Player 2's Line Squad": both forces use the same squad names.
static func _owned_name(squad: SquadState) -> String:
    return "Player %d's %s" % [squad.get_player(), squad.data.display_name]


static func _verb(phase: TurnManager.Phase) -> String:
    match phase:
        TurnManager.Phase.MOVEMENT:
            return "move"
        TurnManager.Phase.SHOOTING:
            return "shoot"
        TurnManager.Phase.CHARGE:
            return "charge"
    return "act"


static func _number(value: float) -> String:
    return String.num(value, 1).trim_suffix(".0")


## {heading, text, player} for `facts` (see gather). Pure.
static func compose(facts: Dictionary) -> Dictionary:
    if facts.has("computer"):
        return _prompt(facts.computer, "computer's turn", "%s is %s" % [facts.computer_style,
            "playing %s" % facts.computer_squad if facts.has("computer_squad") else "choosing"])
    if facts.has("picking_player"):
        return _prompt(facts.picking_player, "pick tactics", "Choose up to %d cards before anything is placed." % Tactics.MAX_PICKS)
    if facts.has("asked_player"):
        return _prompt(facts.asked_player, "play a tactic?", facts.question)
    if facts.get("arriving", false):
        return _prompt(facts.deploy_player, "bring on %s" % facts.deploy_squad,
            "Right-click on the highlighted ground along an edge. Q/E turn it; red models are not allowed there.")
    if facts.get("deploying", false):
        return _prompt(facts.deploy_player, "place %s" % facts.deploy_squad,
            "Right-click inside your highlighted zone. Q/E turn it%s." % (
                "; its arrow is its front" if facts.get("vehicle", false) else "; red models are not allowed there"))
    if facts.get("game_over", false):
        return {"heading": facts.get("result", "Game over"), "player": TurnManager.NO_PLAYER,
            "text": "See what it cost your company, then go on." if facts.get("campaign", false) \
                else "Play it again with the same players and forces, or choose another scenario."}
    if not facts.get("started", false):
        return _prompt(TurnManager.NO_PLAYER, "", "")
    if facts.has("allocating_player"):
        return _allocation(facts)
    var phase: int = facts.get("phase", TurnManager.Phase.MOVEMENT)
    match phase:
        TurnManager.Phase.MORALE:
            return _prompt(TurnManager.NO_PLAYER, "Morale", "Morale tests are resolving automatically.")
        TurnManager.Phase.CONSOLIDATION:
            return _prompt(TurnManager.NO_PLAYER, "Consolidation", "Consolidation is resolving automatically.")
        TurnManager.Phase.ASSAULT:
            if facts.has("declarer"):
                return _prompt(facts.declarer_player, "choose %s target" % HUD.possessive(facts.declarer),
                    "Right-click a highlighted enemy squad, or press its button.")
            return _prompt(TurnManager.NO_PLAYER, "Assault", "Close combat is resolving automatically.")
    var player: int = facts.get("player", TurnManager.NO_PLAYER)
    if not facts.has("squad"):
        return _prompt(player, "%s a squad" % _task(phase), "Select one of your squads.") \
            if player != TurnManager.NO_PLAYER else _prompt(player, "", "")
    if facts.has("refusal"):
        return _prompt(player, "%s a squad" % _task(phase), "%s. Select one of your squads." % facts.refusal) \
            if player != TurnManager.NO_PLAYER else _prompt(player, "", "%s." % facts.refusal)
    if facts.get("runs", false):
        return _prompt(player, "move %s" % facts.squad, "Hit and Run: drag it to move it, or End activation. %s movement left." % facts.movement_left)
    return _prompt(player, "%s %s" % ["mark with" if facts.get("marks", false)
        else "repair with" if facts.get("repairs", false) else _task(phase), facts.squad], _instruction(facts, phase))


static func _prompt(player: int, task: String, how: String) -> Dictionary:
    return {"heading": "Player %d: %s" % [player, task] if player != TurnManager.NO_PLAYER else task, "text": how,
        "player": player}


static func _allocation(facts: Dictionary) -> Dictionary:
    var left: int = facts.get("wounds_left", 1)
    var damage: int = facts.get("next_damage", 0)
    var how := "%s %s on %s." % [HUD.possessive(facts.attacker), "strike (%s)" % facts.strike if facts.has("strike") else "shooting",
        facts.allocating_squad]
    if damage > 0:
        how += " The next hit takes %d wound%s." % [damage, "" if damage == 1 else "s"]
    return _prompt(facts.allocating_player, "allocate %d %s%s" % [left, "hit" if damage > 0 else "wound",
        "" if left == 1 else "s"], how)


## "move", "shoot with", "charge with": what is done with a squad in `phase`.
static func _task(phase: int) -> String:
    match phase:
        TurnManager.Phase.SHOOTING:
            return "shoot with"
        TurnManager.Phase.CHARGE:
            return "charge with"
    return "move"


## What to do with the selected or active squad, which can act.
static func _instruction(facts: Dictionary, phase: int) -> String:
    var active: bool = facts.get("active", false)
    match phase:
        TurnManager.Phase.MOVEMENT:
            if facts.get("inside", false):
                return "Right-click where it should get out, within %d of the transport%s. To stay inside, %s." % [
                    int(TransportRules.REACH), ", which has moved: it can then only shoot" \
                    if facts.get("transport_moved", false) else "; it can then act normally",
                    "press End activation" if active else "Activate then End"]
            if active and facts.get("movement_complete", false):
                return "It has finished moving: press End activation."
            if facts.get("rally_first", false):
                return "It is Broken: press Activate to take its rally test, then drag it to move."
            var left: String = " %s movement left." % facts.movement_left if facts.has("movement_left") else ""
            if facts.has("broken_drive"):
                return "It cannot move: its %s beyond repair. %s" % [facts.broken_drive,
                    "Q/E turn it on the spot." if facts.get("can_turn", false) else "It cannot turn now either."]
            if facts.get("agile", false):
                return "Drag it to move it any way; Q/E turn it, free." + left
            if facts.get("reversing", false):
                return "Drag it to where it should back up to, at double cost; R for forward again." + left
            if facts.get("vehicle", false):
                return "Drag it to turn and move it; Q/E turn it on the spot%s." % (
                    ", R reverses" if facts.get("can_reverse", false) else "") + left
            return "Drag one of its models to move it." + left
        TurnManager.Phase.SHOOTING:
            if facts.get("asks_shots", false):
                return "Within half range of %s. Choose double or single shots below. After double shots it can't charge this round." \
                    % facts.pending_target
            if facts.has("pending_target"):
                return "Right-click %s again to shoot anyway (it is out of reach); right-click elsewhere to cancel." \
                    % facts.pending_target
            if active and facts.get("cannot_attack", false):
                return "Its morale keeps it from shooting this turn: press End activation."
            if active and facts.get("wrecked", false):
                return "It got out of a destroyed transport and cannot shoot this round: press End activation."
            # Nothing to shoot outranks the weapon choice: choosing a weapon
            # would not give the squad a target.
            if facts.get("repairs", false):
                return "Choose below what it repairs. That is its activation."
            if facts.get("no_target", false):
                return "It has no enemy squad it can %s. %s" % ["mark" if facts.get("marks", false) else "shoot", "End its activation." if active
                    else "Select another squad, or Activate then End to hold."]
            # A click is refused until the first gun is chosen (ShootingInteraction).
            if facts.has("gun") and facts.get("needs_weapon", false):
                return "Press Choose weapon below until it shows the gun to fire first, then right-click a ringed enemy squad."
            if facts.has("gun"):
                return "Right-click a ringed enemy squad to fire its %s%s." % [facts.gun.to_lower(),
                    ", then its other gun" if facts.get("guns_left", 1) > 1
                    else ", or End activation to hold" if active else ""]
            if facts.get("needs_weapon", false):
                return "Choose its weapon below, then right-click a ringed enemy squad."
            if facts.get("marks", false):
                return "Right-click a ringed enemy squad to mark it: attacks on it add 1 to hit this round."
            return "Right-click a ringed enemy squad to shoot it%s." % (", or End activation to hold" if active else "")
        TurnManager.Phase.CHARGE:
            if facts.has("pending_target"):
                return "Right-click %s again to charge and roll the D6; right-click elsewhere to cancel." % facts.pending_target
            return "Right-click an enemy squad to preview a charge%s." % (", or End activation to hold" if active
                else "; a second right-click charges")
    return ""
