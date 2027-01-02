extends RefCounted
class_name UnitArt
## Draws one model of a unit as it looks on the battlefield: its base with a figure
## on it (the art view) or a white symbol (the tactical view). Drawing only.

## Every unit that has drawings, by SquadData.art.
const UNITS: Array[StringName] = [
    &"compliance_troopers", &"recon_team", &"suppression_team", &"kill_team_officer", &"iso_frame", &"elite_iso_frame",
    &"armored_carrier", &"hto_tank",
    &"enclave_warband", &"dust_riders", &"frame_crew", &"linked_cyborg", &"alter_frame", &"elite_alter_frame",
    &"blade_frame", &"long_range_frame", &"speeder_harasser", &"speeder_hunter", &"raider_truck", &"gangsters",
    &"pressure_born", &"hydroids", &"acid_gardeners", &"chrysalids", &"command_squad", &"perfected_body", &"armored_walker",
    &"grown_hull",
    &"tribal_levy", &"ambushers", &"machine_breakers", &"hunters", &"lone_hero", &"council_of_elders", &"war_wagon",
    &"line_squad", &"assault_squad", &"support_squad", &"plain_walker", &"transport", &"tank",
]
## The ground inside a figure's ring.
const INNER := Color(0.17, 0.16, 0.15)
const LEADER_COLOR := Color(1.0, 0.95, 0.8)
## Figures on foot are drawn this much larger, so that they fill their small bases.
const SMALL_BASE := 0.9
const SMALL_SCALE := 1.2
## How far past a round base (in radii) and a hull (in board units) a gun or a limb may reach.
const ROUND_REACH := 1.65
const HULL_REACH := 0.2


## What one model looks like. Two models with the same key share one drawing.
class Look extends RefCounted:
    var unit: StringName
    var player := 1
    ## 0 for a squad's first model, 1 to 3 for the others.
    var variant := 0
    ## Ringed as its squad's leader.
    var is_leader := false
    var is_tactical := false
    ## The special weapons it carries (SquadModel.special_weapons).
    var weapons: Array[StringName] = []
    var shape: Footprint
    ## The worse armor behind a vehicle, in degrees; 0 for none.
    var rear_arc := 0.0
    ## Where UnitAtlas keeps the drawing.
    var region := Rect2()

    func key() -> String:
        return "%s %d %d %s %s %s" % [unit, player, variant, is_leader, is_tactical, ",".join(weapons)]

    ## Half the size of the drawing, in board units.
    func reach() -> Vector2:
        return Vector2.ONE * shape.radius * ROUND_REACH if shape.is_round() else shape.size() / 2.0 + Vector2.ONE * HULL_REACH


static func has_art(unit: StringName) -> bool:
    return unit in UNITS


## The look of `model`, a living model of `squad`, or null if the unit has no drawings.
static func look_of(squad: SquadState, model: ModelState, is_tactical: bool) -> Look:
    if not has_art(squad.data.art):
        return null
    var look := Look.new()
    look.unit = squad.data.art
    look.player = squad.get_player()
    look.variant = 0 if model.model_id == 0 or is_tactical else 1 + (model.model_id - 1) % 3
    look.is_leader = (squad.data.models.size() > 1 or squad.data.is_named) and model == squad.get_leader()
    look.is_tactical = is_tactical
    look.shape = model.get_footprint_facing(0.0)
    if look.unit == &"speeder_hunter" and &"twin_repeater" in model.definition.special_weapons:
        look.unit = &"speeder_harasser"
    # Every vehicle has a gun chosen for it, so a symbol does not single it out.
    if not (is_tactical and squad.is_vehicle()):
        look.weapons = model.definition.special_weapons
    look.rear_arc = squad.data.vehicle.rear_arc_degrees if squad.is_vehicle() else 0.0
    return look


## Draws `look` facing right, its middle at `centre`, `pixels` to a board unit.
static func draw(canvas: CanvasItem, look: Look, centre: Vector2, pixels: float) -> void:
    var color: Color = SquadToken.PLAYER_COLORS.get(look.player, SquadToken.NEUTRAL_COLOR)
    if look.shape.is_round():
        _draw_round(canvas, look, centre, pixels * look.shape.radius, color)
    else:
        _draw_hull(canvas, look, centre, pixels, color)
    canvas.draw_set_transform(Vector2.ZERO)


static func _draw_round(canvas: CanvasItem, look: Look, centre: Vector2, radius: float, color: Color) -> void:
    canvas.draw_set_transform(centre, 0.0, Vector2.ONE * radius)
    var half := deg_to_rad(look.rear_arc / 2.0)
    if look.is_tactical:
        var symbols := UnitSymbols.new()
        symbols.canvas = canvas
        symbols.disc(0.0, 0.0, 1.0, color.darkened(0.45))
        symbols.disc(0.0, 0.0, 0.9, color)
        if look.rear_arc > 0.0:
            canvas.draw_arc(Vector2.ZERO, 0.84, PI - half, PI + half, 30, UnitPen.INK, 0.12)
            symbols.fill([0.96, 0.0, 0.74, 0.16, 0.74, -0.16], Color.WHITE)
        if look.is_leader:
            canvas.draw_arc(Vector2.ZERO, 0.78, 0.0, TAU, 40, color.lightened(0.5), 0.09)
        symbols.symbol(look.unit)
        if look.weapons:
            symbols.ball(0.64, -0.64, 0.24, Color.WHITE)
        return
    var figures := UnitFigures.new()
    figures.canvas = canvas
    figures.weapons = look.weapons
    figures.disc(0.0, 0.0, 1.0, UnitPen.INK)
    figures.disc(0.0, 0.0, 0.96, color)
    figures.disc(0.0, 0.0, 0.78, INNER)
    if look.rear_arc > 0.0:
        canvas.draw_arc(Vector2.ZERO, 0.88, PI - half, PI + half, 30, UnitPen.INK, 0.13)
    if look.is_leader:
        canvas.draw_arc(Vector2.ZERO, 0.77, 0.0, TAU, 40, LEADER_COLOR, 0.08)
    if look.shape.radius < SMALL_BASE:
        canvas.draw_set_transform(centre, 0.0, Vector2.ONE * radius * SMALL_SCALE)
    figures.figure(look.unit, color, look.variant)


static func _draw_hull(canvas: CanvasItem, look: Look, centre: Vector2, pixels: float, color: Color) -> void:
    canvas.draw_set_transform(centre, 0.0, Vector2.ONE * pixels)
    var half := look.shape.size() / 2.0
    var corner := look.shape.radius
    var pen: UnitPen = UnitSymbols.new() if look.is_tactical else UnitFigures.new()
    pen.canvas = canvas
    if look.is_tactical:
        pen.rbox(half.x, half.y, color.darkened(0.45), corner)
        pen.rbox(half.x - 0.08, half.y - 0.08, color, corner - 0.08)
    else:
        pen.rbox(half.x, half.y, UnitPen.INK, corner)
        pen.rbox(half.x - 0.04, half.y - 0.04, color, corner - 0.04)
        pen.rbox(half.x - 0.13, half.y - 0.13, INNER, corner - 0.13)
    var inset := 0.16 if look.is_tactical else 0.07
    canvas.draw_polyline(SquadToken.edge_arc(Vector2.ZERO, look.shape, 1.0, -inset, 180.0, look.rear_arc),
        UnitPen.INK, 0.16)
    if look.is_tactical:
        (pen as UnitSymbols).hull_symbol(look.unit, half)
    else:
        (pen as UnitFigures).hull(look.unit, half, color)
