extends Node2D
class_name TerrainLayer
## Draws the battlefield's terrain from the TerrainMap, beneath the movement
## overlay and squad tokens. Visual only: it owns no terrain data or rules.
##
## Each piece is drawn by its TerrainPiece.kind, in muted colours, to the exact
## outline its rules use; only shadows fall outside it. A PLAIN piece, or one
## whose kind needs an outline it lacks, is drawn as bare outlines of its
## polygons. Everything is measured in board units, so it looks the same at any
## GameBoard.pixels_per_unit. Must be a direct child of a GameBoard.

const FOOTPRINT_COLORS := [Color(0.55, 0.5, 0.35, 0.22), Color(0.35, 0.6, 0.3, 0.32), Color(0.2, 0.38, 0.22, 0.5)]
const OUTLINE_COLOR := Color(0.85, 0.8, 0.6, 0.6)
const BLOCKER_COLOR := Color(0.08, 0.08, 0.09, 0.7)
const BLOCKER_OUTLINE := Color(0.5, 0.5, 0.55, 0.9)
const IMPASSABLE_COLOR := Color(0.85, 0.25, 0.2, 0.9)
const SHADOW := Color(0.0, 0.0, 0.0, 0.45)
const BARRICADE := Color(0.78, 0.66, 0.44)
const BARRICADE_TOP := Color(0.92, 0.82, 0.6)
const RUIN_FLOOR := Color(0.33, 0.33, 0.35)
const RUIN_WALL := Color(0.62, 0.62, 0.65)
const RUIN_WALL_TOP := Color(0.78, 0.78, 0.8)
const BLOCK_SIDE := Color(0.1, 0.1, 0.12)
const BLOCK_EDGE := Color(0.4, 0.36, 0.34)
const BLOCK_TOP := Color(0.5, 0.46, 0.43)
const BLOCK_RIM := Color(0.66, 0.61, 0.56)
const SCRUB_GROUND := Color(0.25, 0.29, 0.15)
const SCRUB_SHADE := Color(0.13, 0.17, 0.08)
const SCRUB_LEAF := Color(0.38, 0.47, 0.22)
## Share of a ruin's wall that has fallen.
const FALLEN_WALL := 0.28

var _terrain: TerrainMap
## Scatters stones, leaves and gaps; seeded by each piece's place, so a
## battlefield always looks the same.
var _scatter := RandomNumberGenerator.new()


func bind(terrain: TerrainMap) -> void:
    _terrain = terrain
    queue_redraw()


func _draw() -> void:
    var board := get_parent() as GameBoard
    if board == null or _terrain == null:
        return
    for placed in _terrain.get_placed():
        _scatter.seed = hash(outline_of(placed))
        _draw_piece(board, placed)
    draw_set_transform(Vector2.ZERO)


## The outline `placed` is drawn to: its footprint, or what blocks the way or
## the view if it has none.
static func outline_of(placed: TerrainMap.Placed) -> PackedVector2Array:
    for polygon in [placed.footprint, placed.impassable_area, placed.los_blocker]:
        if polygon.size() >= 3:
            return polygon
    return PackedVector2Array()


func _draw_piece(board: GameBoard, placed: TerrainMap.Placed) -> void:
    var outline := outline_of(placed)
    var earth := board.ground_color()
    _place(board)
    if outline.size() < 3:
        return
    match placed.piece.kind:
        TerrainPiece.Kind.BARRICADE:
            _draw_barricade(board, outline)
        TerrainPiece.Kind.RUINS:
            _draw_ruins(board, outline)
        TerrainPiece.Kind.SOLID_BLOCK:
            _draw_solid_block(board, outline)
        TerrainPiece.Kind.CRATER:
            draw_colored_polygon(outline, earth.lightened(0.25))
            draw_colored_polygon(_shrunk(outline, 0.25), earth.darkened(0.35))
            draw_colored_polygon(_moved(_shrunk(outline, 0.6), Vector2(0.1, 0.1)), earth.darkened(0.6))
        TerrainPiece.Kind.SCRUBLAND:
            _draw_scrubland(outline)
        TerrainPiece.Kind.ROUGH_GROUND:
            draw_colored_polygon(outline, earth.darkened(0.35))
            for i in 40:
                _draw_stone(_point_in(_shrunk(outline, 0.25)), _scatter.randf_range(0.075, 0.22), earth.lightened(0.14))
        _:
            _draw_plain(placed)


## A row of short segments along the outline's longer axis.
func _draw_barricade(board: GameBoard, outline: PackedVector2Array) -> void:
    var from := (outline[0] + outline[3]) / 2.0
    var to := (outline[1] + outline[2]) / 2.0
    var thickness := outline[0].distance_to(outline[3])
    var segments := maxi(roundi(from.distance_to(to) / 0.8), 1)
    var length := from.distance_to(to) / segments
    var box := Rect2(-length / 2.0 + 0.02, -thickness / 2.0, length - 0.04, thickness)
    for i in segments:
        var middle := from.lerp(to, (i + 0.5) / segments)
        _draw_beam(board, middle, (to - from).angle(), box, BARRICADE, BARRICADE_TOP)
    _place(board)


