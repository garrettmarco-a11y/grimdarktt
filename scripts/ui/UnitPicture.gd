extends Control
class_name UnitPicture
## One model of a unit, drawn as large as fits, in a panel. It is drawn once, at
## twice its size on the screen, which smooths its edges, and again only when it changes.

const OVERSAMPLING := 2.0
## Half the width shown of a model on a round base, in radii, and how far forward of
## the base the middle is: a figure holds its weapons out in front.
const FIGURE_REACH := 1.37
const FIGURE_LEAD := 0.24
const SYMBOL_REACH := 1.06

var look: UnitArt.Look

var _viewport := SubViewport.new()
var _canvas := Node2D.new()
## What the picture was last drawn for.
var _drawn := ""


func _init(side := 60.0) -> void:
    mouse_filter = Control.MOUSE_FILTER_IGNORE
    custom_minimum_size = Vector2(side, side)
    size_flags_vertical = Control.SIZE_SHRINK_CENTER
    _viewport.transparent_bg = true
    _viewport.disable_3d = true
    _viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
    add_child(_viewport)
    _viewport.add_child(_canvas)
    _canvas.draw.connect(_draw_look)
    resized.connect(_fit)


func _ready() -> void:
    get_viewport().size_changed.connect(_fit)
    _fit()


## Shows `new_look`, or nothing if it is null.
func show_look(new_look: UnitArt.Look) -> void:
    look = new_look
    visible = look != null
    if look == null:
        _drawn = ""
    _fit()


## The look of `model` (by default its leader) of `squad`, or null if it has none left or no drawings.
static func look_in(squad: SquadState, is_tactical: bool, model: ModelState = null) -> UnitArt.Look:
    var shown := model if model else squad.get_leader()
    return UnitArt.look_of(squad, shown, is_tactical) if shown else null


func _fit() -> void:
    if look == null or not is_inside_tree() or size.x < 1.0 or size.y < 1.0:
        return
    var on_screen := get_viewport().get_final_transform() * get_global_transform_with_canvas()
    var pixels := Vector2i((size * on_screen.get_scale() * OVERSAMPLING).ceil())
    var wanted := "%s %s" % [look.key(), pixels]
    if wanted == _drawn:
        return
    _drawn = wanted
    _viewport.size = pixels
    _viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
    _canvas.queue_redraw()
    queue_redraw()


func _draw_look() -> void:
    if look == null:
        return
    var reach := look.reach()
    var lead := 0.0
    if look.shape.is_round():
        reach = Vector2.ONE * look.shape.radius * (SYMBOL_REACH if look.is_tactical else FIGURE_REACH)
        lead = 0.0 if look.is_tactical else look.shape.radius * FIGURE_LEAD
    var room := Vector2(_viewport.size) / 2.0
    var pixels := minf(room.x / reach.x, room.y / reach.y)
    UnitArt.draw(_canvas, look, room - Vector2(lead * pixels, 0.0), pixels)


func _draw() -> void:
    if look:
        draw_texture_rect(_viewport.get_texture(), Rect2(Vector2.ZERO, size), false)
