extends Node
class_name Main
## Application coordinator: builds a match from its ScenarioData (battlefield,
## terrain, objectives, round limit, squads already placed and the forces to
## deploy), validates it, wires the turn manager, activation, squad, objective
## and deployment views, selection, movement, shooting, charges, engagements,
## consolidation, morale and HUD together, runs deployment if the scenario has
## forces to place, and then starts the game. start_new_match() replaces it
## with a fresh match of the same scenario (Rematch), and
## return_to_scenario_selection() with the scenario-selection screen; both pass
## on who plays each seat. A ComputerController gives the computer's orders, and
## while a choice is the computer's, mouse and keyboard orders are ignored.

## The scenario-selection screen (the application's entry point).
const SCENARIO_SELECT_SCENE := "res://scenes/core/ScenarioSelect.tscn"
const CAMPAIGN_SCREEN := "res://scripts/ui/CampaignScreen.gd"
## The squad each player with the Standard force also deploys if
## SeatSettings.armored_walkers is on.
const ARMORED_WALKER := preload("res://data/forces/armored_walker.tres")

## The scenario this match is built from. Never changed by play.
@export var scenario: ScenarioData

## Who plays each seat; two people unless the selection screen says otherwise.
var seats := SeatSettings.new()
## The campaign this match belongs to, or null. Its result goes there, and the
## match gives way to the campaign screen instead of a rematch.
var campaign: Campaign
## Gives the orders of the seats the computer plays.
var computer := ComputerController.new()

## The scenario's round limit (see ScenarioData.round_limit).
var round_limit := 0
## The board's position at the design viewport size (from the scene, which also
## scales the board: 20 board pixels a unit are drawn as 25).
var _board_origin := Vector2.ZERO

var battle := BattleState.new()
var terrain: TerrainMap
## Why the terrain setup was rejected; empty if it is valid.
var terrain_errors := PackedStringArray()
## Why the starting squad layout was rejected; empty if it is legal.
var layout_errors := PackedStringArray()
## Why the objective setup was rejected; empty if it is valid.
var objective_errors := PackedStringArray()
## The scenario's objectives once validated (none if the setup was rejected).
var objectives: Array[ObjectiveSetup] = []
## Why the round limit was rejected; empty if it is valid.
var round_limit_errors := PackedStringArray()
## Why the scenario's deployment was rejected; empty if it is valid.
var deployment_errors := PackedStringArray()
## The deployment stage before round 1 (nothing to do if the scenario has no
## forces to place).
var deployment := DeploymentController.new()
## Round-end objective scoring and the game result.
var objective_scoring := ObjectiveController.new()
## Which objectives score in which round.
var relays := RelaySchedule.new()
## Required procedure phases left without a procedure; empty when complete.
var procedure_errors := PackedStringArray()
## Shared by shooting and assault for the defender's casualty allocation.
var casualties := CasualtyAllocator.new()
## What a click on an enemy squad means in the Shooting phase (implicit
## activation, out-of-range confirmation).
var shooting_input := ShootingInteraction.new()
## What a click on an enemy squad means in the Charge phase (implicit
## activation, maximum-reach preview, confirmation).
var charge_input := ChargeInteraction.new()
## What a drag of the selected squad means in the Movement phase (preview,
## implicit activation, move order).
var move_drag := MovementDragInteraction.new()
## Round-long engagement commitments, reset at the start of every round.
var engagements := EngagementTracker.new()
## Charge-phase declarations and charge movement.
var charge := ChargeController.new()
## The Assault-phase engagement procedure.
var engagement := EngagementController.new()
## The automatic Consolidation-phase procedure.
var consolidation := ConsolidationController.new()
## Squads getting into and out of transports.
var transports := TransportController.new()
## Tells the player what the mouse points at: terrain, or a target's cover.
var pointer_info := PointerInfo.new()
## The abilities a player chooses to use, and the Wards of each phase.
var abilities := AbilityController.new()
## The Probe piece a campaign's player has brought, if any.
var probe := ProbeController.new()

