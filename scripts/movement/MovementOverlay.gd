extends Node2D
class_name MovementOverlay
## Draws movement guidance for the selected squad under the squad tokens: the
## leader's remaining movement range from where it stands (movement is paid
## along the path travelled), the line from where it began the turn, and a
## brief marker where an order was rejected. The range disc is drawn only while
## the squad could be given an ordinary move order (`move_available`, i.e.
## MovementController.can_order_move): not for a squad that has finished or not
## yet started its activation, nor for a rally-only activation.
##
## In the Charge phase it instead shows the selected squad's maximum possible
## charge reach, but only while that squad could still declare a charge
## (ChargeRules.can_declare_any, and `charge_available`): around each model a
## circle of M + 6 plus its base radius, so an enemy base whose edge falls
## inside is within M + 6 edge to edge; and a ring on every model of each
## enemy squad ChargeRules.validate would accept. It shows reach, not that a
## charge will make contact: the D6 decides that.
##
## In the Shooting phase, while the selected squad is the one activated to
## shoot, it rings every model of each enemy squad it may fire at
## (`shoot_targets`, i.e. ShootingController.valid_targets): never a friendly
## squad, nor an enemy squad engaged in combat. The ring's look follows
## `shoot_feedback` (ShootingController.target_feedback): a full ring where at
## least one model can actually shoot the target, a faint dashed ring where it
## is visible but out of range, and none where no model can shoot it for any
## other reason. The rings are feedback only: they decide no order.
##
## Vehicles (VehicleRules): a vehicle's range and charge reach are drawn as the
## area it can reach after turning, not as a circle. When a vehicle is the target,
## its ring is drawn only along the zones the shots, or the charge on preview,
## would strike, each labelled with its save.
##
## Must be a direct child of a GameBoard. Reads SquadState; changes nothing.

const RANGE_COLOR := Color(1.0, 0.86, 0.35, 0.10)
const RANGE_EDGE_COLOR := Color(1.0, 0.86, 0.35, 0.45)
const PATH_COLOR := Color(1.0, 0.86, 0.35, 0.8)
const REJECT_COLOR := Color(1.0, 0.3, 0.25)
const CHARGE_COLOR := Color(0.95, 0.45, 0.2, 0.07)
const CHARGE_EDGE_COLOR := Color(0.95, 0.45, 0.2, 0.55)
const CHARGE_TARGET_COLOR := Color(0.95, 0.45, 0.2, 0.95)
const SHOOT_TARGET_COLOR := Color(0.45, 0.8, 1.0, 0.95)
const SHOOT_OUT_OF_RANGE_COLOR := Color(0.45, 0.8, 1.0, 0.4)
const OUT_OF_RANGE_DASHES := 12
## How far the selected commander's bonus reaches.
const COMMAND_COLOR := Color(0.55, 0.85, 1.0, 0.75)
const COMMAND_DASHES := 36
## Assault target declaration: the squad that must declare now gets a solid
## violet ring (a colour no other marker uses), and each of its valid targets
## a dashed mint ring with cross ticks: both outside the token's own rings.
const DECLARER_COLOR := Color(0.72, 0.45, 1.0, 1.0)
const DECLARE_TARGET_COLOR := Color(0.4, 1.0, 0.7, 0.95)
const DECLARATION_MARGIN := 13.0
## A charge preview (maximum reach): each model's path, its projected base
## (solid where it would reach base contact), and a heavy ring on the target.
const PREVIEW_PATH_COLOR := Color(0.95, 0.45, 0.2, 0.8)
const PREVIEW_REACH_COLOR := Color(1.0, 0.6, 0.25, 1.0)
const PREVIEW_SHORT_COLOR := Color(0.95, 0.45, 0.2, 0.45)
## A shot awaiting confirmation: a heavy solid ring, in the target colour,
## outside the target ring (distinct from the gold selection rings).
const PENDING_SHOT_COLOR := Color(0.45, 0.8, 1.0, 1.0)
const PENDING_SHOT_MARGIN := 8.0
## Where a vehicle's gun can fire.
const GUN_COLOR := Color(1.0, 0.45, 0.2, 0.05)
const GUN_EDGE_COLOR := Color(1.0, 0.45, 0.2, 0.45)
## Points round a vehicle's reach outline.
const REACH_POINTS := 90
const ZONE_FONT_SIZE := 12
## Seconds a rejected-order marker stays visible.
const REJECT_DURATION := 1.0

