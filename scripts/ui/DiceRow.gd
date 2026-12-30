extends Control
class_name DiceRow
## Draws one resolution stage's dice as D6 faces with pips, wrapping at
## as many per line as fit in its width. Presentation only: it shows the faces and outcomes it is
## given and decides nothing.
##
## WAITING draws nothing (the stage has not started; its space is kept so the
## results do not jump). ROLLING draws neutral dice with the `rolling_faces`
## the display is cycling through. SETTLED draws the actual `faces`, bright for
## a success and dark for a failure.

enum Show { WAITING, ROLLING, SETTLED }

## A die's size, and the smaller one for attacks with many dice.
const SIZE := 22.0
const SMALL_SIZE := 17.0
const GAP := 3.0
const SUCCESS_FILL := Color("efe6cf")
const SUCCESS_PIP := Color(0.08, 0.08, 0.08)
const FAIL_FILL := Color("34343b")
const FAIL_PIP := Color("a5a5ad")
## A failed die's outline, so it stands out from the dark panel behind it.
const FAIL_EDGE := Color("5a5a63")
const ROLLING_FILL := Color(0.45, 0.45, 0.48)
const ROLLING_PIP := Color(0.9, 0.9, 0.9)
## Pip positions on a 3 x 3 grid (-1, 0, 1) for each face.
const PIPS := {
    1: [Vector2(0, 0)],
    2: [Vector2(-1, -1), Vector2(1, 1)],
    3: [Vector2(-1, -1), Vector2(0, 0), Vector2(1, 1)],
    4: [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)],
    5: [Vector2(-1, -1), Vector2(1, -1), Vector2(0, 0), Vector2(-1, 1), Vector2(1, 1)],
    6: [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 0), Vector2(1, 0), Vector2(-1, 1), Vector2(1, 1)],
}

## The actual results, one per die, and whether each succeeded.
var faces: Array[int] = []
var success: Array[bool] = []
## Faces shown while rolling (presentation only).
var rolling_faces: Array[int] = []
var die_size := SIZE
var per_row := 1
var show := Show.WAITING:
    set(value):
        show = value
        queue_redraw()


func _init() -> void:
    mouse_filter = Control.MOUSE_FILTER_IGNORE


## `die_size` is a die's side; `width` what a line of them may take.
func set_dice(new_faces: Array[int], new_success: Array[bool], new_size := SIZE, width := 266.0) -> void:
    faces = new_faces
    success = new_success
    rolling_faces = new_faces.duplicate()
    die_size = new_size
    per_row = maxi(floori((width + GAP) / (die_size + GAP)), 1)
    var lines := ceili(faces.size() / float(per_row))
    custom_minimum_size = Vector2(minf(faces.size(), per_row) * (die_size + GAP), maxf(lines * (die_size + GAP) - GAP, 0.0))
    show = Show.WAITING


## The faces drawn now: none while waiting, the rolling faces while rolling,
## the actual faces once settled.
func drawn_faces() -> Array[int]:
    match show:
        Show.ROLLING:
            return rolling_faces
        Show.SETTLED:
            return faces
    return []


func _draw() -> void:
    var drawn := drawn_faces()
    for i in drawn.size():
        var origin := Vector2((i % per_row) * (die_size + GAP), (i / per_row) * (die_size + GAP))
        var fill := ROLLING_FILL
        var pip := ROLLING_PIP
        var failed := show == Show.SETTLED and not success[i]
        if show == Show.SETTLED:
            fill = SUCCESS_FILL if success[i] else FAIL_FILL
            pip = SUCCESS_PIP if success[i] else FAIL_PIP
        _draw_die(origin, drawn[i], fill, pip, failed)


func _draw_die(origin: Vector2, face: int, fill: Color, pip: Color, outlined: bool) -> void:
    var box := StyleBoxFlat.new()
    box.bg_color = fill
    box.set_corner_radius_all(3)
    if outlined:
        box.set_border_width_all(1)
        box.border_color = FAIL_EDGE
    draw_style_box(box, Rect2(origin, Vector2(die_size, die_size)))
    var centre := origin + Vector2(die_size, die_size) / 2.0
    for p in PIPS.get(face, []):
        draw_circle(centre + p * die_size * 0.27, die_size * 0.1, pip)