## The tactics cards: picked before deployment if SeatSettings.tactics is on.
var tactics := TacticsController.new()
## The sounds of the match.
var sounds := MatchSounds.new()
## Shots, strikes and losses on the battlefield.
var effects := AttackEffects.new()

@onready var game_board: GameBoard = $GameBoard
@onready var terrain_layer: TerrainLayer = $GameBoard/TerrainLayer
@onready var objective_layer: ObjectiveLayer = $GameBoard/ObjectiveLayer
@onready var deployment_layer: DeploymentLayer = $GameBoard/DeploymentLayer
@onready var movement_overlay: MovementOverlay = $GameBoard/MovementOverlay
@onready var squad_layer: SquadLayer = $GameBoard/Squads
@onready var turn_manager: TurnManager = $TurnManager
@onready var selection: SelectionManager = $SelectionManager
@onready var movement: MovementController = $MovementController
@onready var activation: ActivationController = $ActivationController
@onready var shooting: ShootingController = $ShootingController
@onready var morale: MoraleController = $MoraleController
@onready var hud: HUD = $HUD


func _ready() -> void:
    MusicPlayer.play(MusicPlayer.MATCH)
    if scenario == null:
        scenario = ScenarioData.new()  # an empty battlefield
    round_limit = scenario.round_limit
    game_board.board_size = scenario.board_size
    # An invalid configuration (overlapping footprints) is rejected whole: no
    # terrain is placed (TerrainMap reports why) and the game does not start.
    terrain = TerrainMap.new(scenario.terrain_setups)
    terrain_errors = terrain.errors.duplicate()
    terrain_layer.bind(terrain)
    game_board.ground = scenario.ground
    # Objectives are validated as a whole: an invalid setup places none of them
    # and the game does not start.
    objective_errors = ObjectiveRules.placement_errors(scenario.objective_setups, game_board.board_size, terrain)
    objective_errors.append_array(RelaySchedule.setup_errors(scenario))
    for error in objective_errors:
        push_error("Invalid objective setup: %s" % error)
    if objective_errors.is_empty():
        objectives = scenario.objective_setups.duplicate()
        relays.setup(scenario)
    round_limit_errors = VictoryRules.round_limit_errors(round_limit)
    for error in round_limit_errors:
        push_error("Invalid round limit: %s" % error)
    # Starting positions are validated before the battle begins; an invalid
    # layout is rejected whole, never rearranged, and the game does not start.
    var squads: Array[SquadState] = []
    for setup in scenario.squad_setups:
        squads.append(SquadState.new(setup.squad, setup.start_position))
    layout_errors = ModelPlacement.layout_errors(squads, game_board.board_size, terrain)
    for error in layout_errors:
        push_error("Invalid starting layout: %s" % error)
    if layout_errors.is_empty():
        for state in squads:
            battle.add_squad(state)
    # The forces still to deploy: fresh squads built from the scenario, kept
    # off the battlefield until placed.
    var forces := forces_for(scenario, seats)
    deployment_errors = DeploymentRules.setup_errors(scenario, game_board.board_size, forces)
    for error in deployment_errors:
        push_error("Invalid deployment setup: %s" % error)
    var to_deploy: Array[SquadState] = []
    if deployment_errors.is_empty():
        for entry in forces:
            to_deploy.append(SquadState.new(entry.create_squad_data()))
    deployment.setup(battle, to_deploy, {TurnManager.PLAYER_ONE: scenario.player_one_zone,
        TurnManager.PLAYER_TWO: scenario.player_two_zone}, scenario.first_deployer, game_board.board_size, terrain)
    squad_layer.bind_battle(battle)
    objective_layer.bind(objectives, battle, relays)
    deployment_layer.bind(deployment)
    selection.bind_battle(battle)
    # Before the activation controller: see AbilityController.bind.
    abilities.name = "AbilityController"
    add_child(abilities)
    abilities.bind(turn_manager, activation, battle)
    activation.bind(battle, turn_manager)
    # Connected before the interactions: the reason one gives for dropping a
    # pending order at this change stays up.
    activation.activation_changed.connect(hud.move_box.clear_notice)
    movement.bind(battle, turn_manager, game_board.board_size)
    movement.activation = activation
    movement.terrain = terrain
    transports.bind(battle, turn_manager, activation, game_board.board_size)
    transports.terrain = terrain
    casualties.transports = transports
    move_drag.may_still_act = func(state: SquadState) -> bool:
        return not transports.transports_for(state).is_empty() or tactics.may_carry_on(state)
    move_drag.name = "MovementDragInteraction"
    add_child(move_drag)
    move_drag.bind(turn_manager, activation, movement, selection, battle)
    casualties.bind(activation, battle)
    shooting.bind(turn_manager, activation, battle, casualties)
    shooting.set_terrain(terrain)
    shooting.auto_pass = true
    probe.name = "ProbeController"
    add_child(probe)
    probe.shooting = shooting
    probe.bind(turn_manager, activation, battle)
    if campaign and campaign.brought >= 0:
        probe.bring(TurnManager.PLAYER_ONE, campaign.faction, campaign.pieces[campaign.brought], campaign.bearer_squad())
    shooting.has_ability_use = func(state: SquadState) -> bool:
        return not abilities.uses_for(state).is_empty() or not probe.uses_for(state).is_empty()
    shooting_input.name = "ShootingInteraction"
    add_child(shooting_input)
    shooting_input.bind(turn_manager, activation, shooting, selection, battle)
    morale.bind(battle, turn_manager, activation, game_board.board_size)
    morale.terrain = terrain
    # Morale is a procedure phase: its ordinary tests run without activations.
    turn_manager.register_procedure(TurnManager.Phase.MORALE, morale.resolve_morale_phase)
    engagements.bind(turn_manager)
    activation.engagements = engagements
    charge.name = "ChargeController"
    add_child(charge)
    charge.bind(turn_manager, activation, battle, engagements, game_board.board_size)
    charge.terrain = terrain
    charge.morale = morale
    charge.casualties = casualties
    charge.shooting = shooting
    charge_input.name = "ChargeInteraction"
    add_child(charge_input)
    charge_input.bind(turn_manager, activation, charge, selection, battle, engagements)
    engagement.name = "EngagementController"
    add_child(engagement)
    engagement.bind(turn_manager, battle, engagements, casualties)
    engagement.morale = morale
    # The overlay mirrors the controller's pending declaration, read back from
    # it whenever its declaration state can have changed.
    engagement.engagement_started.connect(func(_e, _squads): _show_assault_declaration())
    engagement.target_declaration_required.connect(func(_squad, _options): _show_assault_declaration())
    engagement.target_declared.connect(func(_squad, _target): _show_assault_declaration())
    engagement.strikes_rolled.connect(func(_e, _results): _show_assault_declaration())
    engagement.assault_completed.connect(_show_assault_declaration)
    turn_manager.game_ended.connect(func(_turn): _show_assault_declaration())
    consolidation.name = "ConsolidationController"
    add_child(consolidation)
    consolidation.bind(turn_manager, battle, engagements, engagement, game_board.board_size)
    consolidation.terrain = terrain
    consolidation.morale = morale
    turn_manager.round_limit = round_limit
    relays.bind(turn_manager)
    objective_scoring.bind(turn_manager, battle, objectives, relays)
    tactics.name = "TacticsController"
    add_child(tactics)
    tactics.seats = seats
    tactics.shooting = shooting
    tactics.consolidation = consolidation
    tactics.engagement = engagement
    tactics.scenario = scenario
    tactics.relays = relays
    tactics.objectives = objectives
    tactics.bind(turn_manager, activation, battle, engagements)
    if seats.tactics:
        for controller in [shooting, charge, morale, engagement, consolidation]:
            controller.tactics = tactics
    hud.bind_turn_manager(turn_manager)
    hud.bind_terrain(terrain)
    hud.bind_selection(selection)
    hud.bind_armies(battle, deployment, selection, activation)
    hud.bind_movement(movement)
    hud.bind_move_drag(move_drag)
    hud.activation_panel.bind_vehicle_orders(move_drag)
    hud.activation_panel.turn_previewed.connect(movement_overlay.show_turn)
    hud.bind_activation(activation, selection)
    hud.bind_transports(transports)
    hud.bind_shooting(shooting)
    hud.bind_abilities(abilities, activation, selection, battle)
    hud.bind_probe(probe)
    hud.bind_shooting_input(shooting_input)
    hud.bind_casualties(casualties)
    hud.allocation_panel.model_hovered.connect(squad_layer.highlight_model)
    hud.bind_morale(morale)
    hud.bind_charge(charge)
    hud.bind_charge_input(charge_input)
    hud.bind_engagements(engagement)
    hud.bind_consolidation(consolidation)
    hud.bind_objective_scoring(objective_scoring, round_limit)
    hud.bind_relays(relays)
    hud.bind_deployment(deployment)
    hud.bind_tactics(tactics, activation, selection, battle)
    sounds.name = "MatchSounds"
    add_child(sounds)
    sounds.bind(self)
    tactics.readied_changed.connect(charge_input.cancel)
    tactics.readied_changed.connect(movement_overlay.queue_redraw)
    computer.name = "ComputerController"
    add_child(computer)
    computer.bind(self, seats)
    deployment_layer.seats = seats
    hud.bind_seats(seats, computer)
    hud.leave_match_requested.connect(return_to_campaign if campaign else return_to_scenario_selection)
    hud.new_match_requested.connect(return_to_campaign if campaign else start_new_match)
    hud.choose_scenario_requested.connect(return_to_scenario_selection)
    hud.bind_action_prompt({"turn_manager": turn_manager, "selection": selection, "activation": activation,
        "movement_drag": move_drag, "shooting": shooting, "shooting_input": shooting_input,
        "charge_input": charge_input, "engagement": engagement, "casualties": casualties, "deployment": deployment,
        "computer": computer, "movement": movement, "scoring": objective_scoring, "tactics": tactics})
    if campaign:
        hud.show_campaign()
        objective_scoring.game_finished.connect(_on_campaign_match_finished)
    squad_layer.squad_clicked.connect(selection.select)
    squad_layer.squad_double_clicked.connect(_on_squad_double_clicked)
    pointer_info.name = "PointerInfo"
    add_child(pointer_info)
    pointer_info.bind(self)
    _board_origin = game_board.position
    get_viewport().size_changed.connect(_layout_board)
    _layout_board()
    hud.view_button.view_changed.connect(func(is_tactical: bool) -> void: squad_layer.is_tactical = is_tactical)
    squad_layer.is_tactical = hud.view_button.is_tactical
    shooting.shot_rolled.connect(func(result: CombatResult) -> void:
        squad_layer.turn_figures(result.attacker_squad, result.target_squad))
    charge.return_fired.connect(func(result: CombatResult) -> void:
        squad_layer.turn_figures(result.attacker_squad, result.target_squad))
    shooting.target_marked.connect(squad_layer.turn_figures)
    engagement.strikes_rolled.connect(func(_engagement, results: Array[CombatResult]) -> void: results.map(squad_layer.face_off))
    # After the figures have turned: the ones that fall keep the way they faced.
    effects.name = "AttackEffects"
    game_board.add_child(effects)
    effects.bind(self)
    squad_layer.empty_space_clicked.connect(selection.clear_selection)
    squad_layer.destination_clicked.connect(_on_destination_clicked)
    squad_layer.squad_right_clicked.connect(_on_squad_right_clicked)
    squad_layer.drag_started.connect(_on_drag_started)
    squad_layer.drag_moved.connect(move_drag.drag_moved)
    squad_layer.drag_released.connect(move_drag.drag_released)
    squad_layer.drag_cancelled.connect(func(_state): move_drag.cancel())
    move_drag.preview_changed.connect(movement_overlay.show_move_preview)
    selection.selection_changed.connect(squad_layer.show_selection)
    selection.selection_changed.connect(movement_overlay.show_squad)
    movement.move_rejected.connect(_on_move_rejected)
    movement_overlay.battle = battle
    movement_overlay.engagements = engagements
    movement_overlay.charge_available = _may_still_charge
    movement_overlay.shoot_targets = shootable_by
    movement_overlay.shoot_feedback = shooting.target_feedback
    movement_overlay.shoot_zones = shooting.zones_struck
    movement_overlay.move_available = movement.can_order_move
    movement_overlay.is_reversing = move_drag.is_reversing
    movement_overlay.gun_ready = gun_ready
    movement_overlay.may_get_out = func(state: SquadState) -> bool:
        return not computer.is_choosing() and transports.may_get_out(state)
    movement_overlay.exit_preview = transports.preview_exit
    transports.got_out.connect(_on_got_out)
    move_drag.reversing_changed.connect(movement_overlay.queue_redraw)
    shooting.weapon_selected.connect(func(_firing, _weapon): movement_overlay.queue_redraw())
    shooting_input.pending_changed.connect(movement_overlay.show_pending_shot)
    charge_input.preview_changed.connect(movement_overlay.show_charge_preview)
    turn_manager.phase_changed.connect(_on_phase_changed)
    activation.activation_changed.connect(_on_activation_changed)
    # Assault and Consolidation are required procedure phases: never start a
    # game in which either would silently be skipped.
    procedure_errors = required_procedure_errors(turn_manager)
    for error in procedure_errors:
        push_error(error)
    if not terrain_errors.is_empty():
        hud.show_setup_error("Invalid terrain setup: %s" % terrain_errors[0])
    elif not layout_errors.is_empty():
        hud.show_setup_error("Invalid starting layout: %s" % layout_errors[0])
    elif not objective_errors.is_empty():
        hud.show_setup_error("Invalid objective setup: %s" % objective_errors[0])
    elif not round_limit_errors.is_empty():
        hud.show_setup_error("Invalid round limit: %s" % round_limit_errors[0])
    elif not deployment_errors.is_empty():
        hud.show_setup_error("Invalid deployment setup: %s" % deployment_errors[0])
    elif not procedure_errors.is_empty():
        hud.show_setup_error(procedure_errors[0])
    else:
        turn_manager.before_round = _before_round
        deployment.arrivals_completed.connect(turn_manager.resume_round)
        # Round 1 begins once every squad is placed (at once if none are to be).
        deployment.deployment_completed.connect(turn_manager.start_game, CONNECT_ONE_SHOT)
        if seats.tactics:
            # The cards are picked before anything is placed.
            tactics.picks_completed.connect(deployment.start, CONNECT_ONE_SHOT)
            tactics.start_picking()
        else:
            deployment.start()


