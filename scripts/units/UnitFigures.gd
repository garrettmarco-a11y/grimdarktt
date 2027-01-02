extends UnitPen
class_name UnitFigures
## The figure of every unit, seen from above, for the art view. `variant` is 0 for the
## first model of a squad and 1 to 3 for the others, which differ a little.
## `pc` is the player's color, worn on shoulders or hull panels.

const STEEL := Color(0.56, 0.58, 0.61)
const GUN := Color(0.3, 0.31, 0.33)
const PALE := Color(0.86, 0.89, 0.9)
const RUST := Color(0.80, 0.38, 0.14)
const GREEN := Color(0.43, 0.53, 0.3)
const BRASS := Color(0.80, 0.62, 0.28)
const SKIN := [Color(0.78, 0.6, 0.44), Color(0.36, 0.24, 0.16), Color(0.56, 0.39, 0.28)]
const TEAL := Color(0.1, 0.78, 0.78)
const ACID := Color(0.65, 0.95, 0.45)
const WOOD := Color(0.6, 0.47, 0.3)
const BLADE := Color(0.8, 0.83, 0.86)
const IVORY := Color(0.93, 0.9, 0.78)

## The special weapons of the model being drawn (SquadModel.special_weapons).
var weapons: Array[StringName] = []

var _drawn: Array[StringName] = []


func visor(x, c, h := 0.14) -> void:
    bar(x, -h, x, h, 0.09, c, false)


func cockpit(x, y, c) -> void:  # a human pilot under glass
    oval(x, y, 0.27, 0.2, c)
    ball(x - 0.02, y, 0.1, SKIN[0])


## Draws the special gun the model holds in place of its usual one. Returns false
## if it has none, so that the usual one is drawn.
func special_gun() -> bool:
    for weapon in weapons:
        match weapon:
            &"plasma_carbine":
                bar(0.05, 0.38, 0.95, 0.26, 0.27, PALE.darkened(0.25))
                bar(0.25, 0.35, 0.9, 0.265, 0.11, TEAL, false)
                ball(1.05, 0.25, 0.13, TEAL)
            &"marksman_rifle":
                bar(-0.05, 0.36, 1.3, 0.2, 0.12, GUN)
                bar(0.92, 0.25, 1.33, 0.197, 0.16, STEEL)
                bar(0.2, 0.25, 0.6, 0.2, 0.11, PALE.darkened(0.2))
                ball(0.62, 0.2, 0.07, TEAL)
            &"breach_cannons":
                bar(-0.1, 0.32, 0.85, 0.24, 0.46, GUN)
                bar(0.68, 0.255, 0.95, 0.235, 0.54, STEEL)
                bar(0.1, 0.3, 0.5, 0.27, 0.12, Color(0.9, 0.7, 0.25), false)
            &"rail_rifle":
                bar(0.0, 0.36, 1.33, 0.2, 0.22, STEEL)
                bar(0.45, 0.306, 1.36, 0.197, 0.07, INK, false)
                block(0.1, 0.2, 0.42, 0.5, Color(0.5, 0.75, 0.85))
            &"rider_carbines":
                bar(-0.15, -0.46, 0.95, -0.36, 0.17, GUN)
                bar(0.3, -0.42, 0.55, -0.4, 0.17, WOOD, false)
            &"harpoon_gun":
                bar(0.0, 0.42, 0.8, 0.34, 0.27, GUN)
                bar(0.7, 0.35, 1.1, 0.31, 0.09, BLADE)
                poly([1.36, 0.285, 1.0, 0.5, 1.08, 0.31, 0.98, 0.14], BLADE)
                ball(0.25, 0.4, 0.14, BRASS)
            &"acid_mortars":
                bar(-0.1, 0.4, 0.8, 0.3, 0.42, BRASS)
                ball(0.88, 0.29, 0.27, BRASS.darkened(0.25))
                disc(0.88, 0.29, 0.17, ACID)
            &"sprayer":
                bar(0, 0.42, 0.8, 0.3, 0.14, BRASS)
                poly([0.7, 0.16, 1.08, -0.02, 1.12, 0.56, 0.74, 0.46], BRASS)
                disc(0.95, 0.27, 0.13, ACID)
            &"firebombs":
                bar(-0.05, 0.45, 0.5, 0.45, 0.17, Color(0.52, 0.52, 0.48))
                ball(0.68, 0.43, 0.2, Color(0.35, 0.42, 0.25))
                poly([0.84, 0.26, 1.3, 0.38, 0.98, 0.45, 1.22, 0.62, 0.84, 0.6], Color(1.0, 0.6, 0.15), 0.04)
            &"long_rifle":
                bar(-0.3, 0.32, 1.33, 0.14, 0.17, WOOD)
                bar(0.3, 0.255, 1.35, 0.138, 0.1, STEEL, false)
                bar(0.1, 0.17, 0.5, 0.125, 0.1, BRASS)
                bar(0.75, 0.2, 0.9, 0.0, 0.05, STEEL)
                bar(0.75, 0.2, 0.95, 0.38, 0.05, STEEL)
            _:
                continue
        _drawn.append(weapon)
        return true
    return false


