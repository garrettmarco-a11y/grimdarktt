extends Control
class_name ArmyScreen
## The army builder, opened from the scenario-selection screen. On the left are
## the armies saved and the ready-made ones; beside them the faction's units, the
## army so far, and the chosen unit's size, weapons, upgrades and roles. Its points, its slots and every
## rule it breaks always show at the bottom.
##
## It works on a copy (`army`): nothing is kept until Save, which writes to the
## ArmyStore, and leaving unsaved changes asks first. Opening a ready-made army
## starts a new one from it. ArmyRules decides what is legal.

const SCENARIO_SELECT_SCENE := "res://scenes/core/ScenarioSelect.tscn"
## Where things stand on the 1600 x 900 screen.
const TITLE_RECT := Rect2(40, 22, 1520, 48)
const LIST_RECT := Rect2(40, 84, 300, 672)
const UNITS_RECT := Rect2(356, 84, 380, 672)
const ARMY_RECT := Rect2(752, 84, 430, 672)
const OPTIONS_RECT := Rect2(1198, 84, 362, 672)
const STATUS_RECT := Rect2(40, 772, 1520, 108)

## Handed back to the scenario-selection screen.
var scenario: ScenarioData
var seats := SeatSettings.new()

var store := ArmyStore.new()
## The army being built.
var army: ArmyData
## The name it is saved under; "" for a new one.
var saved_name := ""
## Index in army.units of the unit whose options show, or -1.
var chosen := -1

var frame := Control.new()
var name_edit := LineEdit.new()
var size_option := OptionButton.new()
var list_rows: VBoxContainer
var unit_rows: VBoxContainer
var army_box: UiBox
var army_rows: VBoxContainer
var options_rows: VBoxContainer
var points_label := UiTheme.label(30, UiTheme.TEXT, UiTheme.HEADING_FONT)
var slots_label := UiTheme.label()
var problems_label := UiTheme.label(UiTheme.BODY, UiTheme.WARNING)
## Refusals and confirmations of saving; cleared by the next change.
var notice_label := UiTheme.label(UiTheme.BODY, UiTheme.BRASS_LIGHT)
var new_button := MenuButton.new()
var save_button := UiTheme.button("Save")
var copy_button := UiTheme.button("Copy")
var delete_button := UiTheme.button("Delete")
var back_button := UiTheme.button("Back")
var delete_dialog := ConfirmationDialog.new()
var unsaved_dialog := ConfirmationDialog.new()

## Units are pictured as symbols instead of figures, as they last were in a match.
var _is_tactical := ViewButton.saved_view()
## The army as it was opened or last saved.
var _clean: ArmyData
## What to do once unsaved changes are dealt with.
var _then := Callable()


func _ready() -> void:
    name = "ArmyScreen"
    # With its offsets too: the anchors alone would keep it at no size at all.
    set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    frame.theme = UiTheme.theme()
    frame.size = UiTheme.DESIGN_SIZE
    add_child(frame)
    resized.connect(_layout)
    _layout()
    _build_title()
    list_rows = _box("Armies", LIST_RECT).add_scroll()
    unit_rows = _box("Units", UNITS_RECT).add_scroll()
    army_box = _box("Your army", ARMY_RECT)
    _build_army_head()
    army_rows = army_box.add_scroll()
    options_rows = _box("Chosen unit", OPTIONS_RECT).add_scroll()
    _build_status()
    _build_dialogs()
    if store.armies.is_empty():
        open_new(ArmyRules.FACTIONS[0])
    else:
        open_saved(store.armies[0])
    if store.problem:
        notice_label.text = store.problem


func _layout() -> void:
    frame.position = ((size - UiTheme.DESIGN_SIZE) / 2.0).max(Vector2.ZERO)


func _place(part: Control, rect: Rect2) -> void:
    frame.add_child(part)
    part.position = rect.position
    part.size = rect.size


func _box(caption: String, rect: Rect2) -> UiBox:
    var box := UiBox.new(caption)
    _place(box, rect)
    return box


