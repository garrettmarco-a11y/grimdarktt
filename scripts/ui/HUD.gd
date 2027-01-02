extends CanvasLayer
class_name HUD
## The match screen around the battlefield. Reads from the turn manager,
## selection, activation, movement, shooting, charge, engagement, consolidation
## and morale controllers, the casualty allocator, the objective scoring and
## deployment through signals only. After the game ends, its Rematch button asks
## Main for a fresh match of the same scenario (new_match_requested) and its
## Choose scenario button for the scenario-selection screen
## (choose_scenario_requested).
##
## Everything has one fixed place on the 1600 x 900 design, and nothing covers
## the battlefield or another box:
##   - the strip above the battlefield (PhaseBanner): round, phases, score, Menu;
##   - "Your move" (MoveBox): who must act, and every button and choice;
##   - the squad box (SquadInfoPanel);
##   - "What just happened" (ResultsBox): results, their dice, and earlier ones;
##   - both armies under the battlefield (ArmyStrip).
## Results go to the ResultsBox. Refused orders and previews go to the MoveBox,
## so they never wipe the last result.

signal new_match_requested
signal choose_scenario_requested
## Leave match was pressed and confirmed.
signal leave_match_requested

## Where everything is on the design, in its pixels.
const DESIGN_SIZE := UiTheme.DESIGN_SIZE
const BATTLEFIELD := Rect2(8.0, 50.0, 1200.0, 800.0)
const TOP_STRIP := Rect2(8.0, 4.0, 1200.0, 42.0)
const ARMY_STRIP := Rect2(8.0, 856.0, 1200.0, 38.0)
const MOVE_BOX := Rect2(1216.0, 6.0, 376.0, 254.0)
const SQUAD_BOX := Rect2(1216.0, 268.0, 376.0, 264.0)
const TACTIC_BANNER := Rect2(308.0, 60.0, 600.0, 0.0)
const RESULTS_BOX := Rect2(1216.0, 540.0, 376.0, 354.0)

## Holds everything, DESIGN_SIZE large; centred in the window's extra space.
var frame: Control
var phase_banner := PhaseBanner.new()
var move_box := MoveBox.new()
var squad_info_panel := SquadInfoPanel.new()
var results := ResultsBox.new()
var army_strip := ArmyStrip.new()
## The choices inside the move box, each shown only while there is one.
var activation_panel := ActivationPanel.new()
var ability_panel := AbilityPanel.new()
var allocation_panel := AllocationPanel.new()
var target_panel := TargetPanel.new()
var deployment_panel := DeploymentPanel.new()
var tactics_panel := TacticsPanel.new()
## Over everything while a player picks or looks at tactics cards.
var tactics_screen := TacticsScreen.new()
## Over the battlefield for a moment when a tactics card is played.
var tactic_banner := TacticBanner.new()
## The move box's heading and instruction.
var action_prompt := ActionPrompt.new()
## Rematch: starts a fresh match of the same scenario; shown once the game is over.
var new_match_button: Button
## Returns to the scenario-selection screen; shown once the game is over.
var choose_scenario_button: Button
## The Menu button: leaves the match for the scenario-selection screen, after a
## confirmation; shown until the game is over.
var leave_match_button: Button
var leave_match_dialog: ConfirmationDialog
## Cycles the computer's speed; shown in a match with a computer in it.
var speed_button: Button
var view_button: ViewButton
## A small label beside the mouse, over the battlefield (show_pointer_label).
var pointer_label: Label

var _battle: BattleState
var _turn_manager: TurnManager
var _movement: MovementController
var _activation_ref: ActivationController
var _shooting_ref: ShootingController
var _shooting_input: ShootingInteraction
var _selection: SelectionManager
var _charge: ChargeController
var _casualties: CasualtyAllocator
var _deployment: DeploymentController
var _seats := SeatSettings.new()
var _relays: RelaySchedule
var _is_campaign := false
## This round's close combat results, a line each, for the end of the round.
var _round_combats := PackedStringArray()


func _init() -> void:
    frame = Control.new()
    frame.name = "Frame"
    frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
    frame.size = DESIGN_SIZE
    frame.theme = UiTheme.theme()
    add_child(frame)
    for placed in [[phase_banner, TOP_STRIP], [move_box, MOVE_BOX], [squad_info_panel, SQUAD_BOX],
            [results, RESULTS_BOX], [army_strip, ARMY_STRIP]]:
        frame.add_child(placed[0])
        placed[0].position = placed[1].position
        placed[0].size = placed[1].size
    for panel in [activation_panel, ability_panel, allocation_panel, target_panel, deployment_panel, tactics_panel]:
        move_box.rows.add_child(panel)
    var over_row := HBoxContainer.new()
    move_box.rows.add_child(over_row)
    new_match_button = UiTheme.button("Rematch")
    new_match_button.name = "NewMatchButton"
    UiTheme.make_primary(new_match_button)
    new_match_button.pressed.connect(func() -> void: new_match_requested.emit())
    choose_scenario_button = UiTheme.button("Choose scenario")
    choose_scenario_button.name = "ChooseScenarioButton"
    choose_scenario_button.pressed.connect(func() -> void: choose_scenario_requested.emit())
    for button in [new_match_button, choose_scenario_button]:
        button.visible = false
        button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        over_row.add_child(button)
    add_child(action_prompt)
    move_box.bind_prompt(action_prompt)
    pointer_label = UiTheme.label(UiTheme.SMALL)
    pointer_label.name = "PointerLabel"
    pointer_label.visible = false
    pointer_label.autowrap_mode = TextServer.AUTOWRAP_OFF
    var backing := UiTheme.style(Color(UiTheme.WELL, 0.92), UiTheme.BOX_BORDER)
    backing.set_content_margin_all(5.0)
    pointer_label.add_theme_stylebox_override("normal", backing)
    frame.add_child(pointer_label)
    frame.add_child(tactic_banner)
    tactic_banner.position = TACTIC_BANNER.position
    tactic_banner.size = TACTIC_BANNER.size
    frame.add_child(tactics_screen)


## Keeps the screen centred in whatever space the window gives beyond the design
## size: `visible_size` is the viewport's.
func layout(visible_size: Vector2) -> void:
    frame.position = ((visible_size - DESIGN_SIZE) / 2.0).max(Vector2.ZERO)


## Shows `text` beside `at` (in the viewport), kept inside the battlefield; ""
## hides it. For what the mouse points at on the battlefield.
func show_pointer_label(text: String, at := Vector2.ZERO) -> void:
    pointer_label.text = text
    pointer_label.visible = not text.is_empty()
    pointer_label.reset_size()
    pointer_label.position = (at - frame.position + Vector2(14.0, 14.0)).clamp(BATTLEFIELD.position,
        BATTLEFIELD.end - pointer_label.size)


## A refused order: says why where the instruction was, until something changes.
func _refuse(text: String) -> void:
    move_box.show_notice(text, MoveBox.Notice.REFUSED)
    SoundPlayer.play("refuse")


func _preview(text: String) -> void:
    move_box.show_notice(text, MoveBox.Notice.PREVIEW)


## Adds a result to the results box. `key` finds it again (ResultsBox.find).
func _report(title: String, lines: PackedStringArray, key := "", attacks: Array[CombatResult] = [],
        detail := "") -> ResultsBox.Entry:
    var entry := ResultsBox.Entry.new()
    entry.title = title
    entry.lines = lines
    entry.key = key
    entry.attacks = attacks
    entry.detail = detail
    entry.when = _when()
    move_box.clear_notice()
    results.add(entry)
    return entry


## Adds `line` to the latest result if it has `key`, else reports it anew.
func _report_more(title: String, line: String, key: String) -> void:
    var entry := results.latest()
    if entry == null or entry.key != key:
        _report(title, [line], key)
        return
    move_box.clear_notice()
    entry.lines.append(line)
    results.refresh(entry)


## "Round 2, Shooting", for a result looked back on.
func _when() -> String:
    if _deployment and _deployment.is_deploying() or _turn_manager == null:
        return "Round %d, Arrivals" % _round() if _deployment and _deployment.is_arriving() else "Deployment"
    return "Round %d, %s" % [_turn_manager.turn_number, TurnManager.phase_to_string(_turn_manager.current_phase)]


func _round() -> int:
    return _turn_manager.turn_number if _turn_manager else 0


## The squad box shows the squad taking wounds, or the one being placed, or else
## the selected one.
func _refresh_squad_box() -> void:
    var pending := _casualties.get_pending_result() if _casualties else null
    if pending:
        squad_info_panel.caption.text = "Taking wounds"
        squad_info_panel.show_squad(pending.target_squad)
    elif _deployment and _deployment.is_deploying():
        squad_info_panel.caption.text = "Arriving" if _deployment.is_arriving() else "Being placed"
        squad_info_panel.show_squad(_deployment.get_current_squad(), true)
    else:
        squad_info_panel.caption.text = "Selected squad"
        squad_info_panel.show_squad(_selection.selected_squad if _selection else null)