## The current phase; the charge reach is shown only in the Charge phase.
var phase := TurnManager.Phase.MOVEMENT:
    set(value):
        phase = value
        queue_redraw()
## Battle and round-long commitments, for charge reach and valid targets.
var battle: BattleState
var engagements: EngagementTracker
## Callable(state: SquadState) -> bool: whether the squad can still declare a
## charge this phase (activating now, or yet to activate). Always if unset.
var charge_available := Callable()
## Callable(state: SquadState) -> Array[SquadState]: the squads `state` may
## shoot at now (empty unless it is activated to shoot). None if unset.
var shoot_targets := Callable()
## Callable(state: SquadState, target: SquadState) -> ShootingController.TargetFeedback:
## how `target`'s ring looks. If unset, every target gets the full ring.
var shoot_feedback := Callable()
## Callable(state: SquadState, target: SquadState) -> Dictionary: the zones of
## vehicle `target` that `state` would strike (ShootingController.zones_struck).
var shoot_zones := Callable()
## Callable(state: SquadState) -> bool: whether `state` could be ordered to move
## now. If unset, the range shows while movement remains (the old behaviour).
var move_available := Callable()
## Callable(state: SquadState) -> bool: whether the next move of `state` is
## backward. Never if unset.
var is_reversing := Callable()
## Callable(state: SquadState) -> WeaponProfile: the gun vehicle `state` would
## fire now, whose arc and range are shown; null for none. None if unset.
var gun_ready := Callable()
## Callable(state: SquadState) -> bool: whether `state`, inside a transport, may get
## out now. Callable(state: SquadState, point: Vector2) -> TransportRules.Exit:
## where it would then stand. None if unset.
var may_get_out := Callable()
var exit_preview := Callable()

var _squad: SquadState
## The target of a shot awaiting confirmation (ShootingInteraction), or null.
var _pending_shot: SquadState
## The Assault declaration on show: the squad that must declare and its valid
## targets, exactly as the EngagementController gives them (null / empty: none).
var _declarer: SquadState
var _declaration_targets: Array[SquadState] = []
## The drag preview on show (MovementDragInteraction), and whether releasing
## would move the squad.
var _move_preview: MovementController.MovePreview
## Where a turn on the spot would leave the selected vehicle, or null.
var _turn_preview: HullTurn.Sweep
var _move_preview_ok := false
## The charge preview on show (ChargeInteraction): charger, target and plan.
var _preview_charger: SquadState
var _preview_target: SquadState
var _preview_plan: ChargePlan
var _orders_enabled := true
var _reject_point := Vector2.ZERO
var _reject_time_left := 0.0
## Drawn above the squads: where a vehicle will stand, which its own hull would
## mostly hide.
var _above := Node2D.new()


## Shows guidance for `state`, or nothing when it is null.
func show_squad(state: SquadState) -> void:
    if _squad:
        _squad.position_changed.disconnect(_on_squad_changed)
        _squad.movement_changed.disconnect(_on_squad_changed)
    _squad = state
    if _squad:
        _squad.position_changed.connect(_on_squad_changed)
        _squad.movement_changed.connect(_on_squad_changed)
    queue_redraw()


## Marks `target` as the target of a shot awaiting confirmation (null: none).
func show_pending_shot(_firing: SquadState, target: SquadState) -> void:
    _pending_shot = target
    queue_redraw()


func get_pending_shot() -> SquadState:
    return _pending_shot


## Shows `declarer` as the squad that must declare its Assault target and
## `targets` as its valid targets (the EngagementController's
## get_target_options; this overlay judges nothing). Null / empty: none.
func show_assault_declaration(declarer: SquadState, targets: Array) -> void:
    _declarer = declarer
    _declaration_targets.assign(targets if declarer else [])
    queue_redraw()


func get_declaring_squad() -> SquadState:
    return _declarer