func _build_title() -> void:
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", 18)
    _place(row, TITLE_RECT)
    var title := UiTheme.label(38, UiTheme.BRASS_LIGHT, UiTheme.HEADING_FONT)
    title.text = "Army builder"
    title.autowrap_mode = TextServer.AUTOWRAP_OFF
    row.add_child(title)
    var gap := Control.new()
    gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    row.add_child(gap)
    new_button.text = "New army"
    new_button.flat = false
    new_button.focus_mode = Control.FOCUS_NONE
    for faction in ArmyRules.FACTIONS:
        new_button.get_popup().add_item(faction.force_name)
    new_button.get_popup().index_pressed.connect(func(index: int) -> void:
        _leave_army(open_new.bind(ArmyRules.FACTIONS[index])))
    back_button.pressed.connect(func() -> void: _leave_army(close))
    for button: Button in [new_button, back_button]:
        button.custom_minimum_size.x = 130.0
        button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        row.add_child(button)


func _build_army_head() -> void:
    var row := HBoxContainer.new()
    army_box.rows.add_child(row)
    name_edit.placeholder_text = "Name this army"
    name_edit.max_length = 28
    name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    name_edit.text_changed.connect(func(text: String) -> void:
        army.army_name = text
        notice_label.text = ""
        _refresh_status())
    row.add_child(name_edit)
    size_option.focus_mode = Control.FOCUS_NONE
    for label: String in ArmyRules.SIZES:
        size_option.add_item("%s %d" % [label, ArmyRules.SIZES[label]])
    size_option.item_selected.connect(func(index: int) -> void:
        army.size = ArmyRules.SIZES.values()[index]
        _changed())
    row.add_child(size_option)


func _build_status() -> void:
    var box := UiBox.new()
    box.caption_row.visible = false
    _place(box, STATUS_RECT)
    var row := HBoxContainer.new()
    row.size_flags_vertical = Control.SIZE_EXPAND_FILL
    row.add_theme_constant_override("separation", 24)
    box.rows.add_child(row)
    var totals := VBoxContainer.new()
    totals.custom_minimum_size.x = 470.0
    totals.add_child(points_label)
    totals.add_child(slots_label)
    row.add_child(totals)
    var words := VBoxContainer.new()
    words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    words.add_child(problems_label)
    words.add_child(notice_label)
    row.add_child(words)
    UiTheme.make_primary(save_button)
    save_button.pressed.connect(save)
    copy_button.pressed.connect(copy_army)
    delete_button.pressed.connect(func() -> void:
        delete_dialog.dialog_text = "Delete %s? It cannot be brought back." % saved_name
        delete_dialog.popup_centered())
    for button: Button in [delete_button, copy_button, save_button]:
        button.custom_minimum_size = Vector2(110, 40)
        button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        row.add_child(button)


func _build_dialogs() -> void:
    delete_dialog.title = "Delete army"
    delete_dialog.ok_button_text = "Delete"
    delete_dialog.confirmed.connect(delete_army)
    unsaved_dialog.title = "Unsaved changes"
    unsaved_dialog.ok_button_text = "Save"
    unsaved_dialog.add_button("Don't save", true, "discard")
    unsaved_dialog.confirmed.connect(func() -> void:
        if save():
            _then.call())
    unsaved_dialog.custom_action.connect(func(_action: StringName) -> void:
        unsaved_dialog.hide()
        _then.call())
    for dialog: ConfirmationDialog in [delete_dialog, unsaved_dialog]:
        dialog.theme = UiTheme.theme()
        add_child(dialog)


# --- Which army ---

## True if closing the army now would lose something.
func has_unsaved_changes() -> bool:
    return not army.matches(_clean)


## Does `then`, which leaves this army, at once or after asking about unsaved
## changes.
func _leave_army(then: Callable) -> void:
    if not has_unsaved_changes():
        then.call()
        return
    _then = then
    unsaved_dialog.dialog_text = "Save your changes to %s first?" % (army.army_name if army.army_name.strip_edges() else "this army")
    unsaved_dialog.popup_centered()


func open_new(faction: ForceData) -> void:
    var made := ArmyData.new()
    made.faction = faction.faction_id
    made.size = seats.match_size
    _open(made, "")


func open_saved(saved: ArmyData) -> void:
    _open(saved.copy(), saved.army_name)


## Starts a new army from ready-made `from`.
func open_ready_made(from: ArmyData) -> void:
    var made := from.copy()
    made.army_name = store.free_name(from.army_name)
    _open(made, "")
    notice_label.text = "A ready-made army. Saving keeps your own copy of it."