func bind_turn_manager(turn_manager: TurnManager) -> void:
    _turn_manager = turn_manager
    turn_manager.phase_changed.connect(func(phase: TurnManager.Phase, turn: int) -> void:
        move_box.clear_notice()
        phase_banner.show_phase(phase, turn, turn_manager.priority_player))
    turn_manager.priority_rolled.connect(_on_priority_rolled)
    turn_manager.game_ended.connect(phase_banner.show_game_over)
    turn_manager.game_ended.connect(func(_turn: int) -> void:
        move_box.clear_notice()
        activation_panel.show_game_over()
        new_match_button.visible = true
        choose_scenario_button.visible = not _is_campaign)


## The match belongs to a campaign: it ends, or is left, for the campaign screen.
## Call it after bind_seats.
func show_campaign() -> void:
    _is_campaign = true
    action_prompt.is_campaign = true
    new_match_button.text = "Continue the campaign"
    leave_match_dialog.dialog_text = "Leave this match? It starts again from the beginning when you come back to your campaign."


## The roll for who acts first goes with the finished round's scoring; before
## round 1 it stands alone.
func _on_priority_rolled(turn: int, player: int, rolls: Array) -> void:
    var lines := PackedStringArray([format_priority_roll(turn, player, rolls)])
    if _relays and _relays.is_active():
        lines.append(format_relays(_relays))
    var finished := results.find("round:%d" % (turn - 1))
    if finished:
        finished.lines.append_array(lines)
        results.refresh(finished)
    else:
        _report("Round %d begins" % turn, lines, "begin:%d" % turn)


## Where objectives score in pairs, the round's report names the live and the
## next pair.
func bind_relays(relays: RelaySchedule) -> void:
    _relays = relays


## "Live this round: A and E. Next round: B and C."
static func format_relays(relays: RelaySchedule) -> String:
    var text := "Live this round: %s." % _names_of(relays.live())
    if relays.next().is_empty():
        return text + " This is the last round."
    return text + " Next round: %s." % _names_of(relays.next())


static func _names_of(objectives: Array[ObjectiveSetup]) -> String:
    return " and ".join(PackedStringArray(objectives.map(func(o: ObjectiveSetup) -> String: return o.display_name)))


## "Round 2: Player 1 rolled 5, Player 2 rolled 3. Player 1 acts first.", with a
## sentence before the result for each tie.
static func format_priority_roll(turn: int, player: int, rolls: Array) -> String:
    var text := "Round %d: " % turn
    for tie in rolls.slice(0, -1):
        text += "Both rolled %d and rolled again. " % tie[0]
    return text + "Player 1 rolled %d, Player 2 rolled %d. Player %d acts first." % [rolls[-1][0], rolls[-1][1], player]


## Shows who plays each seat, and builds the speed and Menu buttons. Call it
## after the panels it reaches are bound.
func bind_seats(seats: SeatSettings, computer: ComputerController) -> void:
    _seats = seats
    for panel in [activation_panel, ability_panel, allocation_panel, target_panel, deployment_panel, army_strip]:
        panel.bind_seats(seats)
    computer.choosing_changed.connect(activation_panel.refresh)
    computer.choosing_changed.connect(ability_panel.refresh)
    leave_match_button = UiTheme.button("Menu")
    leave_match_button.name = "MenuButton"
    leave_match_dialog = ConfirmationDialog.new()
    leave_match_dialog.theme = UiTheme.theme()
    leave_match_dialog.title = "Menu"
    leave_match_dialog.dialog_text = "Leave this match? It cannot be resumed."
    leave_match_dialog.ok_button_text = "Leave match"
    leave_match_dialog.cancel_button_text = "Keep playing"
    leave_match_dialog.confirmed.connect(func() -> void: leave_match_requested.emit())
    add_child(leave_match_dialog)
    leave_match_button.pressed.connect(leave_match_dialog.popup_centered)
    speed_button = UiTheme.button()
    speed_button.name = "SpeedButton"
    speed_button.tooltip_text = "How fast the computer plays; applies from its next order"
    speed_button.pressed.connect(seats.next_speed)
    view_button = ViewButton.new()
    squad_info_panel.is_tactical = view_button.is_tactical
    view_button.view_changed.connect(func(is_tactical: bool) -> void: squad_info_panel.is_tactical = is_tactical)
    for button in [speed_button, view_button, MusicPlayer.make_button(), SoundPlayer.make_button(), leave_match_button]:
        button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        phase_banner.right_side.add_child(button)
    phase_banner.right_side.move_child(speed_button, 0)
    seats.speed_changed.connect(_show_speed)
    _show_speed()
    _turn_manager.game_ended.connect(func(_turn: int) -> void: _hide_match_buttons())


func _show_speed() -> void:
    speed_button.visible = _seats.has_computer()
    speed_button.text = "Speed: %s" % SeatSettings.SPEED_NAMES[_seats.speed]


## The game is over: Choose scenario takes over from Leave match.
func _hide_match_buttons() -> void:
    leave_match_dialog.hide()
    leave_match_button.visible = false
    speed_button.visible = false


## Feeds the move box's heading and instruction (see ActionPrompt.bind).
func bind_action_prompt(sources: Dictionary) -> void:
    action_prompt.bind(sources)


## Both armies' strip, and whatever changes what the squad box shows.
func bind_armies(battle: BattleState, deployment: DeploymentController, selection: SelectionManager,
        activation: ActivationController) -> void:
    _battle = battle
    army_strip.bind(battle, deployment, selection, activation)


## Deployment: the strip names the deploying player, placements are results
## and refusals go to the move box.
func bind_deployment(deployment: DeploymentController) -> void:
    _deployment = deployment
    deployment_panel.bind(deployment)
    activation_panel.bind_deployment(deployment)
    var update := func() -> void:
        move_box.clear_notice()
        _refresh_squad_box()
        if deployment.is_deploying():
            phase_banner.show_deployment(_seats.label(deployment.current_player), _round() if deployment.is_arriving() else 0)
    deployment.deployment_changed.connect(update)
    update.call()
    deployment.squad_deployed.connect(func(state: SquadState) -> void:
        if state.transport:
            _report_more("Deployment", "%s starts inside the %s" % [state.data.display_name,
                state.transport.data.display_name], "deployment")
            return
        if DeploymentRules.arrives_later(state):
            _report_more("Arrivals", "%s's %s arrive" % [_seats.label(state.get_player()), state.data.display_name], "arrivals")
            return
        _report_more("Deployment", "%s placed %s" % [_seats.label(state.get_player()), state.data.display_name], "deployment"))
    deployment.arrival_delayed.connect(func(state: SquadState) -> void:
        _report_more("Arrivals", "%s's %s: no room to arrive, so they wait a round" % [_seats.label(state.get_player()),
            state.data.display_name], "arrivals"))
    deployment.placement_rejected.connect(func(state: SquadState, _point: Vector2, result: DeploymentRules.Result) -> void:
        _refuse("Cannot place %s there: %s" % [state.data.display_name if state else "a squad", placement_reason(result)]))


## Why a placement was refused, for the player.
static func placement_reason(result: DeploymentRules.Result) -> String:
    match result:
        DeploymentRules.Result.OUTSIDE_ZONE:
            return "every model must be wholly inside your deployment zone"
        DeploymentRules.Result.OFF_BOARD:
            return "a model would be off the battlefield"
        DeploymentRules.Result.OVERLAPS_MODEL:
            return "a model would overlap another model"
        DeploymentRules.Result.IMPASSABLE:
            return "a model would overlap impassable terrain"
        DeploymentRules.Result.FAR_FROM_EDGE:
            return "every model must be within %d of an edge of the battlefield" % int(DeploymentRules.ARRIVAL_DEPTH)
        DeploymentRules.Result.IN_ENEMY_ZONE:
            return "no model may arrive in the enemy's deployment zone"
        DeploymentRules.Result.NEAR_ENEMY:
            return "every model must be more than %d from every enemy" % int(DeploymentRules.ARRIVAL_GAP)
        DeploymentRules.Result.NOT_DEPLOYING:
            return "deployment is over"
    return "not allowed"


## The score follows scoring checkpoints only. Each checkpoint is a result: the
## round's scoring and close combats, and then the roll for the next round.
func bind_objective_scoring(scoring: ObjectiveController, round_limit: int) -> void:
    phase_banner.show_initial_score(round_limit)
    scoring.round_scored.connect(func(score: VictoryRules.RoundScore) -> void:
        phase_banner.show_score(score)
        var lines := format_round_score(score).split("\n")
        lines.append_array(_round_combats)
        _round_combats.clear()
        _report("End of round %d" % score.round, lines, "round:%d" % score.round))
    scoring.game_finished.connect(func(result: VictoryRules.GameResult) -> void:
        var text := "Game over: %s" % format_result(result)
        var entry := results.find("round:%d" % result.rounds)
        if entry == null:
            _report("Game over", [text], "over")
            return
        entry.title = "Game over: %s" % format_result(result)
        results.refresh(entry))


