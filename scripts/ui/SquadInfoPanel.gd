extends UiBox
class_name SquadInfoPanel
## Shows one squad's identity, affiliation and statistics: the selected squad,
## or the one taking wounds or being placed (the HUD decides, and says which in
## the caption).
##
## Reads through the SquadState to its SquadData each time another squad is
## shown; it keeps no copy of the statistics. W is the profile's Wounds
## characteristic; the models line shows the squad's current condition. Both
## that line and the movement line follow the shown squad as it changes.

const EMPTY_TEXT := "No unit selected"
const STAT_NAMES := ["M", "Q", "T", "W", "Ld", "Sv"]
const STAT_TIPS := ["Movement", "Quality: rolls this or more to hit", "Toughness", "Wounds for each model", "Leadership",
    "Armor save"]

## The squad's leader, in the view the battlefield shows.
var picture := UnitPicture.new()
var is_tactical := false:
    set(value):
        is_tactical = value
        _update_picture()
var name_label: Label
var player_label: Label
var stats_grid: GridContainer
var movement_value: Label
var quality_value: Label
var toughness_value: Label
var wounds_value: Label
var leadership_value: Label
var save_value: Label
var models_label: Label
var status_label: Label
var cover_label: Label
var cohesion_label: Label
var movement_label: Label
## A vehicle's damaged systems, in place of the cohesion line.
var systems_label: Label
## Weapons with extra Damage or Rending; hidden without any.
var weapons_label: Label
## The squad's faction rule and traits; hidden without any.
var rule_label: Label

## Battlefield terrain, for the cover line; none if null.
var terrain: TerrainMap
## Whether the shown squad is still to be placed: it has no cover, cohesion or
## movement yet.
var _unplaced := false

var _shown: SquadState


func _init() -> void:
    super("Selected squad")
    name = "SquadInfoPanel"
    var title_row := HBoxContainer.new()
    title_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
    rows.add_child(title_row)
    name_label = _line(UiTheme.HEADING, UiTheme.HEADING_FONT)
    name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    title_row.add_child(name_label)
    player_label = _line(16, UiTheme.HEADING_FONT)
    title_row.add_child(player_label)
    var well := PanelContainer.new()
    well.mouse_filter = Control.MOUSE_FILTER_IGNORE
    well.add_theme_stylebox_override("panel", UiTheme.style(UiTheme.WELL, UiTheme.WELL))
    well.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    var numbers_row := HBoxContainer.new()
    numbers_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
    numbers_row.add_theme_constant_override("separation", 8)
    rows.add_child(numbers_row)
    numbers_row.add_child(picture)
    numbers_row.add_child(well)
    stats_grid = GridContainer.new()
    stats_grid.columns = STAT_NAMES.size()
    stats_grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
    stats_grid.add_theme_constant_override("v_separation", -4)
    well.add_child(stats_grid)
    stats_grid.visibility_changed.connect(func() -> void: well.visible = stats_grid.visible)
    for i in STAT_NAMES.size():
        var header := _stat(UiTheme.SMALL, UiTheme.DIM_TEXT)
        header.text = STAT_NAMES[i]
        header.tooltip_text = STAT_TIPS[i]
        header.mouse_filter = Control.MOUSE_FILTER_STOP
    var values: Array[Label] = []
    for i in STAT_NAMES.size():
        values.append(_stat(UiTheme.HEADING, UiTheme.TEXT, UiTheme.HEADING_FONT))
    movement_value = values[0]
    quality_value = values[1]
    toughness_value = values[2]
    wounds_value = values[3]
    leadership_value = values[4]
    save_value = values[5]
    var body := add_scroll()
    body.add_theme_constant_override("separation", 3)
    # What it is now: as many to a line as fit.
    var facts := HFlowContainer.new()
    facts.mouse_filter = Control.MOUSE_FILTER_IGNORE
    facts.add_theme_constant_override("h_separation", 18)
    facts.add_theme_constant_override("v_separation", 3)
    body.add_child(facts)
    models_label = _line(UiTheme.BODY)
    status_label = _line(UiTheme.BODY)
    movement_label = _line(UiTheme.BODY)
    cover_label = _line(UiTheme.BODY)
    cohesion_label = _line(UiTheme.BODY)
    for label in [models_label, status_label, movement_label, cover_label, cohesion_label]:
        facts.add_child(label)
    systems_label = UiTheme.label(14)
    rule_label = UiTheme.label(14)
    weapons_label = UiTheme.label(14)
    for label in [systems_label, weapons_label, rule_label]:
        body.add_child(label)
    show_squad(null)