## The squads ringed as valid declaration targets.
func get_declaration_targets() -> Array[SquadState]:
    return _declaration_targets.duplicate()


## Shows the drag preview `preview` of `state` (null: none). `refusal` is
## MovementDragInteraction.Refusal.NONE when releasing would move the squad.
func show_move_preview(_state: SquadState, preview: MovementController.MovePreview,
        refusal: MovementDragInteraction.Refusal) -> void:
    _move_preview = preview
    _move_preview_ok = preview != null and refusal == MovementDragInteraction.Refusal.NONE
    queue_redraw()


func get_move_preview() -> MovementController.MovePreview:
    return _move_preview


## True if the drag preview shows a move that releasing would order.
func is_move_preview_valid() -> bool:
    return _move_preview_ok


## Shows `plan`, the maximum-reach preview of `charger` charging `target`
## (all null: none). Display only.
func show_charge_preview(charger: SquadState, target: SquadState, plan: ChargePlan) -> void:
    _preview_charger = charger
    _preview_target = target
    _preview_plan = plan
    queue_redraw()


func get_charge_preview() -> ChargePlan:
    return _preview_plan


## Range guidance is only drawn while move orders can be given.
func set_orders_enabled(enabled: bool) -> void:
    _orders_enabled = enabled
    queue_redraw()


## Also while the selected squad moves after its shot (Hit and Run).
func _takes_orders() -> bool:
    return _orders_enabled or MovementRules.moves_in(_squad, phase)


## Marks `board_point` (board units) as a rejected destination.
func show_rejected(board_point: Vector2) -> void:
    _reject_point = board_point
    _reject_time_left = REJECT_DURATION
    set_process(true)
    queue_redraw()


## True if the selected squad's maximum charge reach is being shown.
func is_showing_charge_reach() -> bool:
    if phase != TurnManager.Phase.CHARGE or _squad == null or battle == null or _preview_plan != null:
        return false  # a charge preview replaces the reach circles while it is shown
    if not ChargeRules.can_declare_any(_squad, battle.get_squads(), engagements):
        return false
    return not charge_available.is_valid() or charge_available.call(_squad)


## Radius, in board units, of the reach circle drawn around `model`.
func charge_reach_radius(model: ModelState) -> float:
    return ChargeRules.max_charge_distance(_squad) + model.get_base_radius()


## Enemy squads highlighted as valid charge targets (empty unless shown).
func charge_targets() -> Array[SquadState]:
    if not is_showing_charge_reach():
        return []
    return ChargeRules.valid_targets(_squad, battle.get_squads(), engagements)


## Enemy squads ringed as valid shooting targets (empty outside Shooting).
func shooting_targets() -> Array[SquadState]:
    var targets: Array[SquadState] = []
    if phase != TurnManager.Phase.SHOOTING or _squad == null or not shoot_targets.is_valid():
        return targets
    targets.assign(shoot_targets.call(_squad))
    return targets


## The ring each shooting target gets: target -> ShootingController.TargetFeedback,
## leaving out targets that get no ring.
func shooting_rings() -> Dictionary:
    var rings := {}
    for target in shooting_targets():
        var feedback: int = shoot_feedback.call(_squad, target) if shoot_feedback.is_valid() \
            else ShootingController.TargetFeedback.IN_RANGE
        if feedback != ShootingController.TargetFeedback.NONE:
            rings[target] = feedback
    return rings


## True if the selected squad's remaining movement range is being drawn.
func is_showing_move_range() -> bool:
    if _squad == null or not _takes_orders() or _squad.movement_complete \
            or VehicleRules.is_immobile(_squad):
        return false
    return not move_available.is_valid() or move_available.call(_squad)


