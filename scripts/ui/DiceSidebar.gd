extends PanelContainer
class_name DiceSidebar
## Shows the dice of the last ranged attack, stage by stage: Hits (every attack
## die rolled by an eligible firing model), Wounds (a die per hit) and Saves (a
## die per wound the defender could save). A weapon that rolls its Damage adds a
## fourth, Damage (a die per unsaved hit); other attacks show no such row. Each
## stage's dice appear together,
## roll briefly and settle on their actual results, bright for a success and
## dark for a failure; completed stages stay while the next one rolls, and the
## whole attack stays until the next ranged attack replaces it.
##
## Presentation only. The faces and outcomes are copied from the CombatResult
## as resolution recorded them (rolls and their *_success flags); nothing is
## re-judged and no game dice are rolled. The rolling faces come from the
## sidebar's own random generator. It never changes the result, and it does not
## wait for or affect casualty allocation. It has no title of its own: the
## order feedback below it begins with the shot ("X shot Y").

const STAGE_NAMES := ["Hits", "Wounds", "Saves", "Damage"]
## Seconds each stage spends rolling before it settles.
const ROLL_TIME := 0.35
## Seconds between the starts of successive stages.
const STAGE_GAP := 0.45
## Seconds between changes of the rolling faces.
const TUMBLE_STEP := 0.06

## The result shown, or null before the first ranged attack.
var result: CombatResult
## The stages read from `result` (see stages_for).
var stages: Array = []

var _rows: Array[DiceRow] = []
var _headers: Array[Label] = []
## The target vehicle's system damage or destruction roll, shown once the
## dice have settled.
var _system_label: Label
var _clock := 0.0
var _tumble := 0.0
var _rng := RandomNumberGenerator.new()


func _init() -> void:
    name = "DiceSidebar"
    mouse_filter = Control.MOUSE_FILTER_IGNORE
    visible = false
    var box := StyleBoxFlat.new()
    box.bg_color = Color(0.08, 0.08, 0.1, 0.85)
    box.set_corner_radius_all(4)
    add_theme_stylebox_override("panel", box)
    var margin := MarginContainer.new()
    margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
    for side in ["left", "right"]:
        margin.add_theme_constant_override("margin_" + side, 6)
    for side in ["top", "bottom"]:
        margin.add_theme_constant_override("margin_" + side, 3)
    add_child(margin)
    var column := VBoxContainer.new()
    column.mouse_filter = Control.MOUSE_FILTER_IGNORE
    column.add_theme_constant_override("separation", 0)
    margin.add_child(column)
    for stage_name in STAGE_NAMES:
        var header := _label(11, Color(0.85, 0.85, 0.85))
        header.name = "%sHeader" % stage_name
        column.add_child(header)
        _headers.append(header)
        var row := DiceRow.new()
        row.name = "%sDice" % stage_name
        column.add_child(row)
        _rows.append(row)
    _system_label = _label(11, Color(1.0, 0.75, 0.45))
    _system_label.name = "SystemDamage"
    _system_label.visible = false
    column.add_child(_system_label)
    set_process(false)


## The stages of `result`, in resolution order, read only from what it recorded:
## [{name, faces, success, header}] for Hits, Wounds and Saves, then Damage if
## any was rolled; an empty
## stage's header says why it has no dice. Headers give the numbers the rolls
## needed, each different one once in model order ("(4+/3+)"). Faces run
## model by model, each model's dice in the order they were rolled.
static func stages_for(result: CombatResult) -> Array:
    var hit_faces: Array[int] = []
    var hit_ok: Array[bool] = []
    var wound_faces: Array[int] = []
    var wound_ok: Array[bool] = []
    var save_faces: Array[int] = []
    var save_ok: Array[bool] = []
    var unsavable := 0
    var wound_targets := PackedStringArray()
    var save_targets := PackedStringArray()
    for model in result.model_results:
        if not model.wound_rolls.is_empty() and not wound_targets.has("%d+" % model.wound_target):
            wound_targets.append("%d+" % model.wound_target)
        if not model.save_rolls.is_empty() and not save_targets.has("%d+" % model.save_target):
            save_targets.append("%d+" % model.save_target)
        hit_faces.append_array(model.rolls)
        hit_ok.append_array(model.hit_success)
        wound_faces.append_array(model.wound_rolls)
        wound_ok.append_array(model.wound_success)
        save_faces.append_array(model.save_rolls)
        save_ok.append_array(model.save_success)
        if model.wounds > 0 and model.save_rolls.is_empty():
            unsavable += model.wounds
    var wounds := wound_ok.count(true)
    var hits_header := "Hits: no attack dice (no model could fire)"
    if not hit_faces.is_empty():
        hits_header = "Hits  %d of %d  (%d+)" % [hit_ok.count(true), hit_faces.size(), result.hit_target]
    var wounds_header := "Wounds: no rolls (no hits)"
    if not wound_faces.is_empty():
        wounds_header = "Wounds  %d of %d  (%s)" % [wounds, wound_faces.size(), "/".join(wound_targets)]
    var saves_header := "Saves  %d of %d saved  (%s)" % [save_ok.count(true), save_faces.size(), "/".join(save_targets)]
    if wounds == 0:
        saves_header = "Saves: no rolls (no wounds)"
    elif save_faces.is_empty():
        saves_header = "Saves: none possible, %d unsaved" % wounds
    elif unsavable > 0:
        saves_header += "; %d had no save" % unsavable
    if result.target_squad and result.target_squad.is_vehicle() and not save_faces.is_empty():
        saves_header = "Saves  " + _saves_by_zone(result)
    var shown := [
        {"name": "Hits", "faces": hit_faces, "success": hit_ok, "header": hits_header},
        {"name": "Wounds", "faces": wound_faces, "success": wound_ok, "header": wounds_header},
        {"name": "Saves", "faces": save_faces, "success": save_ok, "header": saves_header},
    ]
    var damage_faces: Array[int] = []
    var damages := PackedStringArray()
    for model in result.model_results:
        damage_faces.append_array(model.damage_rolls)
        if not model.damage_rolls.is_empty():
            damages.append_array(PackedStringArray(model.damages.map(func(d: int) -> String: return str(d))))
    if not damage_faces.is_empty():
        var bright: Array[bool] = []
        bright.resize(damage_faces.size())
        bright.fill(true)
        shown.append({"name": "Damage", "faces": damage_faces, "success": bright,
            "header": "Damage  %s  (half the die, rounded up)" % ", ".join(damages)})
    return shown


