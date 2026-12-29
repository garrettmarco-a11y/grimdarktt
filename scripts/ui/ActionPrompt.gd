extends Label
class_name ActionPrompt
## One compact line under the battlefield saying what the player can do now
## and which input does it: the at-a-glance instruction (the activation panel's
## hint stays as the fuller fallback). Display only: it changes nothing, holds
## no game state of its own and takes no mouse input.
##
## Every fact comes from the authoritative controllers (gather): the phase and
## game over from the TurnManager, the selection from the SelectionManager,
## who may act and why not from the ActivationController (can_activate, and
## the HUD's activation_refusal_text for the wording), pending shots, charge
## previews and drags from their interactions, the pending declaration from
## the EngagementController, a pending wound allocation from the
## CasualtyAllocator, deployment from the DeploymentController. compose()
## turns those facts into the text and is pure, for tests.

## Restrained styling, consistent with the HUD's other labels.
const PROMPT_COLOR := Color(0.93, 0.88, 0.72)
const FONT_SIZE := 12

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


func _init() -> void:
    name = "ActionPrompt"
    mouse_filter = Control.MOUSE_FILTER_IGNORE
    horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    vertical_alignment = VERTICAL_ALIGNMENT_CENTER
    clip_text = true
    text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    add_theme_color_override("font_color", PROMPT_COLOR)
    add_theme_font_size_override("font_size", FONT_SIZE)
    # A strip centred under the battlefield, in the margin between its lower
    # edge (y 704 in the 1280 x 720 design) and the window's bottom.
    anchor_left = 0.5
    anchor_right = 0.5
    anchor_top = 1.0
    anchor_bottom = 1.0
    offset_left = -480.0
    offset_right = 480.0
    offset_top = -16.0
    offset_bottom = 0.0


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
    if _tm:
        _tm.phase_changed.connect(func(_p, _t): refresh())
        _tm.game_ended.connect(func(_t): refresh())
    if _selection:
        _selection.selection_changed.connect(func(_s): refresh())
    if _activation:
        _activation.activation_changed.connect(refresh)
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
    if _computer:
        _computer.choosing_changed.connect(refresh)
    refresh()


## Recomputes the prompt; the label only changes when its text does.
func refresh() -> void:
    var next := compose(gather())
    if next != text:
        text = next
    visible = not text.is_empty()


## The facts the prompt is built from, read from the controllers now.
func gather() -> Dictionary:
    var facts := {}
    if _computer and _computer.is_choosing() and not (_tm and _tm.is_game_over()):
        var choosing := _computer.decisions.choosing_player()
        facts["computer"] = "Player %d, %s" % [choosing, SeatSettings.SEAT_NAMES[_computer.seats.get_seat(choosing)]]
        if _activation and _activation.active_squad and _activation.active_squad.get_player() == choosing:
            facts["computer_squad"] = _activation.active_squad.data.display_name
        return facts
    if _deployment and _deployment.is_deploying():
        var squad := _deployment.get_current_squad()
        facts["deploying"] = true
        facts["deploy_player"] = _deployment.current_player
        facts["deploy_squad"] = squad.data.display_name if squad else ""
        return facts
    if _tm == null:
        return facts
    facts["game_over"] = _tm.is_game_over()
    facts["started"] = _tm.state != TurnManager.State.NOT_STARTED
    facts["phase"] = _tm.current_phase
    facts["player"] = _activation.get_active_player() if _activation else _tm.active_player
    # (In queue mode is_pending() is also true between strikes, with no result
    # awaiting a choice: only an actual pending result asks for allocation.)
    var pending := _casualties.get_pending_result() if _casualties else null
    if pending:
        facts["allocating_player"] = pending.get_allocating_player()
        facts["allocating_squad"] = pending.target_squad.data.display_name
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
            facts["vehicle"] = squad.is_vehicle()
            facts["agile"] = VehicleRules.is_agile(squad)
            if active == null and not facts.has("refusal") and _movement_drag \
                    and _movement_drag.refusal(squad) == MovementDragInteraction.Refusal.RALLY_FIRST:
                facts["rally_first"] = true
        TurnManager.Phase.SHOOTING:
            if _shooting:
                facts["needs_weapon"] = active == null and _shooting.has_weapon_choice(squad) \
                    and not _shooting.has_chosen_weapon(squad)
                facts["no_target"] = not _shooting.has_useful_target(squad)
            if _shooting_input and _shooting_input.has_pending():
                facts["pending_target"] = _owned_name(_shooting_input.get_pending_target())
        TurnManager.Phase.CHARGE:
            if _charge_input and _charge_input.has_pending():
                facts["pending_target"] = _owned_name(_charge_input.get_pending_target())
    return facts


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