## The outline, in board units, of where `vehicle` could get with `reach` to
## spend on turning and then going straight ahead (or backward, in `reverse`),
## its base's `edge` added.
## Empty if it cannot get anywhere.
static func vehicle_reach(vehicle: SquadState, reach: float, edge := 0.0, reverse := false) -> PackedVector2Array:
    var outline := PackedVector2Array()
    if reach <= 0.01:
        return outline
    var centre := vehicle.board_position
    var cut_off := false
    for i in REACH_POINTS:
        var turned := 360.0 * i / REACH_POINTS
        var ahead := reach - VehicleRules.turn_cost(vehicle, VehicleRules.angle_between(0.0,
            turned + (180.0 if reverse else 0.0)))
        if reverse:
            ahead /= VehicleRules.REVERSE_FACTOR
        if ahead > 0.01 or edge > 0.0:
            outline.append(centre + Vector2.from_angle(deg_to_rad(vehicle.facing_degrees + turned)) \
                * (maxf(ahead, 0.0) + edge))
        elif not cut_off:
            outline.append(centre)
            cut_off = true
    return outline


## The part of a battlefield of `board_size` that `gun` of vehicle `state` can
## fire into, as an outline in board units: its arc, out to its range.
static func gun_field(state: SquadState, gun: WeaponProfile, board_size: Vector2) -> PackedVector2Array:
    var outline := PackedVector2Array()
    var arc := VehicleRules.fire_arc(state, gun)
    var edge := state.get_leader().get_footprint().grown(ShootingRules.reach_of(gun, state))
    if arc < 360.0:
        outline.append(state.board_position)
    for i in REACH_POINTS + 1:
        var turned := arc * (float(i) / REACH_POINTS - 0.5)
        var towards := deg_to_rad(state.facing_degrees + turned)
        outline.append(state.board_position + Vector2.from_angle(towards) * edge.edge_towards(towards))
    var board := PackedVector2Array([Vector2.ZERO, Vector2(board_size.x, 0.0), board_size, Vector2(0.0, board_size.y)])
    var parts := Geometry2D.intersect_polygons(outline, board)
    return parts[0] if not parts.is_empty() else PackedVector2Array()


## How far from the centre of each of its models the selected commander's reach is drawn: a squad
## with a base inside or touching the ring is in reach. 0 if no commander is
## selected.
func command_radius() -> float:
    if _squad == null or not _squad.is_commander() or _squad.get_leader() == null:
        return 0.0
    return _squad.data.rules.commander_range + _squad.get_leader().get_base_radius()


## How far from each model's centre the reach of the selected squad's
## abilities is drawn, as command_radius; 0 if they reach no other squads.
func ability_radius(model: ModelState) -> float:
    if not AbilityRules.helps_others(_squad):
        return 0.0
    return model.get_base_radius() + (AbilityRules.REPAIR_RANGE if AbilityRules.has(_squad, SquadModel.Ability.REPAIR) else AbilityRules.RANGE)


## A dashed line round everything within one of `circles` (centre and radius, in
## board units), as far as it is on the board.
func _draw_help_reach(board: GameBoard, circles: Array) -> void:
    var step := TAU / COMMAND_DASHES
    for circle: Vector3 in circles:
        var centre := Vector2(circle.x, circle.y)
        for i in COMMAND_DASHES:
            var middle := centre + Vector2.from_angle((i + 0.25) * step) * circle.z
            if Rect2(Vector2.ZERO, board.board_size).has_point(middle) and not circles.any(func(other: Vector3) -> bool:
                    return other != circle and middle.distance_to(Vector2(other.x, other.y)) < other.z):
                draw_arc(board.units_to_pixels(centre), circle.z * board.pixels_per_unit, i * step, (i + 0.5) * step, 4,
                    COMMAND_COLOR, 2.0)


func is_showing_rejection() -> bool:
    return _reject_time_left > 0.0


func _ready() -> void:
    set_process(false)
    _above.z_index = 1
    _above.draw.connect(_draw_above)
    add_child(_above)


func _process(delta: float) -> void:
    _reject_time_left = maxf(_reject_time_left - delta, 0.0)
    if _reject_time_left == 0.0:
        set_process(false)
    queue_redraw()


func _on_squad_changed(_state: SquadState) -> void:
    queue_redraw()