## Lost models grow back, then squads arrive (TurnManager.before_round).
func _before_round(turn: int) -> bool:
    if turn > 1:
        var grown := Regrowth.run(battle, terrain, game_board.board_size)
        for squad: SquadState in grown:
            hud.report_regrowth(squad, grown[squad])
            if grown[squad]:
                effects.show_regrowth(squad)
    return deployment.begin_arrivals(turn)


## The squads both players deploy in `scenario` with the choices in `seats`: for
## each, the army chosen, or without one the fixed force: the scenario's own (with
## the test army's vehicles, and a walker if SeatSettings.armored_walkers is on)
## or a faction's. None if the
## scenario has no forces to deploy.
static func forces_for(scenario: ScenarioData, seats: SeatSettings) -> Array[ForceEntry]:
    var forces: Array[ForceEntry] = []
    if scenario.forces.is_empty():
        return forces
    for entry in scenario.forces:
        if entry == null or not seats.has_company(entry.player) and seats.get_army(entry.player) == null \
                and seats.get_force_data(entry.player) == null:
            forces.append(entry)
    for player in [TurnManager.PLAYER_ONE, TurnManager.PLAYER_TWO]:
        var faction := seats.get_force_data(player)
        if seats.has_company(player):
            forces.append_array(seats.company_entries(player))
        elif seats.get_army(player):
            forces.append_array(ArmyRules.entries_for(seats.get_army(player), player))
        elif faction:
            forces.append_array(faction.entries_for(player))
        else:
            var vehicles := seats.test_vehicles(player)
            if seats.armored_walkers and ARMORED_WALKER not in vehicles:
                vehicles.append(ARMORED_WALKER)
            for vehicle in vehicles:
                forces.append(_vehicle_entry(player, vehicle))
    return forces


