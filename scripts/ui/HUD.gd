extends CanvasLayer
class_name HUD
## Displays game state. Reads from the turn manager, selection, activation,
## movement, shooting, charge, engagement, consolidation and morale controllers,
## the casualty allocator, the objective scoring and deployment through signals
## only. After the game ends, its Rematch button asks Main for a fresh match of
## the same scenario (new_match_requested) and its Choose scenario button for
## the scenario-selection screen (choose_scenario_requested).

signal new_match_requested
signal choose_scenario_requested
## Leave match was pressed and confirmed.
signal leave_match_requested

@onready var phase_banner: PhaseBanner = $PhaseBanner
@onready var squad_info_panel: SquadInfoPanel = $SquadInfoPanel
@onready var order_feedback: Label = $OrderFeedback

## The lowest the order feedback's text may reach: the bottom of the 1280x720
## screen, less a margin.
const FEEDBACK_BOTTOM := 718.0
const FEEDBACK_FONT_SIZES: Array[int] = [13, 12, 11, 10]

@onready var activation_panel: ActivationPanel = $ActivationPanel
@onready var allocation_panel: AllocationPanel = $AllocationPanel

var _turn_manager: TurnManager
var _movement: MovementController
var _activation_ref: ActivationController
## Assault-phase target declarations; created when engagements are bound.
var target_panel: TargetPanel
## The one-line instruction under the battlefield (built in bind_action_prompt).
var action_prompt: ActionPrompt
## Deployment, shown instead of the ActivationPanel while it runs; created when
## deployment is bound.
var deployment_panel: DeploymentPanel
## Rematch: starts a fresh match of the same scenario; shown once the game is over.
var new_match_button: Button
## Returns to the scenario-selection screen; shown once the game is over.
var choose_scenario_button: Button
## Leaves the match for the scenario-selection screen, after a confirmation;
## shown until the game is over.
var leave_match_button: Button
var leave_match_dialog: ConfirmationDialog
## Cycles the computer's speed; shown in a match with a computer in it.
var speed_button: Button
var _seats := SeatSettings.new()
## The order feedback as the last scoring checkpoint left it, and what it showed
## before that checkpoint's summary was added.
var _scoring_feedback := ""
var _feedback_before_scoring := ""
## Where the order feedback starts when the squad info panel above it is short.
var _feedback_top := 0.0
## Its left edge, and that of a report too long for its column.
var _report_left := 0.0
const WIDE_REPORT_LEFT := -420.0
## The dice of the last ranged attack, between the squad info panel and the
## order feedback in the right-hand column (shown from the first shot on).
var dice_sidebar: DiceSidebar
## The order feedback text last seen (see _process); whether a fit is under
## way (what it changes re-enters); whether the column's layout is to be chosen
## again; whether the dice sidebar has moved to the left-hand column so that the
## report fits, whether it is hidden because there is no room there either, and
## its height when last shown.
var _fitted_text := ""
var _fitting := false
var _layout_due := false
var _sidebar_aside := false
var _sidebar_hidden := false
## Whether the report is wider than its column, over the battlefield's edge.
var _report_wide := false
var _report_box := StyleBoxFlat.new()
var _sidebar_height := 0.0

func _ready() -> void:
    # The info panel wraps its lines to stay in its column beside the board, so
    # it grows downwards; the feedback below it starts under it.
    # The dice sidebar sits under it, and the feedback under whichever is lower.
    _feedback_top = order_feedback.offset_top
    _report_left = order_feedback.offset_left
    _report_box.bg_color = Color(0.08, 0.08, 0.1, 0.92)
    _report_box.expand_margin_left = 6.0
    dice_sidebar = DiceSidebar.new()
    dice_sidebar.anchor_left = 1.0
    dice_sidebar.anchor_right = 1.0
    dice_sidebar.offset_left = order_feedback.offset_left
    dice_sidebar.offset_right = order_feedback.offset_right
    dice_sidebar.grow_horizontal = Control.GROW_DIRECTION_BEGIN
    add_child(dice_sidebar)
    squad_info_panel.resized.connect(_place_order_feedback)
    dice_sidebar.resized.connect(_place_order_feedback)
    # A later attack with fewer dice shrinks the content without resizing the
    # sidebar (its offsets hold the old height), so follow its minimum size too.
    dice_sidebar.minimum_size_changed.connect(_place_order_feedback)
    dice_sidebar.visibility_changed.connect(_place_order_feedback)
    order_feedback.minimum_size_changed.connect(_place_order_feedback)
    # What stands in the left-hand column, where the sidebar may go.
    activation_panel.resized.connect(_place_order_feedback)
    allocation_panel.visibility_changed.connect(_place_order_feedback)
    _place_order_feedback()


## Something in the right-hand column changed: place and fit the report now,
## and choose the column's layout again on the next frame.
func _place_order_feedback() -> void:
    _layout_due = true
    _fit_order_feedback()


## Chooses the column's layout once a frame when something changed, from sizes
## the last frame settled (a panel shown or restyled is laid out a frame
## later). A report may keep the size of the last one, which emits nothing, so
## new text is looked for here too.
func _process(_delta: float) -> void:
    if order_feedback.text != _fitted_text:
        _fitted_text = order_feedback.text
        _layout_due = true
    if _layout_due:
        _layout_due = false
        _choose_column_layout()


