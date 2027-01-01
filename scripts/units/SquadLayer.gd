extends Node2D
class_name SquadLayer
## Draws the battlefield's squads: keeps one SquadToken per SquadState in a
## BattleState, points each token at its state's position, and turns mouse
## clicks into squad_clicked / empty_space_clicked (left button, plus
## squad_double_clicked on a double-click) and squad_right_clicked /
## destination_clicked (right button). It reads only clicks no interface
## control has taken (_unhandled_input).
##
## Drags: a left press on a squad that was already selected, then a pointer
## movement of more than DRAG_THRESHOLD screen pixels with the button held,
## becomes a drag: drag_started (with where the press began), drag_moved as the
## pointer moves, then drag_released on release, or drag_cancelled on a
## right-click meanwhile (which then is not a right-click order). A press that
## never travels that far stays an ordinary click. A double-click is reported
## (squad_double_clicked) on its release, and only if it did not become a drag.
## The press still selects as a click does (squad_clicked on press).
##
## Must be a direct child of a GameBoard. Knows nothing about turns or phases
## and owns no battlefield or selection state.

signal squad_clicked(state: SquadState)
## A left double-click on a squad's token (after its squad_clicked).
signal squad_double_clicked(state: SquadState)
signal empty_space_clicked
## A right-click on empty space at `board_point` (board units).
signal destination_clicked(board_point: Vector2)
## A right-click on a squad's token at `board_point` (board units).
signal squad_right_clicked(state: SquadState, board_point: Vector2)
## A drag of the selected squad `state` began; `press_point` is where the press
## was (board units).
signal drag_started(state: SquadState, press_point: Vector2)
## The pointer is at `board_point` (board units) during a drag of `state`.
signal drag_moved(state: SquadState, board_point: Vector2)
## The drag of `state` ended with a release at `board_point` (board units).
signal drag_released(state: SquadState, board_point: Vector2)
## The drag of `state` was abandoned (a right-click during it).
signal drag_cancelled(state: SquadState)

## Screen pixels a left press must travel before it counts as a drag.
const DRAG_THRESHOLD := 8.0

@export var token_scene: PackedScene = preload("res://scenes/units/SquadToken.tscn")

## Keeps the drawings of the units in this match.
var atlas := UnitAtlas.new()
## Symbols (the tactical view) instead of figures (the art view).
var is_tactical := false:
    set(value):
        if value == is_tactical:
            return
        is_tactical = value
        get_tokens().map(_update_looks)

var _tokens: Dictionary = {}
## The squad under the current left press, while the button is held.
var _press_state: SquadState
## True if that squad was already selected when pressed (it may be dragged).
var _press_armed := false
var _press_screen := Vector2.ZERO
var _press_board := Vector2.ZERO
var _dragging := false
## A double-click waiting for its release (dropped if it becomes a drag).
var _double_pending := false


func _ready() -> void:
    add_child(atlas)
    get_viewport().size_changed.connect(_fit_atlas)
    _fit_atlas()


## Draws the units anew for the size they now have on the screen.
func _fit_atlas() -> void:
    if not is_inside_tree():
        return
    var board := get_parent() as GameBoard
    var on_screen := get_viewport().get_final_transform() * get_global_transform_with_canvas()
    atlas.set_density((board.pixels_per_unit if board else 1.0) * on_screen.get_scale().x)
    get_tokens().map(func(token: SquadToken) -> void: token.queue_redraw())


## True while a drag is in progress.
func is_dragging() -> bool:
    return _dragging


## Shows every squad in `battle` and follows its later additions and removals.
func bind_battle(battle: BattleState) -> void:
    battle.squad_added.connect(_add_token)
    battle.squad_removed.connect(_remove_token)
    battle.squad_embarked.connect(_remove_token)
    battle.squad_disembarked.connect(_add_token)
    for state in battle.get_squads():
        _add_token(state)


func get_tokens() -> Array[SquadToken]:
    var tokens: Array[SquadToken] = []
    for child in get_children():
        if child is SquadToken:
            tokens.append(child)
    return tokens


func get_token(squad_id: StringName) -> SquadToken:
    return _tokens.get(squad_id)