static func _vehicle_entry(player: int, vehicle: SquadData) -> ForceEntry:
    var entry := ForceEntry.new()
    entry.squad = vehicle
    if vehicle == ARMORED_WALKER:
        # Gray like the rest of the Standard force, not the Alchemists' own.
        entry.squad = vehicle.duplicate()
        entry.squad.art = &"plain_walker"
    entry.player = player
    entry.squad_id = StringName("p%d_%s" % [player, vehicle.squad_id])
    return entry


## Replaces this match with a fresh one of the same scenario: new squads,
## positions, morale, objectives, scores, round, phase and deployment, with the
## same players in the same seats. Returns the new Main.
func start_new_match() -> Node:
    var fresh: Node = load(scene_file_path).instantiate()
    fresh.scenario = scenario
    fresh.seats = seats
    return replace_scene(self, fresh)


## Replaces this match with the scenario-selection screen, this match's
## scenario selected to begin with. Returns the screen.
func return_to_scenario_selection() -> Node:
    var selector: Node = load(SCENARIO_SELECT_SCENE).instantiate()
    selector.initial_scenario = scenario
    selector.seats = seats
    return replace_scene(self, selector)


## Replaces this match with the campaign screen, which goes on from
## this match's result or, if it is left early, from its beginning.
func return_to_campaign() -> Node:
    var screen: Node = load(CAMPAIGN_SCREEN).new()
    screen.campaign = campaign
    screen.seats = seats
    return replace_scene(self, screen)


