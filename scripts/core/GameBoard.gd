@tool
extends Node2D
class_name GameBoard
## The battlefield play area: a bounded rectangle drawn procedurally with a
## measurement grid.
##
## Positions on the board are continuous, in board distance units, with the
## origin at the board's top-left corner. The grid is visual guidance only and
## never constrains positions. This node has no turn or rules logic.

## What the ground looks like: bare, brown dust or grey ash. Drawing only.
enum Ground { PLAIN, DUST, ASH }
const GROUND_COLORS := {Ground.DUST: Color(0.29, 0.23, 0.17), Ground.ASH: Color(0.25, 0.26, 0.27)}

@export var ground := Ground.PLAIN:
    set(value):
        ground = value
        queue_redraw()
## Board size in board distance units. Placeholder until the project lead
## sets the battlefield dimensions.
@export var board_size := Vector2(48.0, 32.0):
    set(value):
        board_size = value
        queue_redraw()
## Pixels drawn per board distance unit. Placeholder until the unit scale is set.
@export_range(1.0, 100.0, 0.5) var pixels_per_unit := 20.0:
    set(value):
        pixels_per_unit = value
        queue_redraw()
## Spacing of the faint grid lines, in board distance units.
@export_range(0.25, 24.0, 0.25) var minor_grid_step := 3.0:
    set(value):
        minor_grid_step = value
        queue_redraw()
## Spacing of the stronger grid lines, in board distance units.
@export_range(0.25, 24.0, 0.25) var major_grid_step := 6.0:
    set(value):
        major_grid_step = value
        queue_redraw()

@export_group("Colors")
@export var surface_color := Color(0.16, 0.15, 0.12):
    set(value):
        surface_color = value
        queue_redraw()
@export var minor_grid_color := Color(1.0, 1.0, 1.0, 0.04):
    set(value):
        minor_grid_color = value
        queue_redraw()
@export var major_grid_color := Color(1.0, 1.0, 1.0, 0.12):
    set(value):
        major_grid_color = value
        queue_redraw()
@export var border_color := Color(0.62, 0.52, 0.34):
    set(value):
        border_color = value
        queue_redraw()
@export var border_width := 3.0:
    set(value):
        border_width = value
        queue_redraw()


## The playable area in this node's local pixel coordinates.
func get_board_rect() -> Rect2:
    return Rect2(Vector2.ZERO, units_to_pixels(board_size))


func units_to_pixels(units: Vector2) -> Vector2:
    return units * pixels_per_unit


func pixels_to_units(pixels: Vector2) -> Vector2:
    return pixels / pixels_per_unit


## True if `point` (in board distance units) lies on or inside the board edge.
func contains_point(point: Vector2) -> bool:
    return point.x >= 0.0 and point.y >= 0.0 and point.x <= board_size.x and point.y <= board_size.y


## Positions of interior grid lines along an axis of `length`, in board units.
## The board edges are excluded; they are drawn as the border.
static func grid_line_positions(step: float, length: float) -> PackedFloat32Array:
    var positions := PackedFloat32Array()
    if step <= 0.0:
        return positions
    var count := int(floor(length / step + 0.0001))
    for i in range(1, count + 1):
        var line_pos := i * step
        if line_pos < length - 0.0001:
            positions.append(line_pos)
    return positions


## The ground's main colour.
func ground_color() -> Color:
    return GROUND_COLORS.get(ground, surface_color)


## A closed shape of `corners` points about `radius` from `at`, each up to
## `roughness` of it nearer or farther.
static func rough_circle(scatter: RandomNumberGenerator, at: Vector2, radius: float, corners: int,
        roughness: float) -> PackedVector2Array:
    var shape := PackedVector2Array()
    var turn := scatter.randf() * TAU
    for i in corners:
        shape.append(at + Vector2.from_angle(turn + TAU * i / corners) * radius \
            * scatter.randf_range(1.0 - roughness, 1.0 + roughness))
    return shape


## Faint patches, with ripples in dust and cracks in ash, always the same ones.
## Nothing reaches past the board's edge.
func _draw_ground() -> void:
    var scatter := RandomNumberGenerator.new()
    scatter.seed = 7
    var color := ground_color()
    var edge := PackedVector2Array([Vector2.ZERO, Vector2(board_size.x, 0.0), board_size, Vector2(0.0, board_size.y)])
    draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE * pixels_per_unit)
    for i in roundi(board_size.x * board_size.y / 9.0):
        var patch := rough_circle(scatter, Vector2(scatter.randf(), scatter.randf()) * board_size,
            scatter.randf_range(0.25, 1.4), 10, 0.4)
        var shade := color.lightened(scatter.randf_range(0.0, 0.05)) if i % 2 else color.darkened(scatter.randf_range(0.0, 0.12))
        for inside in Geometry2D.intersect_polygons(patch, edge):
            draw_colored_polygon(inside, shade)
    for i in roundi(board_size.x * board_size.y / 50.0):
        var at := Vector2(scatter.randf(), scatter.randf()) * board_size
        var line := PackedVector2Array()
        if ground == Ground.DUST:
            for step in 9:
                line.append(at + Vector2.from_angle(-2.0 + step * 0.11) * 2.2)
        else:
            for step in 5:
                line.append(at)
                at += Vector2(scatter.randf_range(-1.1, 1.1), scatter.randf_range(-1.1, 1.1))
        for i_part in Geometry2D.intersect_polyline_with_polygon(line, edge):
            draw_polyline(i_part, color.lightened(0.09) if ground == Ground.DUST else color.darkened(0.3), 0.06, true)
    draw_set_transform(Vector2.ZERO)


func _draw() -> void:
    var rect := get_board_rect()
    draw_rect(rect, ground_color())
    if ground != Ground.PLAIN:
        _draw_ground()
    _draw_grid(minor_grid_step, minor_grid_color, major_grid_step)
    _draw_grid(major_grid_step, major_grid_color, 0.0)
    draw_rect(rect, border_color, false, border_width)


## Draws grid lines every `step` units, skipping lines that fall on `skip_step`.
func _draw_grid(step: float, color: Color, skip_step: float) -> void:
    var size := get_board_rect().size
    for x in grid_line_positions(step, board_size.x):
        if not _is_multiple(x, skip_step):
            var px := x * pixels_per_unit
            draw_line(Vector2(px, 0.0), Vector2(px, size.y), color)
    for y in grid_line_positions(step, board_size.y):
        if not _is_multiple(y, skip_step):
            var py := y * pixels_per_unit
            draw_line(Vector2(0.0, py), Vector2(size.x, py), color)


static func _is_multiple(value: float, step: float) -> bool:
    if step <= 0.0:
        return false
    var ratio := value / step
    return absf(ratio - roundf(ratio)) < 0.0001