## The prompt for `facts` (see gather). Pure.
static func compose(facts: Dictionary) -> String:
    if facts.has("computer"):
        return "%s: %s" % [facts.computer, "playing %s" % facts.computer_squad if facts.has("computer_squad") else "choosing"]
    if facts.get("deploying", false):
        return "Player %d: right-click inside your highlighted zone to place %s" % [facts.deploy_player, facts.deploy_squad]
    if facts.get("game_over", false):
        return "Game over: press Rematch to play again, or Choose scenario"
    if not facts.get("started", false):
        return ""
    if facts.has("allocating_player"):
        return "Player %d: allocate the wounds on %s in the panel" % [facts.allocating_player, facts.allocating_squad]
    var phase: int = facts.get("phase", TurnManager.Phase.MOVEMENT)
    match phase:
        TurnManager.Phase.MORALE:
            return "Morale tests are resolving automatically"
        TurnManager.Phase.CONSOLIDATION:
            return "Consolidation is resolving automatically"
        TurnManager.Phase.ASSAULT:
            if facts.has("declarer"):
                return "Player %d: right-click a highlighted target for %s (other squads are refused; nothing is lost)" \
                    % [facts.declarer_player, facts.declarer]
            return "Assault is resolving automatically"
    var player: int = facts.get("player", TurnManager.NO_PLAYER)
    var verb := _verb(phase)
    if not facts.has("squad"):
        if player == TurnManager.NO_PLAYER:
            return ""
        return "Player %d: select one of your squads to %s" % [player, verb]
    var squad: String = facts.squad
    if facts.has("refusal"):
        return "%s. Player %d: select one of your squads" % [facts.refusal, player] \
            if player != TurnManager.NO_PLAYER else "%s" % facts.refusal
    var active: bool = facts.get("active", false)
    match phase:
        TurnManager.Phase.MOVEMENT:
            if active:
                if facts.get("movement_complete", false):
                    return "%s has finished moving: press End activation" % squad
                if facts.get("agile", false):
                    return "%s: drag it to move any way, Q/E turn it free, or End activation to stop" % squad
                if facts.get("vehicle", false):
                    return "%s: drag it to turn and move, Q/E turn it on the spot, or End activation to stop" % squad
                return "%s: drag a model to move again (right-click also moves), or End activation to stop" % squad
            if facts.get("rally_first", false):
                return "%s is Broken: press Activate to take its rally test, then drag to move" % squad
            if facts.get("agile", false):
                return "Drag %s to move it any way (activates it); Q/E turn it free" % squad
            if facts.get("vehicle", false):
                return "Drag %s to turn and move it (activates it); Q/E turn it on the spot" % squad
            return "Drag a model of %s to move it (activates it); or Activate, then right-click a point" % squad
        TurnManager.Phase.SHOOTING:
            if facts.has("pending_target"):
                return "Right-click %s again to shoot anyway (it is out of reach); right-click elsewhere to cancel" \
                    % facts.pending_target
            # Nothing to shoot outranks the weapon choice: choosing a weapon
            # would not give the squad a target.
            if facts.get("no_target", false):
                return "%s has no enemy squad it can shoot: select another squad, or End activation to hold" % squad \
                    if active else "%s has no enemy squad it can shoot: select another squad, or Activate then End to hold" % squad
            if facts.get("needs_weapon", false):
                return "%s: choose its weapon with the Weapon button, then right-click a ringed enemy squad" % squad
            if active:
                return "%s: right-click a ringed enemy squad to shoot, or End activation to hold" % squad
            return "%s: right-click a ringed enemy squad to shoot (activates it)" % squad
        TurnManager.Phase.CHARGE:
            if facts.has("pending_target"):
                return "Right-click %s again to charge and roll the D6 (the preview is the maximum reach, not the result); right-click elsewhere to cancel" \
                    % facts.pending_target
            if active:
                return "%s: right-click an enemy squad to preview a charge, or End activation to hold" % squad
            return "%s: right-click an enemy squad to preview a charge; a second right-click charges and rolls the D6" % squad
    return ""