## Saved at once, so that closing the game now loses nothing and changes no roll.
func _on_campaign_match_finished(result: VictoryRules.GameResult) -> void:
    if campaign.finish_match(result.winner, result.scores, Campaign.survivors_in(battle, deployment.get_waiting(TurnManager.PLAYER_ONE))):
        var store := CampaignStore.new()
        if not store.save(campaign):
            hud.move_box.show_notice(store.problem)


## Puts `fresh` where `old` is in the tree (same parent and position, and the
## current scene if `old` was), then frees `old`. Returns `fresh`. Shared by
## the match and the scenario-selection screen so each swap is the same.
static func replace_scene(old: Node, fresh: Node) -> Node:
    var parent := old.get_parent()
    var index := old.get_index()
    var was_current := old.is_inside_tree() and old.get_tree().current_scene == old
    parent.remove_child(old)
    parent.add_child(fresh)
    parent.move_child(fresh, index)
    if was_current:
        fresh.get_tree().current_scene = fresh
    old.queue_free()
    return fresh


## One message per procedure phase of `tm` left without a procedure.
static func required_procedure_errors(tm: TurnManager) -> PackedStringArray:
    var errors := PackedStringArray()
    for phase in tm.missing_procedures():
        errors.append("Game setup incomplete: no procedure registered for the %s phase" % TurnManager.phase_to_string(phase))
    return errors


