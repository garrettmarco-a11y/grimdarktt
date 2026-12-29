extends PanelContainer
class_name SquadInfoPanel
## Shows the selected squad's identity, affiliation and statistics.
##
## Reads through the selected SquadState to its SquadData each time selection
## changes; it keeps no copy of the statistics. W is the profile's Wounds
## characteristic; the models line shows the squad's current condition. Both
## that line and the movement line follow the shown squad as it changes.

const EMPTY_TEXT := "No unit selected"

@onready var name_label: Label = %NameLabel
@onready var player_label: Label = %PlayerLabel
@onready var stats_grid: GridContainer = %StatsGrid
@onready var movement_value: Label = %MovementValue
@onready var quality_value: Label = %QualityValue
@onready var toughness_value: Label = %ToughnessValue
@onready var wounds_value: Label = %WoundsValue
@onready var leadership_value: Label = %LeadershipValue
@onready var save_value: Label = %SaveValue
@onready var models_label: Label = %ModelsLabel
@onready var status_label: Label = %StatusLabel
@onready var cover_label: Label = %CoverLabel
@onready var cohesion_label: Label = %CohesionLabel

## Battlefield terrain, for the cover line; none if null.
var terrain: TerrainMap
@onready var movement_label: Label = %MovementLabel

## A vehicle's damaged systems, in place of the cohesion line. Built in code.
var systems_label: Label
## Weapons with extra Damage or Rending; hidden without any.
var weapons_label: Label
## The squad's faction rule and traits; hidden without any.
var rule_label: Label

## Letter size of the compact panel (see set_compact), and of its systems,
## weapons and rule lines.
const COMPACT_FONT_SIZE := 12
const SYSTEMS_FONT_SIZE := 12
const COMPACT_SYSTEMS_FONT_SIZE := 11
var _compact_theme := Theme.new()
## The panel's height at full size when it was last compacted (0 once another
## squad is shown, until it is next compacted).
var full_height := 0.0

var _shown: SquadState


func _ready() -> void:
    systems_label = Label.new()
    systems_label.name = "SystemsLabel"
    systems_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    systems_label.add_theme_font_size_override("font_size", SYSTEMS_FONT_SIZE)
    cohesion_label.add_sibling(systems_label)
    weapons_label = Label.new()
    weapons_label.name = "WeaponsLabel"
    weapons_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    weapons_label.add_theme_font_size_override("font_size", SYSTEMS_FONT_SIZE)
    cohesion_label.add_sibling(weapons_label)
    rule_label = Label.new()
    rule_label.name = "RuleLabel"
    rule_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    rule_label.add_theme_font_size_override("font_size", SYSTEMS_FONT_SIZE)
    cohesion_label.add_sibling(rule_label)
    _compact_theme.default_font_size = COMPACT_FONT_SIZE
    show_squad(null)


## Compact: the same lines in smaller letters, so that a long report below the
## panel fits on the screen. The HUD decides (HUD._choose_column_layout).
func set_compact(compact: bool) -> void:
    if is_compact() == compact:
        return
    if compact:
        full_height = get_combined_minimum_size().y
    theme = _compact_theme if compact else null
    for label in [systems_label, weapons_label, rule_label]:
        label.add_theme_font_size_override("font_size", COMPACT_SYSTEMS_FONT_SIZE if compact else SYSTEMS_FONT_SIZE)


func is_compact() -> bool:
    return theme == _compact_theme


func show_squad(state: SquadState) -> void:
    full_height = 0.0  # unknown for this squad until the panel is full size again
    if _shown:
        _shown.movement_changed.disconnect(_update_movement)
        _shown.position_changed.disconnect(_update_movement)
        _shown.models_changed.disconnect(_update_models)
        _shown.morale_changed.disconnect(_update_status)
        _shown.systems_changed.disconnect(_update_systems)
        if _shown.commander and _shown.commander.position_changed.is_connected(_on_commander_changed):
            _shown.commander.position_changed.disconnect(_on_commander_changed)
            _shown.commander.models_changed.disconnect(_on_commander_changed)
    _shown = null
    systems_label.visible = false
    weapons_label.visible = false
    rule_label.visible = false
    var squad := state.data if state else null
    if squad == null or squad.profile == null:
        name_label.text = EMPTY_TEXT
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
    if state.commander:
        state.commander.position_changed.connect(_on_commander_changed)
        state.commander.models_changed.connect(_on_commander_changed)
    _update_movement(state)
    _update_models(state)
    _update_status(state)
    _update_cover(state)
    _update_systems(state)
    var profile := squad.profile
    name_label.text = squad.display_name
    player_label.text = "Player %d" % squad.player
    player_label.visible = true
    movement_value.text = String.num(profile.movement)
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
    cover_label.visible = true


## Cohesion of the living models, recalculated whenever they move or one is
## removed. Report only.
func _update_cohesion(state: SquadState) -> void:
    cohesion_label.text = CohesionRules.describe(state)
    cohesion_label.modulate = Color.WHITE if CohesionRules.is_coherent(state) else Color(1.0, 0.6, 0.4)
    cohesion_label.visible = not state.is_vehicle()


## A vehicle's system damage; its saves can change with it.
func _update_systems(state: SquadState) -> void:
    systems_label.visible = state.is_vehicle()
    if state.is_vehicle():
        systems_label.text = VehicleText.systems(state)
        systems_label.modulate = Color(1.0, 0.6, 0.4) if VehicleSystems.System.values().any(state.systems.is_damaged) \
            else Color.WHITE
        _update_models(state)  # a weapon may be destroyed


## Leadership as a test would use it now. Vehicles never test morale.
func _leadership_text(state: SquadState) -> String:
    return "-" if state.is_vehicle() else str(MoraleRules.effective_leadership(state))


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
    movement_label.visible = true
    _update_cover(state)
    _update_cohesion(state)
    if state.commander:
        _update_models(state)  # it may have moved into or out of its reach


## The shown squad's commander moved or was destroyed.
func _on_commander_changed(_commander: SquadState) -> void:
    if _shown:
        _update_models(_shown)


func _update_models(state: SquadState) -> void:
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


## "Power fist: Damage 2" for each working weapon of `state` with something
## special (WeaponProfile.special_text).
static func special_weapon_lines(state: SquadState) -> PackedStringArray:
    var lines := PackedStringArray()
    for model in state.get_living_models():
        for weapon in model.get_intact_weapons():
            var line := "%s: %s" % [weapon.weapon_name, weapon.special_text()]
            if not weapon.special_text().is_empty() and not lines.has(line):
                lines.append(line)
    return lines


static func status_text(state: SquadState) -> String:
    var text: String = ["Steady", "Shaken", "Broken"][state.morale_status]
    if state.morale_restricted_this_turn:
        text += " (no shooting/charging)"
    return text


func _update_status(state: SquadState) -> void:
    status_label.text = "Status: %s" % status_text(state)
    status_label.visible = not state.is_vehicle()