## "Round 2 scoring: A Player 1 +1, B contested, C uncontrolled" and the totals.
static func format_round_score(score: VictoryRules.RoundScore) -> String:
    var parts := PackedStringArray()
    for entry in score.entries:
        var status: ObjectiveRules.Status = entry.status
        var outcome := "uncontrolled"
        if status.control == ObjectiveRules.ControlState.CONTESTED:
            outcome = "contested"
        elif status.control == ObjectiveRules.ControlState.CONTROLLED:
            outcome = "Player %d +%d" % [status.player, VictoryRules.POINTS_PER_OBJECTIVE]
        parts.append("%s %s" % [entry.objective.display_name, outcome])
    return "Round %d scoring: %s\nVP: Player 1 %d, Player 2 %d" % [score.round,
        ", ".join(parts) if not parts.is_empty() else "no objectives",
        score.totals[TurnManager.PLAYER_ONE], score.totals[TurnManager.PLAYER_TWO]]


## "Player 1 wins 4-2" or "Draw 3-3" (Player 1's score first).
static func format_result(result: VictoryRules.GameResult) -> String:
    var p1: int = result.scores.get(TurnManager.PLAYER_ONE, 0)
    var p2: int = result.scores.get(TurnManager.PLAYER_TWO, 0)
    if result.is_draw():
        return "Draw %d-%d" % [p1, p2]
    return "Player %d wins %d-%d" % [result.winner, p1, p2]


func bind_selection(selection: SelectionManager) -> void:
    _selection = selection
    selection.selection_changed.connect(func(_state: SquadState) -> void:
        move_box.clear_notice()
        _refresh_squad_box())


func bind_activation(activation: ActivationController, selection: SelectionManager) -> void:
    _activation_ref = activation
    activation_panel.bind(activation, selection)


## Terrain for the info panel's cover line.
func bind_terrain(terrain: TerrainMap) -> void:
    squad_info_panel.terrain = terrain


func bind_movement(movement: MovementController) -> void:
    _movement = movement
    movement.move_ordered.connect(_on_move_ordered)
    movement.move_rejected.connect(_on_move_rejected)
    movement.move_ordered.connect(func(_state, _from, _to) -> void: activation_panel.refresh())
    movement.turned.connect(func(_state, _degrees) -> void: activation_panel.refresh())
    movement.turned.connect(_on_turned)
    movement.turn_rejected.connect(func(state: SquadState, degrees: float, result: MovementRules.Result) -> void:
        _refuse("Not enough movement to turn that far: %.1f > %.1f left" % [
            VehicleRules.turn_cost(state, degrees), state.get_remaining_movement()] \
            if result == MovementRules.Result.OUT_OF_RANGE \
            else "Something is in the way of %s's hull: it cannot turn that way" % state.data.display_name \
            if result == MovementRules.Result.TURN_BLOCKED else "%s cannot turn now" % state.data.display_name))
    movement.repaired.connect(func(state: SquadState, system: VehicleSystems.System) -> void:
        _report_more("%s: movement" % state.data.display_name,
            "%s repairs its %s: it stands still this round and cannot charge, but may shoot" % [
            state.data.display_name, VehicleSystems.name_of(state, system).to_lower()], _move_key(state)))


func bind_transports(transports: TransportController) -> void:
    activation_panel.bind_transports(transports)
    transports.got_out.connect(func(_squad: SquadState, _transport: SquadState) -> void: action_prompt.refresh())
    transports.got_in.connect(func(squad: SquadState, transport: SquadState) -> void:
        _report_more("%s: movement" % squad.data.display_name, "%s gets into the %s" % [squad.data.display_name,
            transport.data.display_name], _move_key(squad)))
    transports.got_out.connect(func(squad: SquadState, transport: SquadState) -> void:
        _report_more("%s: movement" % squad.data.display_name, "%s gets out of the %s%s" % [squad.data.display_name,
            transport.data.display_name, ", which has moved: it can shoot, but not move further or charge" \
            if squad.exit == SquadState.Exit.LATE else " and can act normally"], _move_key(squad)))
    transports.refused.connect(func(squad: SquadState, result: TransportRules.Result) -> void:
        _refuse(VehicleText.transport_refusal(squad, result)))


## One squad's moves and turns in a round are one result.
func _move_key(state: SquadState) -> String:
    return "move:%d:%s" % [_round(), state.squad_id]


## A turn right after another replaces its line: they count up quickly.
func _on_turned(state: SquadState, degrees: float) -> void:
    var line := ("%s turns %d°, free (%.1f left)" if VehicleRules.is_agile(state) else "%s turns %d° (%.1f left)") % [
        state.data.display_name, roundi(absf(degrees)), state.get_remaining_movement()]
    if _movement and _movement.last_turn and not _movement.last_turn.is_complete:
        line += ", stopped by what is beside it"
    var entry := results.latest()
    if entry and entry.key == _move_key(state) and entry.lines[-1].begins_with("%s turns " % state.data.display_name):
        entry.lines[-1] = line
        move_box.clear_notice()
        results.refresh(entry)
    else:
        _report_more("%s: movement" % state.data.display_name, line, _move_key(state))


## `squad` grew a lost model back, or had no room to (Regrowth).
func report_regrowth(squad: SquadState, had_room: bool) -> void:
    _report_more("Regrowth", "%s's %s %s" % [_seats.label(squad.get_player()), squad.data.display_name,
        "grow a model back: %d of %d" % [squad.get_model_count(), squad.get_starting_model_count()] if had_room
            else "have no room to grow a model back"], "regrowth")


## Abilities the player chooses to use, and what comes of them.
func bind_abilities(abilities: AbilityController, activation: ActivationController, selection: SelectionManager,
        battle: BattleState) -> void:
    ability_panel.bind(abilities, activation, selection, battle)
    abilities.ability_used.connect(func(use: AbilityController.Use) -> void:
        _report("%s: %s" % [use.squad.data.display_name, AbilityText.NAMES[use.ability]], [AbilityText.used(use)]))


## The Probe piece a campaign's player has brought.
func bind_probe(probe: ProbeController) -> void:
    ability_panel.bind_probe(probe)
    probe.piece_used.connect(func(use: ProbeController.Use) -> void:
        activation_panel.refresh()
        _report("%s: Probe piece" % use.squad.data.display_name, AbilityText.piece_used(use)))


## Tactics cards: playing them, and what everyone sees of it. Call it after the
## objective scoring is bound, whose last report the cards never played are added to.
func bind_tactics(tactics: TacticsController, activation: ActivationController, selection: SelectionManager,
        battle: BattleState) -> void:
    tactics_panel.bind(tactics, _turn_manager, activation, selection, _deployment, battle, _casualties)
    tactics_screen.bind(tactics, tactics_panel)
    tactics.tactic_played.connect(func(play: TacticsController.Play) -> void:
        tactic_banner.show_play(play)
        _report(TacticText.title(play), [TacticText.effect(play)])
        activation_panel.refresh())
    _turn_manager.game_ended.connect(func(_turn: int) -> void:
        tactics_screen.close()
        if tactics.seats.tactics:
            _report_more("Game over", TacticText.kept(tactics), results.latest().key if results.latest() else "over"))


func bind_shooting(shooting: ShootingController) -> void:
    activation_panel.bind_shooting(shooting)
    _shooting_ref = shooting
    shooting.shot_rejected.connect(_on_shot_rejected)
    shooting.squad_auto_passed.connect(_on_squad_auto_passed)
    shooting.shot_rolled.connect(_show_attack)
    shooting.target_marked.connect(func(firing: SquadState, target: SquadState) -> void:
        _report("%s marks %s" % [firing.data.display_name, target.data.display_name],
            ["Attacks on it add 1 to hit for the rest of the round."]))
    shooting.weapon_selected.connect(func(_firing, _weapon) -> void: move_box.clear_notice())


## Feedback for a click on an enemy squad in the Shooting phase.
func bind_shooting_input(input: ShootingInteraction) -> void:
    _shooting_input = input
    activation_panel.bind_shooting_input(input)
    input.pending_changed.connect(_on_pending_shot_changed)
    input.activation_refused.connect(_on_shot_activation_refused)
    input.weapon_choice_required.connect(func(firing: SquadState) -> void:
        _refuse("Choose %s weapon first (Weapon button), then right-click the target" % possessive(firing.data.display_name)))


func _on_pending_shot_changed(firing: SquadState, target: SquadState) -> void:
    if target == null:
        _preview("Shot cancelled")
        return
    if _shooting_input.is_asking_shots():
        _preview("Double shots at %s? %s then cannot charge this round.\nRight-click it again for double shots, elsewhere to cancel"
            % [target.data.display_name, firing.data.display_name])
        return
    _preview(("%s: no model can hit %s from here (out of range or unable to fire).\nRight-click it again to shoot anyway "
        + "(spends the activation); right-click elsewhere to cancel") % [firing.data.display_name, target.data.display_name])


