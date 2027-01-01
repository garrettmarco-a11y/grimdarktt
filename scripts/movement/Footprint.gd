extends RefCounted
class_name Footprint
## The ground one model takes up, as an immutable shape: a circular base, or a
## vehicle's hull, a box with rounded corners. Every rule that measures from, to
## or along a model's edge does it here, so they all agree.
##
## Both shapes are a core grown by `radius` on every side: for a circle the core
## is its centre, for a hull a rectangle turned to the way the vehicle faces. A
## gap between two models is thus the distance between their cores less both
## radii. Positions are the centres, in board units.
##
## Contact and tolerances are ModelPlacement's.

## Points drawn round each corner.
const CORNER_POINTS := 8

## A circle's radius, or the radius of a hull's corners.
var radius := 0.0
## Half the length and half the width of a hull's core; zero for a circle.
var half := Vector2.ZERO
## The way a hull faces, in radians.
var angle := 0.0


static func circle(of_radius: float) -> Footprint:
    var shape := Footprint.new()
    shape.radius = of_radius
    return shape


## A hull `size.x` long and `size.y` wide with corners of `corner` radius, facing
## `facing_degrees`.
static func hull(size: Vector2, corner: float, facing_degrees: float) -> Footprint:
    var shape := Footprint.circle(corner)
    shape.half = size / 2.0 - Vector2(corner, corner)
    shape.angle = deg_to_rad(facing_degrees)
    return shape


func is_round() -> bool:
    return half == Vector2.ZERO


## The same shape facing `facing_degrees`.
func facing(facing_degrees: float) -> Footprint:
    return self if is_round() else _with(radius, deg_to_rad(facing_degrees))


## The same shape with its edge `by` further out.
func grown(by: float) -> Footprint:
    return self if by == 0.0 else _with(radius + by, angle)


func _with(new_radius: float, new_angle: float) -> Footprint:
    var shape := Footprint.circle(new_radius)
    shape.half = half
    shape.angle = new_angle
    return shape


## How far its furthest point is from its centre.
func reach() -> float:
    return radius + half.length()


## How far its nearest edge is from its centre.
func inner_reach() -> float:
    return radius + minf(half.x, half.y)


## How far its front edge is from its centre.
func front_reach() -> float:
    return radius + half.x


## Length and width.
func size() -> Vector2:
    return (half + Vector2(radius, radius)) * 2.0


## How far its edge is from its centre in the direction `towards` (radians).
func edge_towards(towards: float) -> float:
    if is_round():
        return radius
    var way := Vector2.from_angle(towards - angle).abs()
    # Out through the front (or rear), through a side, or round a corner.
    if way.y * (half.x + radius) <= way.x * half.y:
        return (half.x + radius) / way.x
    if way.x * (half.y + radius) <= way.y * half.x:
        return (half.y + radius) / way.y
    var along := way.dot(half)
    return along + sqrt(maxf(along * along - half.length_squared() + radius * radius, 0.0))


# --- Gaps, edge to edge (negative: they overlap) ---

## The gap to `other`: this shape stands at `at`, the other at `other_at`.
func gap(at: Vector2, other: Footprint, other_at: Vector2) -> float:
    if is_round() and other.is_round():
        return at.distance_to(other_at) - radius - other.radius
    return path_gap(at, at, other, other_at)


## The smallest gap to `other`, which stands at `other_at`, as this shape goes
## straight from `from` to `to` without turning.
func path_gap(from: Vector2, to: Vector2, other: Footprint, other_at: Vector2) -> float:
    var between := 0.0
    if other.is_round():
        # As if the other went the opposite way past this one.
        between = _core_to_segment(other_at - from, other_at - to)
    elif is_round():
        between = other._core_to_segment(from - other_at, to - other_at)
    else:
        between = _convex_distance(_swept_core(from - other_at, to - other_at), other._core(Vector2.ZERO))
    return between - radius - other.radius


func gap_to_point(at: Vector2, point: Vector2) -> float:
    return _core_to_segment(point - at, point - at) - radius


## The gap to a polygon's edges and inside.
func gap_to_polygon(at: Vector2, polygon: PackedVector2Array) -> float:
    if TerrainGeometry.is_strictly_inside(polygon, at):
        return -radius
    if is_round():
        return TerrainGeometry.distance_to_polygon(at, polygon) - radius
    return _core_to_edges(_core(at), polygon) - radius


## The gap to the nearest edge of a board of `board_size`, from inside.
func gap_to_edge(at: Vector2, board_size: Vector2) -> float:
    var extent := _extent()
    return minf(minf(at.x, board_size.x - at.x) - extent.x, minf(at.y, board_size.y - at.y) - extent.y)


# --- What movement and placement ask ---

## True if the two overlap (touching is allowed).
func overlaps(at: Vector2, other: Footprint, other_at: Vector2) -> bool:
    if is_round() and other.is_round():
        return ModelPlacement.bases_overlap(at, radius, other_at, other.radius)
    return gap(at, other, other_at) < -ModelPlacement.CONTACT_TOLERANCE


## True if the two are in base contact (ModelPlacement.in_base_contact).
func touches(at: Vector2, other: Footprint, other_at: Vector2) -> bool:
    if is_round() and other.is_round():
        return ModelPlacement.in_base_contact(at, radius, other_at, other.radius)
    return gap(at, other, other_at) <= ModelPlacement.ENGAGEMENT_CONTACT + ModelPlacement.CONTACT_TOLERANCE


