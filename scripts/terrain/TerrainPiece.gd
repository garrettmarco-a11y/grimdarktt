extends Resource
class_name TerrainPiece
## One kind of terrain. Every property is independent: none is implied by
## another or by a terrain category. Each of the three polygons is optional and
## separately editable; a piece may reuse the same coordinates in several.
##
##   - footprint: area a model stands in (inclusive boundary). Provides cover
##     and difficult movement. Empty means no footprint. Footprints of placed
##     pieces may touch but never overlap (enforced by TerrainMap).
##   - los_blocker: geometry that obstructs line of sight. Empty means none.
##   - impassable_area: area models may not move through. Empty means none.
##   - difficult: movement through the footprint's interior costs double.
##   - cover: protection from shooting for models in the footprint; a piece
##     without a footprint gives no cover.
##   - covers_behind: models are also protected when the shot crosses the
##     footprint on its way to them (TerrainRules.shot_cover).
##   - bars_vehicles: a vehicle may not enter the footprint unless it has the
##     Ruin Walker trait (VehicleProfile.is_ruin_walker).
##   - can_be_skimmed: a vehicle that skims (VehicleProfile.skims) does not pay
##     for its difficult ground.
##   - kind and summary: how it is drawn (TerrainLayer) and described to the
##     player. They decide nothing.
## Polygons are in local board units around the placement point.

enum Cover { NONE, LIGHT, HEAVY }
## PLAIN is drawn as bare outlines of its polygons.
enum Kind { PLAIN, BARRICADE, RUINS, SOLID_BLOCK, CRATER, SCRUBLAND, ROUGH_GROUND }

@export var terrain_name: String = ""
@export var kind := Kind.PLAIN
## One short line on what it does, for the label beside the mouse.
@export var summary := ""
@export var footprint := PackedVector2Array()
@export var los_blocker := PackedVector2Array()
@export var impassable_area := PackedVector2Array()
@export var difficult := false
@export var cover := Cover.NONE
@export var covers_behind := false
@export var bars_vehicles := false
@export var can_be_skimmed := false


static func cover_name(value: Cover) -> String:
    return ["None", "Light", "Heavy"][value]