func _open(opened: ArmyData, under: String) -> void:
    army = opened
    saved_name = under
    _clean = army.copy()
    chosen = 0 if not army.units.is_empty() else -1
    name_edit.text = army.army_name
    size_option.select(maxi(ArmyRules.SIZES.values().find(army.size), 0))
    notice_label.text = ""
    _refresh()


## Saves the army. Returns false, and says why, if it could not.
func save() -> bool:
    if not store.save(army, saved_name):
        notice_label.text = store.problem
        return false
    army.army_name = army.army_name.strip_edges()
    saved_name = army.army_name
    _clean = army.copy()
    _refresh()
    notice_label.text = "Saved."
    return true


## Saves the army as it stands as a second one, and opens that.
func copy_army() -> void:
    var made := army.copy()
    made.army_name = store.free_name("%s copy" % (army.army_name.strip_edges() if army.army_name.strip_edges() else "Army"))
    if not store.save(made):
        notice_label.text = store.problem
        return
    open_saved(made)
    notice_label.text = "This is the copy, saved."


func delete_army() -> void:
    var faction := ArmyRules.faction_of(army.faction)
    if not store.delete(saved_name):
        notice_label.text = store.problem
        return
    if store.armies.is_empty():
        open_new(faction if faction else ArmyRules.FACTIONS[0])
    else:
        open_saved(store.armies[0])


## Back to the scenario-selection screen. Returns it.
func close() -> Node:
    var selector: Node = load(SCENARIO_SELECT_SCENE).instantiate()
    selector.initial_scenario = scenario
    selector.seats = seats
    return Main.replace_scene(self, selector)


# --- Changing it ---

func add_unit(entry: UnitEntry) -> void:
    army.add_unit(entry)
    chosen = army.units.size() - 1
    _changed()


func remove_unit(index: int) -> void:
    army.units.remove_at(index)
    chosen = mini(chosen, army.units.size() - 1)
    _changed()


## Fewer models may leave room for fewer special weapons: the extra ones go.
func set_models(index: int, models: int) -> void:
    army.units[index].models = models
    var entry := ArmyRules.entry_of(ArmyRules.faction_of(army.faction), army.units[index])
    for option in entry.options_of_kind(UnitOption.Kind.SPECIAL):
        var taken := army.options_of(index).duplicate()
        while taken.count(String(option.option_id)) > entry.most_specials(models):
            taken.erase(String(option.option_id))
        army.set_options(index, taken)
    _changed()


## The unit takes `added` ("" for nothing) in place of `removed`.
func change_option(index: int, removed: String, added: String) -> void:
    var taken := army.options_of(index).duplicate()
    taken.erase(removed)
    if added:
        taken.append(added)
    army.set_options(index, taken)
    _changed()


func set_transport(index: int, bought: bool) -> void:
    army.set_transport(index, bought)
    _changed()


func choose(index: int) -> void:
    chosen = index
    _refresh()


func _changed() -> void:
    notice_label.text = ""
    _refresh()


# --- Showing it ---

func _refresh() -> void:
    _refresh_list()
    _refresh_units()
    _refresh_army()
    _refresh_options()
    _refresh_status()


func _refresh_list() -> void:
    _clear(list_rows)
    list_rows.add_child(_heading("Saved"))
    if store.armies.is_empty():
        list_rows.add_child(_dim("None yet."))
    for saved in store.armies:
        var button := _army_button(saved)
        button.button_pressed = saved.army_name == saved_name
        button.pressed.connect(func() -> void:
            button.set_pressed_no_signal(saved.army_name == saved_name)
            if saved.army_name != saved_name:
                _leave_army(open_saved.bind(saved)))
        list_rows.add_child(button)
    list_rows.add_child(_heading("Ready-made"))
    for faction in ArmyRules.FACTIONS:
        for size: int in ArmyRules.SIZES.values():
            for ready_made in faction.ready_made:
                if ready_made.size == size:
                    var button := _army_button(ready_made)
                    button.pressed.connect(func() -> void:
                        button.set_pressed_no_signal(false)
                        _leave_army(open_ready_made.bind(ready_made)))
                    list_rows.add_child(button)


