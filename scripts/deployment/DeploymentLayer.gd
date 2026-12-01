extends Node2D
class_name DeploymentLayer
## Draws deployment while it runs: both players' deployment zones (the placing
## player's in their colour, the other's dimmed) and a preview of the squad in
## hand under the mouse, its bases green where the placement would be accepted
## and red where it would be refused. Visual only: whether a placement is valid
## comes from the DeploymentController. Draws nothing once deployment is over.
## Must be a direct child of a GameBoard.

const ZONE_FILL_ALPHA := 0.16
const ZONE_DIM_ALPHA := 0.05
const VALID_COLOR := Color(0.4, 0.95, 0.45, 0.9)
const INVALID_COLOR := Color(1.0, 0.3, 0.25, 0.9)

var _deployment: DeploymentController


func bind(deployment: DeploymentController) -> void:
    _deployment = deployment
    deployment.deployment_changed.connect(queue_redraw)
    queue_redraw()


func _process(_delta: float) -> void:
    if _deployment and _deployment.is_deploying():
        queue_redraw()  # follow the mouse


## Fill colour for `player`'s zone now.
func zone_color(player: int) -> Color:
    var active := _deployment != null and _deployment.current_player == player
    return Color(SquadToken.PLAYER_COLORS[player], ZONE_FILL_ALPHA if active else ZONE_DIM_ALPHA)


## Whether the squad in hand could be placed with its leader at `point` (board
## units), as the preview shows it.
func preview_result(point: Vector2) -> DeploymentRules.Result:
    return _deployment.check(point) if _deployment else DeploymentRules.Result.NOT_DEPLOYING


func _draw() -> void:
    var board := get_parent() as GameBoard
    if board == null or _deployment == null or not _deployment.is_deploying():
        return
    for player in [TurnManager.PLAYER_ONE, TurnManager.PLAYER_TWO]:
        var zone := _deployment.zone_for(player)
        if zone.size == Vector2.ZERO:
            continue
        var rect := Rect2(board.units_to_pixels(zone.position), zone.size * board.pixels_per_unit)
        draw_rect(rect, zone_color(player))
        if player == _deployment.current_player:
            draw_rect(rect, Color(SquadToken.PLAYER_COLORS[player], 0.9), false, 2.0)
    var squad := _deployment.get_current_squad()
    var mouse := get_local_mouse_position()
    if squad == null or not board.get_board_rect().has_point(mouse):
        return
    var anchor := board.pixels_to_units(mouse)
    var color := VALID_COLOR if preview_result(anchor) == DeploymentRules.Result.OK else INVALID_COLOR
    var positions := DeploymentRules.formation_positions(squad, anchor)
    for key in positions:
        var model: ModelState = key
        var center := board.units_to_pixels(positions[model])
        var radius := model.get_base_radius() * board.pixels_per_unit
        draw_circle(center, radius, Color(color, 0.25))
        draw_circle(center, radius, color, false, 1.5)