func _on_shot_activation_refused(firing: SquadState, result: ActivationController.Result) -> void:
    _refuse(activation_refusal_text(firing, result, "shoot"))


## Why `squad` cannot `verb` ("shoot", "charge") now, from its activation
## refusal: the same wording for every battlefield-first order.
static func activation_refusal_text(squad: SquadState, result: ActivationController.Result, verb: String) -> String:
    match result:
        ActivationController.Result.WRONG_PLAYER:
            return "%s is not the active player's squad" % squad.data.display_name
        ActivationController.Result.ALREADY_ACTIVATED:
            return "%s has already acted this phase" % squad.data.display_name
        ActivationController.Result.ENGAGED:
            return "%s is engaged: it fights in Assault" % squad.data.display_name
        ActivationController.Result.ACTIVATION_IN_PROGRESS:
            return "Another squad is activated: end its activation first"
        ActivationController.Result.NOT_ELIGIBLE:
            if verb == "charge" and ChargeRules.is_held_by_heavy_fire(squad):
                return heavy_fire_text(squad)
            if verb == "charge" and ChargeRules.is_held_by_double_fire(squad):
                return double_fire_text(squad)
            if verb == "charge" and ChargeRules.is_held_by_transport(squad):
                return transport_text(squad)
            if verb == "charge" and squad.marched > 0:
                return march_text(squad)
            if verb == "charge" and squad.has_run:
                return run_text(squad)
            if squad.transport:
                return "%s is inside the %s and cannot act now" % [squad.data.display_name, squad.transport.data.display_name]
            return "%s can no longer act this phase" % squad.data.display_name
    return "%s cannot %s now" % [squad.data.display_name, verb]


## "Line Squad's", "Hunters'".
static func possessive(name_text: String) -> String:
    return name_text + ("'" if name_text.ends_with("s") else "'s")


static func heavy_fire_text(squad: SquadState) -> String:
    return "%s fired a Heavy weapon this round: it cannot charge" % squad.data.display_name


static func double_fire_text(squad: SquadState) -> String:
    return "%s fired double shots this round: it cannot charge" % squad.data.display_name


static func march_text(squad: SquadState) -> String:
    return "%s made a forced march this round: it cannot charge" % squad.data.display_name


static func run_text(squad: SquadState) -> String:
    return "%s moved after shooting this round: it cannot charge" % squad.data.display_name


## Why `squad` cannot charge because of a transport.
static func transport_text(squad: SquadState) -> String:
    if squad.transport:
        return "%s is inside the %s" % [squad.data.display_name, squad.transport.data.display_name]
    return "%s got out of a %s transport this round: it cannot charge" % [squad.data.display_name,
        "destroyed" if squad.exit == SquadState.Exit.WRECKED else "moving"]


## Feedback for a click on an enemy squad in the Charge phase.
func bind_charge_input(input: ChargeInteraction) -> void:
    input.preview_changed.connect(_on_charge_preview_changed)
    input.activation_refused.connect(func(charger: SquadState, result: ActivationController.Result) -> void:
        _refuse(activation_refusal_text(charger, result, "charge")))


func _on_charge_preview_changed(charger: SquadState, target: SquadState, plan: ChargePlan) -> void:
    if plan == null:
        _preview("Charge cancelled")
        return
    var text := format_charge_preview(charger, target, plan, AbilityRules.aura_over(charger, _battle.get_squads()) if _battle else null)
    if _charge and _charge.would_return_fire(target):
        text += "\nReturn fire: %s shoot at you first" % target.data.display_name
    _preview(text)


## The preview's text: what it shows and that it is not a result.
static func format_charge_preview(charger: SquadState, target: SquadState, plan: ChargePlan,
        aura: SquadState = null) -> String:
    var lines := PackedStringArray()
    var total := plan.positions.size()
    var all_out := charger.readied == Tactics.Card.ALL_OUT_CHARGE
    var bonus := charger.data.charge_bonus + ChargeRules.assault_bonus(charger, target) + (Tactics.ALL_OUT_BONUS if all_out else 0)
    if charger.is_vehicle() and not VehicleRules.is_agile(charger):
        lines.append("Preview: charge on %s, reach at most %.1f, %.1f of it spent turning; the D6 decides" % [
            target.data.display_name, plan.distance, plan.mover_plan.turn_cost])
        if plan.mover_plan.turn_blocked and not plan.succeeds():
            lines.append("Its hull cannot turn all the way: something is in the way")
    else:
        lines.append("Preview: charge on %s, reach at most %.1f (M %.1f + 6%s); the D6 decides" % [target.data.display_name,
            plan.distance, MovementRules.allowance_for(charger.data),
            " + %d" % bonus if bonus > 0 else ""])
    if ChargeRules.assault_bonus(charger, target) > 0:
        lines.append("Assault: +1, as it shot this squad")
    if all_out:
        lines.append("All-Out Charge: +%d" % Tactics.ALL_OUT_BONUS)
    if plan.succeeds():
        lines.append("At most %d of %d models would reach base contact" % [plan.models_in_contact(), total])
    else:
        lines.append("No model would reach base contact, even with a 6")
    if charger.data.has_speed_burst:
        lines.append("Speed Burst: rolls once more if the first roll is too low")
    elif aura:
        lines.append("Aura of %s: rolls once more if the first roll is too low" % aura.data.display_name)
    if not plan.zones_struck.is_empty():
        lines.append("Striking %s" % VehicleText.zones_struck(target, plan.zones_struck))
    lines.append("Right-click it again to charge; right-click elsewhere to cancel")
    return "\n".join(lines)


## Goes under the last result, if that came in this phase, so that a shot's dice
## are not put aside for it.
func _on_squad_auto_passed(state: SquadState) -> void:
    var line := "%s passes: no target it can shoot" % state.data.display_name
    var entry := results.latest()
    if entry and entry.when == _when():
        entry.lines.append(line)
        results.refresh(entry)
    else:
        _report("Nothing to shoot", [line], "pass:%d" % _round())


func bind_morale(morale: MoraleController) -> void:
    morale.morale_tested.connect(_on_morale_tested)
    morale.morale_phase_resolved.connect(_on_morale_phase_resolved)
    morale.regrouped.connect(_on_regrouped)
    activation_panel.bind_morale(morale)


## The Morale phase's ordinary tests, all together. A Morale phase with no tests
## reports nothing, like any other phase that passes at once.
func _on_morale_phase_resolved(tests: Array[MoraleResult]) -> void:
    if not tests.is_empty():
        _report("Morale", format_morale_phase(tests).split("\n").slice(1))


## One line per ordinary Morale test: squad, player, dice, total, Leadership
## (with the below-half modifier), outcome and resulting status.
static func format_morale_phase(results: Array[MoraleResult]) -> String:
    if results.is_empty():
        return ""
    var lines := PackedStringArray(["Morale phase:"])
    for result in results:
        var ld := FactionText.leadership(result)
        lines.append("%s (Player %d): %d+%d=%d vs %s - %s, %s%s" % [result.squad.data.display_name,
            result.squad.get_player(), result.dice[0], result.dice[1], result.total, ld,
            "Passed" if result.passed else "Failed", SquadState.MoraleStatus.keys()[result.status_after].capitalize(),
            " (commander lost)" if result.commander_lost else ""])
    return "\n".join(lines)


## A rally test or a fall-back. The other tests are reported with what they
## belong to: the Morale phase, a charge or an engagement.
func _on_morale_tested(result: MoraleResult) -> void:
    var lines := format_morale_result(result).split("\n")
    if result.kind == MoraleResult.Kind.RALLY:
        _report("%s: rally test" % result.squad.data.display_name, lines)
    elif result.kind == MoraleResult.Kind.FALL_BACK:
        for line in lines:
            _report_more("Consolidation", line, "consolidation:%d" % _round())


func _on_regrouped(state: SquadState) -> void:
    _report("%s: regrouped" % state.data.display_name,
        ["%s regroups: Shaken removed, half movement, no shooting or charging this turn" % state.data.display_name])


## Results from shooting and assault both arrive through the shared allocator.
func bind_casualties(allocator: CasualtyAllocator) -> void:
    _casualties = allocator
    allocator.allocation_required.connect(func(result: CombatResult, _left: int) -> void:
        move_box.clear_notice()
        results.bring_up(_show_attack(result))
        activation_panel.refresh()
        _refresh_squad_box())
    for finished in [allocator.resolved, allocator.strike_allocated]:
        finished.connect(func(result: CombatResult) -> void:
            _show_attack(result)
            _refresh_squad_box())
    allocator.queue_resolved.connect(func(_results) -> void: _refresh_squad_box())
    allocation_panel.bind(allocator)


func bind_charge(charge: ChargeController) -> void:
    _charge = charge
    charge.charge_resolved.connect(_on_charge_resolved)
    charge.return_fired.connect(_show_attack)
    charge.charge_rejected.connect(_on_charge_rejected)


func _on_charge_resolved(result: ChargeResult) -> void:
    var lines := format_charge_result(result).split("\n")
    _report("%s charged %s" % [result.charger.data.display_name, result.target.data.display_name], lines.slice(1))