## What _draw() shows of a vehicle's end position, on `_above`.
func _draw_above() -> void:
    var board := get_parent() as GameBoard
    if board == null:
        return
    if _move_preview and MovementRules.moves_in(_move_preview.state, phase):
        var state := _move_preview.state
        if not state.is_vehicle() or state.get_leader() == null:
            return
        if _move_preview.blocked_turn:
            _draw_turn(board, state, _move_preview.blocked_turn)
        elif _move_preview_ok and _move_preview.plan:
            var model := state.get_leader()
            _draw_end_hull(board, state, _move_preview.plan.position_of(model), _move_preview.plan.facing,
                PATH_COLOR, _move_preview.plan.reached.get(model.model_id, false))
    elif _turn_preview and _squad and _squad.is_vehicle() and MovementRules.moves_in(_squad, phase):
        _draw_turn(board, _squad, _turn_preview)
    if _preview_plan and phase == TurnManager.Phase.CHARGE and _preview_charger.is_vehicle():
        var model := _preview_charger.get_leader()
        if model and _preview_plan.positions.has(model.model_id):
            var arrives := _preview_plan.contacting.has(model.model_id)
            _draw_end_hull(board, _preview_charger, _preview_plan.positions[model.model_id], _preview_plan.mover_plan.facing,
                PREVIEW_REACH_COLOR if arrives else PREVIEW_SHORT_COLOR, arrives)


## The hull of vehicle `state` standing at `at` and facing `facing`, its ring
## solid or dashed.
func _draw_end_hull(board: GameBoard, state: SquadState, at: Vector2, facing: float, color: Color, solid: bool) -> void:
    var shape := state.get_leader().get_footprint_facing(facing)
    var centre := board.units_to_pixels(at)
    SquadToken.draw_vehicle_facing(_above, centre, shape, board.pixels_per_unit, facing, state.data.vehicle.rear_arc_degrees)
    if solid:
        SquadToken.draw_ring(_above, centre, shape, board.pixels_per_unit, 0.0, color, 2.5)
    else:
        SquadToken.draw_dashed_ring(_above, centre, shape, board.pixels_per_unit, 0.0, color, 2.0, OUT_OF_RANGE_DASHES)


func _draw() -> void:
    _above.queue_redraw()
    var board := get_parent() as GameBoard
    if board == null:
        return
    if _squad and _takes_orders():
        var start := board.units_to_pixels(_squad.turn_start_position)
        var current := board.units_to_pixels(_squad.board_position)
        if is_showing_move_range():
            var radius := _squad.get_remaining_movement() * board.pixels_per_unit
            if _squad.is_vehicle():
                _draw_reach(board, vehicle_reach(_squad, _squad.get_remaining_movement(), 0.0,
                    is_reversing.is_valid() and is_reversing.call(_squad)), RANGE_COLOR, RANGE_EDGE_COLOR)
            else:
                draw_circle(current, radius, RANGE_COLOR)
                draw_circle(current, radius, RANGE_EDGE_COLOR, false, 1.5)
        if start != current and _squad.transport == null:
            draw_circle(start, 3.0, PATH_COLOR)
            draw_line(start, current, PATH_COLOR, 2.0)
    if is_showing_exit():
        _draw_exit(board)
    if command_radius() > 0.0:
        _draw_help_reach(board, _squad.get_living_models().map(func(model: ModelState) -> Vector3:
            return Vector3(model.position.x, model.position.y, command_radius())))
    elif _squad and AbilityRules.helps_others(_squad):
        _draw_help_reach(board, _squad.get_living_models().map(func(model: ModelState) -> Vector3:
            return Vector3(model.position.x, model.position.y, ability_radius(model))))
    if is_showing_charge_reach():
        if _squad.is_vehicle():
            _draw_reach(board, vehicle_reach(_squad, ChargeRules.max_charge_distance(_squad),
                _squad.get_leader().get_footprint().front_reach()), CHARGE_COLOR, CHARGE_EDGE_COLOR)
        for model in _squad.get_living_models():
            if _squad.is_vehicle():
                break
            var centre := board.units_to_pixels(model.position)
            var reach := charge_reach_radius(model) * board.pixels_per_unit
            draw_circle(centre, reach, CHARGE_COLOR)
            draw_circle(centre, reach, CHARGE_EDGE_COLOR, false, 1.5)
        for target in charge_targets():
            for model in target.get_living_models():
                SquadToken.draw_ring(self, board.units_to_pixels(model.position), model.get_footprint(), board.pixels_per_unit,
                    4.0, CHARGE_TARGET_COLOR, 2.0)
    if _squad and _squad.is_vehicle() and phase == TurnManager.Phase.SHOOTING and not _squad.has_run \
            and gun_ready.is_valid():
        var gun: WeaponProfile = gun_ready.call(_squad)
        if gun:
            _draw_reach(board, gun_field(_squad, gun, board.board_size), GUN_COLOR, GUN_EDGE_COLOR)
    var rings := shooting_rings()
    for key in rings:
        var target: SquadState = key
        if target.is_vehicle() and rings[target] == ShootingController.TargetFeedback.IN_RANGE and shoot_zones.is_valid():
            _draw_struck_zones(board, target, shoot_zones.call(_squad, target), 4.0, SHOOT_TARGET_COLOR)
            continue
        for model in target.get_living_models():
            var centre := board.units_to_pixels(model.position)
            if rings[target] == ShootingController.TargetFeedback.IN_RANGE:
                SquadToken.draw_ring(self, centre, model.get_footprint(), board.pixels_per_unit, 4.0, SHOOT_TARGET_COLOR, 2.0)
            else:
                SquadToken.draw_dashed_ring(self, centre, model.get_footprint(), board.pixels_per_unit, 4.0,
                    SHOOT_OUT_OF_RANGE_COLOR, 1.5, OUT_OF_RANGE_DASHES)
    if _declarer:
        _draw_assault_declaration(board)
    if _move_preview and MovementRules.moves_in(_move_preview.state, phase):
        _draw_move_preview(board)
    if _preview_plan and phase == TurnManager.Phase.CHARGE:
        _draw_charge_preview(board)
    if _pending_shot and phase == TurnManager.Phase.SHOOTING:
        for model in _pending_shot.get_living_models():
            SquadToken.draw_ring(self, board.units_to_pixels(model.position), model.get_footprint(), board.pixels_per_unit,
                PENDING_SHOT_MARGIN, PENDING_SHOT_COLOR, 3.0)
    if _reject_time_left > 0.0:
        var p := board.units_to_pixels(_reject_point)
        var color := REJECT_COLOR
        color.a = _reject_time_left / REJECT_DURATION
        draw_line(p + Vector2(-8, -8), p + Vector2(8, 8), color, 3.0)
        draw_line(p + Vector2(-8, 8), p + Vector2(8, -8), color, 3.0)