## True while orders from the mouse and the keyboard count for nothing: the choice is
## the computer's, or a player must pick or answer with tactics cards.
func _ignores_orders() -> bool:
    return computer.is_choosing() or tactics.is_waiting()


## A double-click on a squad activates it through the ordinary activation path,
## so every existing check applies (phase, player, eligibility, deployment,
## game over); a refused activation changes nothing.
func _on_squad_double_clicked(state: SquadState) -> void:
    if _ignores_orders():
        return
    activation.activate(state)


## A match taken out of the tree (Rematch, Choose scenario) stops following the
## viewport at once. It is only freed at the end of the frame, and a resize
## before then must not reach it.
func _exit_tree() -> void:
    var viewport := get_viewport()
    if viewport and viewport.size_changed.is_connected(_layout_board):
        viewport.size_changed.disconnect(_layout_board)


## Keeps the battlefield and the screen around it centred in whatever space the window gives beyond the
## project's design size (with the "expand" stretch aspect the visible area
## grows with the window's shape). Board units, sizes and scale are unchanged.
func _layout_board() -> void:
    var visible_size := get_viewport().get_visible_rect().size
    game_board.position = board_origin_for(_board_origin, design_size(), visible_size)
    hud.layout(visible_size)


## The project's design viewport size (project settings).
static func design_size() -> Vector2:
    return Vector2(ProjectSettings.get_setting("display/window/size/viewport_width"),
        ProjectSettings.get_setting("display/window/size/viewport_height"))


