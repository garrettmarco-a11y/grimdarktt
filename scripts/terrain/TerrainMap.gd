extends RefCounted
class_name TerrainMap
## The battlefield's placed terrain (runtime, static for the battle) and its
## geometry queries, in board units. Independent of BattleState and of any
## visual node; rules and views receive it by injection.
##
## Footprints may never overlap (touching edges or vertices is allowed). A
## configuration with overlapping footprints is rejected whole, and add()
## refuses a piece that would overlap; `errors` explains why. Line-of-sight
## geometry may overlap anything.


## One placed piece with its polygons in board coordinates.
class Placed:
    var piece: TerrainPiece
    var footprint := PackedVector2Array()
    var los_blocker := PackedVector2Array()
    var impassable_area := PackedVector2Array()
    ## Boxes that hold the footprint and the impassable area, so that paths
    ## well away from them can be passed over quickly.
    var footprint_bounds := Rect2()
    var impassable_bounds := Rect2()


## Why a configuration or piece was refused; empty while the map is valid.
var errors := PackedStringArray()

var _placed: Array[Placed] = []
## This map as each kind of vehicle meets it, once asked for (vehicle_view).
var _vehicle_views := {}

## Far above any rounding or tolerance in TerrainGeometry, so that a path
## outside a piece's bounds is certain not to touch the piece.
const BOUNDS_MARGIN := 0.05


## Builds the map from `setups`. If any two footprints overlap, the whole
## configuration is rejected: the map stays empty and `errors` names every
## overlapping pair.
func _init(setups: Array[TerrainSetup] = []) -> void:
    var candidates: Array[Placed] = []
    var labels := PackedStringArray()
    for i in setups.size():
        var setup := setups[i]
        if setup and setup.piece:
            candidates.append(_place(setup.piece, setup.position, deg_to_rad(setup.rotation_degrees)))
            labels.append("setup #%d %s at %s" % [i, _name_of(setup.piece), setup.position])
    for i in candidates.size():
        for j in range(i + 1, candidates.size()):
            if TerrainGeometry.polygons_overlap(candidates[i].footprint, candidates[j].footprint):
                _refuse("%s and %s" % [labels[i], labels[j]])
    if errors.is_empty():
        _placed = candidates


func is_valid() -> bool:
    return errors.is_empty()


## Places `piece` with its local origin at `position`, rotated `rotation`
## radians. Refused (returns false, map unchanged) if its footprint would
## overlap one already placed.
func add(piece: TerrainPiece, position := Vector2.ZERO, rotation := 0.0) -> bool:
    var placed := _place(piece, position, rotation)
    for other in _placed:
        if TerrainGeometry.polygons_overlap(placed.footprint, other.footprint):
            _refuse("%s at %s and placed %s" % [_name_of(piece), position, _name_of(other.piece)])
            return false
    _placed.append(placed)
    _vehicle_views.clear()
    return true


## The same terrain for a vehicle. If it is `barred` from pieces that bar
## vehicles, their footprints are impassable as well; if it `skims`, pieces that
## can be skimmed are not difficult. Movement and placement use it in place of
## this map (TerrainRules.for_squad).
func vehicle_view(barred := true, skims := false) -> TerrainMap:
    if not barred and not skims:
        return self
    var key := [barred, skims]
    if not _vehicle_views.has(key):
        var view := TerrainMap.new()
        for placed in _placed:
            var is_barred: bool = barred and placed.piece.bars_vehicles
            var is_skimmed: bool = skims and placed.piece.difficult and placed.piece.can_be_skimmed
            var seen := placed
            if is_barred or is_skimmed:
                seen = Placed.new()
                seen.piece = placed.piece
                seen.footprint = placed.footprint
                seen.los_blocker = placed.los_blocker
                seen.impassable_area = placed.footprint if is_barred else placed.impassable_area
                seen.footprint_bounds = placed.footprint_bounds
                seen.impassable_bounds = placed.footprint_bounds if is_barred else placed.impassable_bounds
            if is_skimmed:
                seen.piece = placed.piece.duplicate()
                seen.piece.difficult = false
            view._placed.append(seen)
        _vehicle_views[key] = view
    return _vehicle_views[key]