## True if the selected squad is inside a transport and could get out now.
func is_showing_exit() -> bool:
    return _squad != null and _squad.transport != null and phase == TurnManager.Phase.MOVEMENT \
        and may_get_out.is_valid() and may_get_out.call(_squad)


## Round the transport, how far from it the squad inside may stand; and where it
## would, for the mouse: green, or red if there is not room for all of it.
func _draw_exit(board: GameBoard) -> void:
    var centre := board.units_to_pixels(_squad.transport.board_position)
    var widest := 0.0
    for model in _squad.get_living_models():
        widest = maxf(widest, model.get_base_radius())
    var hull := _squad.transport.get_leader().get_footprint()
    # Its models stand wholly inside this ring: within REACH, plus their own base.
    var reach := (TransportRules.REACH + 2.0 * widest) * board.pixels_per_unit
    SquadToken.draw_base(self, centre, hull, board.pixels_per_unit, reach, RANGE_COLOR)
    SquadToken.draw_ring(self, centre, hull, board.pixels_per_unit, reach, RANGE_EDGE_COLOR, 1.5)
    var mouse := get_local_mouse_position()
    if not exit_preview.is_valid() or not board.get_board_rect().has_point(mouse):
        return
    var plan: TransportRules.Exit = exit_preview.call(_squad, board.pixels_to_units(mouse))
    for model_id in plan.positions:
        var at := board.units_to_pixels(plan.positions[model_id])
        var radius := _squad.get_model(model_id).get_base_radius() * board.pixels_per_unit
        var color := DeploymentLayer.VALID_COLOR if plan.is_complete else DeploymentLayer.INVALID_COLOR
        draw_circle(at, radius, Color(color, 0.25))
        draw_circle(at, radius, color, false, 1.5)


func _unhandled_input(event: InputEvent) -> void:
    if event is InputEventMouseMotion and is_showing_exit():
        queue_redraw()