## The saves of a target vehicle by the zone struck: "front 1 of 3 (4+), rear 0
## of 2 (6+)". Dice are in model order, as everywhere.
static func _saves_by_zone(result: CombatResult) -> String:
    var parts := PackedStringArray()
    for zone in VehicleRules.Zone.values():
        var rolled := 0
        var saved := 0
        var unsavable := 0
        var targets := PackedStringArray()
        for model in result.model_results:
            if model.zone != zone or model.wounds == 0:
                continue
            if not model.save_rolls.is_empty() and not targets.has("%d+" % model.save_target):
                targets.append("%d+" % model.save_target)
            rolled += model.save_rolls.size()
            saved += model.saves
            if model.save_rolls.is_empty():
                unsavable += model.wounds
        if rolled > 0:
            parts.append("%s %d of %d (%s)" % [VehicleText.ZONE_NAMES[zone], saved, rolled, "/".join(targets)])
        if unsavable > 0:
            parts.append("%s %d with no save" % [VehicleText.ZONE_NAMES[zone], unsavable])
    return ", ".join(parts)


## Shows `shown`'s dice, replacing the previous attack, and starts rolling.
## The same result again (e.g. re-sent while its wounds are allocated) changes
## nothing.
func show_result(shown: CombatResult) -> void:
    if shown == null or shown == result:
        return
    result = shown
    stages = stages_for(shown)
    for i in _rows.size():
        _rows[i].visible = i < stages.size()
        _headers[i].visible = i < stages.size()
        if i < stages.size():
            _rows[i].set_dice(stages[i].faces, stages[i].success)
    _clock = 0.0
    _tumble = 0.0
    visible = true
    advance(0.0)
    set_process(true)


func _ready() -> void:
    set_process(result != null and not is_settled())


func _process(delta: float) -> void:
    advance(delta)


## Moves the presentation on by `delta` seconds: each stage waits, rolls for
## ROLL_TIME, then settles on its actual faces.
func advance(delta: float) -> void:
    if stages.is_empty():
        return
    _clock += delta
    _tumble += delta
    var tumble := _tumble >= TUMBLE_STEP
    if tumble:
        _tumble = 0.0
    for i in stages.size():
        var start := i * STAGE_GAP
        var row := _rows[i]
        var started := _clock >= start
        var settled := _clock >= start + ROLL_TIME
        # A stage's tally appears only once its dice settle; before that the
        # header names the stage (dimmed until it starts rolling).
        _headers[i].text = stages[i].header if settled or stages[i].faces.is_empty() and started else STAGE_NAMES[i]
        _headers[i].modulate = Color.WHITE if started else Color(1, 1, 1, 0.35)
        if not started:
            row.show = DiceRow.Show.WAITING
        elif _clock < start + ROLL_TIME:
            if row.show != DiceRow.Show.ROLLING or tumble:
                for j in row.rolling_faces.size():
                    row.rolling_faces[j] = _rng.randi_range(1, 6)
                row.queue_redraw()
            row.show = DiceRow.Show.ROLLING
        else:
            row.show = DiceRow.Show.SETTLED
    _system_label.visible = is_settled() and (result.system_damage != null or result.destruction != null)
    if _system_label.visible:
        _system_label.text = vehicle_text(result)
    if is_settled():
        set_process(false)


## The target vehicle's system damage roll, or the roll for its destruction
## and how many models the blast removed, in short.
static func vehicle_text(shown: CombatResult) -> String:
    if shown.system_damage:
        return VehicleText.system_roll(shown.system_damage)
    var text := VehicleText.destruction_roll(shown.destruction)
    if shown.destruction.exploded:
        var removed := shown.destruction.models_removed()
        text += "; blast removes %d model%s" % [removed, "" if removed == 1 else "s"]
    return text


## Ends the animation at once on the actual results.
func settle() -> void:
    advance((maxi(stages.size(), 1) - 1) * STAGE_GAP + ROLL_TIME)


func is_settled() -> bool:
    return not stages.is_empty() and _rows.slice(0, stages.size()).all(
        func(row: DiceRow) -> bool: return row.show == DiceRow.Show.SETTLED)


## The dice row of stage `index` (0 Hits, 1 Wounds, 2 Saves, 3 Damage).
func get_row(index: int) -> DiceRow:
    return _rows[index]


func get_header(index: int) -> Label:
    return _headers[index]


static func _label(size: int, color: Color) -> Label:
    var label := Label.new()
    label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    label.add_theme_font_size_override("font_size", size)
    label.add_theme_color_override("font_color", color)
    return label
