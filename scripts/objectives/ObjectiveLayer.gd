extends Node2D
class_name ObjectiveLayer
## Draws the battlefield's fixed objectives above the terrain and beneath the
## movement overlay and squad tokens. Visual only: it owns no objective or
## control state, and shows control as ObjectiveRules computes it from the
## models' current positions. Must be a direct child of a GameBoard.
##
## Each objective is a marker with its display name and its control-radius
## outline: neutral when uncontrolled, the controlling player's colour when
## controlled, and dashed in both players' colours when contested.
##
## Where objectives score in pairs (RelaySchedule), a tag under each name says
## which are live and which are next. A live one is lit: a second ring, a
## stronger fill and a filled marker. One that is neither is gray and has no tag,
## whoever stands there.

const CONTESTED_DASHES := 24
const OUTLINE_WIDTH := 2.0
const MARKER_RADIUS := 6.0
const FILL_ALPHA := 0.10
const LABEL_SIZE := 14
const TAG_SIZE := 13
const LIVE_COLOR := Color(1.0, 0.86, 0.45)
const OFF_COLOR := Color(0.55, 0.55, 0.55, 0.7)
const LIVE_FILL_ALPHA := 0.24
## How far inside the outline a live objective's second ring lies, in pixels.
const LIVE_RING_GAP := 6.0
const TAGS := {RelaySchedule.Standing.OFF: "", RelaySchedule.Standing.LIVE: "LIVE", RelaySchedule.Standing.NEXT: "NEXT",
    RelaySchedule.Standing.LIVE_AND_NEXT: "LIVE + NEXT"}

var _objectives: Array[ObjectiveSetup] = []
var _battle: BattleState
var _relays: RelaySchedule


## Shows `objectives`, with control from the squads on `battle`, and redraws
## whenever a squad is added or removed or its models, position or morale
## change.
func bind(objectives: Array[ObjectiveSetup], battle: BattleState, relays: RelaySchedule = null) -> void:
    _relays = relays
    if relays:
        relays.changed.connect(queue_redraw)
    _objectives = objectives
    _battle = battle
    battle.squad_added.connect(_watch)
    battle.squad_removed.connect(_unwatch)
    battle.squad_embarked.connect(_unwatch)
    battle.squad_disembarked.connect(_watch)
    for squad in battle.get_squads():
        _watch(squad)
    queue_redraw()


func get_objectives() -> Array[ObjectiveSetup]:
    return _objectives


## The control shown for `objective` now (as ObjectiveRules computes it).
func displayed_status(objective: ObjectiveSetup) -> ObjectiveRules.Status:
    return ObjectiveRules.status_of(objective, _battle) if _battle else ObjectiveRules.Status.new()


## "LIVE", "NEXT" or "LIVE + NEXT"; "" for one that is neither, or where every
## objective scores in every round.
func tag_of(objective: ObjectiveSetup) -> String:
    return TAGS[_relays.standing_of(objective)] if _in_pairs() else ""


## True if `objective` is drawn gray: it scores neither this round nor the next.
func is_off(objective: ObjectiveSetup) -> bool:
    return _in_pairs() and _relays.standing_of(objective) == RelaySchedule.Standing.OFF


func _in_pairs() -> bool:
    return _relays != null and _relays.is_active()


## Outline colours for `status`: one colour, or both players' for contested.
static func colors_for(status: ObjectiveRules.Status) -> Array[Color]:
    var colors: Array[Color] = []
    match status.control:
        ObjectiveRules.ControlState.CONTROLLED:
            colors.append(SquadToken.PLAYER_COLORS[status.player])
        ObjectiveRules.ControlState.CONTESTED:
            colors.append(SquadToken.PLAYER_COLORS[TurnManager.PLAYER_ONE])
            colors.append(SquadToken.PLAYER_COLORS[TurnManager.PLAYER_TWO])
        _:
            colors.append(SquadToken.NEUTRAL_COLOR)
    return colors


func _draw() -> void:
    var board := get_parent() as GameBoard
    if board == null:
        return
    var font := ThemeDB.fallback_font
    for objective in _objectives:
        var centre := board.units_to_pixels(objective.position)
        var radius := objective.control_radius * board.pixels_per_unit
        var colors := colors_for(displayed_status(objective))
        var is_live := _in_pairs() and objective in _relays.live()
        if is_off(objective):
            colors = [OFF_COLOR]
        var fill := colors[0] if colors.size() == 1 else SquadToken.NEUTRAL_COLOR
        draw_circle(centre, radius, Color(fill, LIVE_FILL_ALPHA if is_live else FILL_ALPHA))
        if colors.size() == 1:
            draw_arc(centre, radius, 0.0, TAU, 64, colors[0], OUTLINE_WIDTH)
        else:
            var step := TAU / CONTESTED_DASHES
            for i in CONTESTED_DASHES:
                draw_arc(centre, radius, i * step, (i + 1) * step, 6, colors[i % 2], OUTLINE_WIDTH)
        if is_live:
            draw_arc(centre, radius - LIVE_RING_GAP, 0.0, TAU, 64, LIVE_COLOR, OUTLINE_WIDTH)
        draw_circle(centre, MARKER_RADIUS, LIVE_COLOR if is_live else Color(0.08, 0.08, 0.09, 0.85))
        draw_circle(centre, MARKER_RADIUS, fill, false, 1.5)
        var text_size := font.get_string_size(objective.display_name, HORIZONTAL_ALIGNMENT_CENTER, -1, LABEL_SIZE)
        draw_string(font, centre + Vector2(-text_size.x / 2.0, -MARKER_RADIUS - 4.0), objective.display_name,
            HORIZONTAL_ALIGNMENT_CENTER, -1, LABEL_SIZE, OFF_COLOR if is_off(objective) else Color(0.95, 0.92, 0.8))
        var tag := tag_of(objective)
        if tag:
            var tag_size := font.get_string_size(tag, HORIZONTAL_ALIGNMENT_CENTER, -1, TAG_SIZE)
            var at := centre + Vector2(-tag_size.x / 2.0, MARKER_RADIUS + tag_size.y)
            draw_string_outline(font, at, tag, HORIZONTAL_ALIGNMENT_CENTER, -1, TAG_SIZE, 4, Color(0.05, 0.05, 0.06, 0.9))
            draw_string(font, at, tag, HORIZONTAL_ALIGNMENT_CENTER, -1, TAG_SIZE, LIVE_COLOR if is_live else Color.WHITE)


func _watch(squad: SquadState) -> void:
    for changed in [squad.position_changed, squad.models_changed, squad.morale_changed]:
        if not changed.is_connected(_on_squad_changed):
            changed.connect(_on_squad_changed)
    queue_redraw()


func _unwatch(squad: SquadState) -> void:
    for changed in [squad.position_changed, squad.models_changed, squad.morale_changed]:
        if changed.is_connected(_on_squad_changed):
            changed.disconnect(_on_squad_changed)
    queue_redraw()


func _on_squad_changed(_squad: SquadState) -> void:
    queue_redraw()
