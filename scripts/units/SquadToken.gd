@tool
extends Node2D
class_name SquadToken
## View of one squad on the battlefield: every living model at its true base
## size, as a figure or a symbol (UnitArt), or as a plain disc if its unit has no
## drawings. Selection rings every living model; the activation and morale markers
## are drawn around the leader, over the figures.
## Squads that cannot act in the current activation phase are dimmed; outside
## activation phases (deployment, Assault, Consolidation, game over) no
## availability is shown.
##
## Representation only: it draws the SquadState it is given and keeps no
## battlefield data of its own. SquadLayer sets `target_position` (the
## leader's position) and each model's offset from it, both from the
## authoritative state, and pushes the display flags. The token and each model
## glide toward their targets; that animation is never read back as anyone's
## position.

const PLAYER_COLORS := {
    1: Color(0.30, 0.55, 0.95),
    2: Color(0.90, 0.30, 0.25),
}
const NEUTRAL_COLOR := Color(0.6, 0.6, 0.6)
const SELECTION_COLOR := Color(1.0, 0.86, 0.35)
const ACTIVE_COLOR := Color(1.0, 1.0, 1.0)
## Ring marking a squad held by its engagement this round.
const ENGAGED_COLOR := Color(0.95, 0.35, 0.2)
const MARK_COLOR := Color(1.0, 0.45, 0.75)
const LINK_COLOR := Color(0.45, 0.95, 0.85)
const SHAKEN_COLOR := Color(1.0, 0.65, 0.15)
const BROKEN_COLOR := Color(0.95, 0.15, 0.15)
## The temporary ring round the model a wound-allocation option points at.
const HOVER_COLOR := Color(0.4, 0.9, 1.0)
## A vehicle's front arrowhead and rear band.
const FACING_COLOR := Color(1.0, 1.0, 1.0, 0.9)
const REAR_COLOR := Color(0.05, 0.05, 0.06, 0.8)
## Extra click margin around each base, in pixels.
const CLICK_MARGIN := 2.0
## Points an arc along a hull's edge is drawn with.
const ARC_POINTS := 32
## The tint of a dimmed squad's drawings.
const DIMMED_TINT := Color(0.6, 0.6, 0.62)

## Activation display states, pushed in by SquadLayer:
##   READY        available: it still has an activation it can use this phase
##   ACTIVE       activating now (white ring)
##   SPENT        unavailable: already activated this phase
##   ENGAGED      unavailable: held by its engagement (dashed ring)
##   UNAVAILABLE  unavailable for any other reason (not eligible this phase)
##   NEUTRAL      no activation phase running: no availability shown
enum ActivationDisplay { READY, ACTIVE, SPENT, ENGAGED, UNAVAILABLE, NEUTRAL }
## Displays drawn dimmed: the squad cannot act this phase.
const UNAVAILABLE_DISPLAYS := [ActivationDisplay.SPENT, ActivationDisplay.ENGAGED, ActivationDisplay.UNAVAILABLE]
## Selection ring distance outside each base, in pixels: clear of the
## shooting-target ring (4 px) drawn beneath tokens.
const SELECTION_MARGIN := 6.5
## Active and engaged rings around the leader, outside the selection ring.
## Gap between a model's base and its allocation hover ring (pixels); smaller
## than SELECTION_MARGIN so the two rings stay apart.
const HOVER_MARGIN := 3.5
const LEADER_RING_MARGIN := 10.5

## Glide speed toward `target_position`, in pixels per second.
@export var move_speed := 240.0
## Radius of the leader's base in pixels, set by SquadLayer; the squad
## markers are drawn around it.
var radius := 10.0:
    set(value):
        radius = value
        queue_redraw()

var state: SquadState:
    set(value):
        state = value
        queue_redraw()
## Display flag only; the selection itself is owned by SelectionManager.
var selected := false:
    set(value):
        selected = value
        queue_redraw()
## Display flag only; activation itself is owned by ActivationController.
var activation_display := ActivationDisplay.NEUTRAL:
    set(value):
        activation_display = value
        queue_redraw()
## Display copy of the squad's SquadState.MoraleStatus, pushed in by SquadLayer.
var morale_status := SquadState.MoraleStatus.STEADY:
    set(value):
        morale_status = value
        queue_redraw()
## Pixel offsets of the squad's living models from the leader (the first is
## the leader), set by SquadLayer. Each drawn model glides to its offset.
var model_offsets: Array[Vector2] = []:
    set(value):
        if value.size() != _shown_offsets.size():
            _shown_offsets = value.duplicate()
        model_offsets = value
        set_process(is_moving())
        queue_redraw()