## Where the board goes: its design-size position, shifted by half of any extra
## visible space in each direction (never less than the design position).
static func board_origin_for(design_origin: Vector2, design: Vector2, visible: Vector2) -> Vector2:
    return design_origin + ((visible - design) / 2.0).max(Vector2.ZERO)


## Rotation keys: Q/E turn the formation in hand 15 degrees counter-
## clockwise/clockwise during deployment, with Shift 90 degrees, and the selected
## vehicle in the Movement phase, in which R has it reverse. Ignored at any other
## time.
func _unhandled_input(event: InputEvent) -> void:
    var steps := deployment_rotation_steps(event)
    if _ignores_orders():
        return
    var key := event as InputEventKey
    if key and key.pressed and not key.echo and key.keycode == KEY_R \
            and VehicleRules.can_reverse(selection.selected_squad):
        move_drag.set_reversing(selection.selected_squad, not move_drag.is_reversing(selection.selected_squad))
        get_viewport().set_input_as_handled()
        return
    if steps == 0:
        return
    if deployment.rotate(steps) or move_drag.turn(selection.selected_squad,
            steps * DeploymentRules.ROTATION_STEP_DEGREES) == MovementDragInteraction.Outcome.MOVED:
        get_viewport().set_input_as_handled()


## The rotation steps a key event asks for in deployment (0 for none).
static func deployment_rotation_steps(event: InputEvent) -> int:
    var key := event as InputEventKey
    if key == null or not key.pressed:
        return 0
    var big := 90 / DeploymentRules.ROTATION_STEP_DEGREES
    match key.keycode:
        KEY_Q:
            return -big if key.shift_pressed else -1
        KEY_E:
            return big if key.shift_pressed else 1
    return 0


func _on_drag_started(state: SquadState, press_point: Vector2) -> void:
    if not _ignores_orders():
        move_drag.drag_started(state, press_point)


func _on_destination_clicked(board_point: Vector2) -> void:
    if _ignores_orders():
        return
    if deployment.is_deploying():
        deployment.place(board_point)
        return
    if turn_manager.current_phase == TurnManager.Phase.CHARGE:
        charge_input.cancel()  # a right-click on open ground cancels a charge preview
        return  # charges name an enemy squad, not a point
    if turn_manager.current_phase == TurnManager.Phase.ASSAULT:
        return  # target declarations name an enemy squad, not a point
    if turn_manager.current_phase == TurnManager.Phase.SHOOTING and shooting_input.has_pending():
        shooting_input.cancel()  # a right-click on open ground cancels a pending shot
        return
    var squad := selection.selected_squad
    if squad and squad.transport:
        transports.get_out(squad, board_point)
        return
    if movement.order_move(squad, board_point, move_drag.is_reversing(squad)) == MovementRules.Result.OK:
        move_drag.set_reversing(squad, false)


