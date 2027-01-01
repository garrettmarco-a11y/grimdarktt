extends Control
class_name PhaseBanner
## The strip above the battlefield: the round and who acts first in it, all six
## phases with the current one lit, and the score as of the last scoring
## checkpoint (never live control). The HUD adds the speed, view, volume and Menu buttons to
## `right_side`.

var round_label: Label
var first_label: Label
## Phase -> its label; the current one is brass.
var phase_labels := {}
var score_label: Label
## Player -> the label with their victory points.
var points_labels := {}
var right_side: HBoxContainer
## The phase lit now, or -1 for none.
var current_phase := -1

var _round_limit := 0
var _lit := UiTheme.style(UiTheme.BRASS, UiTheme.BRASS)
var _unlit := UiTheme.style(Color("1c1915"), Color("1c1915"))


func _init() -> void:
    name = "PhaseBanner"
    mouse_filter = Control.MOUSE_FILTER_IGNORE
    var row := HBoxContainer.new()
    row.mouse_filter = Control.MOUSE_FILTER_IGNORE
    row.set_anchors_preset(Control.PRESET_FULL_RECT)
    add_child(row)
    var names := VBoxContainer.new()
    names.custom_minimum_size.x = 150.0
    names.alignment = BoxContainer.ALIGNMENT_CENTER
    names.mouse_filter = Control.MOUSE_FILTER_IGNORE
    names.add_theme_constant_override("separation", -3)
    row.add_child(names)
    round_label = _line(HORIZONTAL_ALIGNMENT_LEFT, 20, UiTheme.TEXT, UiTheme.HEADING_FONT)
    names.add_child(round_label)
    first_label = _line(HORIZONTAL_ALIGNMENT_LEFT, UiTheme.SMALL, UiTheme.DIM_TEXT)
    names.add_child(first_label)
    for box in [_lit, _unlit]:
        box.content_margin_left = 6.0
        box.content_margin_right = 6.0
    for phase in TurnManager.Phase.values():
        var chip := _line(HORIZONTAL_ALIGNMENT_CENTER, 17, UiTheme.DIM_TEXT, UiTheme.HEADING_FONT)
        chip.text = TurnManager.phase_to_string(phase)
        chip.size_flags_vertical = Control.SIZE_EXPAND_FILL
        phase_labels[phase] = chip
        row.add_child(chip)
    right_side = HBoxContainer.new()
    right_side.mouse_filter = Control.MOUSE_FILTER_IGNORE
    right_side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    right_side.alignment = BoxContainer.ALIGNMENT_END
    right_side.add_theme_constant_override("separation", 5)
    row.add_child(right_side)
    var score := HBoxContainer.new()
    score.mouse_filter = Control.MOUSE_FILTER_IGNORE
    for player in [TurnManager.PLAYER_ONE, TurnManager.PLAYER_TWO]:
        var points := _line(HORIZONTAL_ALIGNMENT_CENTER, 20, Color.WHITE, UiTheme.HEADING_FONT)
        points.custom_minimum_size = Vector2(30.0, 0.0)
        points.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        points.add_theme_stylebox_override("normal", UiTheme.style(UiTheme.PLAYER_FILL[player], UiTheme.PLAYER_FILL[player]))
        points_labels[player] = points
    score_label = _line(HORIZONTAL_ALIGNMENT_CENTER, UiTheme.SMALL, UiTheme.DIM_TEXT)
    score_label.text = "VP"
    score.add_child(points_labels[TurnManager.PLAYER_ONE])
    score.add_child(score_label)
    score.add_child(points_labels[TurnManager.PLAYER_TWO])
    right_side.add_child(score)
    _light(-1)
    _show_points(VictoryRules.zero_scores())


func show_phase(phase: TurnManager.Phase, turn: int, first_player: int) -> void:
    round_label.text = "Round %d of %d" % [turn, _round_limit] if _round_limit > 0 else "Round %d" % turn
    first_label.text = "Player %d acts first" % first_player
    _light(phase)


## `player_name` as SeatSettings.label gives it.
func show_deployment(player_name: String, arrival_round := 0) -> void:
    round_label.text = "Round %d, arrivals" % arrival_round if arrival_round > 0 else "Deployment"
    first_label.text = "%s places" % player_name
    _light(-1)


func show_game_over(turn: int) -> void:
    round_label.text = "Game over"
    first_label.text = "after %d round%s" % [turn, "" if turn == 1 else "s"]
    _light(-1)


## The score before any checkpoint.
func show_initial_score(round_limit: int) -> void:
    _round_limit = round_limit
    _show_points(VictoryRules.zero_scores())


## The accumulated score after checkpoint `score`.
func show_score(score: VictoryRules.RoundScore) -> void:
    _show_points(score.totals)


func _show_points(totals: Dictionary) -> void:
    for player in points_labels:
        points_labels[player].text = str(totals.get(player, 0))


func _light(phase: int) -> void:
    current_phase = phase
    for each in phase_labels:
        var label: Label = phase_labels[each]
        label.add_theme_stylebox_override("normal", _lit if each == phase else _unlit)
        label.add_theme_color_override("font_color", UiTheme.ON_BRASS if each == phase else UiTheme.DIM_TEXT)


static func _line(alignment: HorizontalAlignment, size: int, color: Color, font: Font = null) -> Label:
    var label := UiTheme.label(size, color, font)
    label.autowrap_mode = TextServer.AUTOWRAP_OFF
    label.horizontal_alignment = alignment
    label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
    return label
