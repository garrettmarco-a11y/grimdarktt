extends UnitPen
class_name UnitSymbols
## The white symbol of every unit, for the tactical view.

const WHITE := Color(1.0, 1.0, 1.0, 0.96)
const DARK := Color(0.1, 0.1, 0.12)


func white(a) -> void:
    fill(a, WHITE)


func stroke(x, y, x2, y2, width) -> void:
    canvas.draw_line(Vector2(x, y), Vector2(x2, y2), WHITE, width)


func star(k, r, r2) -> void:
    var q := []
    for i in k * 2:
        var v: Vector2 = Vector2.from_angle(-PI / 2 + PI * i / k) * (r if i % 2 == 0 else r2)
        q.append(v.x)
        q.append(v.y)
    white(q)


func ngon(k, r, ro := 0.0) -> void:
    var q := []
    for i in k:
        var v: Vector2 = Vector2.from_angle(ro + TAU * i / k) * r
        q.append(v.x)
        q.append(v.y)
    white(q)


func symbol(u: String) -> void:
    match u:
        "compliance_troopers", "line_squad":
            white([0, 0.58, -0.45, 0.25, -0.45, -0.45, 0.45, -0.45, 0.45, 0.25])
        "recon_team":  # the Troopers' shield, open
            white([0, 0.58, -0.45, 0.25, -0.45, -0.45, 0.45, -0.45, 0.45, 0.25])
            fill([0, 0.3, -0.22, 0.12, -0.22, -0.22, 0.22, -0.22, 0.22, 0.12], DARK)
        "suppression_team", "support_squad":
            for y in [-0.34, 0, 0.34]:
                white([-0.5, y - 0.11, 0.35, y - 0.11, 0.55, y, 0.35, y + 0.11, -0.5, y + 0.11])
        "kill_team_officer":
            for y in [-0.3, 0.05, 0.4]:
                white([0, y - 0.25, 0.5, y + 0.05, 0.5, y + 0.2, 0, y - 0.08, -0.5, y + 0.2, -0.5, y + 0.05])
        "iso_frame", "elite_iso_frame":
            ngon(6, 0.58)
            if u == "iso_frame":
                ngon_dark(6, 0.38)
                disc(0, 0, 0.2, WHITE)
            else:
                disc(0, 0, 0.2, DARK)
        "enclave_warband":
            white([0, -0.6, 0.52, 0.42, -0.52, 0.42])
        "gangsters":  # crossed blades under a bandana's knot
            stroke(-0.45, 0.5, 0.35, -0.5, 0.15)
            stroke(0.45, 0.5, -0.35, -0.5, 0.15)
            stroke(-0.5, 0.18, -0.16, 0.5, 0.11)
            stroke(0.5, 0.18, 0.16, 0.5, 0.11)
        "dust_riders":
            white([-0.6, -0.13, 0.05, -0.13, 0.05, -0.45, 0.62, 0, 0.05, 0.45, 0.05, 0.13, -0.6, 0.13])
        "linked_cyborg":
            canvas.draw_arc(Vector2.ZERO, 0.46, 0, TAU, 30, WHITE, 0.12)
            white([0, -0.46, 0.25, -0.39, 0.43, -0.18, 0.46, 0, 0.43, 0.18, 0.25, 0.39, 0, 0.46])
        "frame_crew":
            stroke(-0.55, 0, 0.55, 0, 0.26)
            stroke(0, -0.55, 0, 0.55, 0.26)
        "alter_frame", "elite_alter_frame", "blade_frame", "long_range_frame":
            white([0.62, 0, 0, 0.5, -0.62, 0, 0, -0.5])
            match u:
                "alter_frame":
                    for k in 5:
                        var v: Vector2 = Vector2.from_angle(TAU * k / 5)
                        fill(
                            [
                                v.x * 0.3,
                                v.y * 0.3,
                                v.orthogonal().x * 0.1,
                                v.orthogonal().y * 0.1,
                                -v.orthogonal().x * 0.1,
                                -v.orthogonal().y * 0.1
                            ],
                            DARK
                        )
                "blade_frame":
                    canvas.draw_line(Vector2(-0.25, 0.22), Vector2(0.3, -0.2), DARK, 0.14)
                "long_range_frame":
                    canvas.draw_line(Vector2(-0.4, 0), Vector2(0.5, 0), DARK, 0.13)
        "pressure_born":
            disc(0, 0, 0.5, WHITE)
            disc(0, 0, 0.24, DARK)
        "hydroids":  # a stump with new shoots
            white([-0.3, 0.6, 0.3, 0.6, 0.2, 0.05, -0.2, 0.05])
            stroke(-0.12, 0.1, -0.42, -0.45, 0.14)
            stroke(0.0, 0.1, 0.0, -0.6, 0.14)
            stroke(0.12, 0.1, 0.42, -0.45, 0.14)
        "acid_gardeners":
            white([0, -0.62, 0.2, -0.2, 0.38, 0.1, 0.33, 0.36, 0.0, 0.55, -0.33, 0.36, -0.38, 0.1, -0.2, -0.2])
        "chrysalids":
            for k in 3:
                stroke(
                    cos(PI * k / 3) * 0.6, sin(PI * k / 3) * 0.6, -cos(PI * k / 3) * 0.6, -sin(PI * k / 3) * 0.6, 0.15
                )
        "command_squad":
            white([-0.14, -0.55, 0.14, -0.55, 0.14, -0.15, 0.5, 0.48, -0.5, 0.48, -0.14, -0.15])
        "perfected_body":
            for x in [-0.35, 0.0, 0.35]:
                white([x + 0.16, -0.55, x + 0.06, 0.5, x - 0.16, 0.55, x - 0.02, -0.1])
        "armored_walker", "plain_walker":
            block(-0.45, -0.45, 0.45, 0.45, WHITE, false)
            block(-0.24, -0.24, 0.24, 0.24, DARK, false)
        "tribal_levy":
            stroke(-0.42, -0.42, 0.42, 0.42, 0.19)
            stroke(0.42, -0.42, -0.42, 0.42, 0.19)
        "ambushers":  # a hatchet
            stroke(-0.3, 0.55, 0.14, -0.5, 0.16)
            white([0.0, -0.58, 0.5, -0.5, 0.52, 0.06, 0.02, -0.14])
        "machine_breakers":
            stroke(0, -0.3, 0, 0.6, 0.17)
            white([-0.5, -0.55, 0.5, -0.55, 0.5, -0.15, -0.5, -0.15])
        "hunters":
            canvas.draw_arc(Vector2.ZERO, 0.36, 0, TAU, 30, WHITE, 0.11)
            for v in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
                canvas.draw_line(v * 0.2, v * 0.66, WHITE, 0.12)
        "lone_hero":
            star(5, 0.64, 0.27)
        "council_of_elders":
            for v in [Vector2(0, -0.3), Vector2(-0.32, 0.25), Vector2(0.32, 0.25)]:
                canvas.draw_circle(v, 0.21, WHITE)
        "assault_squad":
            stroke(-0.4, 0.45, 0.4, -0.5, 0.16)
            stroke(-0.42, 0.02, 0.0, 0.42, 0.14)
        _:
            push_error("UnitSymbols: no symbol for %s" % u)


