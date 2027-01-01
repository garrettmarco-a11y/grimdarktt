extends Control
class_name ScenarioSelect
## The application's entry point. Each playable scenario has a card with its name,
## description, mission, a summary and a small map, all read from its ScenarioData; one is
## selected. Each player has a box: who plays the seat, its faction, its army (one
## ready-made for the match size, or one saved) and the squads that army brings.
## An army that is not legal at the match size cannot be chosen. A computer player
## gets one of its ready-made armies at random, unless a person chooses. In place of
## a faction a player may have the test army: the Standard force with the vehicles
## switched on here, which costs no points. The army builder
## and the campaign open from here, and Start Match plays the selected scenario in the shared
## match scene.
##
## The scenarios are the ScenarioData resources listed in `scenarios` (set in
## ScenarioSelect.tscn); the screen copies nothing from them and builds no
## match itself: it hands the selected resource to Main, which builds the match
## and runs deployment as always. The squads listed are those Main would deploy.

signal selection_changed(index: int)

## The shared match scene every scenario is played in.
const MAIN_SCENE := "res://scenes/core/Main.tscn"
## The computer's first choice of army.
const RANDOM_TEXT := "Random"
const TEST_ARMY_TEXT := "Standard force (test army)"
const PLAYERS := [TurnManager.PLAYER_ONE, TurnManager.PLAYER_TWO]
## Where things stand on the 1600 x 900 screen, as on the match screen.
const TITLE_RECT := Rect2(40, 22, 1520, 48)
const CARDS_RECT := Rect2(40, 76, 1520, 370)
## Scenario cards side by side.
const CARD_COLUMNS := 3
const CARD_GAP := 12
const PLAYER_BOXES := {TurnManager.PLAYER_ONE: Rect2(40, 460, 752, 336), TurnManager.PLAYER_TWO: Rect2(808, 460, 752, 336)}
const FOOT_RECT := Rect2(40, 816, 1520, 48)

## The scenarios offered, in order.
@export var scenarios: Array[ScenarioData] = []
## The scenario selected when the screen opens, if it is one of `scenarios`
## (matched by resource path, else by name); otherwise the first.
var initial_scenario: ScenarioData
## The match size, who plays each seat and with which army, as chosen here;
## handed on to the match.
var seats := SeatSettings.new()
## Index in `scenarios` of the selected scenario.
var selected_index := 0

## The whole screen, UiTheme.DESIGN_SIZE large, centred in the window.
var frame := Control.new()
var entries_box := GridContainer.new()
var player_boxes := {}
var seat_options := {}
var faction_options := {}
var army_options := {}
## For the test army: the row with its vehicles, a switch for each
## (SeatSettings.TestVehicle), and the speeder's gun.
var vehicle_rows := {}
var vehicle_buttons := {}
var gun_options := {}
## The squads each player's army brings, a row each, and what it costs.
var squad_lists := {}
var points_labels := {}
var size_option := OptionButton.new()
var builder_button := UiTheme.button("Army builder")
var campaign_button := UiTheme.button("Campaign")
var start_button := UiTheme.button("Start Match")
var music_button := MusicPlayer.make_button()
var sound_button := SoundPlayer.make_button()
## Whether both players pick tactics cards.
var tactics_button := CheckBox.new()

var store := ArmyStore.new()
## Picks the computer's army.
var random := RandomNumberGenerator.new()

var _group := ButtonGroup.new()
var _entries: Array[Button] = []


func _ready() -> void:
    frame.name = "Frame"
    frame.theme = UiTheme.theme()
    frame.size = UiTheme.DESIGN_SIZE
    add_child(frame)
    resized.connect(_layout)
    _layout()
    random.randomize()
    _build_title()
    _place(entries_box, CARDS_RECT)
    entries_box.columns = CARD_COLUMNS
    for gap in ["h_separation", "v_separation"]:
        entries_box.add_theme_constant_override(gap, CARD_GAP)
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
    _refresh_choices()
    select(maxi(index_of(initial_scenario), 0))
    MusicPlayer.play(MusicPlayer.MENU)


## A new game starts with tactics on. A match hands its own choices back.
func _init() -> void:
    seats.tactics = true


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
    prompt.text = "Choose a battlefield, then who plays and with which army."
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
    seat.item_selected.connect(func(index: int) -> void:
        seats.set_seat(player, index as SeatSettings.Seat)
        _refresh_choices([player]))
    seat_options[player] = seat
    var names := ArmyRules.FACTIONS.map(func(faction: ForceData) -> String: return faction.force_name)
    var army := seats.get_army(player)
    var chosen := ArmyRules.FACTIONS.find(ArmyRules.faction_of(army.faction)) if army else player - 1
    names.append(TEST_ARMY_TEXT)
    if seats.has_test_army(player):
        chosen = ArmyRules.FACTIONS.size()
    var faction := _option(choices, "Faction", names, chosen)
    faction.item_selected.connect(func(_index: int) -> void: _refresh_choices([player]))
    faction_options[player] = faction
    var option := _option(choices, "Army", [], -1)
    option.fit_to_longest_item = false
    option.clip_text = true
    option.get_parent().size_flags_stretch_ratio = 1.7
    option.item_selected.connect(func(index: int) -> void:
        _choose_army(player, index))
    # Choosing the random pick again picks again.
    option.allow_reselect = true
    army_options[player] = option
    _build_vehicle_row(player, box)
    var points := UiTheme.label(UiTheme.BODY, UiTheme.DIM_TEXT)
    points.autowrap_mode = TextServer.AUTOWRAP_OFF
    box.caption_row.add_child(points)
    points_labels[player] = points
    # Two columns, so that the largest army fits in the box.
    var squads := GridContainer.new()
    squads.columns = 2
    box.rows.add_child(squads)
    squad_lists[player] = squads