## Places the report under the info panel and the dice sidebar and gives it
## the largest letters (13 down to 10) with which all of it ends on the screen.
func _fit_order_feedback() -> void:
    if _fitting:
        return
    _fitting = true
    var below_info := squad_info_panel.get_rect().end.y + 8.0
    var beside := dice_sidebar.visible and not _sidebar_aside
    if dice_sidebar.visible:
        var top := _left_column_top() if _sidebar_aside else below_info
        dice_sidebar.offset_top = top
        dice_sidebar.offset_bottom = top + dice_sidebar.get_combined_minimum_size().y
    order_feedback.offset_top = _report_top(below_info, dice_sidebar.get_combined_minimum_size().y if beside else -1.0)
    var font := _largest_fitting_font(FEEDBACK_BOTTOM - order_feedback.offset_top)
    order_feedback.add_theme_font_size_override("font_size", font if font > 0 else FEEDBACK_FONT_SIZES.back())
    _fitting = false


## Keeps the whole report on the screen, every line of it, changing as little
## as it can. In order, the first that fits:
##   1. the column as it is, the report in letters from 13 down to 10;
##   2. the squad info panel compacted (smaller letters, nothing left out; see
##      SquadInfoPanel.set_compact), placing the report higher;
##   3. that, and the report in the dice sidebar's place: the sidebar moves to
##      the left-hand column, under the activation panel, until a report fits
##      below it again. Only while the defender allocates wounds or an assault
##      target is declared, whose panels need that place, is it hidden.
##   4. that, and the report almost three times as wide, over the battlefield's right-hand
##      edge on a dark ground (an explosion that reaches many squads).
## It starts again
## from the first each time, so each report gets the least change it needs:
## the info panel's full height and the hidden sidebar's height are those they
## had, so nothing changes unless the choice does.
func _choose_column_layout() -> void:
    _set_report_wide(false)
    if dice_sidebar.visible:
        _sidebar_hidden = false
        _sidebar_height = dice_sidebar.get_combined_minimum_size().y
    var sidebar := dice_sidebar.visible or _sidebar_hidden
    var info := squad_info_panel
    var full_height := info.full_height if info.is_compact() else info.get_combined_minimum_size().y
    if _fits(full_height, sidebar):
        _use_layout(false, false)
    elif not info.is_compact():
        info.set_compact(true)
        # Its compact size is known on the next frame. Choose again then even if it
        # emits nothing: with no squad selected, the panel keeps its size.
        _layout_due = true
    elif _fits(info.get_combined_minimum_size().y, sidebar):
        _use_layout(true, false)
    else:
        _set_report_wide(not _fits(info.get_combined_minimum_size().y, false))
        _use_layout(true, sidebar)
    if _report_wide:
        _layout_due = false  # its own change of width is no reason to choose again


func _set_report_wide(wide: bool) -> void:
    if wide == _report_wide:
        return
    _report_wide = wide
    order_feedback.offset_left = WIDE_REPORT_LEFT if wide else _report_left
    if wide:
        order_feedback.add_theme_stylebox_override("normal", _report_box)
    else:
        order_feedback.remove_theme_stylebox_override("normal")


func _use_layout(compact: bool, sidebar_aside: bool) -> void:
    squad_info_panel.set_compact(compact)
    if sidebar_aside != _sidebar_aside:
        _sidebar_aside = sidebar_aside
        dice_sidebar.anchor_left = 0.0 if sidebar_aside else 1.0
        dice_sidebar.anchor_right = dice_sidebar.anchor_left
        var column: Control = activation_panel if sidebar_aside else order_feedback
        dice_sidebar.offset_left = column.offset_left
        dice_sidebar.offset_right = column.offset_right
        dice_sidebar.grow_horizontal = Control.GROW_DIRECTION_END if sidebar_aside else Control.GROW_DIRECTION_BEGIN
    var hide_it := sidebar_aside and (allocation_panel.visible or (target_panel != null and target_panel.visible))
    if hide_it != _sidebar_hidden:
        _sidebar_hidden = hide_it
        dice_sidebar.visible = not hide_it
    _fit_order_feedback()


## Where the dice sidebar goes in the left-hand column: under the activation
## panel, and under the buttons that stand there once the game is over.
func _left_column_top() -> float:
    var below := activation_panel.get_rect().end.y
    if choose_scenario_button and choose_scenario_button.visible:
        below = maxf(below, choose_scenario_button.get_rect().end.y)
    return below + 8.0


## Whether the report fits under an info panel `info_height` tall, and the dice
## sidebar if `sidebar`.
func _fits(info_height: float, sidebar: bool) -> bool:
    var below_info := squad_info_panel.get_rect().position.y + maxf(info_height,
        squad_info_panel.offset_bottom - squad_info_panel.offset_top) + 8.0
    return _largest_fitting_font(FEEDBACK_BOTTOM - _report_top(below_info, _sidebar_height if sidebar else -1.0)) > 0


## Where the report starts: below the info panel (ending at `below_info`) and
## the dice sidebar under it, `sidebar_height` tall (negative: not shown).
func _report_top(below_info: float, sidebar_height: float) -> float:
    var top := maxf(_feedback_top, below_info)
    if sidebar_height >= 0.0:
        top = maxf(top, below_info + sidebar_height + 8.0)
    return top