## Display copy of the squad's facing, pushed in by SquadLayer. Drawn only for a
## vehicle.
var facing_degrees := 0.0:
    set(value):
        facing_degrees = value
        if hull:
            hull = hull.facing(value)
        queue_redraw()
## The living model the hovered wound-allocation option names (its model_id),
## or -1. A temporary marker of its own: it changes no other display flag, so
## clearing it leaves the token exactly as it was.
var hovered_model_id := -1:
    set(value):
        hovered_model_id = value
        queue_redraw()
## Base radius of each living model in pixels, in the same order.
var model_radii: Array[float] = []:
    set(value):
        model_radii = value
        queue_redraw()
## The shape of a vehicle's hull, and how many pixels a board unit is; null for a
## squad on round bases. Set by SquadLayer.
var hull: Footprint:
    set(value):
        hull = value
        queue_redraw()
var pixels_per_unit := 1.0
## Where the drawings of its models are kept, and how each living model looks, in
## the order of model_offsets; empty for a squad drawn as plain discs. Set by
## SquadLayer.
var atlas: UnitAtlas
var looks: Array[UnitArt.Look] = []:
    set(value):
        looks = value
        queue_redraw()
## The way its figures on foot face, in degrees. Drawing only: SquadState keeps the
## facing that counts, which for infantry never changes after deployment.
var figure_degrees := 0.0:
    set(value):
        figure_degrees = value
        queue_redraw()
## How far from where it stands each figure is drawn as it strikes or fires, in
## pixels by model_id. Set by AttackEffects; drawing only.
var figure_shifts := {}:
    set(value):
        figure_shifts = value
        queue_redraw()
## Pixel position of the squad's authoritative board position.
var target_position := Vector2.ZERO:
    set(value):
        target_position = value
        set_process(is_moving())

## Offsets currently drawn, gliding toward model_offsets.
var _shown_offsets: Array[Vector2] = []


func _ready() -> void:
    set_process(is_moving())


func _process(delta: float) -> void:
    advance(delta)


## Moves the leader and every model up to `delta` seconds' worth toward
## their targets.
func advance(delta: float) -> void:
    var old_position := position
    position = position.move_toward(target_position, move_speed * delta)
    for i in _shown_offsets.size():
        var shown_world := _shown_offsets[i] + old_position
        var target_world := model_offsets[i] + target_position
        shown_world = shown_world.move_toward(target_world, move_speed * delta)
        # Once there, take the offset itself: worked out from board pixels it
        # can stay a rounding error away for ever, and the glide never end.
        var arrived := position == target_position and shown_world == target_world
        _shown_offsets[i] = model_offsets[i] if arrived else shown_world - position
    queue_redraw()
    if not is_moving():
        set_process(false)


## Jumps straight to the targets, e.g. when first placed.
func snap_to_target() -> void:
    position = target_position
    _shown_offsets = model_offsets.duplicate()
    queue_redraw()
    set_process(false)


func is_moving() -> bool:
    return position != target_position or _shown_offsets != model_offsets


func get_squad_id() -> StringName:
    return state.squad_id if state else &""


## True if drawn dimmed: the squad cannot act in the current phase.
func is_dimmed() -> bool:
    return activation_display in UNAVAILABLE_DISPLAYS


## Where the selection rings go while selected: [offset, ring radius] per living
## model (none when not selected). For drawing and tests.
func selection_highlights() -> Array:
    var rings := []
    if not selected:
        return rings
    for i in _shown_offsets.size():
        rings.append([_shown_offsets[i], _radius_of(i) + SELECTION_MARGIN])
    return rings


## Where the hover ring goes: [offset, ring radius] round the drawn model whose
## id is hovered_model_id, or empty if no living model has it. For drawing and tests.
func hover_highlight() -> Array:
    if hovered_model_id < 0 or state == null:
        return []
    var models := state.get_living_models()
    for i in mini(models.size(), _shown_offsets.size()):
        if models[i].model_id == hovered_model_id:
            return [_shown_offsets[i], _radius_of(i) + HOVER_MARGIN]
    return []


func get_player() -> int:
    return state.get_player() if state else 0


## True if `local_point` (in this token's local pixels) is on one of the
## squad's model bases as drawn.
func contains_local_point(local_point: Vector2) -> bool:
    if hull:
        return not _shown_offsets.is_empty() \
            and hull.gap_to_point(_shown_offsets[0] / pixels_per_unit, local_point / pixels_per_unit) * pixels_per_unit <= CLICK_MARGIN
    for i in _shown_offsets.size():
        if local_point.distance_to(_shown_offsets[i]) <= _radius_of(i) + CLICK_MARGIN:
            return true
    return false