func get_placed() -> Array[Placed]:
    return _placed


## Pieces whose footprint contains `point` (boundary included). Footprints
## never overlap, so this is at most one piece, or two or more only exactly on
## a boundary they share.
func pieces_at(point: Vector2) -> Array[TerrainPiece]:
    var pieces: Array[TerrainPiece] = []
    for placed in _placed:
        if TerrainGeometry.contains_point(placed.footprint, point):
            pieces.append(placed.piece)
    return pieces


## The piece the player sees at `point`: the one whose footprint, impassable
## area or line-of-sight geometry contains it, or null.
func piece_drawn_at(point: Vector2) -> TerrainPiece:
    for placed in _placed:
        for polygon in [placed.footprint, placed.impassable_area, placed.los_blocker]:
            if TerrainGeometry.contains_point(polygon, point):
                return placed.piece
    return null


## Cover for a model at `point`: that of the footprint containing it, or NONE.
## Boundary convention: a point exactly on a boundary shared by touching
## footprints takes the less protective of their covers.
func cover_at(point: Vector2) -> TerrainPiece.Cover:
    var pieces := pieces_at(point)
    if pieces.is_empty():
        return TerrainPiece.Cover.NONE
    var cover := pieces[0].cover
    for piece in pieces:
        cover = mini(cover, piece.cover) as TerrainPiece.Cover
    return cover


## Cover for a model at `to` from a shot fired from `from` by a model with base
## `shape`: the best of that of the footprint it stands in (cover_at) and
## those of the pieces the shot crosses on its way that cover what is behind
## them. A piece the shooter stands in, or whose edge is within `reach` of its
## base, covers nobody behind it: the shooter fires over it.
func cover_from(from: Vector2, to: Vector2, shape: Footprint, reach: float) -> TerrainPiece.Cover:
    var best := cover_at(to)
    var path := Rect2(from, Vector2.ZERO).expand(to)
    for placed in _placed:
        var piece := placed.piece
        if not piece.covers_behind or piece.cover <= best or placed.footprint.size() < 3 \
                or not placed.footprint_bounds.intersects(path, true):
            continue
        if TerrainGeometry.interior_intervals(from, to, placed.footprint).is_empty() \
                or TerrainGeometry.contains_point(placed.footprint, from):
            continue
        if shape.gap_to_polygon(from, placed.footprint) > reach + TerrainGeometry.EPSILON:
            best = piece.cover
    return best


## True if any line-of-sight geometry obstructs the segment from `from` to `to`.
## Only geometry crossed between the endpoints counts: the stretch of a
## polygon that contains an endpoint is ignored, so a model inside terrain can
## see out and be seen, and two models inside the same terrain see each other.
## Grazing a vertex or running along an edge does not obstruct.
func is_segment_blocked(from: Vector2, to: Vector2) -> bool:
    for placed in _placed:
        if TerrainGeometry.blocks_between(from, to, placed.los_blocker):
            return true
    return false


## Movement cost of a straight move from `from` to `to`: distance outside
## difficult terrain costs 1 per board unit, distance inside it costs 2.
## Footprints cannot overlap; merging only joins pieces that touch.
func movement_cost(from: Vector2, to: Vector2) -> float:
    var length := from.distance_to(to)
    var inside: Array[Vector2] = []
    var path := Rect2(from, Vector2.ZERO).expand(to)
    for placed in _placed:
        if placed.piece.difficult and placed.footprint_bounds.intersects(path, true):
            inside.append_array(TerrainGeometry.interior_intervals(from, to, placed.footprint))
    return length * (1.0 + TerrainGeometry.total_length(TerrainGeometry.merge_intervals(inside)))