static func _line(size: int, font: Font = null) -> Label:
    var label := UiTheme.label(size, UiTheme.TEXT, font)
    label.autowrap_mode = TextServer.AUTOWRAP_OFF
    return label


func _stat(size: int, color: Color, font: Font = null) -> Label:
    var label := UiTheme.label(size, color, font)
    label.autowrap_mode = TextServer.AUTOWRAP_OFF
    label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    stats_grid.add_child(label)
    return label


## Shows `state` (null: no squad), `unplaced` if it is not on the battlefield yet.
func show_squad(state: SquadState, unplaced := false) -> void:
    _unplaced = unplaced
    if _shown:
        _shown.movement_changed.disconnect(_update_movement)
        _shown.position_changed.disconnect(_update_movement)
        _shown.models_changed.disconnect(_update_models)
        _shown.morale_changed.disconnect(_update_status)
        _shown.systems_changed.disconnect(_update_systems)
        _shown.carrying_changed.disconnect(_update_carrying)
        for commander in _shown.commanders:
            if commander.position_changed.is_connected(_on_commander_changed):
                commander.position_changed.disconnect(_on_commander_changed)
                commander.models_changed.disconnect(_on_commander_changed)
    _shown = null
    systems_label.visible = false
    weapons_label.visible = false
    rule_label.visible = false
    var squad := state.data if state else null
    if squad == null or squad.profile == null:
        _update_picture()
        name_label.text = EMPTY_TEXT
        name_label.add_theme_color_override("font_color", UiTheme.DIM_TEXT)
        player_label.visible = false
        stats_grid.visible = false
        movement_label.visible = false
        models_label.visible = false
        status_label.visible = false
        cover_label.visible = false
        cohesion_label.visible = false
        return
    _shown = state
    state.movement_changed.connect(_update_movement)
    state.position_changed.connect(_update_movement)
    state.models_changed.connect(_update_models)
    state.morale_changed.connect(_update_status)
    state.systems_changed.connect(_update_systems)
    state.carrying_changed.connect(_update_carrying)
    for commander in state.commanders:
        commander.position_changed.connect(_on_commander_changed)
        commander.models_changed.connect(_on_commander_changed)
    _update_movement(state)
    _update_models(state)
    _update_status(state)
    _update_cover(state)
    _update_systems(state)
    var profile := squad.profile
    name_label.text = squad.display_name
    name_label.add_theme_color_override("font_color", UiTheme.player_text(squad.player))
    player_label.text = "Player %d" % squad.player
    player_label.visible = true
    movement_value.text = String.num(profile.movement).trim_suffix(".0")
    quality_value.text = str(profile.quality)
    toughness_value.text = str(profile.toughness)
    wounds_value.text = str(profile.wounds)
    stats_grid.visible = true


## Squad-wide cover and majority armour save, recalculated from current
## positions whenever the squad moves or loses models.
func _update_cover(state: SquadState) -> void:
    var save := TerrainRules.majority_armor_save(state)
    cover_label.text = "Cover: %s, Sv %s" % [TerrainPiece.cover_name(TerrainRules.squad_cover(state, terrain)),
        VehicleText.saves(state) if state.is_vehicle() else "%d+" % save if save > 0 else "-"]
    cover_label.visible = not _unplaced and state.transport == null


## Cohesion of the living models, recalculated whenever they move or one is
## removed. Report only.
func _update_cohesion(state: SquadState) -> void:
    cohesion_label.text = CohesionRules.describe(state)
    cohesion_label.modulate = Color.WHITE if CohesionRules.is_coherent(state) else UiTheme.WARNING
    if state.transport:
        cohesion_label.text = "Inside the %s" % state.transport.data.display_name
        cohesion_label.modulate = Color.WHITE
    elif state.passengers:
        cohesion_label.text = "Carrying %s (%d models)" % [state.passengers.data.display_name,
            state.passengers.get_model_count()]
        cohesion_label.modulate = Color.WHITE
    cohesion_label.visible = (not state.is_vehicle() or state.passengers != null) and not _unplaced


func _update_carrying(state: SquadState) -> void:
    _update_movement(state)


## A vehicle's system damage; its saves can change with it.
func _update_systems(state: SquadState) -> void:
    systems_label.visible = state.is_vehicle()
    if state.is_vehicle():
        systems_label.text = VehicleText.systems(state)
        systems_label.modulate = UiTheme.WARNING if VehicleSystems.System.values().any(state.systems.is_damaged) \
            else Color.WHITE
        _update_models(state)  # a weapon may be destroyed


## Leadership as a test would use it now. Vehicles and fearless squads never test morale.
func _leadership_text(state: SquadState) -> String:
    return str(MoraleRules.effective_leadership(state)) if state.tests_morale() else "-"