## The largest report letter size whose wrapped text fits in `room` pixels,
## or -1. Leaves the last size tried set.
func _largest_fitting_font(room: float) -> int:
    for font_size in FEEDBACK_FONT_SIZES:
        if feedback_text_height(font_size) <= room:
            return font_size
    return -1


## The height of the order feedback's wrapped text at `font_size`: its lines
## and the spacing between them. Leaves that size set.
func feedback_text_height(font_size: int) -> float:
    order_feedback.add_theme_font_size_override("font_size", font_size)
    return label_text_height(order_feedback)


## The height `label`'s text takes as wrapped now: lines x line height, plus the
## spacing between lines.
static func label_text_height(label: Label) -> float:
    var lines := label.get_line_count()
    return lines * label.get_line_height() + maxi(lines - 1, 0) * label.get_theme_constant("line_spacing")


func bind_turn_manager(turn_manager: TurnManager) -> void:
    _turn_manager = turn_manager
    turn_manager.phase_changed.connect(func(phase: TurnManager.Phase, turn: int) -> void:
        phase_banner.show_phase(phase, turn, turn_manager.priority_player))
    turn_manager.priority_rolled.connect(_on_priority_rolled)
    turn_manager.game_ended.connect(phase_banner.show_game_over)
    turn_manager.game_ended.connect(func(_turn: int) -> void: activation_panel.show_game_over())
    new_match_button = Button.new()
    new_match_button.name = "NewMatchButton"
    new_match_button.text = "Rematch"
    new_match_button.visible = false
    new_match_button.offset_left = 4.0
    new_match_button.offset_top = 300.0
    new_match_button.offset_right = 152.0
    new_match_button.offset_bottom = 332.0
    new_match_button.pressed.connect(func() -> void: new_match_requested.emit())
    add_child(new_match_button)
    turn_manager.game_ended.connect(func(_turn: int) -> void: new_match_button.visible = true)
    choose_scenario_button = Button.new()
    choose_scenario_button.name = "ChooseScenarioButton"
    choose_scenario_button.text = "Choose scenario"
    choose_scenario_button.visible = false
    choose_scenario_button.offset_left = 4.0
    choose_scenario_button.offset_top = 338.0
    choose_scenario_button.offset_right = 152.0
    choose_scenario_button.offset_bottom = 370.0
    choose_scenario_button.pressed.connect(func() -> void: choose_scenario_requested.emit())
    add_child(choose_scenario_button)
    turn_manager.game_ended.connect(func(_turn: int) -> void: choose_scenario_button.visible = true)


## The roll for who acts first goes under the finished round's scoring, if that
## is still the last thing reported; it then counts as part of that summary, so
## the next checkpoint replaces both. Anything else (deployment's last message)
## it replaces.
func _on_priority_rolled(turn: int, player: int, rolls: Array) -> void:
    var text := format_priority_roll(turn, player, rolls)
    if not _scoring_feedback.is_empty() and order_feedback.text == _scoring_feedback:
        text = _joined(_scoring_feedback, text)
    else:
        _feedback_before_scoring = ""
    _scoring_feedback = text
    order_feedback.modulate = Color.WHITE
    order_feedback.text = text


## "Round 2: Player 1 rolled 5, Player 2 rolled 3. Player 1 acts first.", with a
## sentence before the result for each tie.
static func format_priority_roll(turn: int, player: int, rolls: Array) -> String:
    var text := "Round %d: " % turn
    for tie in rolls.slice(0, -1):
        text += "Both rolled %d and rolled again. " % tie[0]
    return text + "Player 1 rolled %d, Player 2 rolled %d. Player %d acts first." % [rolls[-1][0], rolls[-1][1], player]


## Shows who plays each seat, and builds the Leave match and speed buttons in
## the top left corner. Call it after the panels it reaches are bound.
func bind_seats(seats: SeatSettings, computer: ComputerController) -> void:
    _seats = seats
    activation_panel.bind_seats(seats)
    allocation_panel.bind_seats(seats)
    target_panel.bind_seats(seats)
    deployment_panel.bind_seats(seats)
    computer.choosing_changed.connect(activation_panel.refresh)
    leave_match_button = _corner_button("LeaveMatchButton", 4.0, 108.0)
    leave_match_button.text = "Leave match"
    leave_match_dialog = ConfirmationDialog.new()
    leave_match_dialog.title = "Leave match"
    leave_match_dialog.dialog_text = "Leave this match? It cannot be resumed."
    leave_match_dialog.ok_button_text = "Leave"
    leave_match_dialog.cancel_button_text = "Stay"
    leave_match_dialog.confirmed.connect(func() -> void: leave_match_requested.emit())
    add_child(leave_match_dialog)
    leave_match_button.pressed.connect(leave_match_dialog.popup_centered)
    speed_button = _corner_button("SpeedButton", 114.0, 238.0)
    speed_button.tooltip_text = "How fast the computer plays; applies from its next order"
    speed_button.pressed.connect(seats.next_speed)
    seats.speed_changed.connect(_show_speed)
    _show_speed()
    _turn_manager.game_ended.connect(func(_turn: int) -> void: _hide_match_buttons())


func _show_speed() -> void:
    speed_button.visible = _seats.has_computer()
    speed_button.text = "Speed: %s" % SeatSettings.SPEED_NAMES[_seats.speed]