static func _army_button(shown: ArmyData) -> Button:
    var faction := ArmyRules.faction_of(shown.faction)
    var button := UiTheme.button("%s\n%s, %d points" % [shown.army_name, faction.force_name if faction else "Unknown faction",
        ArmyRules.cost(shown)])
    button.toggle_mode = true
    button.alignment = HORIZONTAL_ALIGNMENT_LEFT
    button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    return button


func _refresh_units() -> void:
    _clear(unit_rows)
    var faction := ArmyRules.faction_of(army.faction)
    if faction == null:
        return
    unit_rows.add_child(_heading(faction.force_name))
    for type in UnitEntry.TYPE_NAMES.size():
        var entries := faction.units.filter(func(entry: UnitEntry) -> bool: return entry.type == type)
        if entries.is_empty():
            continue
        unit_rows.add_child(_dim("%s: %s slots" % [UnitEntry.TYPE_NAMES[type], slot_range(faction, type)]))
        for entry: UnitEntry in entries:
            var row := _row(entry.squad.display_name, entry_text(entry))
            var add := UiTheme.button("Add")
            add.name = "Add"
            add.size_flags_vertical = Control.SIZE_SHRINK_CENTER
            add.pressed.connect(add_unit.bind(entry))
            row.get_child(0).add_child(add)
            _add_picture(row.get_child(0), entry.squad, 46.0)
            unit_rows.add_child(row)
    if faction.transport:
        unit_rows.add_child(_dim("Transport: bought with a squad, up to %d, no slot" % ArmyRules.MOST_TRANSPORTS))
        var squad := faction.transport.squad
        var row := _row(squad.display_name, "Vehicle, %d places, %d points" % [squad.vehicle.capacity, faction.transport.base_cost])
        _add_picture(row.get_child(0), squad, 46.0)
        unit_rows.add_child(row)


func _refresh_army() -> void:
    _clear(army_rows)
    if army.units.is_empty():
        army_rows.add_child(_dim("Add units from the list on the left."))
        return
    var faction := ArmyRules.faction_of(army.faction)
    for i in army.units.size():
        var unit := army.units[i]
        var entry := ArmyRules.entry_of(faction, unit)
        var button := UiTheme.button()
        button.toggle_mode = true
        button.button_pressed = i == chosen
        button.custom_minimum_size.y = 44.0
        button.pressed.connect(choose.bind(i))
        var parts := HBoxContainer.new()
        parts.mouse_filter = Control.MOUSE_FILTER_IGNORE
        parts.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_KEEP_SIZE, 10)
        parts.offset_top = 2.0
        parts.offset_bottom = -2.0
        button.add_child(parts)
        var title := UiTheme.label(17, UiTheme.TEXT, UiTheme.HEADING_FONT)
        title.text = entry.squad.display_name if entry else "Unknown unit"
        if entry and faction.transport and army.has_transport(i):
            title.text += " + " + faction.transport.squad.display_name
        title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        parts.add_child(title)
        if entry:
            _add_picture(parts, entry.squad_with(unit.models, army.options_of(i)), 38.0)
        for text: String in [models_text(entry, unit.models), str(ArmyRules.unit_cost(faction, entry, unit))] if entry else []:
            var label := UiTheme.label(UiTheme.BODY, UiTheme.DIM_TEXT)
            label.autowrap_mode = TextServer.AUTOWRAP_OFF
            label.custom_minimum_size.x = 60.0
            label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
            label.text = text
            parts.add_child(label)
        army_rows.add_child(button)


func _refresh_options() -> void:
    _clear(options_rows)
    if chosen < 0:
        options_rows.add_child(_dim("Choose a unit of your army to change it."))
        return
    var unit := army.units[chosen]
    var faction := ArmyRules.faction_of(army.faction)
    var entry := ArmyRules.entry_of(faction, unit)
    var head := HBoxContainer.new()
    head.name = "Head"
    options_rows.add_child(head)
    var words := VBoxContainer.new()
    words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    words.add_child(_heading(entry.squad.display_name if entry else "Unknown unit"))
    head.add_child(words)
    if entry:
        words.add_child(_dim("%s, %d points" % [UnitEntry.TYPE_NAMES[entry.type], ArmyRules.unit_cost(faction, entry, unit)]))
        head.add_child(_lineup(entry.squad_with(unit.models, army.options_of(chosen))))
        if entry.most_models() > entry.base_models():
            options_rows.add_child(_models_row(entry, unit.models))
            options_rows.add_child(_dim("%d to %d models, %d points for each extra one." % [entry.base_models(),
                entry.most_models(), entry.extra_model_cost]))
        _add_option_rows(entry, unit.models)
        for line in unit_lines(entry.squad_with(unit.models, army.options_of(chosen))):
            var label := UiTheme.label()
            label.text = line
            options_rows.add_child(label)
        var may_ride := entry.squad.vehicle == null and not entry.squad.never_rides
        if faction.transport and (may_ride or army.has_transport(chosen)):
            _add_transport_rows(faction, entry, unit.models)
    var remove := UiTheme.button("Remove from the army")
    remove.name = "Remove"
    remove.pressed.connect(remove_unit.bind(chosen))
    options_rows.add_child(remove)