## A floor with rubble, and what is left of the walls just inside its edge.
func _draw_ruins(board: GameBoard, outline: PackedVector2Array) -> void:
    draw_colored_polygon(outline, RUIN_FLOOR)
    for i in 12:
        _draw_stone(_point_in(_shrunk(outline, 0.7)), _scatter.randf_range(0.1, 0.3),
            RUIN_FLOOR.darkened(0.25) if i % 2 else RUIN_FLOOR.lightened(0.18))
    var walls := _shrunk(outline, 0.2)
    for i in walls.size():
        var from := walls[i]
        var to := walls[(i + 1) % walls.size()]
        var pieces := maxi(int(from.distance_to(to) / 0.7), 1)
        var length := from.distance_to(to) / pieces
        for j in pieces:
            if _scatter.randf() >= FALLEN_WALL:
                _draw_beam(board, from.lerp(to, (j + 0.5) / pieces), (to - from).angle(),
                    Rect2(-length / 2.0, -0.2, length, 0.4), RUIN_WALL, RUIN_WALL_TOP)
    _place(board)


## A raised slab with sloping sides.
func _draw_solid_block(board: GameBoard, outline: PackedVector2Array) -> void:
    _place(board, Vector2(0.25, 0.35))
    draw_colored_polygon(outline, SHADOW)
    _place(board)
    var top := _shrunk(outline, 0.4)
    draw_colored_polygon(outline, BLOCK_SIDE)
    draw_colored_polygon(_shrunk(outline, 0.12), BLOCK_EDGE)
    draw_colored_polygon(top, BLOCK_TOP)
    for corner in outline:
        var nearest := top[0]
        for point in top:
            if corner.distance_to(point) < corner.distance_to(nearest):
                nearest = point
        draw_line(corner, nearest, BLOCK_SIDE, 0.075, true)
    top.append(top[0])
    draw_polyline(top, BLOCK_RIM, 0.06, true)


func _draw_scrubland(outline: PackedVector2Array) -> void:
    draw_colored_polygon(outline, SCRUB_GROUND)
    var inside := _shrunk(outline, 0.45)
    for i in 34:
        var at := _point_in(inside)
        _draw_stone(at + Vector2(0.07, 0.1), _scatter.randf_range(0.2, 0.32), SCRUB_SHADE)
        _draw_stone(at, _scatter.randf_range(0.15, 0.34), SCRUB_LEAF.darkened(_scatter.randf() * 0.25))


## Bare outlines: a tint for cover, dashes for difficult ground, dark where it
## blocks the view and red where nobody may enter.
func _draw_plain(placed: TerrainMap.Placed) -> void:
    if placed.los_blocker.size() >= 3:
        draw_colored_polygon(placed.los_blocker, BLOCKER_COLOR)
        _draw_outline(placed.los_blocker, BLOCKER_OUTLINE, false)
    if placed.footprint.size() >= 3:
        draw_colored_polygon(placed.footprint, FOOTPRINT_COLORS[placed.piece.cover])
        _draw_outline(placed.footprint, OUTLINE_COLOR, placed.piece.difficult)
    if placed.impassable_area.size() >= 3:
        _draw_outline(placed.impassable_area, IMPASSABLE_COLOR, false, 0.125)


func _draw_outline(polygon: PackedVector2Array, color: Color, dashed: bool, width := 0.075) -> void:
    for i in polygon.size():
        var a := polygon[i]
        var b := polygon[(i + 1) % polygon.size()]
        if dashed:
            draw_dashed_line(a, b, color, width, 0.3)
        else:
            draw_line(a, b, color, width)


## A beam seen from above, `box` turned by `angle` about `at`, with a lit edge
## and a shadow.
func _draw_beam(board: GameBoard, at: Vector2, angle: float, box: Rect2, color: Color, lit: Color) -> void:
    _place(board, at + Vector2(0.12, 0.17), angle)
    draw_rect(box, SHADOW)
    _place(board, at, angle)
    draw_rect(box, color)
    draw_rect(Rect2(box.position, Vector2(box.size.x, box.size.y * 0.33)), lit)


func _draw_stone(at: Vector2, radius: float, color: Color) -> void:
    draw_colored_polygon(GameBoard.rough_circle(_scatter, at, radius, 7, 0.25), color)


## Draws in board units from here on, with the origin at `at` and turned.
func _place(board: GameBoard, at := Vector2.ZERO, angle := 0.0) -> void:
    draw_set_transform(board.units_to_pixels(at), angle, Vector2.ONE * board.pixels_per_unit)


## A random point in `polygon`.
func _point_in(polygon: PackedVector2Array) -> Vector2:
    var box := Rect2(polygon[0], Vector2.ZERO)
    for point in polygon:
        box = box.expand(point)
    for i in 60:
        var at := box.position + box.size * Vector2(_scatter.randf(), _scatter.randf())
        if Geometry2D.is_point_in_polygon(at, polygon):
            return at
    return box.get_center()


## `polygon` with every edge moved in by `distance`; itself if nothing is left.
static func _shrunk(polygon: PackedVector2Array, distance: float) -> PackedVector2Array:
    var inner := Geometry2D.offset_polygon(polygon, -distance, Geometry2D.JOIN_MITER)
    return inner[0] if not inner.is_empty() else polygon


static func _moved(polygon: PackedVector2Array, by: Vector2) -> PackedVector2Array:
    var moved := PackedVector2Array()
    for point in polygon:
        moved.append(point + by)
    return moved