## The same for its weapon for close combat.
func special_blade() -> bool:
    for weapon in weapons:
        match weapon:
            &"power_baton":
                bar(-0.05, -0.5, 0.3, -0.54, 0.16, GUN)
                bar(0.35, -0.55, 1.0, -0.63, 0.15, TEAL)
            &"saber":
                bar(0.0, -0.5, 0.3, -0.55, 0.12, WOOD)
                poly([0.3, -0.64, 0.8, -0.74, 1.25, -0.6, 0.85, -0.57, 0.3, -0.48], BLADE)
                bar(0.3, -0.7, 0.3, -0.42, 0.09, BRASS)
            &"two_hander":
                bar(-0.35, -0.72, 0.9, -0.5, 0.13, WOOD)
                poly([0.6, -0.95, 1.2, -0.84, 1.28, -0.3, 0.72, -0.2, 0.84, -0.54], BLADE)
            &"chain_axe":
                bar(0.0, -0.5, 0.75, -0.62, 0.12, WOOD)
                poly([0.55, -0.95, 1.0, -0.9, 1.06, -0.42, 0.62, -0.38], STEEL)
                for k in 4:
                    disc(1.05, -0.84 + k * 0.13, 0.055, INK)
            &"leaders_hammer":
                bar(-0.3, -0.7, 0.72, 0.45, 0.13, WOOD)
                poly([0.3, 0.62, 0.84, 0.06, 1.22, 0.44, 0.68, 1.0], STEEL)
                bar(0.5, 0.79, 1.02, 0.25, 0.1, BRASS, false)
            &"killer":  # the great hammer, in both hands
                bar(-0.5, -0.75, 0.85, -0.3, 0.14, WOOD)
                poly([0.7, -0.84, 1.24, -0.66, 0.98, 0.16, 0.44, -0.02], STEEL)
                bar(0.68, -0.44, 1.14, -0.28, 0.12, INK, false)
            &"hooked_talons":
                for s in [-1, 1]:
                    for k in 2:
                        var y: float = (0.34 + k * 0.24) * s
                        poly(
                            [
                                0.35, y - 0.07 * s, 0.9, y - 0.03 * s, 1.2, y - 0.2 * s, 1.05, y + 0.11 * s,
                                0.35, y + 0.07 * s
                            ],
                            IVORY,
                            0.04
                        )
            &"warden":
                for s in [-1, 1]:
                    bar(0.0, 0.56 * s, 0.5, 0.6 * s, 0.28, GREEN)
                    for k in 3:
                        var y: float = (0.44 + k * 0.15) * s
                        poly([0.5, y - 0.07, 1.15, y, 0.5, y + 0.07], IVORY, 0.04)
            _:
                continue
        _drawn.append(weapon)
        return true
    return false


## True if the model has `weapon`, which its own figure draws.
func has(weapon: StringName) -> bool:
    if weapon in weapons and weapon not in _drawn:
        _drawn.append(weapon)
    return weapon in weapons


func figure(u: String, pc: Color, i: int) -> void:
    _drawn.clear()
    _figure(u, pc, i)
    for weapon in weapons:
        if weapon not in _drawn:
            push_error("UnitFigures: %s does not show its %s" % [u, weapon])


