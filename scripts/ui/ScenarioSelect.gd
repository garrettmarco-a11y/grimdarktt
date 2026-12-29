extends Control
class_name ScenarioSelect
## The application's entry point: lists the playable scenarios, one entry each
## with its name, description and a summary read from its ScenarioData, keeps
## one selected, lets each seat be a person or the computer and choose its force,
## offers players with the Standard force an armored walker, and starts a match of the selected scenario in the shared
## match scene (Start Match).
##
## The scenarios are the ScenarioData resources listed in `scenarios` (set in
## ScenarioSelect.tscn); the screen copies nothing from them and builds no
## match itself: it hands the selected resource to Main, which builds the match
## and runs deployment as always.

signal selection_changed(index: int)

## The shared match scene every scenario is played in.
const MAIN_SCENE := "res://scenes/core/Main.tscn"
const SELECTED_BORDER := Color(1.0, 0.86, 0.35)
const UNSELECTED_BORDER := Color(0.35, 0.35, 0.38)
const DIM_TEXT := Color(0.7, 0.7, 0.7)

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

@onready var entries_box: VBoxContainer = %Entries
@onready var seat_options := {TurnManager.PLAYER_ONE: %PlayerOneSeat, TurnManager.PLAYER_TWO: %PlayerTwoSeat}
@onready var force_options := {TurnManager.PLAYER_ONE: %PlayerOneForce, TurnManager.PLAYER_TWO: %PlayerTwoForce}
@onready var walkers_check: CheckBox = %WalkersCheck
@onready var start_button: Button = %StartButton

var _group := ButtonGroup.new()
var _entries: Array[Button] = []


func _ready() -> void:
    for i in scenarios.size():
        var entry := _make_entry(scenarios[i])
        entry.toggled.connect(func(on: bool) -> void:
            if on:
                select(i))
        entries_box.add_child(entry)
        _entries.append(entry)
    for player in seat_options:
        var option: OptionButton = seat_options[player]
        for seat_name in SeatSettings.SEAT_NAMES:
            option.add_item(seat_name)
        option.select(seats.get_seat(player))
        option.item_selected.connect(func(index: int) -> void: seats.set_seat(player, index as SeatSettings.Seat))
    for player in force_options:
        var option: OptionButton = force_options[player]
        for force in SeatSettings.Force.values():
            option.add_item(SeatSettings.force_name(force))
        option.select(seats.get_force(player))
        option.item_selected.connect(func(index: int) -> void: seats.set_force(player, index as SeatSettings.Force))
    walkers_check.button_pressed = seats.armored_walkers
    walkers_check.toggled.connect(func(on: bool) -> void: seats.armored_walkers = on)
    start_button.pressed.connect(start_match)
    start_button.disabled = scenarios.is_empty()
    select(maxi(index_of(initial_scenario), 0))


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
            SELECTED_BORDER if on else Color.WHITE)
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
    var entry := Button.new()
    entry.toggle_mode = true
    entry.button_group = _group
    entry.name = "Entry_%s" % scenario.scenario_name.validate_node_name()
    for state in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
        var style := StyleBoxFlat.new()
        var on: bool = state.contains("pressed")
        style.bg_color = Color(0.16, 0.16, 0.18) if on else Color(0.11, 0.11, 0.12)
        if state == "hover":
            style.bg_color = Color(0.14, 0.14, 0.15)
        style.border_color = SELECTED_BORDER if on else UNSELECTED_BORDER
        style.set_border_width_all(2 if on else 1)
        style.set_corner_radius_all(3)
        entry.add_theme_stylebox_override(state, style)
    var margin := MarginContainer.new()
    margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
    margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    for side in ["left", "right", "top", "bottom"]:
        margin.add_theme_constant_override("margin_" + side, 10)
    var rows := VBoxContainer.new()
    rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
    margin.add_child(rows)
    var title := _label(scenario.scenario_name, 18)
    title.name = "Name"
    rows.add_child(title)
    var description := _label(scenario.description, 14)
    description.name = "Description"
    rows.add_child(description)
    var summary := _label(summary_text(scenario), 13)
    summary.name = "Summary"
    summary.add_theme_color_override("font_color", DIM_TEXT)
    rows.add_child(summary)
    entry.add_child(margin)
    # The button is as tall as its wrapped text.
    margin.minimum_size_changed.connect(func() -> void:
        entry.custom_minimum_size.y = margin.get_combined_minimum_size().y)
    return entry


static func _label(text: String, size: int) -> Label:
    var label := Label.new()
    label.text = text
    label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    label.add_theme_font_size_override("font_size", size)
    return label