func _build_vehicle_row(player: int, box: UiBox) -> void:
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", 8)
    box.rows.add_child(row)
    vehicle_rows[player] = row
    vehicle_buttons[player] = {}
    var caption := UiTheme.label(UiTheme.SMALL, UiTheme.DIM_TEXT)
    caption.text = "Add"
    caption.autowrap_mode = TextServer.AUTOWRAP_OFF
    row.add_child(caption)
    for vehicle: SeatSettings.TestVehicle in SeatSettings.TestVehicle.values():
        var button := CheckBox.new()
        button.text = SeatSettings.TEST_VEHICLE_NAMES[vehicle]
        button.focus_mode = Control.FOCUS_NONE
        button.set_pressed_no_signal(seats.has_test_vehicle(player, vehicle))
        button.toggled.connect(func(on: bool) -> void:
            seats.set_test_vehicle(player, vehicle, on)
            _refresh_armies())
        row.add_child(button)
        vehicle_buttons[player][vehicle] = button
    var gun := OptionButton.new()
    gun.focus_mode = Control.FOCUS_NONE
    gun.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    gun.clip_text = true
    gun.tooltip_text = "The speeder's gun"
    for gun_name in SeatSettings.SPEEDER_GUN_NAMES:
        gun.add_item(gun_name)
    gun.select(seats.get_speeder_gun(player))
    gun.item_selected.connect(func(index: int) -> void:
        seats.set_speeder_gun(player, index)
        _refresh_armies())
    row.add_child(gun)
    gun_options[player] = gun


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
    row.add_theme_constant_override("separation", 12)
    _place(row, FOOT_RECT)
    var caption := UiTheme.label(UiTheme.BODY, UiTheme.DIM_TEXT)
    caption.text = "Match size"
    caption.autowrap_mode = TextServer.AUTOWRAP_OFF
    size_option.focus_mode = Control.FOCUS_NONE
    for label: String in ArmyRules.SIZES:
        size_option.add_item("%s, %d points" % [label, ArmyRules.SIZES[label]])
    size_option.select(ArmyRules.SIZES.values().find(seats.match_size))
    size_option.item_selected.connect(func(index: int) -> void:
        seats.match_size = ArmyRules.SIZES.values()[index]
        _refresh_choices())
    builder_button.pressed.connect(open_army_builder)
    campaign_button.pressed.connect(open_campaign)
    campaign_button.tooltip_text = "Five linked matches against the computer with one company"
    tactics_button.text = "Tactics cards"
    tactics_button.focus_mode = Control.FOCUS_NONE
    tactics_button.tooltip_text = "Each player secretly picks up to %d cards before the match and plays each once" % Tactics.MAX_PICKS
    tactics_button.set_pressed_no_signal(seats.tactics)
    tactics_button.toggled.connect(func(on: bool) -> void: seats.tactics = on)
    for part: Control in [caption, size_option, tactics_button, builder_button, campaign_button, music_button, sound_button]:
        part.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        row.add_child(part)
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


# --- Armies ---

func _wants_test_army(player: int) -> bool:
    return faction_options[player].selected == ArmyRules.FACTIONS.size()


## The faction `player`'s armies are chosen from. Not for the test army.
func faction_of(player: int) -> ForceData:
    return ArmyRules.FACTIONS[faction_options[player].selected]


## The armies offered to `player`: the ready-made ones of this match size, then
## every saved one of the faction, legal or not.
func armies_for(player: int) -> Array[ArmyData]:
    var faction := faction_of(player)
    var offered: Array[ArmyData] = []
    offered.append_array(faction.ready_made.filter(func(army: ArmyData) -> bool: return army.size == seats.match_size))
    offered.append_array(store.armies.filter(func(army: ArmyData) -> bool: return army.faction == faction.faction_id))
    return offered