func _draw_reach(board: GameBoard, outline: PackedVector2Array, fill: Color, edge: Color) -> void:
    if outline.size() < 3:
        return
    var points := PackedVector2Array()
    for point in outline:
        points.append(board.units_to_pixels(point))
    draw_colored_polygon(points, fill)
    points.append(points[0])
    draw_polyline(points, edge, 1.5)


## Draws the ring of vehicle `target`, `margin` pixels outside its base, only
## along the `zones` struck (zone -> number of models), each labelled.
func _draw_struck_zones(board: GameBoard, target: SquadState, zones: Dictionary, margin: float, color: Color) -> void:
    var centre := board.units_to_pixels(target.board_position)
    var shape := target.get_leader().get_footprint()
    var rear := target.data.vehicle.rear_arc_degrees
    var font := ThemeDB.fallback_font
    for zone in zones:
        var is_rear: bool = zone == VehicleRules.Zone.REAR
        var middle := deg_to_rad(target.facing_degrees + (180.0 if is_rear else 0.0))
        draw_polyline(SquadToken.edge_arc(centre, shape, board.pixels_per_unit, margin, rad_to_deg(middle),
            (rear if is_rear else 360.0 - rear) - 6.0), color, 3.0)
        var ring := shape.edge_towards(middle) * board.pixels_per_unit + margin
        var text := VehicleText.zone_label(target, zone)
        var size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, ZONE_FONT_SIZE)
        # Beside the arc, kept on the board and clear of the base.
        var at := centre + Vector2.from_angle(middle) * (ring + 8.0) + Vector2.from_angle(middle) * size / 2.0
        at -= size / 2.0
        at = at.clamp(Vector2(2.0, 2.0), board.get_board_rect().size - size - Vector2(2.0, 2.0))
        draw_rect(Rect2(at - Vector2(3.0, 1.0), size + Vector2(6.0, 2.0)), Color(0.0, 0.0, 0.0, 0.7))
        draw_string(font, at + Vector2(0.0, font.get_ascent(ZONE_FONT_SIZE)), text, HORIZONTAL_ALIGNMENT_LEFT, -1,
            ZONE_FONT_SIZE, color)


func _draw_charge_preview(board: GameBoard) -> void:
    if not _preview_plan.zones_struck.is_empty():
        _draw_struck_zones(board, _preview_target, _preview_plan.zones_struck, PENDING_SHOT_MARGIN, CHARGE_TARGET_COLOR)
    for model in _preview_target.get_living_models():
        if not _preview_plan.zones_struck.is_empty():
            break
        SquadToken.draw_ring(self, board.units_to_pixels(model.position), model.get_footprint(), board.pixels_per_unit,
            PENDING_SHOT_MARGIN, CHARGE_TARGET_COLOR, 3.0)
    for model in _preview_charger.get_living_models():
        if not _preview_plan.positions.has(model.model_id):
            continue
        var path: PackedVector2Array = _preview_plan.paths.get(model.model_id, PackedVector2Array())
        var points := PackedVector2Array()
        for point in path:
            points.append(board.units_to_pixels(point))
        if points.size() >= 2:
            draw_polyline(points, PREVIEW_PATH_COLOR, 2.0)
        var end := board.units_to_pixels(_preview_plan.positions[model.model_id])
        if _preview_charger.is_vehicle():
            continue  # _draw_above()
        var shape := model.get_footprint()
        if _preview_plan.contacting.has(model.model_id):
            SquadToken.draw_ring(self, end, shape, board.pixels_per_unit, 0.0, PREVIEW_REACH_COLOR, 2.5)
        else:
            SquadToken.draw_dashed_ring(self, end, shape, board.pixels_per_unit, 0.0, PREVIEW_SHORT_COLOR, 2.0, OUT_OF_RANGE_DASHES)