func _corner_button(button_name: String, left: float, right: float) -> Button:
    var button := Button.new()
    button.name = button_name
    button.focus_mode = Control.FOCUS_NONE  # keys go to the board, not the button
    button.offset_left = left
    button.offset_top = 6.0
    button.offset_right = right
    button.offset_bottom = 38.0
    add_child(button)
    return button


## The game is over: Choose scenario takes over from Leave match.
func _hide_match_buttons() -> void:
    leave_match_dialog.hide()
    leave_match_button.visible = false
    speed_button.visible = false


## Deployment: the DeploymentPanel replaces the ActivationPanel while it runs,
## the banner names the deploying player, and each placement or refusal is
## reported in the order feedback.
## Shows the at-a-glance action prompt, fed by `sources` (see ActionPrompt.bind).
func bind_action_prompt(sources: Dictionary) -> void:
    action_prompt = ActionPrompt.new()
    add_child(action_prompt)
    action_prompt.bind(sources)


func bind_deployment(deployment: DeploymentController) -> void:
    deployment_panel = DeploymentPanel.new()
    deployment_panel.name = "DeploymentPanel"
    add_child(deployment_panel)
    deployment_panel.bind(deployment)
    var update := func() -> void:
        activation_panel.visible = not deployment.is_deploying()
        if deployment.is_deploying():
            phase_banner.show_deployment(_seats.label(deployment.current_player))
    deployment.deployment_changed.connect(update)
    update.call()
    deployment.squad_deployed.connect(func(state: SquadState) -> void:
        order_feedback.modulate = Color.WHITE
        order_feedback.text = "%s placed %s" % [_seats.label(state.get_player()), state.data.display_name])
    deployment.placement_rejected.connect(func(state: SquadState, _point: Vector2, result: DeploymentRules.Result) -> void:
        order_feedback.modulate = Color(1.0, 0.45, 0.4)
        order_feedback.text = "Cannot place %s there: %s" % [state.data.display_name if state else "a squad",
            placement_reason(result)])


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
        DeploymentRules.Result.NOT_DEPLOYING:
            return "deployment is over"
    return "not allowed"


## The banner's score line follows scoring checkpoints only. Each checkpoint
## and the final result are also added under the order feedback's last message
## (like the consolidation summary), so the round's last result stays visible.
## A checkpoint replaces the previous checkpoint's summary if nothing else has
## been reported since, so summaries never pile up.
func bind_objective_scoring(scoring: ObjectiveController, round_limit: int) -> void:
    phase_banner.show_initial_score(round_limit)
    scoring.round_scored.connect(func(score: VictoryRules.RoundScore) -> void:
        phase_banner.show_score(score, round_limit)
        if order_feedback.text != _scoring_feedback:
            _feedback_before_scoring = order_feedback.text
        _scoring_feedback = _joined(_feedback_before_scoring, format_round_score(score))
        order_feedback.modulate = Color.WHITE
        order_feedback.text = _scoring_feedback)
    scoring.game_finished.connect(func(result: VictoryRules.GameResult) -> void:
        phase_banner.show_result(result)
        order_feedback.modulate = Color.WHITE
        order_feedback.text = _joined(order_feedback.text, "Game over: %s" % format_result(result)))


static func _joined(before: String, text: String) -> String:
    return text if before.is_empty() else "%s\n\n%s" % [before, text]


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
    selection.selection_changed.connect(squad_info_panel.show_squad)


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
    movement.turned.connect(func(state: SquadState, degrees: float) -> void:
        order_feedback.modulate = Color.WHITE
        order_feedback.text = ("%s turns %d°, free (%.1f left)" if VehicleRules.is_agile(state) else "%s turns %d° (%.1f left)") % [state.data.display_name, roundi(absf(degrees)),
            state.get_remaining_movement()])
    movement.turn_rejected.connect(func(state: SquadState, degrees: float, result: MovementRules.Result) -> void:
        order_feedback.modulate = Color(1.0, 0.45, 0.4)
        order_feedback.text = "Not enough movement to turn that far: %.1f > %.1f left" % [
            VehicleRules.turn_cost(state, degrees), state.get_remaining_movement()] \
            if result == MovementRules.Result.OUT_OF_RANGE else "%s cannot turn now" % state.data.display_name)
    movement.repaired.connect(func(state: SquadState, system: VehicleSystems.System) -> void:
        order_feedback.modulate = Color.WHITE
        order_feedback.text = "%s repairs its %s: it stands still this round and cannot charge, but may shoot" % [
            state.data.display_name, VehicleSystems.SYSTEM_NAMES[system].to_lower()])


func bind_shooting(shooting: ShootingController) -> void:
    activation_panel.bind_shooting(shooting)
    shooting.shot_rejected.connect(_on_shot_rejected)
    shooting.squad_auto_passed.connect(_on_squad_auto_passed)
    shooting.shot_rolled.connect(dice_sidebar.show_result)


## Feedback for a click on an enemy squad in the Shooting phase.
func bind_shooting_input(input: ShootingInteraction) -> void:
    input.pending_changed.connect(_on_pending_shot_changed)
    input.activation_refused.connect(_on_shot_activation_refused)
    input.weapon_choice_required.connect(func(firing: SquadState) -> void:
        order_feedback.modulate = Color(1.0, 0.65, 0.4)
        order_feedback.text = "Choose %s's weapon first (Weapon button), then right-click the target" \
            % firing.data.display_name)