static func format_charge_result(result: ChargeResult) -> String:
    var lines := PackedStringArray()
    lines.append("%s charges %s" % [result.charger.data.display_name, result.target.data.display_name])
    if result.short_roll > 0:
        lines.append("Rolled %d: up to %s, too short" % [result.short_roll, String.num(result.short_distance, 1)])
        if result.is_storming:
            lines.append("Storm the Objective rolls %d, +%d: up to %s" % [result.roll, Tactics.STORM_BONUS, String.num(result.distance, 1)])
        else:
            lines.append("%s rolls %d: up to %s" % ["Aura of %s" % result.aura.data.display_name if result.aura else "Speed Burst", result.roll, String.num(result.distance, 1)])
    else:
        lines.append("Rolled %d: up to %s" % [result.roll, String.num(result.distance, 1)])
    if result.assault_bonus > 0:
        lines.append("Assault: +%d counted, as it shot this squad" % result.assault_bonus)
    if result.is_all_out:
        lines.append("All-Out Charge: +%d counted" % Tactics.ALL_OUT_BONUS)
    if result.snared > 0:
        lines.append("Snares: -%d counted" % result.snared)
    if result.turn_cost > 0.0:
        lines.append("%.1f of that spent turning" % result.turn_cost)
    if result.turn_blocked and not result.succeeded:
        lines.append("Its hull could not turn all the way: something is in the way")
    if result.succeeded:
        lines.append("Contact: %d model%s engaged" % [result.models_in_contact, "" if result.models_in_contact == 1 else "s"])
    else:
        lines.append("Failed: no contact, moved as far as the roll allowed")
    if result.target_test:
        lines.append(format_morale_result(result.target_test))
    return "\n".join(lines)


func _on_charge_rejected(charger: SquadState, target: SquadState, result: ChargeRules.Result) -> void:
    var text := ""
    match result:
        ChargeRules.Result.NO_SQUAD:
            text = "Activate a squad to charge"
        ChargeRules.Result.NO_TARGET:
            text = "Choose an enemy squad to charge"
        ChargeRules.Result.WRONG_PHASE:
            text = "Charges only in the Charge phase"
        ChargeRules.Result.NOT_ACTIVATED:
            text = "Activate the squad before charging"
        ChargeRules.Result.OWN_SQUAD:
            text = "Cannot charge your own squad"
        ChargeRules.Result.MORALE_RESTRICTED:
            text = "Morale: this squad cannot charge"
        ChargeRules.Result.ALREADY_ENGAGED:
            text = "Already engaged this round"
        ChargeRules.Result.TARGET_UNAVAILABLE:
            text = "That squad cannot be charged"
        ChargeRules.Result.OUT_OF_RANGE:
            text = "%s is beyond the maximum charge distance" % target.data.display_name
            if charger.is_vehicle() and not VehicleRules.is_agile(charger):
                text += " (turning towards it counts)"
        ChargeRules.Result.IMMOBILE:
            text = "%s cannot charge: its %s beyond repair" % [charger.data.display_name, VehicleText.drive_is(charger)]
        ChargeRules.Result.REPAIRED:
            text = "%s stood still to repair this round: it cannot charge" % charger.data.display_name
        ChargeRules.Result.LEFT_COMBAT:
            text = "%s %s out of combat this round: it cannot charge" % [charger.data.display_name, VehicleText.moved(charger)]
        ChargeRules.Result.FIRED_HEAVY:
            text = heavy_fire_text(charger)
        ChargeRules.Result.FIRED_DOUBLE:
            text = double_fire_text(charger)
        ChargeRules.Result.LEFT_TRANSPORT:
            text = transport_text(charger)
        ChargeRules.Result.MARCHED:
            text = march_text(charger)
        ChargeRules.Result.HAS_RUN:
            text = run_text(charger)
        ChargeRules.Result.SLOW_TO_START:
            text = "%s is slow to start: it cannot charge before round %d" % [charger.data.display_name, charger.data.first_charge_round]
    _refuse(text)


func bind_engagements(controller: EngagementController) -> void:
    target_panel.bind(controller)
    controller.target_declaration_required.connect(func(_squad, _options) -> void: move_box.clear_notice())
    controller.strikes_rolled.connect(_on_strikes_rolled)
    controller.blood_spilled.connect(_show_attack)
    controller.engagement_resolved.connect(_on_engagement_resolved)


## A right-click in the Assault phase that names no valid target for
## `declarer` (null: no declaration is pending). The declaration stays pending.
func show_assault_target_refused(declarer: SquadState, target: SquadState, options: Array) -> void:
    _refuse(assault_target_refusal_text(declarer, target, options))


static func assault_target_refusal_text(declarer: SquadState, target: SquadState, options: Array) -> String:
    if declarer == null:
        return "No Assault target to declare now"
    # Both forces use the same squad names, so say whose squads they are.
    var names := " or ".join(options.map(func(s): return s.data.display_name))
    if not options.is_empty():
        names = "Player %d's %s" % [options[0].get_player(), names]
    if target != null and target.get_player() == declarer.get_player():
        return "%s cannot target a friendly squad: choose %s" % [declarer.data.display_name, names]
    return "%s is not in %s's engagement: choose %s" % [target.data.display_name if target else "That squad",
        declarer.data.display_name, names]


## Every strike is a result of its own, with its dice; the engagement's follows.
func _on_strikes_rolled(_engagement: EngagementTracker.Engagement, strikes: Array[CombatResult]) -> void:
    for strike in strikes:
        _show_attack(strike)


func _on_engagement_resolved(outcome: EngagementOutcome) -> void:
    for strike in outcome.results + outcome.spills:
        _show_attack(strike)  # system damage and destruction are rolled last
    var sides := "%s against %s" % [_side_names(outcome, TurnManager.PLAYER_ONE), _side_names(outcome, TurnManager.PLAYER_TWO)]
    var title := "Close combat drawn" if outcome.is_draw() else "Player %d wins the close combat" % outcome.winner
    var lines := PackedStringArray([sides])
    lines.append_array(format_engagement_outcome(outcome).split("\n").slice(1))
    var parts := PackedStringArray([format_strikes(outcome.results)])
    for strike in outcome.results:
        parts.append(format_detail(strike))
    _report(title, lines, "", outcome.results, "\n\n".join(parts))
    _round_combats.append("Close combat, %s: %s %d-%d" % [sides,
        "draw" if outcome.is_draw() else "Player %d wins" % outcome.winner,
        outcome.scores[TurnManager.PLAYER_ONE], outcome.scores[TurnManager.PLAYER_TWO]])


## "Player 1's Line Squad, Assault Squad": those of `player` in the engagement.
static func _side_names(outcome: EngagementOutcome, player: int) -> String:
    var names := outcome.squads.filter(func(s: SquadState) -> bool: return s.get_player() == player)
    return "Player %d's %s" % [player, ", ".join(names.map(func(s: SquadState) -> String: return s.data.display_name))]


func bind_consolidation(controller: ConsolidationController) -> void:
    controller.consolidated.connect(_on_consolidated)


## The squads' consolidation moves; says nothing when none moved.
func _on_consolidated(moves: Array) -> void:
    if moves.is_empty():
        return
    for line in format_consolidation(moves).split("\n").slice(1):
        _report_more("Consolidation", line, "consolidation:%d" % _round())


static func format_consolidation(entries: Array) -> String:
    var lines := PackedStringArray(["Consolidation:"])
    for entry in entries:
        lines.append("%s -> %s: %d moved, %d held" % [entry.squad.data.display_name, entry.target.data.display_name,
            entry.moved, entry.held])
    return "\n".join(lines)


## The side-wide result of an engagement and the losers' tests.
static func format_engagement_outcome(outcome: EngagementOutcome) -> String:
    var lines := PackedStringArray(["Engagement result:"])
    for player in [TurnManager.PLAYER_ONE, TurnManager.PLAYER_TWO]:
        var enemy := TurnManager.other_player(player)
        var bonus: int = outcome.outnumbering[player]
        lines.append("Player %d: %d enemy lost%s = %d (%d left)" % [player, outcome.models_lost[enemy],
            " +%d outnumbering" % bonus if bonus > 0 else "", outcome.scores[player], outcome.survivors[player]])
    match outcome.reason:
        EngagementOutcome.Reason.BOTH_DESTROYED:
            lines.append("Both sides destroyed: draw")
        EngagementOutcome.Reason.SIDE_DESTROYED:
            lines.append("Player %d wins: the other side is destroyed" % outcome.winner)
        _:
            lines.append("Draw: nobody tests" if outcome.is_draw() else "Player %d wins" % outcome.winner)
    for test in outcome.loss_tests:
        lines.append(format_morale_result(test).replace("\n", "; "))
    for result in outcome.results:
        var effects := PackedStringArray()
        effects.append_array(AbilityText.prevented(result))
        if result.has_extra_damage() and not result.allocations.is_empty():
            effects.append(damage_line(result))
        if FactionText.lost_on_foot(result.target_squad):
            effects.append(FactionText.commander_lost(result.target_squad))
        if result.target_adapted and not result.target_squad.is_destroyed():
            effects.append(FactionText.adaptation(result.target_squad))
        if result.system_damage:
            effects.append(VehicleText.system_damage(result.system_damage))
        var vehicle_lines := PackedStringArray()
        if not effects.is_empty():
            vehicle_lines.append(". ".join(effects))
        if result.destruction:
            vehicle_lines.append_array(VehicleText.destruction_lines(result.destruction))
        if not vehicle_lines.is_empty():
            vehicle_lines[0] = "%s's strike on Player %d's %s. %s" % [result.attacker_squad.data.display_name,
                result.target_squad.get_player(), result.target_squad.data.display_name, vehicle_lines[0]]
            lines.append_array(vehicle_lines)
    return "\n".join(lines)


