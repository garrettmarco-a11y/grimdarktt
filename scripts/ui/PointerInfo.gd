extends Node
class_name PointerInfo
## Tells the player about what the mouse points at on the battlefield:
##   - a terrain piece: its name and what it does, in the label beside the mouse
##     (HUD.show_pointer_label). A squad standing there hides it;
##   - in the Shooting phase, an enemy squad the player's squad may shoot at now:
##     the cover it has from that squad (MoveBox.show_cover). A target waiting
##     for its confirming click keeps its line wherever the mouse goes.
## Display only: it reads the match and changes nothing.

var _main: Main
## Where the mouse is, in board units and in the viewport; null off the
## battlefield.
var _at = null
var _at_screen := Vector2.ZERO


func bind(main: Main) -> void:
    _main = main
    # Whatever changes who may shoot, or where anyone stands, may change the text.
    main.activation.activation_changed.connect(refresh)
    main.selection.selection_changed.connect(func(_state): refresh())
    main.turn_manager.phase_changed.connect(func(_phase, _turn): refresh())
    main.turn_manager.game_ended.connect(func(_turn): refresh())
    main.shooting_input.pending_changed.connect(func(_firing, _target): refresh())
    main.battle.squad_removed.connect(func(_state): refresh())


func _input(event: InputEvent) -> void:
    if event is InputEventMouseMotion:
        # A box over the battlefield, or beside it, has the mouse to itself.
        var over_box := get_viewport().gui_get_hovered_control() != null
        point_at(null if over_box else _main.game_board.pixels_to_units(_main.game_board.get_local_mouse_position()),
            get_viewport().get_mouse_position())


## The mouse is at `at` (board units; null: not over the battlefield), which is
## `at_screen` in the viewport.
func point_at(at: Variant, at_screen := Vector2.ZERO) -> void:
    _at = at if at != null and _main.game_board.contains_point(at) else null
    _at_screen = at_screen
    refresh()


func refresh() -> void:
    var squad := squad_at(_at)
    _main.hud.show_pointer_label(terrain_text(_main.terrain, _at) if squad == null else "", _at_screen)
    _main.hud.move_box.show_cover(_cover_text(squad))


## The squad drawn at `at` (board units), or null.
func squad_at(at: Variant) -> SquadState:
    if at == null:
        return null
    var token := _main.squad_layer.token_at(_main.game_board.units_to_pixels(at))
    return token.state if token else null


## "Ruins\n<what they do>" for the piece at `at`; "" where there is none.
static func terrain_text(terrain: TerrainMap, at: Variant) -> String:
    if terrain == null or at == null:
        return ""
    var piece := terrain.piece_drawn_at(at)
    if piece == null or piece.terrain_name.is_empty():
        return ""
    return piece.terrain_name if piece.summary.is_empty() else "%s\n%s" % [piece.terrain_name, piece.summary]


## "Raider Squad: light cover from Line Squad", or "" when there is no shot to judge.
static func cover_text(target: SquadState, firing: SquadState, terrain: TerrainMap) -> String:
    var cover := TerrainRules.shot_cover(target, firing, terrain)
    var effect: String = ["", " (saves +1)", " (saves +1, harder to hit)"][cover]
    return "%s: %s cover from %s%s" % [target.data.display_name, TerrainPiece.cover_name(cover).to_lower() \
        if cover != TerrainPiece.Cover.NONE else "no", firing.data.display_name, effect]


func _cover_text(pointed: SquadState) -> String:
    if _main.shooting_input.has_pending():
        return cover_text(_main.shooting_input.get_pending_target(), _main.shooting_input.get_pending_firing(), _main.terrain)
    if pointed == null or _main.computer.is_choosing() or _main.turn_manager.is_game_over():
        return ""
    var firing := _main.shooting_input.firing_squad()
    if firing and _main.turn_manager.current_phase == TurnManager.Phase.SHOOTING \
            and pointed.get_player() != firing.get_player():
        if AbilityRules.marks(firing):
            return ""
        var shield := AbilityRules.shield_of(pointed, firing, _main.battle.get_squads())
        if shield:
            return AbilityText.shielded(pointed, shield)
    if firing == null or pointed not in _main.shootable_by(firing):
        return ""
    return cover_text(pointed, firing, _main.terrain)
