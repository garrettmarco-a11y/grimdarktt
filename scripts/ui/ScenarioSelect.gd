extends Control
class_name ScenarioSelect
## The application's entry point. Each playable scenario has a card with its name,
## description, a summary and a small map, all read from its ScenarioData; one is
## selected. Each player has a box: who plays the seat, its force, and the squads
## that force brings. Players with the Standard force can have an armored walker.
## Start Match plays the selected scenario in the shared match scene.
##
## The scenarios are the ScenarioData resources listed in `scenarios` (set in
## ScenarioSelect.tscn); the screen copies nothing from them and builds no
## match itself: it hands the selected resource to Main, which builds the match
## and runs deployment as always. The squads listed are those Main would deploy.

signal selection_changed(index: int)

## The shared match scene every scenario is played in.
const MAIN_SCENE := "res://scenes/core/Main.tscn"
const PLAYERS := [TurnManager.PLAYER_ONE, TurnManager.PLAYER_TWO]
## Where things stand on the 1600 x 900 screen, as on the match screen.
const TITLE_RECT := Rect2(40, 22, 1520, 48)
const CARDS_RECT := Rect2(40, 84, 1520, 356)
const PLAYER_BOXES := {TurnManager.PLAYER_ONE: Rect2(40, 460, 752, 336), TurnManager.PLAYER_TWO: Rect2(808, 460, 752, 336)}
const FOOT_RECT := Rect2(40, 816, 1520, 48)

## The scenarios offered, in order.
@export var scenarios: Array[ScenarioData] = []
## The scenario selected when the screen opens, if it is one of `scenarios`
## (matched by resource path, else by name); otherwise the first.
var initial_scenario: ScenarioData
## Who plays each seat, with which force and with or without a walker, as chosen here;
## handed on to the match.
var seats := SeatSettings.new()
## Index in `scenarios` of the selected scenario.
var selected_index := 0

## The whole screen, UiTheme.DESIGN_SIZE large, centred in the window.
var frame := Control.new()
var entries_box := HBoxContainer.new()
var player_boxes := {}
var seat_options := {}
var force_options := {}
## The squads each player's force brings, a row each.
var squad_lists := {}
var walkers_check := CheckBox.new()
var start_button := UiTheme.button("Start Match")

var _group := ButtonGroup.new()
var _entries: Array[Button] = []


func _ready() -> void:
    frame.name = "Frame"
    frame.theme = UiTheme.theme()
    frame.size = UiTheme.DESIGN_SIZE
    add_child(frame)
    resized.connect(_layout)
    _layout()
    _build_title()
    _place(entries_box, CARDS_RECT)
    entries_box.add_theme_constant_override("separation", 16)
    for i in scenarios.size():
        var entry := _make_entry(scenarios[i])
        entry.toggled.connect(func(on: bool) -> void:
            if on:
                select(i))
        entries_box.add_child(entry)
        _entries.append(entry)
    for player in PLAYERS:
        _build_player(player)
    _build_foot()
    select(maxi(index_of(initial_scenario), 0))


func _layout() -> void:
    frame.position = ((size - UiTheme.DESIGN_SIZE) / 2.0).max(Vector2.ZERO)


func _place(part: Control, rect: Rect2) -> void:
    frame.add_child(part)
    part.position = rect.position
    part.size = rect.size


func _build_title() -> void:
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", 18)
    _place(row, TITLE_RECT)
    var title := UiTheme.label(38, UiTheme.BRASS_LIGHT, UiTheme.HEADING_FONT)
    title.text = "Grimdark TT"
    var prompt := UiTheme.label(UiTheme.BODY, UiTheme.DIM_TEXT)
    prompt.text = "Choose a battlefield, then who plays and with which force."
    prompt.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    for part in [title, prompt]:
        part.autowrap_mode = TextServer.AUTOWRAP_OFF
        row.add_child(part)