## The drag preview: each model's path and projected base in the movement
## colour, the leader's remaining range around it; or, if releasing would not
## move the squad, a red line to the destination and a cross there, and a red
## ring where any model would end too close to an enemy.
func _draw_move_preview(board: GameBoard) -> void:
    var state := _move_preview.state
    var leader := state.get_leader()
    if leader == null:
        return
    var destination := board.units_to_pixels(_move_preview.destination)
    if not _move_preview_ok or _move_preview.plan == null:
        draw_line(board.units_to_pixels(leader.position), destination, REJECT_COLOR, 2.0)
        draw_line(destination + Vector2(-8, -8), destination + Vector2(8, 8), REJECT_COLOR, 3.0)
        draw_line(destination + Vector2(-8, 8), destination + Vector2(8, -8), REJECT_COLOR, 3.0)
        for model in state.get_living_models():
            if _move_preview.too_close.has(model.model_id):
                SquadToken.draw_ring(self, board.units_to_pixels(_move_preview.too_close[model.model_id]), model.get_footprint(),
                    board.pixels_per_unit, 0.0, REJECT_COLOR, 2.5)
        return
    var start := board.units_to_pixels(leader.position)
    var reach := state.get_remaining_movement() * board.pixels_per_unit
    if state.is_vehicle():
        _draw_reach(board, vehicle_reach(state, state.get_remaining_movement(), 0.0, _move_preview.reverse), RANGE_COLOR, RANGE_EDGE_COLOR)
    else:
        draw_circle(start, reach, RANGE_EDGE_COLOR, false, 1.5)
    for model in state.get_living_models():
        var path: PackedVector2Array = _move_preview.paths.get(model.model_id, PackedVector2Array())
        var points := PackedVector2Array()
        for point in path:
            points.append(board.units_to_pixels(point))
        if points.size() >= 2:
            draw_polyline(points, PATH_COLOR, 2.0)
        var end := board.units_to_pixels(_move_preview.plan.position_of(model))
        if state.is_vehicle():
            continue  # _draw_above()
        var shape := model.get_footprint()
        if _move_preview.plan.reached.get(model.model_id, false):
            SquadToken.draw_ring(self, end, shape, board.pixels_per_unit, 0.0, PATH_COLOR, 2.5)
        else:
            SquadToken.draw_dashed_ring(self, end, shape, board.pixels_per_unit, 0.0, PATH_COLOR, 2.0, OUT_OF_RANGE_DASHES)


## Where a turn on the spot would leave vehicle `state`: in the movement colour if
## it can turn all the way, else in red, with a red ring round the model in its way.
func _draw_turn(board: GameBoard, state: SquadState, turn: HullTurn.Sweep) -> void:
    _draw_end_hull(board, state, state.board_position, state.facing_degrees + turn.degrees,
        PATH_COLOR if turn.is_complete else REJECT_COLOR, true)
    if turn.blocker.is_finite() and battle:
        for squad in battle.get_squads():
            for model in squad.get_living_models():
                if model.position == turn.blocker:
                    SquadToken.draw_ring(_above, board.units_to_pixels(model.position), model.get_footprint(),
                        board.pixels_per_unit, 3.0, REJECT_COLOR, 2.5)


## Shows where a turn of the selected vehicle would leave it; null to stop.
func show_turn(turn: HullTurn.Sweep) -> void:
    _turn_preview = turn
    queue_redraw()


## The declaring squad (solid violet rings) and its valid targets (dashed mint
## rings with ticks), living models only.
func _draw_assault_declaration(board: GameBoard) -> void:
    for model in _declarer.get_living_models():
        SquadToken.draw_ring(self, board.units_to_pixels(model.position), model.get_footprint(), board.pixels_per_unit,
            DECLARATION_MARGIN, DECLARER_COLOR, 3.0)
    for target in _declaration_targets:
        for model in target.get_living_models():
            var centre := board.units_to_pixels(model.position)
            var shape := model.get_footprint()
            SquadToken.draw_dashed_ring(self, centre, shape, board.pixels_per_unit, DECLARATION_MARGIN, DECLARE_TARGET_COLOR,
                2.5, OUT_OF_RANGE_DASHES)
            for direction in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
                var radius := shape.edge_towards(direction.angle()) * board.pixels_per_unit + DECLARATION_MARGIN
                draw_line(centre + direction * (radius - 4.0), centre + direction * (radius + 4.0), DECLARE_TARGET_COLOR, 2.5)