## Offers each of `players` the armies for this match size, a computer player
## also one picked at random, first in the list. A player keeps the army
## they had, as it is saved now, unless it is gone or may no longer be fielded.
func _refresh_choices(players := PLAYERS) -> void:
    for player in players:
        var is_test := _wants_test_army(player)
        army_options[player].get_parent().visible = not is_test
        vehicle_rows[player].visible = is_test
        seats.set_test_army(player, is_test)
        if is_test:
            continue
        var offered := armies_for(player)
        var before := seats.get_army(player)
        var option: OptionButton = army_options[player]
        option.clear()
        if seats.is_computer(player):
            option.add_item(RANDOM_TEXT)
        var first := option.item_count
        var kept := 0
        for i in offered.size():
            var army := offered[i]
            var is_saved := army in store.armies
            var problems := ArmyRules.problems(army, seats.match_size)
            option.add_item("%s (%d)%s" % [army.army_name, ArmyRules.cost(army), "" if is_saved else ", ready-made"])
            option.set_item_disabled(first + i, not problems.is_empty())
            option.set_item_tooltip(first + i, " ".join(problems))
            if not problems.is_empty():
                option.set_item_text(first + i, "%s (%d), not legal here" % [army.army_name, ArmyRules.cost(army)])
            elif before and before.faction == army.faction and before.army_name == army.army_name \
                    and (before in _ready_made(army.faction)) != is_saved:
                kept = i
        if seats.has_random_army(player):
            _pick_army(player)
        else:
            option.select(first + kept)
            seats.set_army(player, offered[kept])
    _refresh_armies()


## Gives `player` the army at `index` in its list. A person who chooses for the
## computer turns the random pick off until they choose it again.
func _choose_army(player: int, index: int) -> void:
    if seats.is_computer(player):
        seats.set_random_army(player, index == 0)
    if seats.has_random_army(player):
        _pick_army(player)
    else:
        seats.set_army(player, armies_for(player)[index - (1 if seats.is_computer(player) else 0)])
    _refresh_armies()


## Gives computer `player` one of its faction's ready-made armies for this
## match size at random, and names it in the list.
func _pick_army(player: int) -> void:
    var ready := armies_for(player).filter(func(army: ArmyData) -> bool:
        return army not in store.armies and ArmyRules.is_legal(army, seats.match_size))
    var army: ArmyData = ready[random.randi() % ready.size()]
    seats.set_army(player, army)
    army_options[player].set_item_text(0, "%s: %s (%d)" % [RANDOM_TEXT, army.army_name, ArmyRules.cost(army)])
    army_options[player].select(0)


static func _ready_made(faction: StringName) -> Array[ArmyData]:
    return ArmyRules.faction_of(faction).ready_made


## Opens the army builder in place of this screen. Returns it.
func open_army_builder() -> Node:
    var builder := ArmyScreen.new()
    builder.scenario = get_selected_scenario()
    builder.seats = seats
    return Main.replace_scene(self, builder)


## Opens the campaign screen in place of this one. Returns it.
func open_campaign() -> Node:
    var screen := CampaignScreen.new()
    screen.scenario = get_selected_scenario()
    screen.seats = seats
    return Main.replace_scene(self, screen)


## The squads both armies bring to the selected scenario.
func _refresh_armies() -> void:
    var scenario := get_selected_scenario()
    for player in PLAYERS:
        for row in squad_lists[player].get_children():
            squad_lists[player].remove_child(row)
            row.queue_free()
        gun_options[player].visible = seats.has_test_vehicle(player, SeatSettings.TestVehicle.SPEEDER)
        points_labels[player].text = "Test army, no points" if seats.has_test_army(player) else "%d of %d points" % [ArmyRules.cost(seats.get_army(player)), seats.match_size]
    if scenario == null:
        return
    for entry in Main.forces_for(scenario, seats):
        if entry:
            squad_lists[entry.player].add_child(_squad_row(entry.create_squad_data()))


static func _squad_row(data: SquadData) -> Control:
    var row := PanelContainer.new()
    row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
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
    _refresh_armies()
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
    entry.size_flags_vertical = Control.SIZE_EXPAND_FILL
    for state in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
        var on: bool = state.contains("pressed")
        var border := UiTheme.BRASS_LIGHT if on else UiTheme.BUTTON_BORDER if state == "hover" else UiTheme.BOX_BORDER
        entry.add_theme_stylebox_override(state, UiTheme.style(UiTheme.BOX, border, 2 if on else 1))
    var margin := MarginContainer.new()
    margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
    margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    for side in ["left", "right", "top", "bottom"]:
        margin.add_theme_constant_override("margin_" + side, 9)
    entry.add_child(margin)
    var columns := HBoxContainer.new()
    columns.mouse_filter = Control.MOUSE_FILTER_IGNORE
    columns.add_theme_constant_override("separation", 14)
    margin.add_child(columns)
    var map := ScenarioMap.new(scenario)
    map.name = "Map"
    columns.add_child(map)
    var rows := VBoxContainer.new()
    rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
    rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    rows.add_theme_constant_override("separation", 3)
    columns.add_child(rows)
    for part in [["Name", UiTheme.label(UiTheme.TITLE, UiTheme.TEXT, UiTheme.HEADING_FONT), scenario.scenario_name],
            ["Description", UiTheme.label(), scenario.description],
            ["Mission", UiTheme.label(UiTheme.BODY, UiTheme.BRASS_LIGHT), scenario.mission],
            ["Summary", UiTheme.label(UiTheme.SMALL, UiTheme.DIM_TEXT), summary_text(scenario)]]:
        part[1].name = part[0]
        part[1].text = part[2]
        rows.add_child(part[1])
    return entry
