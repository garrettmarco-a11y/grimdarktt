extends RefCounted
class_name UnitPen
## Simple outlined shapes for drawing a unit from above, on `canvas`. Sizes are in
## the canvas's own measure, which UnitArt sets so that 1 is the radius of a round
## base, or one board unit for a hull. The unit faces along x.

const INK := Color(0.07, 0.07, 0.08)

var canvas: CanvasItem


func disc(x: float, y: float, r: float, c: Color) -> void:
    canvas.draw_circle(Vector2(x, y), r, c)


## A disc with an outline.
func ball(x: float, y: float, r: float, c: Color) -> void:
    disc(x, y, r + 0.04, INK)
    disc(x, y, r, c)


func points(a: Array) -> PackedVector2Array:
    var q := PackedVector2Array()
    for i in range(0, a.size(), 2):
        q.append(Vector2(a[i], a[i + 1]))
    return q


func fill(a: Array, c: Color) -> void:
    canvas.draw_colored_polygon(points(a), c)


## A filled shape with an outline `w` wide, its corners given as x, y, x, y...
func poly(a: Array, c: Color, w := 0.05) -> void:
    var q := points(a)
    canvas.draw_colored_polygon(q, c)
    q.append(q[0])
    canvas.draw_polyline(q, INK, w)


## The same, given only the half on one side of the x axis, front to back.
func mirrored(a: Array, c: Color) -> void:
    var b := a.duplicate()
    for i in range(a.size() - 2, -1, -2):
        b.append(a[i])
        b.append(-a[i + 1])
    poly(b, c)


## A thick line, outlined unless `o` is false.
func bar(x: float, y: float, x2: float, y2: float, w: float, c: Color, o := true) -> void:
    if o:
        var u := (Vector2(x2, y2) - Vector2(x, y)).normalized() * 0.045
        canvas.draw_line(Vector2(x, y) - u, Vector2(x2, y2) + u, INK, w + 0.09)
    canvas.draw_line(Vector2(x, y), Vector2(x2, y2), c, w)


func oval(x: float, y: float, rx: float, ry: float, c: Color, rot := 0.0) -> void:
    var q := PackedVector2Array()
    for i in 28:
        q.append(Vector2(x, y) + Vector2(cos(TAU * i / 28) * rx, sin(TAU * i / 28) * ry).rotated(rot))
    canvas.draw_colored_polygon(q, c)
    q.append(q[0])
    canvas.draw_polyline(q, INK, 0.05)


## A rectangle between two corners.
func block(x: float, y: float, x2: float, y2: float, c: Color, o := true) -> void:
    if o:
        canvas.draw_rect(Rect2(x - 0.035, y - 0.035, x2 - x + 0.07, y2 - y + 0.07), INK)
    canvas.draw_rect(Rect2(x, y, x2 - x, y2 - y), c)


## A box about the middle with rounded corners, `x` and `y` its half sizes.
func rbox(x: float, y: float, c: Color, r: float) -> void:
    var q := PackedVector2Array()
    for k in 4:
        var s: Vector2 = [Vector2(1, 1), Vector2(-1, 1), Vector2(-1, -1), Vector2(1, -1)][k]
        for j in 6:
            q.append(Vector2(s.x * (x - r), s.y * (y - r)) + Vector2.from_angle(PI / 2 * k + PI / 2 * j / 5) * r)
    canvas.draw_colored_polygon(q, c)