## True if a straight move from `from` to `to` passes through the interior of
## any impassable area. Only impassable_area counts; footprints and
## line-of-sight geometry never block movement. Touching a vertex or running
## along an edge is not crossing.
func crosses_impassable(from: Vector2, to: Vector2) -> bool:
    for placed in _placed:
        if not TerrainGeometry.interior_intervals(from, to, placed.impassable_area).is_empty():
            return true
    return false


## True if a model base of `radius` swept from `from` to `to` (or standing at
## `from` when they are equal) overlaps any impassable_area. Touching is fine,
## within `tolerance` for float rounding (ModelPlacement.CONTACT_TOLERANCE by
## default, the same allowance as base-to-base contact; 0 for exact contact).
func base_crosses_impassable(from: Vector2, to: Vector2, radius: float,
        tolerance := ModelPlacement.CONTACT_TOLERANCE) -> bool:
    var swept := Rect2(from, Vector2.ZERO).expand(to).grow(radius)
    for placed in _placed:
        if placed.impassable_bounds.intersects(swept, true) \
                and TerrainGeometry.swept_circle_overlaps(from, to, radius, placed.impassable_area, tolerance):
            return true
    return false


## The same for a base or hull of any `shape`.
func is_impassable_for(shape: Footprint, from: Vector2, to: Vector2,
        tolerance := ModelPlacement.CONTACT_TOLERANCE) -> bool:
    if shape.is_round():
        return base_crosses_impassable(from, to, shape.radius, tolerance)
    var swept := shape.path_bounds(from, to)
    return _placed.any(func(placed: Placed) -> bool:
        return placed.impassable_bounds.intersects(swept, true) \
            and shape.sweeps_polygon(from, to, placed.impassable_area, tolerance))


## The impassable areas that may reach into `box`.
func impassable_near(box: Rect2) -> Array[PackedVector2Array]:
    var areas: Array[PackedVector2Array] = []
    for placed in _placed:
        if placed.impassable_area.size() >= 3 and placed.impassable_bounds.intersects(box, true):
            areas.append(placed.impassable_area)
    return areas


## The point on any impassable_area's boundary nearest `point`, or null if
## there is no impassable terrain.
func nearest_impassable_point(point: Vector2) -> Variant:
    var best = null
    for placed in _placed:
        var polygon := placed.impassable_area
        for i in polygon.size():
            var candidate := Geometry2D.get_closest_point_to_segment(point, polygon[i], polygon[(i + 1) % polygon.size()])
            if best == null or point.distance_to(candidate) < point.distance_to(best):
                best = candidate
    return best


func _place(piece: TerrainPiece, position: Vector2, rotation: float) -> Placed:
    var placed := Placed.new()
    placed.piece = piece
    placed.footprint = TerrainGeometry.transform_polygon(piece.footprint, position, rotation)
    placed.los_blocker = TerrainGeometry.transform_polygon(piece.los_blocker, position, rotation)
    placed.impassable_area = TerrainGeometry.transform_polygon(piece.impassable_area, position, rotation)
    placed.footprint_bounds = _bounds(placed.footprint)
    placed.impassable_bounds = _bounds(placed.impassable_area)
    return placed


## A box around `polygon`, a little larger than it.
static func _bounds(polygon: PackedVector2Array) -> Rect2:
    if polygon.is_empty():
        return Rect2()
    var box := Rect2(polygon[0], Vector2.ZERO)
    for point in polygon:
        box = box.expand(point)
    return box.grow(BOUNDS_MARGIN)


func _refuse(conflict: String) -> void:
    var message := "Terrain footprints overlap: %s. Move, resize or rotate one so they share no area (touching edges is allowed)." % conflict
    errors.append(message)
    push_error(message)


static func _name_of(piece: TerrainPiece) -> String:
    return "'%s'" % (piece.terrain_name if piece.terrain_name != "" else "unnamed")