## Draws a vehicle's front as an arrowhead and its rear armor zone as a dark
## band on the base of `base_radius` pixels at `centre`. Shared by everything
## that shows a vehicle or where one would stand.
static func draw_vehicle_facing(canvas: CanvasItem, centre: Vector2, shape: Footprint, pixels: float, facing: float,
        rear_arc: float) -> void:
    shape = shape.facing(facing)
    if not shape.is_round():
        _draw_hull_facing(canvas, centre, shape, pixels, facing, rear_arc)
        return
    var base_radius := shape.radius * pixels
    var forward := Vector2.from_angle(deg_to_rad(facing))
    var side := forward.orthogonal() * base_radius * 0.38
    canvas.draw_colored_polygon(PackedVector2Array([centre + forward * base_radius * 0.92,
        centre + forward * base_radius * 0.3 + side, centre + forward * base_radius * 0.3 - side]), FACING_COLOR)
    var behind := deg_to_rad(facing + 180.0)
    var half := deg_to_rad(rear_arc / 2.0)
    canvas.draw_arc(centre, base_radius - 3.5, behind - half, behind + half, 24, REAR_COLOR, 7.0)


static func _draw_hull_facing(canvas: CanvasItem, centre: Vector2, shape: Footprint, pixels: float, facing: float,
        rear_arc: float) -> void:
    var forward := Vector2.from_angle(deg_to_rad(facing))
    var nose := shape.front_reach() * pixels
    var width := shape.inner_reach() * pixels
    var side := forward.orthogonal() * width * 0.5
    canvas.draw_colored_polygon(PackedVector2Array([centre + forward * (nose - 4.0),
        centre + forward * (nose - 4.0 - width * 0.6) + side, centre + forward * (nose - 4.0 - width * 0.6) - side]), FACING_COLOR)
    canvas.draw_polyline(edge_arc(centre, shape, pixels, -3.5, facing + 180.0, rear_arc), REAR_COLOR, 7.0)


## The part of a base's edge, `margin` pixels outside it, in the arc of `width`
## degrees round the direction `middle` (degrees), in pixels.
static func edge_arc(centre: Vector2, shape: Footprint, pixels: float, margin: float, middle: float, width: float) -> PackedVector2Array:
    var line := PackedVector2Array()
    var edge := shape.grown(margin / pixels)
    for i in ARC_POINTS + 1:
        var towards := deg_to_rad(middle + width * (float(i) / ARC_POINTS - 0.5))
        line.append(centre + Vector2.from_angle(towards) * edge.edge_towards(towards) * pixels)
    return line


## A ring round a base, `margin` pixels outside it. Shared by everything that
## marks a model.
static func draw_ring(canvas: CanvasItem, centre: Vector2, shape: Footprint, pixels: float, margin: float, color: Color,
        width: float) -> void:
    if shape.is_round():
        canvas.draw_circle(centre, shape.radius * pixels + margin, color, false, width)
        return
    var line := shape.outline(centre, pixels, margin)
    line.append(line[0])
    canvas.draw_polyline(line, color, width)


## The same in `dashes` dashes.
static func draw_dashed_ring(canvas: CanvasItem, centre: Vector2, shape: Footprint, pixels: float, margin: float, color: Color,
        width: float, dashes: int) -> void:
    if shape.is_round():
        var step := TAU / dashes
        for i in dashes:
            canvas.draw_arc(centre, shape.radius * pixels + margin, i * step, (i + 0.5) * step, 4, color, width)
        return
    var line := shape.outline(centre, pixels, margin)
    line.append(line[0])
    var length := 0.0
    for i in line.size() - 1:
        length += line[i].distance_to(line[i + 1])
    var dash := length / dashes / 2.0
    for i in line.size() - 1:
        # Long sides are dashed one by one; the short pieces round a corner are drawn whole.
        if line[i].distance_to(line[i + 1]) > dash * 2.0:
            canvas.draw_dashed_line(line[i], line[i + 1], color, width, dash)
        else:
            canvas.draw_line(line[i], line[i + 1], color, width)


## A filled base.
static func draw_base(canvas: CanvasItem, centre: Vector2, shape: Footprint, pixels: float, margin: float, color: Color) -> void:
    if shape.is_round():
        canvas.draw_circle(centre, shape.radius * pixels + margin, color)
    else:
        canvas.draw_colored_polygon(shape.outline(centre, pixels, margin), color)


func _radius_of(i: int) -> float:
    return model_radii[i] if i < model_radii.size() else radius


## The way `look` is turned: vehicles as they face, figures on foot as they last
## moved or fought, and symbols on foot always upright.
func degrees_shown(look: UnitArt.Look) -> float:
    if state.is_vehicle():
        return facing_degrees
    return 0.0 if look.is_tactical else figure_degrees