func _figure(u: String, pc: Color, i: int) -> void:
    match u:
        "compliance_troopers", "kill_team_officer", "line_squad", "assault_squad":
            var w := PALE if u in ["compliance_troopers", "kill_team_officer"] else Color(0.5, 0.53, 0.52)
            if u == "kill_team_officer" and i == 0:
                poly([-0.15, -0.55, -0.8, -0.42, -0.72, 0, -0.8, 0.42, -0.15, 0.55], pc.darkened(0.25))
            if u == "assault_squad":
                bar(0.0, -0.5, 0.95, -0.42, 0.12, STEEL)
                bar(0.1, 0.45, 0.6, 0.38, 0.14, GUN)
            elif u == "kill_team_officer":
                bar(0.05, 0.4, 1.0, 0.3, 0.2 if i == 0 else 0.15, GUN)
            elif not special_gun():
                bar(0.1, 0.34, 1.0, 0.24, 0.15, GUN)
            special_blade()
            if u == "kill_team_officer":
                bar(0.05, -0.5, 0.8, -0.58, 0.09, TEAL if i == 0 else STEEL)
            poly([-0.52, -0.3, -0.52, 0.3, -0.22, 0.3, -0.22, -0.3], w.darkened(0.4))
            poly([-0.28, -0.7, 0.2, -0.7, 0.3, -0.4, 0.3, 0.4, 0.2, 0.7, -0.28, 0.7], w)
            block(-0.24, -0.72, 0.18, -0.47, pc)
            block(-0.24, 0.47, 0.18, 0.72, pc)
            if u == "compliance_troopers" and i % 3 == 1:
                block(-0.24, 0.47, 0.18, 0.72, Color(0.5, 0.47, 0.4))  # a mismatched plate
            if u == "compliance_troopers" and i % 3 == 2:
                block(-0.16, -0.42, 0.06, -0.24, Color(0.62, 0.58, 0.48), false)  # a patch
            ball(0.04, 0, 0.27, w.lightened(0.3))
            if u == "kill_team_officer" and i == 0:
                bar(-0.2, 0, 0.16, 0, 0.08, pc, false)
            visor(0.2, TEAL if u in ["compliance_troopers", "kill_team_officer"] else Color(0.9, 0.7, 0.25))
        "recon_team":
            # Lighter than a Trooper: a short cape, one plate and a sensor mast.
            poly([-0.05, -0.5, -0.66, -0.34, -0.5, 0, -0.66, 0.34, -0.05, 0.5], [Color(0.4, 0.42, 0.38), Color(0.46, 0.44, 0.36), Color(0.36, 0.4, 0.4)][i % 3])
            if not special_gun():
                bar(0.1, 0.32, 1.05, 0.22, 0.12, GUN)
            special_blade()
            oval(0.0, 0, 0.24, 0.58, PALE.darkened(0.12))
            block(-0.2, -0.64, 0.16, -0.42, pc)
            bar(-0.3, -0.2, -0.3, -0.72, 0.07, STEEL)
            ball(-0.3, -0.72, 0.08, TEAL)
            ball(0.05, 0, 0.25, PALE.lightened(0.2))
            visor(0.2, TEAL, 0.15)
        "suppression_team", "support_squad":
            var w := PALE if u == "suppression_team" else Color(0.5, 0.53, 0.52)
            special_blade()
            if not special_gun():
                bar(-0.1, 0.3, 1.0, 0.2, 0.24, GUN)
                bar(0.5, 0.24, 1.05, 0.19, 0.1, STEEL, false)
                bar(0.55, 0.2, 0.75, -0.1, 0.06, STEEL)
                bar(0.55, 0.2, 0.75, 0.5, 0.06, STEEL)
            poly([-0.72, -0.42, -0.72, 0.42, -0.3, 0.48, -0.3, -0.48], w.darkened(0.4))
            poly([-0.38, -0.72, 0.18, -0.74, 0.34, -0.4, 0.34, 0.34, 0.18, 0.74, -0.38, 0.72], w)
            block(-0.34, -0.78, 0.14, -0.45, pc)
            block(-0.34, 0.45, 0.14, 0.78, pc)
            if i % 3 == 1:
                block(-0.3, -0.42, 0.0, -0.26, Color(0.52, 0.48, 0.4), false)
            ball(0.02, 0, 0.24, w.lightened(0.3))
            visor(0.17, TEAL if u == "suppression_team" else Color(0.9, 0.7, 0.25), 0.12)
        "iso_frame", "elite_iso_frame":
            if has(&"plasma_gun"):
                bar(0, 0.7, 0.8, 0.65, 0.34, PALE.darkened(0.3))
                bar(0.15, 0.69, 0.75, 0.653, 0.13, TEAL, false)
                ball(0.95, 0.64, 0.17, TEAL)
            else:
                has(&"rotary_cannon")
                bar(0, 0.72, 1.0, 0.66, 0.2, GUN)
                bar(0, 0.62, 0.9, 0.57, 0.08, STEEL)
            bar(0, -0.68, 0.6, -0.62, 0.28, PALE.darkened(0.3))
            poly([0.5, -0.82, 0.85, -0.78, 0.85, -0.48, 0.5, -0.44], STEEL)
            poly([-0.72, -0.3, -0.72, 0.3, -0.4, 0.38, -0.4, -0.38], PALE.darkened(0.45))
            poly([-0.45, -0.5, 0.3, -0.46, 0.5, -0.2, 0.5, 0.2, 0.3, 0.46, -0.45, 0.5], PALE)
            poly([-0.38, -0.9, 0.25, -0.88, 0.25, -0.46, -0.38, -0.46], pc)
            poly([-0.38, 0.9, 0.25, 0.88, 0.25, 0.46, -0.38, 0.46], pc)
            if u == "iso_frame":
                poly([-0.38, 0.9, -0.06, 0.9, -0.06, 0.46, -0.38, 0.46], Color(0.55, 0.52, 0.44))  # mismatched plate
                bar(-0.1, -0.34, -0.1, -1.0, 0.1, STEEL)
                ball(-0.1, -1.0, 0.08, TEAL)
                bar(-0.34, -0.28, -0.34, 0.28, 0.12, pc, false)  # command mast
                bar(0.1, 0.95, 0.92, 0.9, 0.12, Color(0.4, 0.55, 0.6))  # second gun
            # a faceless sensor plate: no cockpit, no pilot
            poly([0.05, -0.2, 0.34, -0.15, 0.34, 0.15, 0.05, 0.2], PALE.lightened(0.4))
            visor(0.3, TEAL, 0.13)
        "enclave_warband":
            var c: Color = [RUST, RUST.lightened(0.18), Color(0.66, 0.25, 0.12)][i % 3]
            special_blade()
            if not special_gun():
                bar(0.05, 0.36, 1.0, 0.24, 0.11, Color(0.4, 0.28, 0.17))
            match i % 3:  # every enclave cuts its cloak differently
                0:
                    poly([-0.05, -0.5, -0.62, -0.42, -0.72, 0, -0.62, 0.42, -0.05, 0.5], c)
                1:
                    poly([-0.05, -0.5, -0.55, -0.55, -0.66, -0.1, -0.45, 0, -0.66, 0.15, -0.5, 0.5, -0.05, 0.5], c)
                2:
                    poly([-0.05, -0.5, -0.5, -0.35, -0.8, 0.25, -0.45, 0.5, -0.05, 0.5], c)
            oval(0.02, 0, 0.24, 0.64, c.darkened(0.12))
            oval(0.02, -0.5, 0.2, 0.18, pc)
            if i % 3 == 1:
                oval(0.02, 0.5, 0.18, 0.16, STEEL)
            ball(0.08, 0, 0.25, [Color(0.93, 0.8, 0.58), SKIN[1], Color(0.72, 0.62, 0.5)][i % 3])
            visor(0.24, Color(0.2, 0.14, 0.1), 0.15)
        "gangsters":
            # Patched leather, bare arms and a bandana in the clan's color.
            var c: Color = [Color(0.27, 0.22, 0.22), Color(0.38, 0.25, 0.18), Color(0.3, 0.3, 0.34)][i % 3]
            var skin: Color = SKIN[(i + 1) % 3]
            var has_blades := has(&"paired_blades")
            var has_pistol := has(&"pistols_and_blades")
            bar(-0.1, 0.5, 0.4, 0.42, 0.17, skin)
            bar(-0.1, -0.5, 0.4, -0.46, 0.17, skin)
            if has_blades:
                poly([0.35, 0.34, 1.05, 0.2, 1.12, 0.3, 0.4, 0.52], BLADE)
            elif has_pistol:
                bar(0.35, 0.42, 0.78, 0.36, 0.14, GUN)
            else:
                bar(0.1, 0.4, 0.88, 0.28, 0.2, GUN)
                bar(0.42, 0.36, 0.5, 0.62, 0.12, STEEL)
            if not special_blade():
                if has_blades or has_pistol:
                    poly([0.35, -0.36, 1.05, -0.24, 1.12, -0.34, 0.4, -0.56], BLADE)
                else:
                    poly([0.38, -0.42, 0.7, -0.42, 0.62, -0.54, 0.38, -0.54], BLADE)
            oval(-0.06, 0, 0.32, 0.56, c)
            bar(-0.3, -0.3, -0.1, 0.34, 0.09, c.lightened(0.3), false)
            ball(0.06, 0, 0.25, skin)
            oval(-0.04, 0, 0.2, 0.26, pc)
            bar(-0.2, 0.05, -0.45, 0.16, 0.1, pc)
        "dust_riders":
            var c: Color = [RUST, RUST.lightened(0.18), Color(0.66, 0.25, 0.12)][i % 3]
            bar(-0.95, 0, 0.95, 0, 0.24, Color(0.16, 0.15, 0.15))
            poly([-0.7, -0.28, 0.3, -0.2, 0.72, -0.1, 0.72, 0.1, 0.3, 0.2, -0.7, 0.28], c)
            poly([0.25, -0.18, 0.68, -0.1, 0.68, 0.1, 0.25, 0.18], pc)
            if i % 3 == 1:
                block(-0.68, -0.44, -0.34, -0.24, Color(0.55, 0.46, 0.33))
            bar(0.3, -0.5, 0.3, 0.5, 0.08, STEEL)
            special_gun()
            if not special_blade():
                bar(-0.55, 0.48, 1.1, 0.42, 0.07, Color(0.82, 0.77, 0.6))
            oval(-0.12, 0, 0.22, 0.44, c.darkened(0.3))
            ball(-0.06, 0, 0.2, [Color(0.93, 0.8, 0.58), SKIN[1], Color(0.72, 0.62, 0.5)][i % 3])
        "linked_cyborg":
            bar(0.05, 0.4, 1.0, 0.3, 0.17, GUN)
            bar(0, -0.5, 0.5, -0.52, 0.22, STEEL)
            ball(0.56, -0.52, 0.15, STEEL)
            bar(-0.2, -0.1, -0.75, -0.3, 0.06, Color(0.45, 0.95, 0.85))
            bar(-0.2, 0.1, -0.75, 0.3, 0.06, Color(0.45, 0.95, 0.85))
            oval(-0.05, 0, 0.32, 0.62, RUST)
            poly([-0.3, -0.02, -0.3, -0.62, 0.2, -0.62, 0.24, -0.02], STEEL)
            oval(-0.02, 0.5, 0.2, 0.18, pc)
            ball(0.06, 0, 0.26, Color(0.93, 0.8, 0.58))
            poly([-0.16, 0, -0.1, -0.22, 0.1, -0.27, 0.28, -0.12, 0.3, 0], STEEL)
            disc(0.2, -0.1, 0.07, Color(0.45, 0.95, 0.85))
        "frame_crew":
            bar(0.0, 0.4, 0.85, 0.2, 0.1, STEEL)
            poly([0.75, 0.02, 1.0, 0.06, 0.98, 0.34, 0.78, 0.38], STEEL)
            block(-0.68, -0.34, -0.3, 0.34, Color(0.55, 0.46, 0.33))
            bar(-0.5, -0.34, -0.5, 0.34, 0.06, INK, false)
            oval(-0.05, 0, 0.28, 0.62, [RUST, Color(0.62, 0.5, 0.34), Color(0.7, 0.34, 0.2)][i % 3])
            oval(-0.02, -0.5, 0.19, 0.17, pc)
            ball(0.06, 0, 0.25, [SKIN[1], Color(0.9, 0.75, 0.3), SKIN[0]][i % 3])
        "alter_frame", "elite_alter_frame", "blade_frame", "long_range_frame":
            var c: Color = {
                "alter_frame": Color(0.93, 0.87, 0.72),
                "elite_alter_frame": RUST,
                "blade_frame": Color(0.66, 0.25, 0.12),
                "long_range_frame": Color(0.72, 0.52, 0.3)
            }[u]
            if u == "long_range_frame":
                bar(-0.55, 0.6, 1.3, 0.6, 0.2, GUN)
                bar(0.1, 0.6, 1.3, 0.6, 0.07, Color(0.5, 0.75, 0.85), false)
                bar(0, -0.66, 0.45, -0.6, 0.24, c.darkened(0.3))
                bar(-0.5, -0.5, -0.95, -0.75, 0.14, STEEL)
                bar(-0.5, 0.3, -1.0, 0.35, 0.14, STEEL)
            elif u == "blade_frame":
                bar(0, -0.66, 0.5, -0.62, 0.22, c.darkened(0.3))
                poly([0.4, -0.78, 1.35, -0.5, 1.5, -0.25, 0.4, -0.48], Color(0.8, 0.83, 0.86))
                bar(0, 0.66, 0.75, 0.6, 0.3, GUN)
            else:
                bar(0, -0.66, 0.5, -0.62, 0.2, c.darkened(0.3))
                poly([0.45, -0.74, 1.25, -0.62, 0.45, -0.5], Color(0.8, 0.83, 0.86))
                bar(-0.1, 0.66, 1.1, 0.6, 0.26 if u == "alter_frame" else 0.18, GUN)
            poly([-0.78, -0.22, -0.55, -0.4, -0.4, 0, -0.55, 0.4, -0.78, 0.22], c.darkened(0.45))
            poly([-0.5, -0.4, 0.15, -0.5, 0.66, -0.14, 0.66, 0.14, 0.15, 0.5, -0.5, 0.4], c)
            poly([-0.45, -0.84, 0.1, -0.94, 0.3, -0.62, 0.12, -0.42, -0.4, -0.42], pc)
            poly([-0.45, 0.84, 0.1, 0.94, 0.3, 0.62, 0.12, 0.42, -0.4, 0.42], pc)
            if u == "alter_frame":  # his own machine, painted by hand
                for k in 3:
                    bar(-0.42 + k * 0.16, -0.36, -0.32 + k * 0.16, 0.34, 0.07, [RUST, Color(0.15, 0.45, 0.42), RUST][k], false)
                for k in 4:
                    disc(-0.3 + k * 0.14, -0.68, 0.045, Color(0.97, 0.9, 0.7))
                bar(-0.35, 0.6, 0.1, 0.76, 0.06, Color(0.97, 0.9, 0.7), false)
                bar(-0.35, 0.76, 0.1, 0.6, 0.06, Color(0.97, 0.9, 0.7), false)
                bar(-0.5, 0, -1.05, -0.16, 0.1, RUST)
                bar(-0.5, 0.08, -1.0, 0.14, 0.08, Color(0.15, 0.45, 0.42))
            cockpit(0.24, 0, Color(0.95, 0.75, 0.3))
        "pressure_born", "command_squad":
            if u == "command_squad" and i == 0:
                poly([0, -0.6, -0.7, -0.5, -0.8, 0, -0.7, 0.5, 0, 0.6], Color(0.84, 0.78, 0.6))
            if not special_gun():
                bar(0.1, 0.42, 0.9, 0.35, 0.15, GUN)
            if not special_blade():
                bar(0.1, -0.5, 0.55, -0.5, 0.14, GREEN)
                for k in 3:
                    bar(0.58, -0.6 + k * 0.1, 0.78, -0.64 + k * 0.12, 0.04, Color(0.9, 0.87, 0.75), false)
            if u == "pressure_born" or i > 0:
                ball(-0.48, -0.24, 0.19, BRASS)
                ball(-0.48, 0.24, 0.19, BRASS)
            oval(-0.06, 0, 0.4, 0.72, GREEN if u == "pressure_born" or i > 0 else GREEN.lightened(0.2))
            oval(-0.02, -0.62, 0.23, 0.19, pc)
            oval(-0.02, 0.62, 0.23, 0.19, pc)
            if u == "command_squad":
                bar(-0.3, 0, 0.2, 0, 0.16, Color(0.84, 0.78, 0.6), false)
                ball(0.08, 0, 0.27, GREEN.lightened(0.35))
                bar(0.0, -0.2, 0.0, 0.2, 0.08, BRASS, false)
                disc(0.2, -0.1, 0.05, INK)
                disc(0.2, 0.1, 0.05, INK)
                if i == 0:
                    ball(0.85, -0.52, 0.15, Color(0.65, 0.95, 0.55))
            else:
                ball(0.08, 0, 0.31, BRASS)
                disc(0.14, 0, 0.2, Color(0.65, 0.95, 0.55))
        "hydroids":
            # A soft body ringed with tendrils; no two grew back alike.
            var c := [GREEN.lightened(0.25), Color(0.42, 0.66, 0.5), Color(0.5, 0.68, 0.38)][i % 3] as Color
            for k in 7:
                var a := TAU * k / 7 + 0.35 * i
                var r := 0.98 if (k + i) % 3 else 0.72
                var bend := 0.35 if k % 2 else -0.35
                bar(cos(a) * 0.4, sin(a) * 0.4, cos(a + bend * 0.4) * 0.72, sin(a + bend * 0.4) * 0.72, 0.15, c.darkened(0.15))
                bar(cos(a + bend * 0.4) * 0.72, sin(a + bend * 0.4) * 0.72, cos(a + bend) * r, sin(a + bend) * r, 0.09, c.lightened(0.1))
            bar(0.1, 0.34, 0.85, 0.3, 0.14, GUN)
            ball(-0.05, 0, 0.46, c)
            bar(-0.42, -0.16, -0.42, 0.16, 0.15, pc)
            for s in [-1, 1]:
                disc(0.2, 0.15 * s, 0.07, INK)
            disc(-0.1, 0, 0.13, Color(0.85, 0.95, 0.7))
        "acid_gardeners":  # a crop sprayer: watering head, tank and hose
            special_blade()
            if not special_gun():
                bar(0, 0.42, 0.8, 0.3, 0.1, BRASS)
                poly([0.74, 0.18, 1.05, 0.02, 1.08, 0.5, 0.78, 0.42], BRASS)
                for k in 3:
                    disc(1.0, 0.12 + k * 0.13, 0.035, INK)
            oval(-0.52, 0, 0.3, 0.44, BRASS)
            disc(-0.52, 0, 0.17, Color(0.65, 0.95, 0.45))
            canvas.draw_arc(Vector2(-0.15, 0.3), 0.4, PI * 0.1, PI * 0.8, 14, Color(0.3, 0.4, 0.2), 0.08)
            oval(-0.02, 0, 0.32, 0.68, GREEN)
            oval(0, -0.58, 0.21, 0.18, pc)
            oval(0, 0.58, 0.21, 0.18, pc)
            for k in 3:
                oval(-0.1 + k * 0.1, -0.36 + k * 0.06, 0.13, 0.05, Color(0.55, 0.75, 0.3), k * 1.1)
            oval(0.08, 0, 0.36, 0.34, Color(0.82, 0.72, 0.42))
            ball(0.1, 0, 0.17, Color(0.68, 0.58, 0.32))
        "chrysalids":
            var g := Color(0.62, 0.66, 0.38)
            for s in [-1, 1]:
                for k in 4:
                    var a: float = [0.5, 1.1, 1.75, 2.4][k] * s
                    var e := Vector2.from_angle(a) * 0.6
                    var f := Vector2.from_angle(a - 0.34 * s) * 1.0
                    bar(0, 0, e.x, e.y, 0.13, g.darkened(0.25))
                    bar(e.x, e.y, f.x, f.y, 0.08, g.darkened(0.25))
            special_blade()
            oval(-0.36, 0, 0.44, 0.34, g.darkened(0.1))
            oval(-0.36, 0, 0.26, 0.18, pc)
            oval(0.14, 0, 0.3, 0.3, g)
            if has(&"acid_spitter"):
                ball(-0.4, 0, 0.27, ACID)
                bar(-0.1, 0, 0.9, 0, 0.17, BRASS)
                ball(0.98, 0, 0.15, ACID)
            for y in [-0.17, -0.06, 0.06, 0.17]:
                disc(0.36 - absf(y) * 0.3, y, 0.045, Color(1, 0.75, 0.2))
            match i % 3:  # something each has chosen to wear
                0:
                    bar(0.0, -0.28, 0.0, 0.28, 0.1, BRASS, false)
                    ball(0.0, 0, 0.09, BRASS)
                1:
                    bar(-0.08, -0.26, 0.2, 0.26, 0.09, Color(0.5, 0.32, 0.18), false)
                2:
                    canvas.draw_arc(Vector2(0.1, 0), 0.13, 0, TAU, 18, Color(0.95, 0.95, 0.88), 0.06)
        "perfected_body":
            var g := GREEN.lightened(0.22)
            for s in [-1, 1]:
                bar(-0.05, 0.62 * s, 0.45, 0.72 * s, 0.26, g)
                for k in 3:
                    poly(
                        [0.5, (0.58 + k * 0.11) * s, 1.12, (0.5 + k * 0.16) * s, 0.52, (0.66 + k * 0.11) * s],
                        Color(0.93, 0.9, 0.78),
                        0.03
                    )
            oval(-0.12, 0, 0.42, 0.72, g)
            bar(-0.48, 0, 0.1, 0, 0.07, g.darkened(0.35), false)
            for k in 4:
                ball(-0.42 + k * 0.14, 0, 0.045, BRASS)
            oval(-0.05, -0.64, 0.27, 0.22, pc)
            oval(-0.05, 0.64, 0.27, 0.22, pc)
            ball(0.18, 0, 0.23, g.lightened(0.2))
            disc(0.31, -0.09, 0.045, INK)
            disc(0.31, 0.09, 0.045, INK)
        "armored_walker", "plain_walker":
            var c := Color(0.55, 0.52, 0.3) if u == "armored_walker" else Color(0.48, 0.51, 0.5)
            for s in [-1, 1]:
                block(-0.55, 0.38 * s - 0.16, 0.5, 0.38 * s + 0.16, Color(0.22, 0.22, 0.22))
            bar(0, 0.74, 1.08, 0.7, 0.17, GUN)
            block(0.8, 0.6, 0.98, 0.8, STEEL)
            bar(0, -0.74, 0.45, -0.7, 0.2, c.darkened(0.3))
            poly([0.38, -0.94, 0.88, -0.9, 0.88, -0.5, 0.38, -0.46], STEEL)
            poly([-0.62, -0.42, 0.2, -0.52, 0.5, -0.28, 0.5, 0.28, 0.2, 0.52, -0.62, 0.42], c)
            block(-0.3, -0.92, 0.2, -0.55, pc)
            block(-0.3, 0.55, 0.2, 0.92, pc)
            block(-0.74, -0.26, -0.5, 0.26, c.darkened(0.5))
            if u == "armored_walker":
                ball(-0.34, -0.2, 0.15, BRASS)
                ball(-0.34, 0.2, 0.15, BRASS)
                canvas.draw_arc(Vector2(-0.05, 0), 0.3, PI * 0.55, PI * 1.45, 14, BRASS, 0.07)
                ball(0.18, 0, 0.2, Color(0.65, 0.95, 0.55))
            else:
                block(0.05, -0.2, 0.34, 0.2, Color(0.9, 0.7, 0.25))
        "tribal_levy":
            var c: Color = [Color(0.52, 0.52, 0.48), Color(0.38, 0.4, 0.38), Color(0.64, 0.62, 0.55)][i % 3]
            special_blade()
            if not special_gun():
                bar(0, 0.36, 0.85, 0.3, 0.13, Color(0.45, 0.44, 0.42))
                bar(0.35, 0.33, 0.5, 0.32, 0.18, Color(0.4, 0.33, 0.25), false)
            oval(-0.08, 0, 0.34, 0.62, c)
            match i % 3:
                0:
                    block(-0.3, 0.1, -0.1, 0.34, Color(0.74, 0.71, 0.62), false)  # canvas patch
                1:
                    bar(-0.3, -0.25, -0.3, 0.25, 0.1, Color(0.55, 0.45, 0.33), false)
                    bar(-0.2, -0.24, 0.08, -0.24, 0.07, Color(0.58, 0.56, 0.5), false)  # braces
                2:
                    oval(-0.26, 0, 0.14, 0.46, Color(0.45, 0.39, 0.32))  # hide
            bar(-0.2, -0.52, 0.12, -0.52, 0.2, pc)
            ball(0.02, 0, 0.24, SKIN[i % 3])
        "machine_breakers":
            var c: Color = [Color(0.42, 0.42, 0.4), Color(0.55, 0.54, 0.49), Color(0.36, 0.37, 0.35)][i % 3]
            var has_own_hammer := not special_blade()
            if has_own_hammer:
                bar(-0.3, -0.66, 0.72, 0.5, 0.1, WOOD)
            oval(-0.1, 0, 0.36, 0.66, c)
            poly([-0.05, -0.3, 0.2, -0.24, 0.2, 0.24, -0.05, 0.3], Color(0.48, 0.38, 0.27))  # leather apron
            oval(-0.1, -0.56, 0.2, 0.18, pc)
            if has_own_hammer:
                poly([0.42, 0.56, 0.78, 0.24, 1.02, 0.5, 0.66, 0.82], STEEL)
            if has(&"wrecking_charge"):  # bundled sticks with a lit fuse
                for k in 3:
                    bar(0.3, -0.72 + k * 0.17, 0.85, -0.72 + k * 0.17, 0.14, Color(0.62, 0.25, 0.16))
                bar(0.57, -0.8, 0.57, -0.3, 0.12, INK, false)
                bar(0.9, -0.55, 1.1, -0.62, 0.05, WOOD)
                disc(1.14, -0.63, 0.1, Color(1.0, 0.7, 0.2))
            ball(0.0, 0, 0.25, SKIN[(i + 1) % 3])
        "ambushers":
            # Hooded and bent low, a hatchet in each hand and a pistol at the belt.
            var c: Color = [Color(0.36, 0.33, 0.27), Color(0.42, 0.4, 0.33), Color(0.31, 0.32, 0.3)][i % 3]
            for s in [-1, 1]:
                bar(0.1, 0.46 * s, 0.82, 0.4 * s, 0.1, WOOD)
                poly([0.66, 0.34 * s, 0.98, 0.26 * s, 1.0, 0.66 * s, 0.7, 0.56 * s], STEEL)
            poly([0.3, -0.3, 0.3, 0.3, -0.05, 0.6, -0.6, 0.46, -0.84, 0.0, -0.6, -0.46, -0.05, -0.6], c)
            bar(-0.5, 0.3, -0.2, 0.44, 0.13, GUN)
            bar(-0.3, -0.5, 0.06, -0.46, 0.17, pc)
            poly([0.32, 0.0, 0.1, 0.26, -0.2, 0.2, -0.34, 0.0, -0.2, -0.2, 0.1, -0.26], c.darkened(0.35))
            disc(0.14, 0, 0.1, SKIN[i % 3])
        "hunters":
            var c: Color = [Color(0.44, 0.46, 0.38), Color(0.52, 0.52, 0.45), Color(0.37, 0.39, 0.34)][i % 3]
            special_blade()
            if not special_gun():
                bar(-0.2, 0.3, 1.3, 0.14, 0.1, Color(0.4, 0.33, 0.25))
                bar(0.5, 0.225, 1.3, 0.14, 0.07, STEEL, false)
            poly([0.28, -0.34, 0.34, 0.1, 0.14, 0.46, -0.22, 0.64, -0.66, 0.5, -0.8, 0.1, -0.7, -0.4, -0.3, -0.64, 0.1, -0.56], c)
            for k in 4:
                oval([-0.5, -0.3, -0.45, -0.1][k], [-0.28, 0.3, 0.08, -0.42][k], 0.12, 0.07, c.darkened(0.25), k * 0.9)
            bar(-0.2, -0.5, 0.1, -0.44, 0.17, pc)
            ball(0.06, 0, 0.22, c.darkened(0.3))
            disc(0.13, 0, 0.12, SKIN[i % 3])
        "lone_hero":
            if not special_blade():
                bar(0.0, -0.5, 0.7, -0.62, 0.1, Color(0.5, 0.4, 0.28))
                poly([0.55, -0.9, 0.95, -0.84, 1.0, -0.45, 0.6, -0.42], STEEL)
                for k in 4:
                    disc(0.62 + k * 0.11, -0.9 + k * 0.02, 0.04, INK)
            bar(0, 0.44, 0.75, 0.4, 0.14, GUN)
            poly([-0.1, -0.6, -0.7, -0.55, -0.85, -0.1, -0.75, 0.5, -0.1, 0.6], pc)
            oval(-0.04, 0, 0.36, 0.68, Color(0.45, 0.45, 0.42))
            oval(-0.02, 0.52, 0.24, 0.2, STEEL)
            bar(-0.25, -0.4, 0.15, 0.35, 0.1, Color(0.74, 0.71, 0.62), false)
            ball(0.06, 0, 0.26, SKIN[2])
            bar(-0.18, 0, 0.12, 0, 0.13, INK, false)
        "council_of_elders":
            bar(0.1, 0.55, 0.95, 0.1, 0.08, Color(0.6, 0.47, 0.3))
            ball(0.95, 0.1, 0.1, [BRASS.darkened(0.2), STEEL, Color(0.85, 0.8, 0.7)][i % 3])
            oval(-0.14, 0, 0.46, 0.62, [Color(0.68, 0.66, 0.58), Color(0.54, 0.53, 0.48), Color(0.6, 0.56, 0.46)][i % 3])
            oval(-0.2, 0, 0.28, 0.46, Color(0.44, 0.42, 0.38))
            bar(-0.1, -0.56, -0.1, 0.56, 0.12, pc, false)
            ball(0.02, 0, 0.23, SKIN[i % 3])
            oval(-0.05, 0, 0.17, 0.2, Color(0.9, 0.9, 0.87))
        _:
            push_error("UnitFigures: no figure for %s" % u)