## What the chosen unit may take: special weapons are counted, and each other
## choice is a list.
func _add_option_rows(entry: UnitEntry, models: int) -> void:
    var taken := army.options_of(chosen)
    for option in entry.options_of_kind(UnitOption.Kind.SPECIAL):
        var id_text := String(option.option_id)
        var count := taken.count(id_text)
        var most := entry.most_specials(models)
        var row := HBoxContainer.new()
        row.name = "Special"
        for step: int in [-1, 1]:
            var button := UiTheme.button("−" if step < 0 else "+")
            button.name = "Fewer" if step < 0 else "More"
            button.custom_minimum_size = Vector2(36, 30)
            button.disabled = count + step < 0 or count + step > most
            button.pressed.connect(change_option.bind(chosen, id_text if step < 0 else "", "" if step < 0 else id_text))
            row.add_child(button)
        var label := UiTheme.label()
        label.text = "%s: %d of %d, %d points%s" % [option.option_name, count, most, option.cost, " each" if most > 1 else ""]
        label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        row.add_child(label)
        row.move_child(label, 1)
        options_rows.add_child(row)
    for kind: UnitOption.Kind in [UnitOption.Kind.LEADER, UnitOption.Kind.SWAP]:
        var offered := entry.options_of_kind(kind)
        if not offered.is_empty():
            var has := taken.filter(func(id_text: String) -> bool: return offered.has(entry.option_of(id_text)))
            _add_choice("Leader" if kind == UnitOption.Kind.LEADER else "Weapons", offered, "" if has.is_empty() else has[0], true)
    var roles := entry.options_of_kind(UnitOption.Kind.ROLE)
    var given := taken.filter(func(id_text: String) -> bool: return roles.has(entry.option_of(id_text)))
    for i in entry.roles:
        _add_choice(entry.role_name.capitalize() if entry.roles == 1 else "Attendant %d" % (i + 1), roles, given[i] if i < given.size() else "", false)


## A switch for the faction's transport and, while it is on, what that is; or why the
## unit cannot have one.
func _add_transport_rows(faction: ForceData, entry: UnitEntry, models: int) -> void:
    var transport := faction.transport
    var bought := army.has_transport(chosen)
    var problem := ArmyRules.transport_problem(faction, entry, models)
    if not problem and not bought and ArmyRules.transports_in(army) >= ArmyRules.MOST_TRANSPORTS:
        problem = "An army has %d transports at most." % ArmyRules.MOST_TRANSPORTS
    var switch := CheckBox.new()
    switch.name = "Transport"
    switch.text = "%s, %d points" % [transport.squad.display_name, transport.base_cost]
    switch.focus_mode = Control.FOCUS_NONE
    switch.button_pressed = bought
    switch.disabled = problem != "" and not bought
    switch.toggled.connect(func(on: bool) -> void: set_transport(chosen, on))
    options_rows.add_child(switch)
    if problem:
        options_rows.add_child(_dim(problem))
    if bought:
        for line in unit_lines(transport.squad):
            options_rows.add_child(_dim(line))