## The armor save as it is now: a faction rule can improve it. Damage to a
## vehicle's plating is shown with its cover, by zone.
func _save_text(state: SquadState) -> String:
    var save := state.adapted_save(state.data.profile.armor_save)
    return "%d+" % save if save > 0 else "-"


func _update_movement(state: SquadState) -> void:
    if state.movement_complete:
        movement_label.text = "Moved %.1f / %s (done)" % [state.movement_used, String.num(state.movement_allowance)]
    else:
        movement_label.text = "Moved %.1f / %s" % [state.movement_used, String.num(state.movement_allowance)]
    movement_label.visible = not _unplaced and state.transport == null
    _update_cover(state)
    _update_cohesion(state)
    if not state.commanders.is_empty():
        _update_models(state)  # it may have moved into or out of its reach


## A commander of the shown squad moved or was destroyed.
func _on_commander_changed(_commander: SquadState) -> void:
    if _shown:
        _update_models(_shown)


func _update_picture() -> void:
    picture.show_look(UnitPicture.look_in(_shown, is_tactical) if _shown else null)


func _update_models(state: SquadState) -> void:
    _update_picture()  # another model may lead it now
    leadership_value.text = _leadership_text(state)  # a sergeant's bonus may be lost
    save_value.text = _save_text(state)
    var rule := PackedStringArray([FactionText.rule_line(state), FactionText.traits_line(state)])
    rule_label.text = "\n".join(Array(rule).filter(func(line: String) -> bool: return not line.is_empty()))
    rule_label.visible = not rule_label.text.is_empty()
    _update_cover(state)
    _update_cohesion(state)
    var wounds_left := 0
    for model in state.get_living_models():
        wounds_left += model.wounds_remaining
    models_label.text = "Models %d/%d, %d W left" % [state.get_model_count(), state.get_models().size(), wounds_left]
    if state.is_vehicle():
        models_label.text = "Wounds %d/%d" % [wounds_left, state.data.profile.wounds]
    models_label.visible = true
    var weapons := special_weapon_lines(state)
    weapons_label.text = "\n".join(weapons)
    weapons_label.visible = not weapons.is_empty()


## "Power fist: Damage 2", "Plasma gun (Rifle): Damage 2" or "Long rifle (Rifle)" for
## each working weapon of `state` with a type or something special
## (WeaponProfile.special_text).
static func special_weapon_lines(state: SquadState) -> PackedStringArray:
    var lines := PackedStringArray()
    for model in state.get_living_models():
        for weapon in model.get_intact_weapons():
            var line := weapon.name_with_type()
            if weapon.special_text():
                line += ": " + weapon.special_text()
            if weapon.is_mark:
                continue  # one of its abilities (AbilityText.lines)
            if line != weapon.weapon_name and not lines.has(line):
                lines.append(line)
    return lines


static func status_text(state: SquadState) -> String:
    var text: String = ["Steady", "Shaken", "Broken"][state.morale_status]
    if state.morale_restricted_this_turn:
        text += " (no shooting/charging)"
    return text


func _update_status(state: SquadState) -> void:
    status_label.text = "Status: %s" % status_text(state)
    if state.is_marked:
        status_label.text += " · Marked: +1 to hit it"
    if state.is_linked:
        status_label.text += " · Linked: rerolls 1s to hit"
    if state.is_smoked:
        status_label.text += " · Smoke: 1 harder to shoot"
    if state.is_jammed:
        status_label.text += " · Jammed: hits on 1 more in its next shooting"
    if state.rerolls_next_shot:
        status_label.text += " · Probe piece: rolls its misses again"
    if state.idle_round > 0:
        status_label.text += " · Can't act in round %d" % state.idle_round
    if state.is_braced_against:
        status_label.text += " · Brace: hits on 1 more in close combat"
    if state.marched > 0:
        status_label.text += " · Forced march"
    if state.has_run:
        status_label.text += " · Hit and Run: no charge"
    if state.crossfire_from:
        status_label.text += " · Crossfire: 1 easier to shoot"
    if state.stands_ground:
        status_label.text += " · Stands its ground"
    if state.hardened_rounds > 0:
        status_label.text += " · Hardened Shells: save 1 better"
    if state.is_vehicle() and state.systems.is_surging:
        status_label.text += " · Surge: ignores minor and major damage"
    status_label.visible = not state.is_vehicle() or state.is_marked or state.is_linked or state.is_braced_against \
        or state.has_run or state.crossfire_from != null or state.hardened_rounds > 0 or state.systems.is_surging \
        or state.idle_round > 0