func tracks(h, c := Color(0.38, 0.38, 0.4)) -> void:
    for s in [-1, 1]:
        block(-h.x + 0.18, (h.y - 0.34) * s - 0.17, h.x - 0.18, (h.y - 0.34) * s + 0.17, Color(0.2, 0.2, 0.21))
        var k: float = -h.x + 0.3
        while k < h.x - 0.25:
            bar(k, (h.y - 0.34) * s - 0.15, k, (h.y - 0.34) * s + 0.15, 0.05, c, false)
            k += 0.24


func wheels(h, xs) -> void:
    for x in xs:
        for s in [-1, 1]:
            block(x - 0.3, (h.y - 0.28) * s - 0.13, x + 0.3, (h.y - 0.28) * s + 0.13, Color(0.12, 0.12, 0.12))


func hull(u: String, h: Vector2, pc: Color) -> void:
    match u:
        "hto_tank", "tank":
            var w := PALE if u == "hto_tank" else Color(0.5, 0.53, 0.52)
            tracks(h)
            block(-h.x + 0.24, -h.y + 0.5, h.x - 0.24, h.y - 0.5, w.darkened(0.14))
            block(-h.x + 0.3, -0.45, -h.x + 0.68, 0.45, w.darkened(0.5))
            block(h.x - 0.66, -0.6, h.x - 0.44, 0.6, pc)
            bar(h.x - 0.5, 0.5, h.x - 0.02, 0.5, 0.1, GUN)
            if u == "hto_tank":
                block(-0.95, 0.42, -0.45, 0.72, Color(0.55, 0.52, 0.44), false)
            bar(0.3, 0, h.x + 0.05, 0, 0.18, STEEL)
            ball(-0.15, 0, 0.58, w)
            ball(-0.32, 0.2, 0.2, pc)
            visor(0.3, TEAL if u == "hto_tank" else Color(0.9, 0.7, 0.25), 0.2)
        "armored_carrier", "transport":
            var w := PALE if u == "armored_carrier" else Color(0.5, 0.53, 0.52)
            tracks(h)
            mirrored([h.x - 0.2, -0.35, h.x - 0.55, -h.y + 0.42, -h.x + 0.22, -h.y + 0.42], w)
            block(-h.x + 0.26, -0.42, -h.x + 0.5, 0.42, w.darkened(0.5))
            block(-0.95, -0.45, 0.05, 0.45, w.darkened(0.2))
            bar(-0.45, -0.45, -0.45, 0.45, 0.05, INK, false)
            block(0.2, -0.58, 0.42, 0.58, pc)
            if u == "armored_carrier":
                block(-0.9, -0.66, -0.3, -0.5, Color(0.55, 0.52, 0.44), false)
            bar(0.75, 0.28, 1.35, 0.28, 0.1, GUN)
            ball(0.75, 0.28, 0.2, w.darkened(0.1))
            bar(1.18, -0.3, 1.18, 0.08, 0.09, TEAL if u == "armored_carrier" else Color(0.9, 0.7, 0.25), false)
        "raider_truck":
            wheels(h, [-1.15, -0.3, 1.05])
            block(-h.x + 0.22, -0.66, 0.35, 0.66, Color(0.35, 0.25, 0.18))
            for y in [-0.4, -0.13, 0.14, 0.41]:
                bar(-h.x + 0.26, y, 0.3, y, 0.04, Color(0.5, 0.37, 0.26), false)
            block(-h.x + 0.22, -0.72, 0.35, -0.58, RUST)
            block(-h.x + 0.22, 0.58, 0.35, 0.72, RUST.lightened(0.18))
            block(-1.35, -0.5, -0.85, -0.1, Color(0.62, 0.5, 0.34))
            ball(-1.05, 0.28, 0.2, STEEL)
            mirrored([h.x - 0.2, -0.42, 1.0, -0.62, 0.42, -0.66], RUST)
            block(0.62, -0.5, 0.88, 0.5, Color(0.25, 0.3, 0.32))
            block(1.05, -0.45, 1.28, 0.45, pc)
            bar(-0.2, 0, 0.75, 0, 0.12, GUN)
            ball(-0.25, 0, 0.22, STEEL)
            ball(-0.45, 0, 0.15, SKIN[0])
        "grown_hull":
            var g := GREEN
            for s in [-1, 1]:
                for x in [-1.2, -0.6, 0.0, 0.6, 1.15]:
                    oval(x, (h.y - 0.3) * s, 0.22, 0.17, g.darkened(0.4))
            oval(-0.05, 0, h.x - 0.22, h.y - 0.36, g)
            for x in [-1.1, -0.7, -0.3, 0.1]:
                canvas.draw_arc(Vector2(x - 0.5, 0), 0.75, -0.75, 0.75, 14, g.darkened(0.35), 0.07)
            bar(-1.3, -0.2, -0.2, -0.2, 0.08, BRASS)
            bar(-1.3, 0.2, -0.2, 0.2, 0.08, BRASS)
            ball(-1.3, 0, 0.2, BRASS)
            oval(0.45, 0, 0.16, 0.5, pc)
            bar(0.75, 0.3, 1.4, 0.3, 0.1, GUN)
            ball(0.75, 0.3, 0.17, BRASS)
            ball(1.18, -0.18, 0.15, Color(0.65, 0.95, 0.55))
            ball(1.28, 0.06, 0.1, Color(0.65, 0.95, 0.55))
        "war_wagon":
            wheels(h, [-1.0, 0.95])
            block(-h.x + 0.24, -0.68, h.x - 0.3, 0.68, Color(0.45, 0.37, 0.28))
            for y in [-0.42, -0.14, 0.14, 0.42]:
                bar(-h.x + 0.26, y, h.x - 0.32, y, 0.04, Color(0.3, 0.25, 0.19), false)
            block(-1.4, -0.6, 0.35, 0.6, Color(0.68, 0.66, 0.58))  # canvas
            for x in [-1.05, -0.6, -0.15]:
                bar(x, -0.6, x, 0.6, 0.05, Color(0.5, 0.48, 0.42), false)
            block(-1.0, 0.12, -0.68, 0.42, Color(0.48, 0.46, 0.42), false)
            block(0.06, -0.6, 0.24, 0.6, pc, false)
            bar(0.75, 0.32, 1.4, 0.32, 0.1, GUN)
            ball(0.75, -0.2, 0.16, SKIN[1])
            ball(0.62, 0.3, 0.15, SKIN[0])
            for y in [-0.5, -0.17, 0.17, 0.5]:
                poly([h.x - 0.3, y - 0.1, h.x, y, h.x - 0.3, y + 0.1], STEEL)
        "speeder_harasser", "speeder_hunter":
            mirrored([h.x - 0.08, 0, 0.35, -0.3, -0.75, -0.34, -h.x + 0.18, -0.18], RUST)
            for s in [-1, 1]:
                poly([-0.95, 0.3 * s, -0.2, 0.34 * s, -0.35, 0.58 * s, -1.0, 0.56 * s], pc)
            block(-h.x + 0.16, -0.14, -h.x + 0.4, 0.14, Color(0.95, 0.6, 0.2))
            cockpit(-0.12, 0, Color(0.35, 0.4, 0.42))
            if u == "speeder_harasser":
                bar(0.15, -0.36, 1.0, -0.3, 0.09, GUN)
                bar(0.15, 0.36, 1.0, 0.3, 0.09, GUN)
            else:
                bar(-0.5, 0.38, 1.2, 0.34, 0.13, GUN)
                bar(0.2, 0.365, 1.2, 0.34, 0.05, Color(0.5, 0.75, 0.85), false)
                block(0.0, -0.3, 0.3, -0.2, Color(0.93, 0.87, 0.72), false)
        _:
            push_error("UnitFigures: no vehicle for %s" % u)