## A list of `offered`, the one with id `taken` chosen. The unit's lines below
## say what that does; pointing at the others tells the same of them.
func _add_choice(caption: String, offered: Array[UnitOption], taken: String, may_be_none: bool) -> void:
    var row := HBoxContainer.new()
    row.name = caption.replace(" ", "")
    var label := _dim(caption)
    label.custom_minimum_size.x = 86.0
    label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    row.add_child(label)
    var list := OptionButton.new()
    list.name = "List"
    list.focus_mode = Control.FOCUS_NONE
    list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    var ids: Array[String] = []
    if may_be_none or taken.is_empty():
        ids.append("")
        list.add_item("Nothing extra" if may_be_none else "Choose one")
    for option in offered:
        ids.append(String(option.option_id))
        list.add_item("%s, %d points" % [option.option_name, option.cost] if option.cost > 0 else option.option_name)
        list.set_item_tooltip(list.item_count - 1, option.summary)
        if String(option.option_id) == taken:
            list.select(list.item_count - 1)
    list.item_selected.connect(func(index: int) -> void: change_option(chosen, taken, ids[index]))
    row.add_child(list)
    options_rows.add_child(row)


func _models_row(entry: UnitEntry, models: int) -> Control:
    var row := HBoxContainer.new()
    row.name = "Models"
    for step: int in [-1, 1]:
        var button := UiTheme.button("−" if step < 0 else "+")
        button.name = "Fewer" if step < 0 else "More"
        button.custom_minimum_size = Vector2(44, 36)
        button.disabled = models + step < entry.base_models() or models + step > entry.most_models()
        button.pressed.connect(set_models.bind(chosen, models + step))
        row.add_child(button)
    var count := UiTheme.label(UiTheme.HEADING, UiTheme.TEXT, UiTheme.HEADING_FONT)
    count.text = "%d models" % models
    count.custom_minimum_size.x = 110.0
    count.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    row.add_child(count)
    row.move_child(count, 1)
    return row


func _refresh_status() -> void:
    var total := ArmyRules.cost(army)
    points_label.text = "%d of %d points" % [total, army.size]
    points_label.add_theme_color_override("font_color", UiTheme.WARNING if total > army.size else UiTheme.TEXT)
    var faction := ArmyRules.faction_of(army.faction)
    var filled := ArmyRules.slots_filled(army)
    var slots := PackedStringArray()
    if faction:
        for type in UnitEntry.TYPE_NAMES.size():
            if faction.units.any(func(entry: UnitEntry) -> bool: return entry.type == type):
                slots.append("%s %d (%s)" % [UnitEntry.TYPE_NAMES[type], filled[type], slot_range(faction, type)])
    slots_label.text = "   ".join(slots)
    var problems := ArmyRules.problems(army, army.size)
    problems_label.add_theme_color_override("font_color", UiTheme.DIM_TEXT if problems.is_empty() else UiTheme.WARNING)
    problems_label.text = " ".join(problems if not problems.is_empty()
        else PackedStringArray(["Ready to field."]) + ArmyRules.warnings(army))
    save_button.disabled = saved_name != "" and not has_unsaved_changes()
    delete_button.disabled = saved_name == ""


# --- Words ---

## "2 to 5", or "up to 3".
static func slot_range(faction: ForceData, type: int) -> String:
    var least := faction.least_slots[type]
    return "%d to %d" % [least, faction.most_slots[type]] if least > 0 else "up to %d" % faction.most_slots[type]


## "12 to 16 models, 90 points, 7 for each extra".
static func entry_text(entry: UnitEntry) -> String:
    var text := models_text(entry, entry.base_models())
    if entry.roles > 0 and entry.options_of_kind(UnitOption.Kind.ROLE)[0].cost == 0:
        return "%s, %d points with a %s" % [text, entry.base_cost, entry.role_name]
    if entry.roles > 0:
        return "%s, %d points and %s" % [text, entry.base_cost, "a %s" % entry.role_name if entry.roles == 1 else "%d %ss" % [entry.roles, entry.role_name]]
    if entry.most_models() > entry.base_models():
        return "%d to %d models, %d points, %d for each extra" % [entry.base_models(), entry.most_models(), entry.base_cost,
            entry.extra_model_cost]
    return "%s, %d points%s" % [text, entry.base_cost, ", only one" if entry.max_in_army == 1 else ""]


static func models_text(entry: UnitEntry, models: int) -> String:
    return "Vehicle" if entry.squad.vehicle else "%d model%s" % [models, "" if models == 1 else "s"]