## One line per strike of an engagement, all rolled before any casualty.
static func format_strikes(results: Array) -> String:
    var lines := PackedStringArray(["Strikes (all rolled before casualties):"])
    for result in results:
        lines.append("%s -> %s: %d fight, %d attacks, %d hit, %d unsaved" % [result.attacker_squad.data.display_name,
            result.target_squad.data.display_name, result.get_eligible_count(), result.get_total_attacks(),
            result.get_hits(), result.get_unsaved_wounds()])
        if result.get_rending_wounds() > 0:
            lines[-1] += ", %d Rending" % result.get_rending_wounds()
        if result.warded_by:
            lines[-1] += ", 1 warded off"
        if result.has_extra_damage() and result.get_wounds_to_place() > 0:
            lines[-1] += " (Damage %s)" % damages_text(result)
    if results.is_empty():
        lines.append("No squad could strike")
    return "\n".join(lines)


## "2" when every unsaved hit the defender places has the same Damage, or each in
## order: "1, 3, 2". There must be one.
static func damages_text(result: CombatResult) -> String:
    var damages := result.get_damages()
    if damages.all(func(d: int) -> bool: return d == damages[0]):
        return str(damages[0])
    return ", ".join(damages.map(func(d: int) -> String: return str(d)))


## "Damage 2: 3 hits took 5 wounds": the unsaved hits placed so far and the
## wounds they took, which are fewer than their Damage if some was lost.
static func damage_line(result: CombatResult) -> String:
    var hits := result.allocations.size()
    var lost := result.get_wounds_lost()
    return "Damage %s: %d hit%s took %d wound%s" % [damages_text(result), hits, "" if hits == 1 else "s", lost,
        "" if lost == 1 else "s"]


## Shows why the battle could not start.
func show_setup_error(message: String) -> void:
    _refuse(message)


func _on_move_ordered(state: SquadState, _from: Vector2, _to: Vector2) -> void:
    var text := "%s moving (%.1f left)" % [state.data.display_name, state.get_remaining_movement()]
    var plan := _movement.last_plan if _movement else null
    if plan and not plan.fell_short.is_empty():
        text += "; %d model%s could not reach formation" % [plan.fell_short.size(),
            "" if plan.fell_short.size() == 1 else "s"]
    if plan and plan.cohesion_limited:
        text += "; held back to keep cohesion"
    if state.broke_away_this_turn:
        text += "\nIt left the combat (Breakaway): it can still shoot and charge this round"
    if not CohesionRules.is_coherent(state):
        text += "; %s" % CohesionRules.describe(state).to_lower()
    _report_more("%s: movement" % state.data.display_name, text, _move_key(state))


func _on_move_rejected(state: SquadState, destination: Vector2, result: MovementRules.Result) -> void:
    _refuse(move_rejection_text(state, destination, result, _movement.rejected_in_reverse))


## Why a move of `state` to `destination` is refused (`result`), as shown for
## a click order and for the drag preview alike.
func move_rejection_text(state: SquadState, destination: Vector2, result: MovementRules.Result, reverse := false) -> String:
    match result:
        MovementRules.Result.NO_SQUAD:
            return "Select a squad to move"
        MovementRules.Result.WRONG_PHASE:
            return "Move orders only in the Movement phase"
        MovementRules.Result.NOT_ACTIVATED:
            return "Activate %s before moving it" % state.data.display_name
        MovementRules.Result.MOVEMENT_COMPLETE:
            return "%s has finished moving" % state.data.display_name
        MovementRules.Result.OFF_BOARD:
            return "Destination is off the battlefield"
        MovementRules.Result.OUT_OF_RANGE:
            var cost := _movement.order_cost(state, destination, reverse) if _movement \
                else MovementRules.distance(state.board_position, destination)
            return "Out of range: %.1f > %.1f left" % [cost, state.get_remaining_movement()]
        MovementRules.Result.IMPASSABLE:
            return "Path blocked by impassable terrain" if not barred_from_ruins(state) \
                else "Path blocked by impassable terrain or ruins, which %s cannot enter" % state.data.display_name
        MovementRules.Result.BLOCKED_BY_MODEL:
            return "Path blocked by an enemy model"
        MovementRules.Result.BLOCKED_BY_FRIENDLY_VEHICLE:
            return "Path blocked by one of your own vehicles"
        MovementRules.Result.ENDS_ON_FRIEND:
            return "Cannot end on a friendly model"
        MovementRules.Result.TURN_BLOCKED:
            return turn_blocked_text(state, destination, reverse)
        MovementRules.Result.IMMOBILE:
            return "%s cannot move: its %s beyond repair (it can still turn: Q/E)" % [state.data.display_name,
                VehicleText.drive_is(state)]
        MovementRules.Result.INSIDE_TRANSPORT:
            return "%s is inside a transport: it must get out first" % state.data.display_name
        MovementRules.Result.CANNOT_REVERSE:
            return "%s cannot reverse" % state.data.display_name
        MovementRules.Result.TOO_CLOSE_TO_ENEMY:
            return "Must end more than %s from the enemy" % String.num(MovementRules.ENEMY_GAP).trim_suffix(".0")
    return ""


## Why vehicle `state` cannot turn before driving to `destination`.
func turn_blocked_text(state: SquadState, destination: Vector2, reverse: bool) -> String:
    var turn := MovementRules.turn_before(state, destination, _movement.get_squads(), _movement.terrain,
        _movement.board_size, reverse) if _movement else null
    return "%s cannot turn that way: %s is in the way" % [state.data.display_name,
        "another model" if turn and turn.blocker.is_finite() else "terrain or the edge of the battlefield"]


## Feedback while dragging a squad in the Movement phase.
func bind_move_drag(drag: MovementDragInteraction) -> void:
    drag.preview_changed.connect(_on_move_preview_changed)
    drag.activation_refused.connect(func(state: SquadState, result: ActivationController.Result) -> void:
        _refuse(activation_refusal_text(state, result, "move")))
    drag.rally_required.connect(func(state: SquadState) -> void:
        _refuse("%s is Broken: activate it first to take its rally test, then drag" % state.data.display_name))


func _on_move_preview_changed(state: SquadState, preview: MovementController.MovePreview,
        refusal: MovementDragInteraction.Refusal) -> void:
    if preview == null:
        move_box.clear_notice()  # the order (or its refusal) reports itself
        return
    var text := ""
    if refusal == MovementDragInteraction.Refusal.NONE:
        text = "Release to move %s: %.1f of %.1f left" % [state.data.display_name, preview.cost,
            state.get_remaining_movement()]
        if state.is_vehicle():
            text += "\nIt keeps its facing; turning is free (Q/E)" if VehicleRules.is_agile(state) \
                else ("\nTurning %.1f, reversing %.1f (double cost)" if preview.reverse else "\nTurning %.1f, moving %.1f") \
                    % [preview.turn_cost, preview.cost - preview.turn_cost]
            if ChargeRules.in_enemy_contact(state, _movement.get_squads()):
                text += "\nIt leaves the combat (Breakaway): it can still shoot and charge" \
                    if state.data.vehicle.has_breakaway \
                    else "\nIt leaves the combat: no shooting or charging this round"
        if not _activation_is_active(state):
            text += " (activates it)"
        _preview(text)
        return
    match refusal:
        MovementDragInteraction.Refusal.INVALID_DESTINATION:
            text = move_rejection_text(state, preview.destination, preview.result, preview.reverse)
        MovementDragInteraction.Refusal.RALLY_FIRST:
            text = "%s is Broken: activate it first to take its rally test, then drag" \
                % state.data.display_name
        MovementDragInteraction.Refusal.CANNOT_MOVE:
            text = move_rejection_text(state, preview.destination, MovementRules.Result.MOVEMENT_COMPLETE \
                if state.movement_complete else MovementRules.Result.NOT_ACTIVATED)
        _:
            text = "%s cannot move now" % state.data.display_name
    _refuse(text)


func _activation_is_active(state: SquadState) -> bool:
    return _activation_ref != null and _activation_ref.is_active_squad(state)