func _on_pending_shot_changed(firing: SquadState, target: SquadState) -> void:
    order_feedback.modulate = Color(1.0, 0.85, 0.5)
    if target == null:
        order_feedback.text = "Shot cancelled"
        return
    order_feedback.text = "%s: no model can hit %s from here (out of range or unable to fire).\nRight-click it again to shoot anyway (spends the activation); right-click elsewhere to cancel" \
        % [firing.data.display_name, target.data.display_name]


func _on_shot_activation_refused(firing: SquadState, result: ActivationController.Result) -> void:
    order_feedback.modulate = Color(1.0, 0.45, 0.4)
    order_feedback.text = activation_refusal_text(firing, result, "shoot")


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
            return "%s can no longer act this phase" % squad.data.display_name
    return "%s cannot %s now" % [squad.data.display_name, verb]


static func heavy_fire_text(squad: SquadState) -> String:
    return "%s fired a Heavy weapon this round: it cannot charge" % squad.data.display_name


## Feedback for a click on an enemy squad in the Charge phase.
func bind_charge_input(input: ChargeInteraction) -> void:
    input.preview_changed.connect(_on_charge_preview_changed)
    input.activation_refused.connect(func(charger: SquadState, result: ActivationController.Result) -> void:
        order_feedback.modulate = Color(1.0, 0.45, 0.4)
        order_feedback.text = activation_refusal_text(charger, result, "charge"))


func _on_charge_preview_changed(charger: SquadState, target: SquadState, plan: ChargePlan) -> void:
    order_feedback.modulate = Color(1.0, 0.85, 0.5)
    if plan == null:
        order_feedback.text = "Charge cancelled"
        return
    order_feedback.text = format_charge_preview(charger, target, plan)


## The preview's text: what it shows and that it is not a result.
static func format_charge_preview(charger: SquadState, target: SquadState, plan: ChargePlan) -> String:
    var lines := PackedStringArray()
    lines.append("Charge preview: %s -> %s" % [charger.data.display_name, target.data.display_name])
    lines.append("Maximum reach (M %.1f + 6 = %.1f), not the result: the D6 decides" % [
        MovementRules.allowance_for(charger.data), plan.distance])
    var total := plan.positions.size()
    if charger.is_vehicle() and not VehicleRules.is_agile(charger):
        lines[1] = "Maximum reach %.1f, %.1f of it spent turning; not the result: the D6 decides" % [plan.distance,
            minf(ChargeRules.turn_cost_towards(charger, target), plan.distance)]
    if plan.succeeds():
        lines.append("At most %d of %d models would reach base contact" % [plan.models_in_contact(), total])
    else:
        lines.append("No model would reach base contact, even with a 6")
    if charger.data.has_speed_burst:
        lines.append("Speed Burst: rolls once more if the first roll is too low")
    if not plan.zones_struck.is_empty():
        lines.append("Striking %s" % VehicleText.zones_struck(target, plan.zones_struck))
    lines.append("Right-click the target again to charge (rolls the D6); right-click elsewhere to cancel")
    return "\n".join(lines)


func _on_squad_auto_passed(state: SquadState) -> void:
    order_feedback.modulate = Color.WHITE
    order_feedback.text = "%s passes: no target it can shoot" % state.data.display_name


func bind_morale(morale: MoraleController) -> void:
    morale.morale_tested.connect(_on_morale_tested)
    morale.morale_phase_resolved.connect(_on_morale_phase_resolved)
    morale.regrouped.connect(_on_regrouped)
    activation_panel.bind_morale(morale)


## The Morale phase's ordinary tests, all together (they replace the single
## result each test showed as it was taken). A Morale phase with no tests
## leaves the feedback as it was, like any other phase that passes at once.
func _on_morale_phase_resolved(results: Array[MoraleResult]) -> void:
    if results.is_empty():
        return
    order_feedback.modulate = Color.WHITE if results.all(func(r): return r.passed) else Color(1.0, 0.65, 0.4)
    order_feedback.text = format_morale_phase(results)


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


func _on_morale_tested(result: MoraleResult) -> void:
    order_feedback.modulate = Color.WHITE if result.passed else Color(1.0, 0.65, 0.4)
    order_feedback.text = format_morale_result(result)


func _on_regrouped(state: SquadState) -> void:
    order_feedback.modulate = Color.WHITE
    order_feedback.text = "%s regroups: Shaken removed, half movement, no shooting or charging this turn" \
        % state.data.display_name


## Results from shooting and assault both arrive through the shared allocator.
func bind_casualties(allocator: CasualtyAllocator) -> void:
    allocator.allocation_required.connect(_on_allocation_required)
    allocator.resolved.connect(_on_attack_resolved)
    allocation_panel.bind(allocator)


func bind_charge(charge: ChargeController) -> void:
    charge.charge_resolved.connect(_on_charge_resolved)
    charge.charge_rejected.connect(_on_charge_rejected)


func _on_charge_resolved(result: ChargeResult) -> void:
    order_feedback.modulate = Color.WHITE
    order_feedback.text = format_charge_result(result)