func _build_player(player: int) -> void:
    var box := UiBox.new("Player %d" % player)
    box.name = "Player%d" % player
    box.caption.add_theme_font_override("font", UiTheme.HEADING_FONT)
    box.caption.add_theme_font_size_override("font_size", UiTheme.HEADING)
    box.caption.add_theme_color_override("font_color", UiTheme.player_text(player))
    _place(box, PLAYER_BOXES[player])
    player_boxes[player] = box
    var choices := HBoxContainer.new()
    choices.add_theme_constant_override("separation", 12)
    box.rows.add_child(choices)
    var seat := _option(choices, "Played by", SeatSettings.SEAT_NAMES, seats.get_seat(player))
    seat.item_selected.connect(func(index: int) -> void: seats.set_seat(player, index as SeatSettings.Seat))
    seat_options[player] = seat
    var names := SeatSettings.Force.values().map(func(force: int) -> String:
        return SeatSettings.force_name(force as SeatSettings.Force))
    var force := _option(choices, "Force", names, seats.get_force(player))
    force.item_selected.connect(func(index: int) -> void:
        seats.set_force(player, index as SeatSettings.Force)
        _refresh_forces())
    force_options[player] = force
    var squads := VBoxContainer.new()
    squads.add_theme_constant_override("separation", 4)
    box.rows.add_child(squads)
    squad_lists[player] = squads


static func _option(to: Control, caption: String, choices: Array, chosen: int) -> OptionButton:
    var column := VBoxContainer.new()
    column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    column.add_theme_constant_override("separation", 3)
    to.add_child(column)
    var title := UiTheme.label(UiTheme.SMALL, UiTheme.DIM_TEXT)
    title.text = caption
    column.add_child(title)
    var option := OptionButton.new()
    option.focus_mode = Control.FOCUS_NONE
    for choice in choices:
        option.add_item(choice)
    option.select(chosen)
    column.add_child(option)
    return option


func _build_foot() -> void:
    var row := HBoxContainer.new()
    _place(row, FOOT_RECT)
    walkers_check.text = "Each player with the Standard force also brings an armored walker"
    walkers_check.focus_mode = Control.FOCUS_NONE
    walkers_check.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    walkers_check.button_pressed = seats.armored_walkers
    walkers_check.toggled.connect(func(on: bool) -> void:
        seats.armored_walkers = on
        _refresh_forces())
    row.add_child(walkers_check)
    var gap := Control.new()
    gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    row.add_child(gap)
    UiTheme.make_primary(start_button)
    start_button.custom_minimum_size.x = 260.0
    start_button.add_theme_font_size_override("font_size", UiTheme.HEADING)
    start_button.add_theme_font_override("font", UiTheme.HEADING_FONT)
    start_button.pressed.connect(start_match)
    start_button.disabled = scenarios.is_empty()
    row.add_child(start_button)


## The squads both forces bring to the selected scenario, and whether there is a
## walker to offer: only the Standard force can bring it.
func _refresh_forces() -> void:
    walkers_check.visible = PLAYERS.any(func(player: int) -> bool:
        return seats.get_force(player) == SeatSettings.Force.STANDARD)
    var scenario := get_selected_scenario()
    for player in PLAYERS:
        for row in squad_lists[player].get_children():
            squad_lists[player].remove_child(row)
            row.queue_free()
    if scenario == null:
        return
    for entry in Main.forces_for(scenario, seats):
        if entry:
            squad_lists[entry.player].add_child(_squad_row(entry.create_squad_data()))


static func _squad_row(data: SquadData) -> Control:
    var row := PanelContainer.new()
    var look := UiTheme.style(UiTheme.WELL, UiTheme.WELL)
    look.set_content_margin_all(5.0)
    look.content_margin_left = 10.0
    look.content_margin_right = 10.0
    row.add_theme_stylebox_override("panel", look)
    var parts := HBoxContainer.new()
    row.add_child(parts)
    var title := UiTheme.label(17, UiTheme.TEXT, UiTheme.HEADING_FONT)
    title.name = "Name"
    title.text = data.display_name
    title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    parts.add_child(title)
    var strength := UiTheme.label(UiTheme.BODY, UiTheme.DIM_TEXT)
    strength.name = "Strength"
    strength.autowrap_mode = TextServer.AUTOWRAP_OFF
    strength.text = strength_text(data)
    parts.add_child(strength)
    return row