## A squad without drawings: a disc for each model, the leader ringed.
func _draw_plain(color: Color) -> void:
    for i in (0 if hull else _shown_offsets.size()):
        var r := _radius_of(i)
        draw_circle(_shown_offsets[i], r, color.darkened(0.45))
        draw_circle(_shown_offsets[i], maxf(r - 2.0, 1.0), color)
    if _shown_offsets.is_empty():
        return
    var leader := _shown_offsets[0]
    var shape := hull if hull else Footprint.circle(radius / pixels_per_unit)
    if hull:
        draw_base(self, leader, hull, pixels_per_unit, 0.0, color.darkened(0.45))
        draw_base(self, leader, hull, pixels_per_unit, -2.0, color)
    if state and state.is_vehicle():
        draw_vehicle_facing(self, leader, shape, pixels_per_unit, facing_degrees, state.data.vehicle.rear_arc_degrees)
    draw_ring(self, leader, shape, pixels_per_unit, maxf(-4.0, 1.0 - radius), color.lightened(0.35), 2.0)


func _draw() -> void:
    var color: Color = PLAYER_COLORS.get(get_player(), NEUTRAL_COLOR)
    if is_dimmed():
        color = color.lerp(NEUTRAL_COLOR, 0.6).darkened(0.35)
    if looks.is_empty():
        _draw_plain(color)
    else:
        var models: Array[ModelState] = state.get_living_models()
        for i in mini(looks.size(), _shown_offsets.size()):
            var shift: Vector2 = figure_shifts.get(models[i].model_id, Vector2.ZERO) if i < models.size() else Vector2.ZERO
            atlas.draw(self, looks[i], _shown_offsets[i] + shift, pixels_per_unit, degrees_shown(looks[i]),
                DIMMED_TINT if is_dimmed() else Color.WHITE)
    if _shown_offsets.is_empty():
        return
    var leader := _shown_offsets[0]
    var shape := hull if hull else Footprint.circle(radius / pixels_per_unit)
    if state and state.passengers:
        # How many models are inside.
        var font := ThemeDB.fallback_font
        draw_circle(leader, radius * 0.46, Color(0.08, 0.08, 0.09, 0.9))
        draw_string(font, leader + Vector2(-radius, 5.0), str(state.passengers.get_model_count()),
            HORIZONTAL_ALIGNMENT_CENTER, radius * 2.0, 15, Color.WHITE)
    if hull and selected:
        draw_ring(self, leader, hull, pixels_per_unit, SELECTION_MARGIN, SELECTION_COLOR, 2.0)
    for ring in ([] if hull else selection_highlights()):
        draw_circle(ring[0], ring[1], SELECTION_COLOR, false, 2.0)
    var hover := hover_highlight()
    if not hover.is_empty():
        # Inside the selection ring's radius, so both show on a selected squad.
        if hull:
            draw_ring(self, leader, hull, pixels_per_unit, HOVER_MARGIN, HOVER_COLOR, 3.0)
        else:
            draw_circle(hover[0], hover[1], HOVER_COLOR, false, 3.0)
    if activation_display == ActivationDisplay.ACTIVE:
        draw_ring(self, leader, shape, pixels_per_unit, LEADER_RING_MARGIN, ACTIVE_COLOR, 2.0)
    elif activation_display == ActivationDisplay.ENGAGED:
        # Committed to an engagement: unavailable until the Assault phase.
        draw_dashed_ring(self, leader, shape, pixels_per_unit, LEADER_RING_MARGIN, ENGAGED_COLOR, 2.0, 8)
    if state and state.is_marked:
        # Four ticks closing in on the leader: attacks on the squad hit more easily.
        for i in 4:
            var towards := Vector2.from_angle(TAU * i / 4.0 + PI / 4.0)
            var edge := shape.edge_towards(towards.angle()) * pixels_per_unit
            draw_line(leader + towards * (edge + 9.0), leader + towards * (edge + 1.0), MARK_COLOR, 3.0)
    if state and state.is_linked:
        # Three short arcs round a linked Frame: it rerolls hit rolls of 1.
        for i in 3:
            draw_arc(leader, radius + 7.0, TAU * i / 3.0, TAU * i / 3.0 + 1.0, 10, LINK_COLOR, 3.0)
    if morale_status == SquadState.MoraleStatus.SHAKEN:
        draw_arc(leader, radius + 2.0, PI, TAU, 16, SHAKEN_COLOR, 4.0)  # never a vehicle, which tests no morale
    elif morale_status == SquadState.MoraleStatus.BROKEN:
        var r := radius * 0.7
        draw_line(leader + Vector2(-r, -r), leader + Vector2(r, r), BROKEN_COLOR, 3.0)
        draw_line(leader + Vector2(-r, r), leader + Vector2(r, -r), BROKEN_COLOR, 3.0)