## The result of `attack`, added when it is first seen and brought up to date as
## its wounds are allocated.
func _show_attack(attack: CombatResult) -> ResultsBox.Entry:
    var key := "attack:%d" % attack.get_instance_id()
    var entry := results.find(key)
    if entry == null:
        entry = _report(attack_title(attack), outcome_lines(attack), key, [attack], format_detail(attack))
        return entry
    entry.lines = outcome_lines(attack)
    entry.detail = format_detail(attack)
    results.refresh(entry)
    return entry


func _on_shot_rejected(firing: SquadState, target: SquadState, result: ShootingRules.OrderResult) -> void:
    var text := ""
    match result:
        ShootingRules.OrderResult.NO_SQUAD:
            text = "Activate a squad to shoot"
        ShootingRules.OrderResult.NO_TARGET:
            text = "Choose a target squad"
        ShootingRules.OrderResult.WRONG_PHASE:
            text = "Shooting only in the Shooting phase"
        ShootingRules.OrderResult.NOT_ACTIVATED:
            text = "Activate the squad before shooting"
        ShootingRules.OrderResult.OWN_SQUAD:
            text = "Cannot shoot your own squad"
        ShootingRules.OrderResult.ALLOCATION_PENDING:
            text = "Allocate the pending wounds first"
        ShootingRules.OrderResult.MORALE_RESTRICTED:
            text = "Morale: this squad cannot shoot this turn"
        ShootingRules.OrderResult.NO_VISIBLE_TARGET:
            text = "No model can see that squad"
        ShootingRules.OrderResult.ENGAGED_TARGET:
            text = "%s is engaged in combat: it cannot be shot at" % target.data.display_name
        ShootingRules.OrderResult.NO_ENGAGEMENT_CONTEXT:
            text = "%s is not on the battlefield" % target.data.display_name
        ShootingRules.OrderResult.LEFT_COMBAT:
            text = "%s %s out of combat this round: it cannot shoot" % [firing.data.display_name, VehicleText.moved(firing)]
        ShootingRules.OrderResult.WRECKED_TRANSPORT:
            text = "%s got out of a destroyed transport this round: it cannot shoot" % firing.data.display_name
        ShootingRules.OrderResult.MARCHED:
            text = "%s made a forced march: it can shoot only Assault weapons this round, and has none" % firing.data.display_name
        ShootingRules.OrderResult.HAS_RUN:
            text = "%s has shot and may only move now" % firing.data.display_name
        ShootingRules.OrderResult.INSIDE_TRANSPORT:
            text = "%s cannot shoot from inside the transport now" % firing.data.display_name
        ShootingRules.OrderResult.BLIND_ARC:
            text = "%s is behind %s, which cannot shoot backwards" % [target.data.display_name,
                firing.data.display_name]
            var gun := _shooting_ref.get_selected_weapon(firing) if _shooting_ref and firing.is_vehicle() else null
            if gun and gun.front_arc_degrees > 0.0:
                text = "%s is outside the arc of the %s, which fires only to the front" % [target.data.display_name,
                    gun.weapon_name.to_lower()]
        ShootingRules.OrderResult.SHIELDED:
            text = AbilityText.shielded(target, AbilityRules.shield_of(target, firing, _battle.get_squads()) if _battle else null)
        ShootingRules.OrderResult.ALREADY_MARKED:
            text = "%s is marked already" % target.data.display_name
        ShootingRules.OrderResult.OUT_OF_MARK_RANGE:
            text = "%s is too far away to mark" % target.data.display_name
    _refuse(text)


## "Raider Squad shot Line Squad", "Raider Squad struck Line Squad".
static func attack_title(attack: CombatResult) -> String:
    if attack.is_caustic_blood:
        return "Caustic Blood of %s burns %s" % [attack.attacker_squad.data.display_name, attack.target_squad.data.display_name]
    var verb := "shot"
    if attack.attack_type == CombatResult.AttackType.MELEE:
        verb = "struck"
    elif attack.get_total_attacks() == 0:
        verb = "targeted"
    if attack.is_return_fire:
        return "%s shot at the charging %s" % [attack.attacker_squad.data.display_name, attack.target_squad.data.display_name]
    return "%s %s %s" % [attack.attacker_squad.data.display_name, verb, attack.target_squad.data.display_name]


## What came of `attack`, beside its dice: the models it cost, and anything
## else that happened to the target. The full report is format_detail.
static func outcome_lines(attack: CombatResult) -> PackedStringArray:
    var lines := PackedStringArray()
    var melee := attack.attack_type == CombatResult.AttackType.MELEE
    var left := attack.get_wounds_to_place() - attack.allocations.size()
    if attack.get_total_attacks() == 0 and not attack.is_caustic_blood:
        lines.append("No model could %s: %s" % ["fight" if melee else "fire", ineligibility_summary(attack)])
    elif left > 0 and not attack.target_destroyed and attack.wasted_wounds == 0:
        lines.append("%d wound%s to allocate." % [left, "" if left == 1 else "s"])
    else:
        var removed := attack.get_casualties().size()
        lines.append("%s. %s." % ["No models removed" if removed == 0 else "%d model%s removed" % [removed,
            "" if removed == 1 else "s"], target_status_text(attack)])
    if not attack.is_caustic_blood:
        lines.append_array(WeaponText.bonus_lines(attack))
    lines.append_array(AbilityText.prevented(attack))
    if attack.has_extra_damage() and not attack.allocations.is_empty():
        lines.append(damage_line(attack))
    if attack.get_eligible_count() > 0 and attack.get_ineligible_count() > 0:
        lines.append("%d of %d models %s (%s)" % [attack.get_eligible_count(), attack.get_model_total(),
            "fought" if melee else "fired", ineligibility_summary(attack)])
    if FactionText.lost_on_foot(attack.target_squad):
        lines.append(FactionText.commander_lost(attack.target_squad))
    if attack.target_adapted and not attack.target_squad.is_destroyed():
        lines.append(FactionText.adaptation(attack.target_squad))
    if attack.system_damage:
        lines.append(VehicleText.system_damage(attack.system_damage))
    if attack.destruction:
        lines.append_array(VehicleText.destruction_lines(attack.destruction))
    return lines


## The full report of `attack`: its numbers, then every model's part in it.
static func format_detail(attack: CombatResult) -> String:
    var text := format_combat_result(attack)
    if attack.attack_type == CombatResult.AttackType.MELEE:
        return text  # it lists every model
    return "\n".join([text] + Array(model_lines(attack)))


## A line for each model of the attack: what it rolled, or why it could not.
static func model_lines(result: CombatResult) -> PackedStringArray:
    var lines := PackedStringArray()
    for model in result.model_results:
        if not model.is_eligible():
            lines.append("%s: %s" % [model.model_name, eligibility_text(model.eligibility)])
            continue
        var who := model.model_name + (" (Pistol)" if model.is_pistol_attack else "")
        if model.hits == 0:
            lines.append("%s: %d/%d hit" % [who, model.hits, model.rolls.size()])
        else:
            lines.append("%s: %d/%d hit, %d wnd (%d+), %d saved (%s)" % [who, model.hits,
                model.rolls.size(), model.wounds, model.wound_target, model.saves, save_text(model.save_target)])
            if model.rending_wounds > 0:
                lines[-1] += ", %d Rending (%s)" % [model.rending_wounds, save_text(model.rending_save_target)]
    return lines


static func format_combat_result(result: CombatResult) -> String:
    if result.is_caustic_blood:
        return format_caustic_blood(result)
    var melee := result.attack_type == CombatResult.AttackType.MELEE
    # A shot that rolled nothing, or hit nothing, is summarised in a few lines
    # (see format_shot_without_hits). A shot that hit gives its totals, and an
    # assault every model as well (format_detail adds a shot's).
    if not melee and result.get_hits() == 0:
        return format_shot_without_hits(result)
    var lines := PackedStringArray()
    lines.append("%s %s %s" % [result.attacker_squad.data.display_name, "assaulted" if melee else "shot",
        result.target_squad.data.display_name])
    lines.append(target_line(result))
    if melee:
        lines.append("Fought: %d  Unable: %d" % [result.get_eligible_count(), result.get_ineligible_count()])
    else:
        lines.append(fired_line(result))
    lines.append("Attacks %d: %d hit, %d miss" % [result.get_total_attacks(), result.get_hits(), result.get_misses()])
    lines.append_array(WeaponText.bonus_lines(result))
    lines.append("Wounds %d%s: %d saved, %d unsaved" % [result.get_wounds(), rending_note(result), result.get_saves(),
        result.get_unsaved_wounds()])
    lines.append_array(AbilityText.prevented(result))
    if result.get_eligible_count() == 0:
        lines.append("No model could %s" % ("fight" if melee else "fire"))
    if melee:
        lines.append_array(model_lines(result))
    if result.has_extra_damage() and not result.allocations.is_empty():
        lines.append(damage_line(result))
    var casualties := result.get_casualties()
    lines.append("Casualties: %s" % (", ".join(casualties) if not casualties.is_empty() else "none"))
    if FactionText.lost_on_foot(result.target_squad):
        lines.append(FactionText.commander_lost(result.target_squad))
    if result.target_adapted and not result.target_squad.is_destroyed():
        lines.append(FactionText.adaptation(result.target_squad))
    if result.system_damage:
        lines.append(VehicleText.system_damage(result.system_damage))
    if result.destruction:
        lines.append_array(VehicleText.destruction_lines(result.destruction))
    lines.append(target_status_text(result))
    return "\n".join(lines)