## "12 models", or "Vehicle, 6 wounds".
static func strength_text(data: SquadData) -> String:
    if data.vehicle:
        return "Vehicle, %d wounds" % data.profile.wounds
    return "%d model%s" % [data.models.size(), "" if data.models.size() == 1 else "s"]


## Index in `scenarios` of `scenario` (same resource path, else same name), or -1.
func index_of(scenario: ScenarioData) -> int:
    if scenario == null:
        return -1
    for i in scenarios.size():
        if scenarios[i] == scenario:
            return i
    for i in scenarios.size():
        if not scenario.resource_path.is_empty() and scenarios[i].resource_path == scenario.resource_path:
            return i
    for i in scenarios.size():
        if scenarios[i].scenario_name == scenario.scenario_name:
            return i
    return -1


## Makes scenario `index` the selected one.
func select(index: int) -> void:
    if index < 0 or index >= scenarios.size():
        return
    selected_index = index
    for i in _entries.size():
        var on := i == index
        _entries[i].set_pressed_no_signal(on)
        (_entries[i].find_child("Name", true, false) as Label).add_theme_color_override("font_color",
            UiTheme.BRASS_LIGHT if on else UiTheme.TEXT)
    _refresh_forces()
    selection_changed.emit(index)


func get_selected_scenario() -> ScenarioData:
    return scenarios[selected_index] if selected_index < scenarios.size() else null


## The entry button for scenario `index`.
func get_entry(index: int) -> Button:
    return _entries[index]


## Replaces this screen with a match of the selected scenario, built by the
## shared match scene, which begins with deployment as usual. Returns the match.
func start_match() -> Node:
    var scenario := get_selected_scenario()
    if scenario == null:
        return null
    var main: Node = load(MAIN_SCENE).instantiate()
    main.scenario = scenario
    main.seats = seats
    return Main.replace_scene(self, main)


## A compact, factual summary of `scenario`, read from its data.
static func summary_text(scenario: ScenarioData) -> String:
    var objectives := scenario.objective_setups.size()
    var pieces := scenario.terrain_setups.size()
    return "%d objective%s · %d terrain piece%s · %d rounds" % [objectives, "" if objectives == 1 else "s",
        pieces, "" if pieces == 1 else "s", scenario.round_limit]


func _make_entry(scenario: ScenarioData) -> Button:
    var entry := UiTheme.button()
    entry.toggle_mode = true
    entry.button_group = _group
    entry.name = "Entry_%s" % scenario.scenario_name.validate_node_name()
    entry.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    for state in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
        var on: bool = state.contains("pressed")
        var border := UiTheme.BRASS_LIGHT if on else UiTheme.BUTTON_BORDER if state == "hover" else UiTheme.BOX_BORDER
        entry.add_theme_stylebox_override(state, UiTheme.style(UiTheme.BOX, border, 2 if on else 1))
    var margin := MarginContainer.new()
    margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
    margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    for side in ["left", "right", "top", "bottom"]:
        margin.add_theme_constant_override("margin_" + side, 18)
    entry.add_child(margin)
    var columns := HBoxContainer.new()
    columns.mouse_filter = Control.MOUSE_FILTER_IGNORE
    columns.add_theme_constant_override("separation", 18)
    margin.add_child(columns)
    var map := ScenarioMap.new(scenario)
    map.name = "Map"
    columns.add_child(map)
    var rows := VBoxContainer.new()
    rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
    rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    rows.add_theme_constant_override("separation", 10)
    columns.add_child(rows)
    for part in [["Name", UiTheme.label(UiTheme.TITLE, UiTheme.TEXT, UiTheme.HEADING_FONT), scenario.scenario_name],
            ["Description", UiTheme.label(), scenario.description],
            ["Summary", UiTheme.label(UiTheme.SMALL, UiTheme.DIM_TEXT), summary_text(scenario)]]:
        part[1].name = part[0]
        part[1].text = part[2]
        rows.add_child(part[1])
    return entry
