extends Node2D
class_name DeploymentLayer
## Draws deployment while it runs: both players' deployment zones (the placing
## player's in their colour, the other's dimmed) and a preview of the squad in
## hand under the mouse, turned by the player's formation rotation: its bases
## green where the placement would be accepted, and otherwise the models that
## stand out of the zone, off the board, on another model or on impassable
## terrain red (the rest amber), with an arrow from the formation's centre
## showing its facing. Visual only: whether a placement is valid
## comes from the DeploymentController. Draws nothing once deployment is over.
## When squads arrive later it shows the ground along the edges where the one in
## hand may stand instead of the zones.
## Must be a direct child of a GameBoard.

const ZONE_FILL_ALPHA := 0.16
const ZONE_DIM_ALPHA := 0.05
const ARRIVAL_FILL_ALPHA := 0.3
const VALID_COLOR := Color(0.4, 0.95, 0.45, 0.9)
const INVALID_COLOR := Color(1.0, 0.3, 0.25, 0.9)
## A model that is clear itself while others in the squad are flagged.
const BLOCKED_COLOR := Color(1.0, 0.75, 0.3, 0.9)
const FACING_COLOR := Color(1.0, 1.0, 1.0, 0.85)

## Who plays each seat: the computer's squad in hand has no preview.
var seats := SeatSettings.new()

var _deployment: DeploymentController
## The ground open to the arriving squad in hand, in squares of one unit.
var _open_ground: Array[Rect2] = []


func bind(deployment: DeploymentController) -> void:
    _deployment = deployment
    deployment.deployment_changed.connect(func() -> void:
        _open_ground = _find_open_ground()
        queue_redraw())
    queue_redraw()


func _process(_delta: float) -> void:
    if _deployment and _deployment.is_deploying():
        queue_redraw()  # follow the mouse


func _find_open_ground() -> Array[Rect2]:
    var found: Array[Rect2] = []
    var board := get_parent() as GameBoard
    if board == null or not _deployment.is_arriving():
        return found
    var squad := _deployment.get_current_squad()
    for y in int(board.board_size.y):
        for x in int(board.board_size.x):
            if _deployment.is_open_to_arrivals(squad, Vector2(x + 0.5, y + 0.5)):
                found.append(Rect2(x, y, 1, 1))
    return found


## Fill colour for `player`'s zone now.
func zone_color(player: int) -> Color:
    var active := _deployment != null and _deployment.current_player == player
    return Color(SquadToken.PLAYER_COLORS[player], ZONE_FILL_ALPHA if active else ZONE_DIM_ALPHA)


## Whether the squad in hand could be placed with its leader at `point` (board
## units), as the preview shows it.
func preview_result(point: Vector2) -> DeploymentRules.Result:
    return _deployment.check(point) if _deployment else DeploymentRules.Result.NOT_DEPLOYING


## The colour the preview gives `model`, given the placement's `result` and
## the `flagged` models: VALID_COLOR when the
## placement would be accepted, INVALID_COLOR for a flagged model, and
## BLOCKED_COLOR for a clear model of a refused placement.
func model_color(model: ModelState, result: DeploymentRules.Result, flagged: Dictionary) -> Color:
    if result == DeploymentRules.Result.OK:
        return VALID_COLOR
    return INVALID_COLOR if flagged.has(model) else BLOCKED_COLOR


func _draw() -> void:
    var board := get_parent() as GameBoard
    if board == null or _deployment == null or not _deployment.is_deploying():
        return
    for square in _open_ground:
        draw_rect(Rect2(board.units_to_pixels(square.position), square.size * board.pixels_per_unit),
            Color(SquadToken.PLAYER_COLORS[_deployment.current_player], ARRIVAL_FILL_ALPHA))
    for player in [] if _deployment.is_arriving() else [TurnManager.PLAYER_ONE, TurnManager.PLAYER_TWO]:
        var zone := _deployment.zone_for(player)
        if zone.size == Vector2.ZERO:
            continue
        var rect := Rect2(board.units_to_pixels(zone.position), zone.size * board.pixels_per_unit)
        draw_rect(rect, zone_color(player))
        if player == _deployment.current_player:
            draw_rect(rect, Color(SquadToken.PLAYER_COLORS[player], 0.9), false, 2.0)
    var squad := _deployment.get_current_squad()
    if squad and not _deployment.is_arriving() and _deployment.zone_for_squad(squad) != _deployment.zone_for(_deployment.current_player):
        var wide := _deployment.zone_for_squad(squad)
        draw_dashed_rect(Rect2(board.units_to_pixels(wide.position), wide.size * board.pixels_per_unit),
            Color(SquadToken.PLAYER_COLORS[_deployment.current_player], 0.9))
    var mouse := get_local_mouse_position()
    if squad == null or seats.is_computer(_deployment.current_player) or not board.get_board_rect().has_point(mouse):
        return
    var anchor := board.pixels_to_units(mouse)
    var result := preview_result(anchor)
    var flagged := _deployment.flagged_models(anchor)
    var positions := _deployment.preview_positions(anchor)
    var middle := Vector2.ZERO
    var reach := 0.0
    for key in positions:
        middle += positions[key]
    middle /= maxi(positions.size(), 1)
    for key in positions:
        var model: ModelState = key
        var color := model_color(model, result, flagged)
        var center := board.units_to_pixels(positions[model])
        var shape := model.get_footprint_facing(_deployment.get_facing_degrees())
        SquadToken.draw_base(self, center, shape, board.pixels_per_unit, 0.0, Color(color, 0.25))
        SquadToken.draw_ring(self, center, shape, board.pixels_per_unit, 0.0, color, 1.5)
        if squad.is_vehicle():
            SquadToken.draw_vehicle_facing(self, center, shape, board.pixels_per_unit, _deployment.get_facing_degrees(),
                squad.data.vehicle.rear_arc_degrees)
        reach = maxf(reach, positions[model].distance_to(middle) + shape.front_reach())
    # Facing arrow from the formation's centre, just past its edge.
    var direction := Vector2.RIGHT.rotated(deg_to_rad(_deployment.get_facing_degrees()))
    var start := board.units_to_pixels(middle)
    var tip := board.units_to_pixels(middle + direction * (reach + 0.8))
    draw_line(start, tip, FACING_COLOR, 2.0)
    var side := direction.orthogonal() * 0.35 * board.pixels_per_unit
    var back := tip - direction * 0.5 * board.pixels_per_unit
    draw_colored_polygon(PackedVector2Array([tip, back + side, back - side]), FACING_COLOR)


## The edge of where a squad with forward deployment may stand.
func draw_dashed_rect(rect: Rect2, color: Color) -> void:
    var corners := [rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y)]
    for i in 4:
        draw_dashed_line(corners[i], corners[(i + 1) % 4], color, 2.0, 8.0)