## True if going straight from `from` to `to` would overlap `other` anywhere.
func path_hits(from: Vector2, to: Vector2, other: Footprint, other_at: Vector2,
        tolerance := ModelPlacement.CONTACT_TOLERANCE) -> bool:
    if is_round() and other.is_round():
        return ModelPlacement.path_hits_base(from, to, radius, other_at, other.radius, tolerance)
    return path_gap(from, to, other, other_at) < -tolerance


## True if all of it lies in `area` (edges may touch, within `tolerance`).
func is_within(at: Vector2, area: Rect2, tolerance := ModelPlacement.CONTACT_TOLERANCE) -> bool:
    var extent := _extent()
    return at.x >= area.position.x + extent.x - tolerance and at.y >= area.position.y + extent.y - tolerance \
        and at.x <= area.end.x - extent.x + tolerance and at.y <= area.end.y - extent.y + tolerance


func is_on_board(at: Vector2, board_size: Vector2, tolerance := ModelPlacement.CONTACT_TOLERANCE) -> bool:
    if is_round():
        return ModelPlacement.base_on_board(at, radius, board_size, tolerance)
    return is_within(at, Rect2(Vector2.ZERO, board_size), tolerance)


## True if going straight from `from` to `to` (or standing there, if they are
## equal) overlaps the inside of `polygon` by more than `tolerance`.
func sweeps_polygon(from: Vector2, to: Vector2, polygon: PackedVector2Array, tolerance: float) -> bool:
    if is_round():
        return TerrainGeometry.swept_circle_overlaps(from, to, radius, polygon, tolerance)
    if polygon.size() < 3:
        return false
    return TerrainGeometry.is_strictly_inside(polygon, from) \
        or _core_to_edges(_swept_core(from, to), polygon) < radius - tolerance


## The box round everything it covers going straight from `from` to `to`.
func path_bounds(from: Vector2, to: Vector2) -> Rect2:
    var extent := _extent()
    var box := Rect2(from, Vector2.ZERO).expand(to)
    return box.grow_individual(extent.x, extent.y, extent.x, extent.y)


## The direction from its edge out to `point`, a unit vector: straight away from
## the part of it nearest the point.
func normal_towards(at: Vector2, point: Vector2) -> Vector2:
    if is_round():
        return (point - at).normalized()
    var local := (point - at).rotated(-angle)
    return (local - local.clamp(-half, half)).rotated(angle).normalized()


## Its outline round `at`, `margin` further out, for drawing. All lengths times
## `pixels`; `at` and `margin` are in pixels already.
func outline(at: Vector2, pixels := 1.0, margin := 0.0) -> PackedVector2Array:
    var points := PackedVector2Array()
    var corner := radius * pixels + margin
    var signs: Array[Vector2] = [Vector2(1, 1), Vector2(-1, 1), Vector2(-1, -1), Vector2(1, -1)]
    for i in 4:
        var centre := half * signs[i] * pixels
        for j in range(0 if not is_round() or i == 0 else 1, CORNER_POINTS + 1):
            points.append(at + (centre + Vector2.from_angle(PI / 2.0 * (i + float(j) / CORNER_POINTS)) * corner).rotated(angle))
    if is_round():
        points.remove_at(points.size() - 1)  # the first point again
    return points


# --- Cores ---

## Half the width and height of the upright box round it.
func _extent() -> Vector2:
    var c := absf(cos(angle))
    var s := absf(sin(angle))
    return Vector2(half.x * c + half.y * s + radius, half.x * s + half.y * c + radius)


func _core(at: Vector2) -> PackedVector2Array:
    var along := Vector2(half.x, 0.0).rotated(angle)
    var across := Vector2(0.0, half.y).rotated(angle)
    return PackedVector2Array([at + along + across, at - along + across, at - along - across, at + along - across])


func _swept_core(from: Vector2, to: Vector2) -> PackedVector2Array:
    var points := _core(from)
    if from == to:
        return points
    points.append_array(_core(to))
    var around := Geometry2D.convex_hull(points)
    around.remove_at(around.size() - 1)  # the first point again
    return around


## The distance from the core, at the origin, to the segment a-b.
func _core_to_segment(a: Vector2, b: Vector2) -> float:
    if is_round():
        return TerrainGeometry.distance_to_segment(Vector2.ZERO, a, b)
    a = a.rotated(-angle)
    b = b.rotated(-angle)
    var nearest := minf(a.distance_to(a.clamp(-half, half)), b.distance_to(b.clamp(-half, half)))
    if nearest == 0.0 or a == b:
        return nearest
    var corners: Array[Vector2] = [half, Vector2(-half.x, half.y), -half, Vector2(half.x, -half.y)]
    for i in 4:
        if Geometry2D.segment_intersects_segment(a, b, corners[i], corners[(i + 1) % 4]) != null:
            return 0.0
        nearest = minf(nearest, TerrainGeometry.distance_to_segment(corners[i], a, b))
    return nearest


## The distance between two convex polygons, 0 if they meet.
static func _convex_distance(a: PackedVector2Array, b: PackedVector2Array) -> float:
    if Geometry2D.is_point_in_polygon(a[0], b):
        return 0.0
    return _core_to_edges(a, b)


## The distance from convex polygon `core` to the edges of `polygon`, 0 if one
## crosses it or lies inside it.
static func _core_to_edges(core: PackedVector2Array, polygon: PackedVector2Array) -> float:
    if Geometry2D.is_point_in_polygon(polygon[0], core):
        return 0.0
    var nearest := INF
    for i in polygon.size():
        for j in core.size():
            nearest = minf(nearest, TerrainGeometry.segment_distance(polygon[i], polygon[(i + 1) % polygon.size()],
                core[j], core[(j + 1) % core.size()]))
            if nearest == 0.0:
                return 0.0
    return nearest
