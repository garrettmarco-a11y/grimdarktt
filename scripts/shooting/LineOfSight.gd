extends RefCounted
class_name LineOfSight
## Line-of-sight queries on the battlefield, in board units.
##
## Obstructions are the TerrainMap's line-of-sight polygons plus any extra
## blockers added directly (rectangles or polygons, e.g. in tests). The
## geometry rule is TerrainGeometry.blocks_between: only obstruction crossed
## between the endpoints counts, so models inside blocking terrain can see out
## and be seen. Cover is not part of line of sight.
##
## Models on foot and enemy vehicles never block it. A squad's own side's vehicles
## do (can_see), but for itself and the transport it is in.

var terrain: TerrainMap

## The battlefield whose vehicles are looked at; none if null.
var battle: BattleState

var _blockers: Array[PackedVector2Array] = []


func _init(terrain_map: TerrainMap = null, battlefield: BattleState = null) -> void:
    terrain = terrain_map
    battle = battlefield


func add_blocker(rect: Rect2) -> void:
    add_blocker_polygon(PackedVector2Array([rect.position, Vector2(rect.end.x, rect.position.y),
        rect.end, Vector2(rect.position.x, rect.end.y)]))


func add_blocker_polygon(polygon: PackedVector2Array) -> void:
    _blockers.append(polygon)


func clear_blockers() -> void:
    _blockers.clear()


## True if nothing obstructs the segment from `from` to `to`.
func has_line_of_sight(from: Vector2, to: Vector2) -> bool:
    if terrain and terrain.is_segment_blocked(from, to):
        return false
    for polygon in _blockers:
        if TerrainGeometry.blocks_between(from, to, polygon):
            return false
    return true


## True if a model of `firing` at `from` sees `to`: nothing obstructs the segment,
## and it crosses no other vehicle of `firing`'s player. With no `firing`, only the
## first counts.
func can_see(firing: SquadState, from: Vector2, to: Vector2) -> bool:
    return has_line_of_sight(from, to) and not is_behind_own_vehicle(firing, from, to)


func is_behind_own_vehicle(firing: SquadState, from: Vector2, to: Vector2) -> bool:
    if battle == null or firing == null:
        return false
    var line := Footprint.circle(0.0)
    for other in battle.get_squads():
        if other == firing or other == firing.transport or not other.is_vehicle() or other.get_player() != firing.get_player():
            continue
        for model in other.get_living_models():
            if line.path_hits(from, to, model.get_footprint(), model.position):
                return true
    return false