## The dice of Caustic Blood, and what they did.
static func format_caustic_blood(result: CombatResult) -> String:
    var blood := result.model_results[0]
    var lines := PackedStringArray([attack_title(result)])
    lines.append("Dice: %d, one for each model lost; %d wound%s on %d+" % [blood.wound_rolls.size(), blood.wounds,
        "" if blood.wounds == 1 else "s", blood.wound_target])
    lines.append("%d saved (%s), %d unsaved" % [blood.saves, save_text(blood.save_target), blood.get_unsaved()])
    lines.append_array(outcome_lines(result))
    return "\n".join(lines)


## " (2 Rending)" if any of the wounds were, else "".
static func rending_note(result: CombatResult) -> String:
    var rending := result.get_rending_wounds()
    return " (%d Rending)" % rending if rending > 0 else ""


## A shot that hit nothing, read from its resolved model results: either no
## model fired, and why (e.g. "No shots fired — 3 out of range, 1 no line of
## sight"), or the shots it rolled all missed ("No hits — 5 shots missed"),
## with the models that could not fire summarised by reason. No wounds,
## saves or casualties can follow, so none are listed.
static func format_shot_without_hits(result: CombatResult) -> String:
    var lines := PackedStringArray()
    var attacker := result.attacker_squad.data.display_name
    var target := result.target_squad.data.display_name
    var shots := result.get_total_attacks()
    if shots == 0:
        lines.append("%s targeted %s" % [attacker, target])
        var reasons := ineligibility_summary(result)
        lines.append("No shots fired — %s" % (reasons if not reasons.is_empty() else "no model could fire"))
    else:
        lines.append("%s shot %s" % [attacker, target])
        lines.append("No hits — %d %s missed" % [shots, "shot" if shots == 1 else "shots"])
        lines.append(target_line(result))
        lines.append(fired_line(result))
        lines.append_array(WeaponText.bonus_lines(result))
    lines.append(target_status_text(result))
    return "\n".join(lines)


## How many models fired, and why any could not: "Fired: 3  Unable: 1 (out of
## range)", or "Fired: 3" when every model fired.
static func fired_line(result: CombatResult) -> String:
    var fired := "Fired: %d" % result.get_eligible_count()
    var unable := result.get_ineligible_count()
    if unable > 0:
        var reasons := _ineligibility_counts(result)
        fired += "  Unable: %d (%s)" % [unable, eligibility_text(reasons[0][0]) if reasons.size() == 1 \
            else ineligibility_summary(result)]
    return fired


## Models that could not attack, counted by reason, most common first:
## "3 out of range, 1 no line of sight".
static func ineligibility_summary(result: CombatResult) -> String:
    var parts := PackedStringArray()
    for entry in _ineligibility_counts(result):
        parts.append("%d %s" % [entry[1], eligibility_text(entry[0])])
    return ", ".join(parts)


## [eligibility, count] for each reason models could not attack, most common
## first (ties in the order CombatResult.Eligibility lists them).
static func _ineligibility_counts(result: CombatResult) -> Array:
    var counts := {}
    for model in result.model_results:
        if not model.is_eligible():
            counts[model.eligibility] = counts.get(model.eligibility, 0) + 1
    var entries := []
    for reason in CombatResult.Eligibility.values():
        if counts.has(reason):
            entries.append([reason, counts[reason]])
    entries.sort_custom(func(a: Array, b: Array) -> bool: return a[1] > b[1] or (a[1] == b[1] and a[0] < b[0]))
    return entries


## True if `state` is a vehicle that may not enter ruins.
static func barred_from_ruins(state: SquadState) -> bool:
    return state != null and state.is_vehicle() and not state.data.vehicle.is_ruin_walker


## The target's cover (against shooting) and armour, and what the attackers need
## to hit it.
static func target_line(result: CombatResult) -> String:
    var cover := "" if result.attack_type == CombatResult.AttackType.MELEE \
        else "%s cover, " % TerrainPiece.cover_name(result.target_cover)
    var marked := " (marked)" if result.target_marked else ""
    if result.target_smoked:
        marked += ", Smoke counted"
    if result.attacker_jammed:
        marked += ", guns jammed by a Probe piece"
    if result.attacker_braced:
        marked += ", Brace counted"
    if result.had_crossfire:
        marked += ", Crossfire counted"
    if result.was_furious:
        marked += ", Ancestors' Fury: 1 attack more each"
    if result.used_sharp_eyes:
        marked += ", Sharp eyes: %d rolled again" % result.get_rerolled()
    elif result.rerolls_misses:
        marked += ", %d miss%s rolled again" % [result.get_rerolled(), "" if result.get_rerolled() == 1 else "es"]
    elif result.attacker_linked or result.had_grudge:
        marked += ", %d roll%s of 1 rerolled" % [result.get_rerolled(), "" if result.get_rerolled() == 1 else "s"]
    if result.target_rear_armor_save >= 0:
        return "Target: %sarmour %s front, %s rear; hits on %d+%s" % [
            cover, VehicleText.save_name(result.target_armor_save),
            VehicleText.save_name(result.target_rear_armor_save), result.hit_target, marked]
    return "Target: %sarmour %s; hits on %d+%s" % [cover,
        "%d+" % result.target_armor_save if result.target_armor_save > 0 else "none", result.hit_target, marked]


## The target's state after the attack: destroyed, awaiting allocation, or its models left.
static func target_status_text(result: CombatResult) -> String:
    var target := result.target_squad.data.display_name
    if result.target_destroyed:
        return "%s destroyed" % target
    if result.get_wounds_to_place() > result.allocations.size():
        return "%s: allocating wounds" % target
    # Another strike of the same engagement may have destroyed it since.
    if result.target_squad.is_destroyed() and result.models_remaining == 0:
        return "%s destroyed" % target
    if result.target_squad.is_vehicle():
        var hull := result.target_squad.get_leader()
        return "%s: %d wounds left" % [target, hull.wounds_remaining] if hull else "%s destroyed" % target
    # Its own count is set once its wounds are placed; until then, what stands now.
    var left := result.models_remaining if result.models_remaining > 0 else result.target_squad.get_model_count()
    return "%s: %d models left" % [target, left]


static func format_morale_result(result: MoraleResult) -> String:
    var lines := PackedStringArray()
    if result.kind == MoraleResult.Kind.FALL_BACK:
        lines.append("%s is Broken: falls back" % result.squad.data.display_name)
    else:
        var kind: String = ["morale test", "rally test", "assault-loss test", "charged while Broken: test"][result.kind]
        var ld := FactionText.leadership(result)
        lines.append("%s %s: %d+%d=%d vs %s" % [result.squad.data.display_name, kind, result.dice[0],
            result.dice[1], result.total, ld])
    match result.kind:
        MoraleResult.Kind.ORDINARY:
            lines.append("Passed" if result.passed else "Failed: Shaken")
        MoraleResult.Kind.RALLY:
            lines.append("Rallied: half movement, no shooting or charging this turn" if result.passed \
                else "Failed: still Broken, no shooting or charging this turn")
        MoraleResult.Kind.ASSAULT_LOSS:
            lines.append("Passed: holds" if result.passed else "Failed, but stands its ground" if result.stood_ground \
                else "Failed: Broken, falls back at Consolidation")
        MoraleResult.Kind.CHARGED:
            lines.append("Passed: rallies and fights normally" if result.passed else "Failed: destroyed")
    if result.fell_back:
        var edge := MoraleRules.edge_name(result.fallback_edge)
        if result.removed:
            lines.append("Fell back off the %s edge: removed" % edge)
        else:
            lines.append("Fell back %.1f towards the %s edge" % [result.fallback_from.distance_to(result.fallback_to), edge])
    return "\n".join(lines)


static func save_text(target: int) -> String:
    if target <= 0:
        return "no save"
    if not DamageRules.can_be_saved(target):
        return "%d+, unsavable" % target
    return "%d+" % target


static func eligibility_text(eligibility: int) -> String:
    match eligibility:
        CombatResult.Eligibility.NO_RANGED_WEAPON:
            return "no ranged weapon"
        CombatResult.Eligibility.OUT_OF_RANGE:
            return "out of range"
        CombatResult.Eligibility.NO_LINE_OF_SIGHT:
            return "no line of sight"
        CombatResult.Eligibility.NO_MELEE_WEAPON:
            return "no melee weapon"
        CombatResult.Eligibility.NOT_ENGAGED:
            return "not engaged"
        CombatResult.Eligibility.BLIND_ARC:
            return "target outside its arc"
    return "can fire"