## Rings model `model_id` of `squad` as the one a wound-allocation option points
## at, clearing that ring from every other token; a null squad or a model_id of
## -1 clears it everywhere. Display only.
func highlight_model(squad: SquadState, model_id: int) -> void:
    for token in get_tokens():
        token.hovered_model_id = model_id if squad != null and token.state == squad else -1


## The topmost token under `local_point` (this layer's local pixels), or null.
func token_at(local_point: Vector2) -> SquadToken:
    var tokens := get_tokens()
    for i in range(tokens.size() - 1, -1, -1):
        var token := tokens[i]
        if token.contains_local_point(local_point - token.position):
            return token
    return null


## Turns the figures of `squad` towards `target`. Display only, and not for a
## vehicle, which turns by the rules alone.
func turn_figures(squad: SquadState, target: SquadState) -> void:
    var token := get_token(squad.squad_id)
    var between := target.board_position - squad.board_position
    if token and not squad.is_vehicle() and between != Vector2.ZERO:
        token.figure_degrees = rad_to_deg(between.angle())


## Turns both sides of an attack in close combat towards each other.
func face_off(result: CombatResult) -> void:
    turn_figures(result.attacker_squad, result.target_squad)
    turn_figures(result.target_squad, result.attacker_squad)


## How each living model of the token's squad looks now.
func _update_looks(token: SquadToken) -> void:
    var looks: Array[UnitArt.Look] = []
    for model in token.state.get_living_models():
        var look := UnitArt.look_of(token.state, model, is_tactical)
        if look == null:
            return
        looks.append(atlas.keep(look))
    token.looks = looks


## Shows `selected` as selected and every other squad as not selected.
func show_selection(selected: SquadState) -> void:
    for token in get_tokens():
        token.selected = selected != null and token.state == selected


## Shows each squad's activation state: `displays` maps SquadState ->
## SquadToken.ActivationDisplay; squads not listed are shown NEUTRAL.
func show_activation_states(displays: Dictionary) -> void:
    for token in get_tokens():
        token.activation_display = displays.get(token.state, SquadToken.ActivationDisplay.NEUTRAL)


func _add_token(state: SquadState) -> void:
    var token := token_scene.instantiate() as SquadToken
    token.name = String(state.squad_id)
    token.state = state
    token.atlas = atlas
    token.figure_degrees = state.facing_degrees
    _tokens[state.squad_id] = token
    add_child(token)
    state.position_changed.connect(_sync_token_position)
    state.models_changed.connect(_sync_token_models)
    state.morale_changed.connect(_sync_token_morale)
    state.carrying_changed.connect(_sync_token_passengers)
    _sync_token_position(state)
    _sync_token_models(state)
    _sync_token_morale(state)
    _sync_token_passengers(state)


func _remove_token(state: SquadState) -> void:
    if state == _press_state:
        var was_dragging := _dragging
        _end_press()
        if was_dragging:
            drag_cancelled.emit(state)
    var token: SquadToken = _tokens.get(state.squad_id)
    if token == null:
        return
    state.position_changed.disconnect(_sync_token_position)
    state.models_changed.disconnect(_sync_token_models)
    state.morale_changed.disconnect(_sync_token_morale)
    state.carrying_changed.disconnect(_sync_token_passengers)
    _tokens.erase(state.squad_id)
    remove_child(token)
    token.queue_free()


func _sync_token_position(state: SquadState) -> void:
    var token: SquadToken = _tokens.get(state.squad_id)
    var board := get_parent() as GameBoard
    if token and board:
        var moved := board.units_to_pixels(state.board_position) - token.target_position
        if token.looks and not moved.is_zero_approx():
            token.figure_degrees = rad_to_deg(moved.angle())
        token.target_position = board.units_to_pixels(state.board_position)
        token.model_offsets = _model_offsets(state, board)
        token.facing_degrees = state.facing_degrees


