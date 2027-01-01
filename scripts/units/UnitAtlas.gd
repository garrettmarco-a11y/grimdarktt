extends SubViewport
class_name UnitAtlas
## One picture that holds the drawing of every kind of model in the match, so that
## a model on the battlefield is a single textured rectangle however detailed its
## figure is. Each drawing is made once, at twice its size on the screen, which
## smooths its edges when it is shown.

const OVERSAMPLING := 2.0
const SIDE := 2048
const MAX_HEIGHT := 4096
## Pixels left empty round each drawing.
const GAP := 2

## Pixels to a board unit in the picture.
var density := 1.0

## Every drawing kept, by UnitArt.Look.key().
var _looks := {}
var _canvas := Node2D.new()
## Where the next drawing goes, and the height of the row it is in.
var _next := Vector2.ZERO
var _row := 0.0


func _init() -> void:
    size = Vector2i(SIDE, SIDE)
    transparent_bg = true
    disable_3d = true
    render_target_update_mode = SubViewport.UPDATE_DISABLED
    add_child(_canvas)
    _canvas.draw.connect(_draw_all)


## Redraws everything for units shown at `pixels` to a board unit on the screen.
func set_density(pixels: float) -> void:
    density = pixels * OVERSAMPLING
    _place_all()


## The kept look that is drawn as `look` is: `look` itself if it is the first.
func keep(look: UnitArt.Look) -> UnitArt.Look:
    var key := look.key()
    if not _looks.has(key):
        _looks[key] = look
        if _place(look):
            _redraw()
        else:
            _place_all()
    return _looks[key]


## Draws `look` (from `keep`) on `canvas`, turned by `degrees`, `pixels` to a board unit.
func draw(canvas: CanvasItem, look: UnitArt.Look, at: Vector2, pixels: float, degrees: float, tint: Color) -> void:
    var drawn := look.region.size * pixels / density
    canvas.draw_set_transform(at, deg_to_rad(degrees))
    canvas.draw_texture_rect_region(get_texture(), Rect2(-drawn / 2.0, drawn), look.region, tint)
    canvas.draw_set_transform(Vector2.ZERO)


## Finds every drawing a place, in a taller picture or smaller if they need it.
func _place_all() -> void:
    while true:
        _next = Vector2.ZERO
        _row = 0.0
        if _looks.values().all(_place):
            break
        if size.y < MAX_HEIGHT:
            size.y *= 2
        else:
            density *= 0.8
    _redraw()


func _place(look: UnitArt.Look) -> bool:
    # An even number of pixels, so that the middle of a model falls between two.
    var wanted := (look.reach() * density).ceil() * 2.0
    if _next.x + wanted.x > size.x:
        _next = Vector2(0.0, _next.y + _row + GAP)
        _row = 0.0
    if _next.y + wanted.y > size.y:
        return false
    look.region = Rect2(_next, wanted)
    _next.x += wanted.x + GAP
    _row = maxf(_row, wanted.y)
    return true


func _redraw() -> void:
    _canvas.queue_redraw()
    render_target_update_mode = SubViewport.UPDATE_ONCE


func _draw_all() -> void:
    for look: UnitArt.Look in _looks.values():
        UnitArt.draw(_canvas, look, look.region.get_center(), density)