static func format_charge_result(result: ChargeResult) -> String:
    var lines := PackedStringArray()
    lines.append("%s charges %s" % [result.charger.data.display_name, result.target.data.display_name])
    if result.short_roll > 0:
        lines.append("Rolled %d: up to %s, too short" % [result.short_roll, String.num(result.short_distance, 1)])
        lines.append("Speed Burst rolls %d: up to %s" % [result.roll, String.num(result.distance, 1)])
    else:
        lines.append("Rolled %d: up to %s" % [result.roll, String.num(result.distance, 1)])
    if result.turn_cost > 0.0:
        lines.append("%.1f of that spent turning" % result.turn_cost)
    if result.succeeded:
        lines.append("Contact: %d model%s engaged" % [result.models_in_contact, "" if result.models_in_contact == 1 else "s"])
    else:
        lines.append("Failed: no contact, moved as far as the roll allowed")
    if result.target_test:
        lines.append(format_morale_result(result.target_test))
    return "\n".join(lines)


func _on_charge_rejected(charger: SquadState, target: SquadState, result: ChargeRules.Result) -> void:
    order_feedback.modulate = Color(1.0, 0.45, 0.4)
    match result:
        ChargeRules.Result.NO_SQUAD:
            order_feedback.text = "Activate a squad to charge"
        ChargeRules.Result.NO_TARGET:
            order_feedback.text = "Choose an enemy squad to charge"
        ChargeRules.Result.WRONG_PHASE:
            order_feedback.text = "Charges only in the Charge phase"
        ChargeRules.Result.NOT_ACTIVATED:
            order_feedback.text = "Activate the squad before charging"
        ChargeRules.Result.OWN_SQUAD:
            order_feedback.text = "Cannot charge your own squad"
        ChargeRules.Result.MORALE_RESTRICTED:
            order_feedback.text = "Morale: this squad cannot charge"
        ChargeRules.Result.ALREADY_ENGAGED:
            order_feedback.text = "Already engaged this round"
        ChargeRules.Result.TARGET_UNAVAILABLE:
            order_feedback.text = "That squad cannot be charged"
        ChargeRules.Result.OUT_OF_RANGE:
            order_feedback.text = "%s is beyond the maximum charge distance" % target.data.display_name
            if charger.is_vehicle() and not VehicleRules.is_agile(charger):
                order_feedback.text += " (turning towards it counts)"
        ChargeRules.Result.IMMOBILE:
            order_feedback.text = "%s cannot charge: its legs are beyond repair" % charger.data.display_name
        ChargeRules.Result.REPAIRED:
            order_feedback.text = "%s stood still to repair this round: it cannot charge" % charger.data.display_name
        ChargeRules.Result.LEFT_COMBAT:
            order_feedback.text = "%s walked out of combat this round: it cannot charge" % charger.data.display_name
        ChargeRules.Result.FIRED_HEAVY:
            order_feedback.text = heavy_fire_text(charger)


func bind_engagements(controller: EngagementController) -> void:
    target_panel = TargetPanel.new()
    target_panel.name = "TargetPanel"
    add_child(target_panel)
    target_panel.bind(controller)
    controller.engagement_started.connect(_on_engagement_started)
    controller.target_declaration_required.connect(_on_target_declaration_required)
    controller.strikes_rolled.connect(_on_strikes_rolled)
    controller.engagement_resolved.connect(_on_engagement_resolved)


func _on_engagement_started(_engagement: EngagementTracker.Engagement, squads: Array) -> void:
    order_feedback.modulate = Color.WHITE
    order_feedback.text = "Engagement: %s" % ", ".join(squads.map(func(s): return s.data.display_name))


func _on_target_declaration_required(squad: SquadState, _options: Array) -> void:
    order_feedback.modulate = Color.WHITE
    order_feedback.text = "Player %d: choose %s's target (right-click or the panel)" % [squad.get_player(), squad.data.display_name]


## A right-click in the Assault phase that names no valid target for
## `declarer` (null: no declaration is pending). The declaration stays pending.
func show_assault_target_refused(declarer: SquadState, target: SquadState, options: Array) -> void:
    order_feedback.modulate = Color(1.0, 0.45, 0.4)
    order_feedback.text = assault_target_refusal_text(declarer, target, options)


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


func _on_strikes_rolled(_engagement: EngagementTracker.Engagement, results: Array[CombatResult]) -> void:
    order_feedback.modulate = Color.WHITE
    order_feedback.text = format_strikes(results)


func _on_engagement_resolved(outcome: EngagementOutcome) -> void:
    order_feedback.modulate = Color.WHITE
    order_feedback.text = format_engagement_outcome(outcome)


func bind_consolidation(controller: ConsolidationController) -> void:
    controller.consolidated.connect(_on_consolidated)


## Adds the consolidation summary under the last engagement result; says
## nothing when no squad consolidated.
func _on_consolidated(entries: Array) -> void:
    if entries.is_empty():
        return
    order_feedback.modulate = Color.WHITE
    order_feedback.text = (order_feedback.text + "\n" if order_feedback.text != "" else "") + format_consolidation(entries)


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
        if result.has_extra_damage() and not result.allocations.is_empty():
            effects.append(damage_line(result))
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
        if result.has_extra_damage():
            lines[-1] += " (Damage %s)" % damages_text(result)
    if results.is_empty():
        lines.append("No squad could strike")
    return "\n".join(lines)