## A right-click on a squad targets it in the Shooting and Assault phases;
## otherwise it is a move destination, as before.
func _on_squad_right_clicked(target: SquadState, board_point: Vector2) -> void:
    if _ignores_orders():
        return
    if deployment.is_deploying():
        deployment.place(board_point)  # refused: a squad already stands there
        return
    match turn_manager.current_phase:
        TurnManager.Phase.SHOOTING:
            # The selected squad fires, activating first if need be.
            shooting_input.target_clicked(target)
        TurnManager.Phase.CHARGE:
            # Previews the selected squad's charge; a second click confirms.
            charge_input.target_clicked(target)
        TurnManager.Phase.ASSAULT:
            # A right-click names the declaring squad's target; a refused one
            # says why and leaves the declaration pending.
            var declarer := engagement.get_declaring_squad()
            if not engagement.declare_target(declarer, target):
                hud.show_assault_target_refused(declarer, target, engagement.get_target_options(declarer) \
                    if declarer else [] as Array[SquadState])
        _:
            _on_destination_clicked(board_point)


## The squad's new token shows what the old one did.
func _on_got_out(_squad: SquadState, _transport: SquadState) -> void:
    squad_layer.show_selection(selection.selected_squad)
    _on_activation_changed()


func _on_move_rejected(_state: SquadState, destination: Vector2, _result: MovementRules.Result) -> void:
    movement_overlay.show_rejected(destination)


func _on_phase_changed(phase: TurnManager.Phase, _turn: int) -> void:
    movement_overlay.set_orders_enabled(phase == TurnManager.Phase.MOVEMENT)
    movement_overlay.phase = phase
    _show_assault_declaration()


## Shows the EngagementController's pending target declaration, if any: the
## squad that must declare and exactly its get_target_options. Display only.
func _show_assault_declaration() -> void:
    var declarer: SquadState = engagement.get_declaring_squad() \
        if turn_manager.current_phase == TurnManager.Phase.ASSAULT and not turn_manager.is_game_over() else null
    movement_overlay.show_assault_declaration(declarer, engagement.get_target_options(declarer) if declarer else [])


## The squads `state` may shoot at now: while it is activated to shoot, or,
## with no squad active, while it could activate (a target click activates it).
func shootable_by(state: SquadState) -> Array[SquadState]:
    var none: Array[SquadState] = []
    if turn_manager.current_phase != TurnManager.Phase.SHOOTING:
        return none
    if not activation.is_active_squad(state) and (activation.active_squad != null \
            or activation.can_activate(state) != ActivationController.Result.OK):
        return none
    return shooting.valid_targets(state)


## The gun vehicle `state` would fire now: while it is activated to shoot or, with
## no squad active, could be. Null for none.
func gun_ready(state: SquadState) -> WeaponProfile:
    if turn_manager.current_phase != TurnManager.Phase.SHOOTING or not activation.is_active_squad(state) \
            and (activation.active_squad != null or activation.can_activate(state) != ActivationController.Result.OK):
        return null
    return shooting.get_selected_weapon(state)


## Whether `state` can still declare a charge this phase: it is the squad
## activating now, or it has yet to activate and is eligible.
func _may_still_charge(state: SquadState) -> bool:
    if activation.is_active_squad(state):
        return true
    return not activation.has_activated(state) and activation.is_squad_eligible(state, TurnManager.Phase.CHARGE)


func _on_activation_changed() -> void:
    var displays := {}
    for state in battle.get_squads():
        displays[state] = activation_display_of(state)
    squad_layer.show_activation_states(displays)
    movement_overlay.queue_redraw()


## How `state`'s token shows its availability, from the ActivationController
## (display only): NEUTRAL outside activation phases; else ACTIVE, READY if it
## still has an activation it can use, ENGAGED if engagement holds it, SPENT if
## it has activated, UNAVAILABLE otherwise.
func activation_display_of(state: SquadState) -> SquadToken.ActivationDisplay:
    if not activation.is_in_activation_phase():
        return SquadToken.ActivationDisplay.NEUTRAL
    if activation.is_active_squad(state):
        return SquadToken.ActivationDisplay.ACTIVE
    if activation.is_available(state):
        return SquadToken.ActivationDisplay.READY
    if activation.is_engaged_restricted(state, turn_manager.current_phase):
        return SquadToken.ActivationDisplay.ENGAGED
    if activation.has_activated(state):
        return SquadToken.ActivationDisplay.SPENT
    return SquadToken.ActivationDisplay.UNAVAILABLE