## The unit's characteristics, weapons and faction rule, a line each.
static func unit_lines(squad: SquadData) -> PackedStringArray:
    var profile := squad.profile
    var lines := PackedStringArray()
    var save := "none" if profile.armor_save <= 0 else "%d+" % profile.armor_save
    var numbers := "Move %s, Quality %d+, Toughness %d, Wounds %d, Save %s" % [_number(profile.movement), profile.quality,
        profile.toughness, profile.wounds, save]
    if squad.is_fearless:
        numbers += ", no Leadership"
    elif squad.vehicle == null and squad.models.size() == 1:
        numbers += ", Leadership %d" % profile.leadership
    elif squad.vehicle == null:
        numbers += ", Leadership %d with its leader" % (profile.leadership + squad.models[0].leadership_bonus)
    lines.append(numbers)
    var weapons: Array[WeaponProfile] = []
    for model in squad.models:
        for weapon: WeaponProfile in [model.weapon] + model.alternate_weapons + [model.melee_weapon]:
            if weapon and not weapon.is_mark and weapon not in weapons:
                weapons.append(weapon)
    for weapon in weapons:
        var reach := "range %s" % _number(weapon.range) if weapon.range > 0.0 else "melee"
        var line := "%s: %s, %d attack%s, Strength %d, AP -%d" % [weapon.name_with_type(), reach, weapon.attacks,
            "" if weapon.attacks == 1 else "s", weapon.strength, weapon.armor_piercing]
        if weapon.armor_piercing == 0:
            line = line.trim_suffix("-0") + "0"
        if weapon.special_text():
            line += ", " + weapon.special_text()
        lines.append(line)
    lines.append_array(WeaponText.rules(weapons, squad.vehicle != null))
    var state := SquadState.new(squad)
    for line in [FactionText.traits_line(state), FactionText.rule_line(state)]:
        if line:
            lines.append_array(line.split("\n"))
    return lines


## "6", or "6.5".
static func _number(value: float) -> String:
    return str(int(value)) if value == floorf(value) else String.num(value, 2)


static func _heading(text: String) -> Label:
    var label := UiTheme.label(UiTheme.HEADING, UiTheme.BRASS_LIGHT, UiTheme.HEADING_FONT)
    label.text = text
    return label


static func _dim(text: String) -> Label:
    var label := UiTheme.label(UiTheme.BODY, UiTheme.DIM_TEXT)
    label.text = text
    return label


static func _row(title_text: String, detail: String) -> PanelContainer:
    var row := PanelContainer.new()
    var look := UiTheme.style(UiTheme.WELL, UiTheme.WELL)
    look.set_content_margin_all(8.0)
    row.add_theme_stylebox_override("panel", look)
    var parts := HBoxContainer.new()
    row.add_child(parts)
    var words := VBoxContainer.new()
    words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    words.add_theme_constant_override("separation", 1)
    parts.add_child(words)
    var title := UiTheme.label(17, UiTheme.TEXT, UiTheme.HEADING_FONT)
    title.name = "Name"
    title.text = title_text
    words.add_child(title)
    var details := UiTheme.label(UiTheme.SMALL, UiTheme.DIM_TEXT)
    details.text = detail
    words.add_child(details)
    return row


## Puts a picture of `squad`'s leader first in `row`.
func _add_picture(row: Control, squad: SquadData, side: float) -> void:
    var picture := UnitPicture.new(side)
    picture.name = "Picture"
    picture.show_look(UnitPicture.look_in(_blue(squad), _is_tactical))
    row.add_child(picture)
    row.move_child(picture, 0)


## A picture of the leader and of one model for each other set of special weapons in `squad`.
func _lineup(squad: SquadData) -> HBoxContainer:
    var row := HBoxContainer.new()
    row.name = "Lineup"
    var state := _blue(squad)
    var seen := []
    for model in state.get_living_models():
        var kind := [model == state.get_leader(), model.definition.special_weapons]
        if kind not in seen:
            seen.append(kind)
            var picture := UnitPicture.new(50.0)
            picture.show_look(UnitPicture.look_in(state, _is_tactical, model))
            row.add_child(picture)
    return row


## `squad` in player 1's color.
static func _blue(squad: SquadData) -> SquadState:
    var shown: SquadData = squad.duplicate()
    shown.player = TurnManager.PLAYER_ONE
    return SquadState.new(shown)


static func _clear(rows: Node) -> void:
    for row in rows.get_children():
        rows.remove_child(row)
        row.queue_free()