## "2" when every unsaved hit has the same Damage, or each in order: "1, 3, 2".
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
    order_feedback.modulate = Color(1.0, 0.45, 0.4)
    order_feedback.text = message


func _on_move_ordered(state: SquadState, _from: Vector2, _to: Vector2) -> void:
    order_feedback.modulate = Color.WHITE
    order_feedback.text = "%s moving (%.1f left)" % [state.data.display_name, state.get_remaining_movement()]
    var plan := _movement.last_plan if _movement else null
    if plan and not plan.fell_short.is_empty():
        order_feedback.text += "; %d model%s could not reach formation" % [plan.fell_short.size(),
            "" if plan.fell_short.size() == 1 else "s"]
    if plan and plan.cohesion_limited:
        order_feedback.text += "; held back to keep cohesion"
    if state.broke_away_this_turn:
        order_feedback.text += "\nIt left the combat (Breakaway): it can still shoot and charge this round"
    if not CohesionRules.is_coherent(state):
        order_feedback.text += "; %s" % CohesionRules.describe(state).to_lower()


func _on_move_rejected(state: SquadState, destination: Vector2, result: MovementRules.Result) -> void:
    order_feedback.modulate = Color(1.0, 0.45, 0.4)
    order_feedback.text = move_rejection_text(state, destination, result)


## Why a move of `state` to `destination` is refused (`result`), as shown for
## a click order and for the drag preview alike.
func move_rejection_text(state: SquadState, destination: Vector2, result: MovementRules.Result) -> String:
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
            var cost := _movement.order_cost(state, destination) if _movement \
                else MovementRules.distance(state.board_position, destination)
            return "Out of range: %.1f > %.1f left" % [cost, state.get_remaining_movement()]
        MovementRules.Result.IMPASSABLE:
            return "Path blocked by impassable terrain"
        MovementRules.Result.BLOCKED_BY_MODEL:
            return "Path blocked by an enemy model"
        MovementRules.Result.ENDS_ON_FRIEND:
            return "Cannot end on a friendly model"
        MovementRules.Result.IMMOBILE:
            return "%s cannot move: its legs are beyond repair (it can still turn: Q/E)" % state.data.display_name
        MovementRules.Result.TOO_CLOSE_TO_ENEMY:
            return "Must end more than %s from the enemy" % String.num(MovementRules.ENEMY_GAP).trim_suffix(".0")
    return ""


## Feedback while dragging a squad in the Movement phase.
func bind_move_drag(drag: MovementDragInteraction) -> void:
    drag.preview_changed.connect(_on_move_preview_changed)
    drag.activation_refused.connect(func(state: SquadState, result: ActivationController.Result) -> void:
        order_feedback.modulate = Color(1.0, 0.45, 0.4)
        order_feedback.text = activation_refusal_text(state, result, "move"))
    drag.rally_required.connect(func(state: SquadState) -> void:
        order_feedback.modulate = Color(1.0, 0.45, 0.4)
        order_feedback.text = "%s is Broken: activate it first to take its rally test, then drag" \
            % state.data.display_name)


func _on_move_preview_changed(state: SquadState, preview: MovementController.MovePreview,
        refusal: MovementDragInteraction.Refusal) -> void:
    if preview == null:
        return  # the order (or its refusal) reports itself; a cancel leaves the text
    if refusal == MovementDragInteraction.Refusal.NONE:
        order_feedback.modulate = Color(1.0, 0.85, 0.5)
        order_feedback.text = "Release to move %s: %.1f of %.1f left" % [state.data.display_name, preview.cost,
            state.get_remaining_movement()]
        if state.is_vehicle():
            order_feedback.text += "\nIt keeps its facing; turning is free (Q/E)" if VehicleRules.is_agile(state) \
                else "\nTurning %.1f, moving %.1f" % [preview.turn_cost, preview.cost - preview.turn_cost]
            if ChargeRules.in_enemy_contact(state, _movement.get_squads()):
                order_feedback.text += "\nIt leaves the combat (Breakaway): it can still shoot and charge" \
                    if state.data.vehicle.has_breakaway \
                    else "\nIt leaves the combat: no shooting or charging this round"
        if not _activation_is_active(state):
            order_feedback.text += " (activates it)"
        return
    order_feedback.modulate = Color(1.0, 0.45, 0.4)
    match refusal:
        MovementDragInteraction.Refusal.INVALID_DESTINATION:
            order_feedback.text = move_rejection_text(state, preview.destination, preview.result)
        MovementDragInteraction.Refusal.RALLY_FIRST:
            order_feedback.text = "%s is Broken: activate it first to take its rally test, then drag" \
                % state.data.display_name
        MovementDragInteraction.Refusal.CANNOT_MOVE:
            order_feedback.text = move_rejection_text(state, preview.destination, MovementRules.Result.MOVEMENT_COMPLETE \
                if state.movement_complete else MovementRules.Result.NOT_ACTIVATED)
        _:
            order_feedback.text = "%s cannot move now" % state.data.display_name


func _activation_is_active(state: SquadState) -> bool:
    return _activation_ref != null and _activation_ref.is_active_squad(state)


func _on_attack_resolved(result: CombatResult) -> void:
    order_feedback.modulate = Color.WHITE
    order_feedback.text = format_combat_result(result)


