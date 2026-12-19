extends Control
class_name DiceRow
## Draws one resolution stage's dice as D6 faces with pips, wrapping at
## PER_ROW per line. Presentation only: it shows the faces and outcomes it is
## given and decides nothing.
##
## WAITING draws nothing (the stage has not started; its space is kept so the
## sidebar does not jump). ROLLING draws neutral dice with the `rolling_faces`
## the sidebar is cycling through. SETTLED draws the actual `faces`, bright for
## a success and dark for a failure.

enum Show { WAITING, ROLLING, SETTLED }

const SIZE := 15.0
const GAP := 3.0
const PER_ROW := 7
const SUCCESS_FILL := Color(0.93, 0.91, 0.84)
const SUCCESS_PIP := Color(0.08, 0.08, 0.08)
const FAIL_FILL := Color(0.2, 0.2, 0.22)
const FAIL_PIP := Color(0.55, 0.55, 0.58)
## A failed die's outline, so it stands out from the dark panel behind it.
const FAIL_EDGE := Color(0.5, 0.5, 0.53)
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
var show := Show.WAITING:
    set(value):
        show = value
        queue_redraw()


func _init() -> void:
    mouse_filter = Control.MOUSE_FILTER_IGNORE


func set_dice(new_faces: Array[int], new_success: Array[bool]) -> void:
    faces = new_faces
    success = new_success
    rolling_faces = new_faces.duplicate()
    var rows := ceili(faces.size() / float(PER_ROW))
    custom_minimum_size = Vector2(PER_ROW * SIZE + (PER_ROW - 1) * GAP, maxf(rows * SIZE + (rows - 1) * GAP, 0.0))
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
        var origin := Vector2((i % PER_ROW) * (SIZE + GAP), (i / PER_ROW) * (SIZE + GAP))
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
    draw_style_box(box, Rect2(origin, Vector2(SIZE, SIZE)))
    var centre := origin + Vector2(SIZE, SIZE) / 2.0
    for p in PIPS.get(face, []):
        draw_circle(centre + p * SIZE * 0.27, 1.6, pip)