func ngon_dark(k, r) -> void:
    var q := PackedVector2Array()
    for i in k:
        q.append(Vector2.from_angle(TAU * i / k) * r)
    canvas.draw_colored_polygon(q, DARK)


func hull_symbol(u: String, h: Vector2) -> void:
    fill([h.x - 0.12, 0, h.x - 0.42, 0.24, h.x - 0.42, -0.24], Color.WHITE)
    match u:
        "hto_tank", "tank":
            block(-1.1, -0.6, 0.5, 0.6, WHITE, false)
            disc(-0.3, 0, 0.36, DARK)
            bar(-0.3, 0, 1.2, 0, 0.18, Color.WHITE)
        "speeder_harasser", "speeder_hunter":
            for x in [-0.55, -0.1]:
                white([x + 0.3, 0, x - 0.1, 0.36, x - 0.3, 0.36, x + 0.08, 0, x - 0.3, -0.36, x - 0.1, -0.36])
            if u == "speeder_hunter":
                stroke(0.2, 0, 0.7, 0, 0.12)
        "armored_carrier", "raider_truck", "grown_hull", "war_wagon", "transport":
            block(-1.1, -0.55, 0.75, 0.55, WHITE, false)
            block(-0.9, -0.36, 0.55, 0.36, DARK, false)
            for x in [-0.55, -0.17, 0.21]:
                disc(x, 0, 0.13, Color.WHITE)
        _:
            push_error("UnitSymbols: no symbol for %s" % u)