func _on_shot_rejected(firing: SquadState, target: SquadState, result: ShootingRules.OrderResult) -> void:
    order_feedback.modulate = Color(1.0, 0.45, 0.4)
    match result:
        ShootingRules.OrderResult.NO_SQUAD:
            order_feedback.text = "Activate a squad to shoot"
        ShootingRules.OrderResult.NO_TARGET:
            order_feedback.text = "Choose a target squad"
        ShootingRules.OrderResult.WRONG_PHASE:
            order_feedback.text = "Shooting only in the Shooting phase"
        ShootingRules.OrderResult.NOT_ACTIVATED:
            order_feedback.text = "Activate the squad before shooting"
        ShootingRules.OrderResult.OWN_SQUAD:
            order_feedback.text = "Cannot shoot your own squad"
        ShootingRules.OrderResult.ALLOCATION_PENDING:
            order_feedback.text = "Allocate the pending wounds first"
        ShootingRules.OrderResult.MORALE_RESTRICTED:
            order_feedback.text = "Morale: this squad cannot shoot this turn"
        ShootingRules.OrderResult.NO_VISIBLE_TARGET:
            order_feedback.text = "No model can see that squad"
        ShootingRules.OrderResult.ENGAGED_TARGET:
            order_feedback.text = "%s is engaged in combat: it cannot be shot at" % target.data.display_name
        ShootingRules.OrderResult.NO_ENGAGEMENT_CONTEXT:
            order_feedback.text = "%s is not on the battlefield" % target.data.display_name
        ShootingRules.OrderResult.LEFT_COMBAT:
            order_feedback.text = "%s walked out of combat this round: it cannot shoot" % firing.data.display_name
        ShootingRules.OrderResult.BLIND_ARC:
            order_feedback.text = "%s is behind %s, which cannot shoot backwards" % [target.data.display_name,
                firing.data.display_name]


func _on_allocation_required(result: CombatResult, _wounds_left: int) -> void:
    order_feedback.modulate = Color.WHITE
    order_feedback.text = format_combat_result(result)


static func format_combat_result(result: CombatResult) -> String:
    var melee := result.attack_type == CombatResult.AttackType.MELEE
    # A shot that rolled nothing, or hit nothing, is summarised in a few lines
    # (see format_shot_without_hits). A shot that hit gives its totals; its
    # dice and the numbers they needed are in the dice sidebar. An assault,
    # whose dice are not shown, lists every model.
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
    lines.append("Wounds %d%s: %d saved, %d unsaved" % [result.get_wounds(), rending_note(result), result.get_saves(),
        result.get_unsaved_wounds()])
    if result.get_eligible_count() == 0:
        lines.append("No model could %s" % ("fight" if melee else "fire"))
    if melee:
        for model in result.model_results:
            if not model.is_eligible():
                lines.append("%s: %s" % [model.model_name, eligibility_text(model.eligibility)])
            elif model.hits == 0:
                lines.append("%s: %d/%d hit" % [model.model_name, model.hits, model.rolls.size()])
            else:
                lines.append("%s: %d/%d hit, %d wnd (%d+), %d saved (%s)" % [model.model_name, model.hits,
                    model.rolls.size(), model.wounds, model.wound_target, model.saves, save_text(model.save_target)])
                if model.rending_wounds > 0:
                    lines[-1] += ", %d Rending (%s)" % [model.rending_wounds, save_text(model.rending_save_target)]
    if result.has_extra_damage() and not result.allocations.is_empty():
        lines.append(damage_line(result))
    var casualties := result.get_casualties()
    lines.append("Casualties: %s" % (", ".join(casualties) if not casualties.is_empty() else "none"))
    if result.target_adapted and not result.target_squad.is_destroyed():
        lines.append(FactionText.adaptation(result.target_squad))
    if result.system_damage:
        lines.append(VehicleText.system_damage(result.system_damage))
    if result.destruction:
        lines.append_array(VehicleText.destruction_lines(result.destruction))
    lines.append(target_status_text(result))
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


## The target's cover and armour, and what the attackers need to hit it.
static func target_line(result: CombatResult) -> String:
    if result.target_rear_armor_save >= 0:
        return "Target: %s cover, armour %s front, %s rear; hits on %d+" % [
            TerrainPiece.cover_name(result.target_cover), VehicleText.save_name(result.target_armor_save),
            VehicleText.save_name(result.target_rear_armor_save), result.hit_target]
    return "Target: %s cover, armour %s; hits on %d+" % [TerrainPiece.cover_name(result.target_cover),
        "%d+" % result.target_armor_save if result.target_armor_save > 0 else "none", result.hit_target]


## The target's state after the attack: destroyed, awaiting allocation, or its models left.
static func target_status_text(result: CombatResult) -> String:
    var target := result.target_squad.data.display_name
    if result.target_destroyed:
        return "%s destroyed" % target
    if result.get_unsaved_wounds() > result.allocations.size():
        return "%s: allocating wounds" % target
    if result.target_squad.is_vehicle():
        return "%s: %d wounds left" % [target, result.target_squad.get_leader().wounds_remaining]
    return "%s: %d models left" % [target, result.models_remaining]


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
            lines.append("Passed: holds" if result.passed else "Failed: Broken, falls back at Consolidation")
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
            return "target behind it"
    return "can fire"