## Redraws the token's living models around its anchor, at their base sizes.
## A casualty can move the anchor to a new leader, so the token jumps there
## rather than gliding.
func _sync_token_models(state: SquadState) -> void:
    var token: SquadToken = _tokens.get(state.squad_id)
    var board := get_parent() as GameBoard
    if token == null or board == null:
        return
    token.target_position = board.units_to_pixels(state.board_position)
    token.model_offsets = _model_offsets(state, board)
    var radii: Array[float] = []
    for model in state.get_living_models():
        radii.append(model.get_base_radius() * board.pixels_per_unit)
    token.model_radii = radii
    token.pixels_per_unit = board.pixels_per_unit
    var leader := state.get_leader()
    token.hull = leader.get_footprint() if leader and not leader.get_footprint().is_round() else null
    if leader:
        token.radius = leader.get_footprint().inner_reach() * board.pixels_per_unit
    _update_looks(token)
    token.snap_to_target()


## Each living model's position relative to the anchor, in pixels.
func _model_offsets(state: SquadState, board: GameBoard) -> Array[Vector2]:
    var offsets: Array[Vector2] = []
    for model in state.get_living_models():
        offsets.append(board.units_to_pixels(model.position - state.board_position))
    return offsets


func _sync_token_morale(state: SquadState) -> void:
    var token: SquadToken = _tokens.get(state.squad_id)
    if token:
        token.morale_status = state.morale_status


func _sync_token_passengers(state: SquadState) -> void:
    var token: SquadToken = _tokens.get(state.squad_id)
    if token:
        token.queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
    var motion := event as InputEventMouseMotion
    if motion:
        _on_motion(motion)
        return
    var click := event as InputEventMouseButton
    if click == null:
        return
    if not click.pressed:
        if click.button_index == MOUSE_BUTTON_LEFT:
            _on_left_release(click)
        return
    var local_point := get_global_transform_with_canvas().affine_inverse() * click.position
    if click.button_index == MOUSE_BUTTON_RIGHT and _dragging:
        var dragged := _press_state
        _end_press()
        drag_cancelled.emit(dragged)
        get_viewport().set_input_as_handled()
        return
    if click.button_index == MOUSE_BUTTON_RIGHT:
        var board := get_parent() as GameBoard
        if board:
            var board_point := board.pixels_to_units(local_point)
            var target := token_at(local_point)
            if target:
                squad_right_clicked.emit(target.state, board_point)
            else:
                destination_clicked.emit(board_point)
            get_viewport().set_input_as_handled()
        return
    if click.button_index != MOUSE_BUTTON_LEFT:
        return
    var token := token_at(local_point)
    _end_press()
    if token:
        _press_state = token.state
        _press_armed = token.selected
        _press_screen = click.position
        _press_board = _board_point(local_point)
        _double_pending = click.double_click
        squad_clicked.emit(token.state)
    else:
        empty_space_clicked.emit()
    get_viewport().set_input_as_handled()


func _on_motion(motion: InputEventMouseMotion) -> void:
    if _press_state == null or not (motion.button_mask & MOUSE_BUTTON_MASK_LEFT):
        return
    if not _dragging:
        if not _press_armed or motion.position.distance_to(_press_screen) <= DRAG_THRESHOLD:
            return
        _dragging = true
        _double_pending = false
        drag_started.emit(_press_state, _press_board)
        if _press_state == null:
            return  # a listener ended the drag at once
    var local_point := get_global_transform_with_canvas().affine_inverse() * motion.position
    drag_moved.emit(_press_state, _board_point(local_point))
    get_viewport().set_input_as_handled()


func _on_left_release(click: InputEventMouseButton) -> void:
    var state := _press_state
    var was_dragging := _dragging
    var double := _double_pending
    _end_press()
    if state == null:
        return
    if was_dragging:
        var local_point := get_global_transform_with_canvas().affine_inverse() * click.position
        drag_released.emit(state, _board_point(local_point))
        get_viewport().set_input_as_handled()
    elif double:
        squad_double_clicked.emit(state)
        get_viewport().set_input_as_handled()


func _end_press() -> void:
    _press_state = null
    _press_armed = false
    _dragging = false
    _double_pending = false


func _board_point(local_point: Vector2) -> Vector2:
    var board := get_parent() as GameBoard
    return board.pixels_to_units(local_point) if board else local_point
