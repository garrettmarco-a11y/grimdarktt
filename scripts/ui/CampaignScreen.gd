extends Control
class_name CampaignScreen
## The campaign between its matches, opened from the scenario-selection screen.
## Without a campaign it offers a new one: a faction and a rival. With one, it
## shows the road at the top, the company on the left and the step at hand on the right:
## choosing a site, the match there, what the last match cost and the trait to award, the
## squads on offer, the refit, or the end. Campaign decides what is allowed, and every step is saved
## at once (CampaignStore). The match itself is the ordinary one (Main).

const SCENARIO_SELECT_SCENE := "res://scenes/core/ScenarioSelect.tscn"
const MAIN_SCENE := "res://scenes/core/Main.tscn"
const SAVED_TEXT := "Saved. It's safe to close the game."
## Where things stand on the 1600 x 900 screen.
const TITLE_RECT := Rect2(40, 22, 1520, 48)
const MUSTER_RECT := Rect2(40, 84, 1520, 380)
const RIVAL_RECT := Rect2(40, 480, 1520, 92)
const ROAD_RECT := Rect2(40, 84, 1520, 76)
const COMPANY_RECT := Rect2(40, 176, 740, 704)
const STEP_RECT := Rect2(796, 176, 764, 704)
const STORY_RECT := Rect2(360, 190, 880, 500)
const STORY_TEXT := 21
## RHI's passage papers: ink on paper, unlike anything else on the screen.
const PAPER := Color("d8d0b8")
const PAPER_EDGE := Color("8f866c")
const INK := Color("29261f")

## What an ended campaign shows: what the last match cost, its ending, the last scene.
enum EndPage { REPORT, ENDING, LAST_SCENE }

## The campaign shown; null for a new one. Read from the store unless given.
var campaign: Campaign
var store := CampaignStore.new()
## Handed back to the scenario-selection screen. Its tactics switch and the computer's
## speed hold for the campaign's matches too.
var scenario: ScenarioData
var seats := SeatSettings.new()
var random := RandomNumberGenerator.new()

var frame := Control.new()
## Everything under the title; built anew after every step.
var page := Control.new()
var notice_label := UiTheme.label(UiTheme.BODY, UiTheme.BRASS_LIGHT)
var new_button := UiTheme.button("New campaign")
var back_button := UiTheme.button("Back")
var new_dialog := ConfirmationDialog.new()
## The rows of the company's squads, and the boxes of the step at hand.
var company_rows: VBoxContainer
var step_rows: VBoxContainer
## Who the new campaign's rival is: "Random", then ArmyRules.FACTIONS.
var rival_option: OptionButton

var _is_tactical := ViewButton.saved_view()
var _chosen_rival := 0
var _end_page := EndPage.REPORT


func _ready() -> void:
    name = "CampaignScreen"
    set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    random.randomize()
    frame.theme = UiTheme.theme()
    frame.size = UiTheme.DESIGN_SIZE
    add_child(frame)
    resized.connect(_layout)
    _layout()
    _build_title()
    _place(page, Rect2(Vector2.ZERO, UiTheme.DESIGN_SIZE))
    new_dialog.theme = UiTheme.theme()
    new_dialog.title = "New campaign"
    new_dialog.dialog_text = "Start a new campaign? It takes the place of the one under way, which can't be brought back."
    new_dialog.ok_button_text = "Start anew"
    new_dialog.confirmed.connect(_offer_new)
    add_child(new_dialog)
    if campaign:
        # Straight from a match: saved again, in case it could not be then.
        _save()
    else:
        campaign = store.load_campaign()
        notice_label.text = store.problem
    refresh()
    MusicPlayer.play(MusicPlayer.MENU)


func _layout() -> void:
    frame.position = ((size - UiTheme.DESIGN_SIZE) / 2.0).max(Vector2.ZERO)


func _place(part: Control, rect: Rect2, to: Control = frame) -> void:
    to.add_child(part)
    part.position = rect.position
    part.size = rect.size


func _build_title() -> void:
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", 18)
    _place(row, TITLE_RECT)
    var title := UiTheme.label(38, UiTheme.BRASS_LIGHT, UiTheme.HEADING_FONT)
    title.text = "Campaign"
    title.autowrap_mode = TextServer.AUTOWRAP_OFF
    row.add_child(title)
    notice_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    notice_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    row.add_child(notice_label)
    new_button.pressed.connect(new_campaign)
    back_button.pressed.connect(close)
    for button: Button in [new_button, back_button]:
        button.custom_minimum_size.x = 130.0
        button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        row.add_child(button)


# --- Steps ---

## Offers a new campaign, asking first if one is under way.
func new_campaign() -> void:
    if campaign and campaign.stage != Campaign.Stage.ENDED:
        new_dialog.popup_centered()
    else:
        _offer_new()


## The old campaign stays in its file until another begins.
func _offer_new() -> void:
    campaign = null
    _end_page = EndPage.REPORT
    notice_label.text = ""
    refresh()


func begin(faction: StringName) -> void:
    var rival: StringName = ArmyRules.FACTIONS[_chosen_rival - 1].faction_id if _chosen_rival > 0 else &""
    campaign = Campaign.begin(faction, rival, random)
    _step_taken(true)


## Saves and shows the campaign after a step, if it was `taken`.
func _step_taken(taken: bool) -> void:
    if taken:
        _save()
        refresh()


func _save() -> void:
    notice_label.text = SAVED_TEXT if store.save(campaign) else store.problem


## Starts the match at the site chosen. Returns it.
func fight() -> Node:
    if campaign == null or campaign.stage != Campaign.Stage.FIGHT:
        return null
    var main: Node = load(MAIN_SCENE).instantiate()
    main.scenario = campaign.site().scenario
    main.campaign = campaign
    main.seats = SeatSettings.new()
    main.seats.tactics = seats.tactics
    main.seats.speed = seats.speed
    campaign.fill_seats(main.seats)
    return Main.replace_scene(self, main)


func close() -> Node:
    var selector: Node = load(SCENARIO_SELECT_SCENE).instantiate()
    selector.initial_scenario = scenario
    # A match's own seats hold the campaign's squads, which no other match may field.
    if seats.has_company(TurnManager.PLAYER_ONE):
        selector.seats.tactics = seats.tactics
        selector.seats.speed = seats.speed
    else:
        selector.seats = seats
    return Main.replace_scene(self, selector)


# --- Showing it ---

func refresh() -> void:
    for part in page.get_children():
        page.remove_child(part)
        part.queue_free()
    new_button.visible = campaign != null
    if campaign == null:
        _build_muster()
        return
    if _end_page != EndPage.REPORT:
        _build_story()
        return
    _build_road()
    var company := _box("%s: your company" % _faction_name(campaign.faction), COMPANY_RECT)
    var purse := UiTheme.label(UiTheme.BODY, UiTheme.BRASS_LIGHT, UiTheme.STRONG_FONT)
    purse.name = "Purse"
    purse.autowrap_mode = TextServer.AUTOWRAP_OFF
    purse.text = "%d salvage%s" % [campaign.salvage, " · %s" % _pieces(campaign.pieces.size()) if not campaign.pieces.is_empty() else ""]
    company.caption_row.add_child(purse)
    company_rows = company.add_scroll()
    for i in campaign.units.size():
        company_rows.add_child(_unit_row(i))
    var step := _box("", STEP_RECT, true)
    step.caption_row.visible = false
    step_rows = step.add_scroll()
    match campaign.stage:
        Campaign.Stage.CHOOSE:
            _build_choice()
        Campaign.Stage.FIGHT:
            _build_fight()
        Campaign.Stage.AWARD:
            _build_award()
        Campaign.Stage.OFFER:
            _build_offer()
        Campaign.Stage.REFIT:
            _build_refit()
        Campaign.Stage.ENDED:
            _build_end()


func _box(caption: String, rect: Rect2, highlighted := false) -> UiBox:
    var box := UiBox.new(caption, highlighted)
    _place(box, rect, page)
    return box


static func _say(to: Control, text: String, size := UiTheme.BODY, color := UiTheme.TEXT, font: Font = null) -> Label:
    var label := UiTheme.label(size, color, font)
    label.text = text
    label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    to.add_child(label)
    return label


static func _heading(to: Control, text: String) -> void:
    _say(to, text, UiTheme.TITLE, UiTheme.BRASS_LIGHT, UiTheme.HEADING_FONT)


## A darker panel for one thing to choose or read, added to `to`. Returns its rows.
static func _card(to: Control) -> VBoxContainer:
    var panel := PanelContainer.new()
    panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    var look := UiTheme.style(UiTheme.WELL, UiTheme.BOX_BORDER)
    look.set_content_margin_all(11.0)
    panel.add_theme_stylebox_override("panel", look)
    to.add_child(panel)
    var rows := VBoxContainer.new()
    rows.add_theme_constant_override("separation", 4)
    panel.add_child(rows)
    return rows


static func _press(to: Control, node_name: String, text: String, action: Callable, primary := true) -> Button:
    var button := UiTheme.button(text)
    button.name = node_name
    if primary:
        UiTheme.make_primary(button)
        button.custom_minimum_size.y = 40.0
    button.pressed.connect(action)
    to.add_child(button)
    return button


static func _faction_name(id: StringName) -> String:
    return ArmyRules.faction_of(id).force_name


static func _pieces(count: int) -> String:
    return "%d Probe piece%s" % [count, "" if count == 1 else "s"]


## "Tribal Levy (12)", "Blade Frame": what joins, or what the enemy brings.
static func squad_text(data: SquadData) -> String:
    return data.display_name if data.models.size() == 1 else "%s (%d)" % [data.display_name, data.models.size()]


func _build_muster() -> void:
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", 16)
    _place(row, MUSTER_RECT, page)
    for faction in ArmyRules.FACTIONS:
        var id := faction.faction_id
        var rows := _card(row)
        rows.get_parent().name = "Muster_%s" % id
        _heading(rows, faction.force_name)
        _say(rows, "You start with", UiTheme.SMALL, UiTheme.DIM_TEXT)
        var units: Array[Dictionary] = []
        units.assign(CampaignRules.STARTING[id])
        for entry in CampaignRules.entries_for(id, units, TurnManager.PLAYER_ONE):
            var line := HBoxContainer.new()
            rows.add_child(line)
            _add_picture(line, entry.create_squad_data())
            _say(line, squad_text(entry.create_squad_data()), 17, UiTheme.TEXT, UiTheme.HEADING_FONT).size_flags_vertical = Control.SIZE_SHRINK_CENTER
        var gap := Control.new()
        gap.size_flags_vertical = Control.SIZE_EXPAND_FILL
        rows.add_child(gap)
        _press(rows, "Begin", "Begin", begin.bind(id))
    var box := _box("Your rival", RIVAL_RECT)
    var choice := HBoxContainer.new()
    choice.add_theme_constant_override("separation", 18)
    box.rows.add_child(choice)
    rival_option = OptionButton.new()
    rival_option.focus_mode = Control.FOCUS_NONE
    rival_option.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    rival_option.add_item("Random")
    for faction in ArmyRules.FACTIONS:
        rival_option.add_item(faction.force_name)
    rival_option.select(_chosen_rival)
    rival_option.item_selected.connect(func(index: int) -> void:
        _chosen_rival = index
        _refuse_own_rival())
    choice.add_child(rival_option)
    _say(choice, "Five matches against the computer, with one company that carries its losses and its salvage from each to the next. " \
        + "You meet your rival in the first, the third and the last, and choose your road in between. No defeat ends the campaign early.")
    _refuse_own_rival()


## A faction can't be its own rival.
func _refuse_own_rival() -> void:
    for i in ArmyRules.FACTIONS.size():
        var button: Button = page.find_child("Muster_%s" % ArmyRules.FACTIONS[i].faction_id, true, false).find_child("Begin", true, false)
        button.disabled = _chosen_rival == i + 1
        button.text = "Your rival" if button.disabled else "Begin"


func _build_road() -> void:
    var row := HBoxContainer.new()
    row.name = "Road"
    row.add_theme_constant_override("separation", 12)
    _place(row, ROAD_RECT, page)
    for i in CampaignRules.MATCHES:
        var rows := _card(row)
        rows.get_parent().size_flags_stretch_ratio = 1.0
        var is_now := i == campaign.number - 1
        if is_now:
            rows.get_parent().add_theme_stylebox_override("panel", _marked())
        var sites: Array = CampaignRules.ROAD[i]
        if i < campaign.route.size():
            sites = [sites[campaign.route[i]]]
        var result := "Match %d" % (i + 1)
        if i < campaign.results.size():
            result += ": %s" % result_word(campaign.results[i])
        _say(rows, result, UiTheme.SMALL, UiTheme.BRASS_LIGHT if is_now else UiTheme.DIM_TEXT)
        _say(rows, " or ".join(PackedStringArray(sites.map(func(site: Dictionary) -> String: return site.name))), 18,
            UiTheme.TEXT if i < campaign.number else UiTheme.DIM_TEXT, UiTheme.HEADING_FONT)


static func _marked() -> StyleBoxFlat:
    var look := UiTheme.style(UiTheme.BOX, UiTheme.BRASS, 2)
    look.set_content_margin_all(10.0)
    return look


static func result_word(result: int) -> String:
    return "won" if result > 0 else "lost" if result < 0 else "drawn"


func _add_picture(to: Control, data: SquadData) -> void:
    var picture := UnitPicture.new(44.0)
    var shown: SquadData = data.duplicate()
    shown.player = data.player if data.player else TurnManager.PLAYER_ONE
    picture.show_look(UnitPicture.look_in(SquadState.new(shown), _is_tactical) if not data.models.is_empty() else null)
    to.add_child(picture)


func _unit_row(index: int) -> Control:
    var rows := _card(company_rows)
    var panel := rows.get_parent()
    company_rows.remove_child(panel)
    panel.name = "Unit%d" % index
    var line := HBoxContainer.new()
    line.add_theme_constant_override("separation", 10)
    rows.add_child(line)
    var entry := campaign.entry(index)
    var left := campaign.strength(index)
    _add_picture(line, CampaignRules.squad_of(entry, campaign.units[index]))
    var words := VBoxContainer.new()
    words.add_theme_constant_override("separation", 1)
    words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    words.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    line.add_child(words)
    _say(words, CampaignRules.name_of(campaign.faction, campaign.units, index), 18, UiTheme.TEXT if left > 0 else UiTheme.DIM_TEXT, UiTheme.HEADING_FONT)
    var taken: Array = campaign.units[index].get("options", []).map(func(id: String) -> String: return entry.option_of(id).option_name)
    if not taken.is_empty():
        _say(words, ", ".join(PackedStringArray(taken)), UiTheme.SMALL, UiTheme.DIM_TEXT)
    _add_marks(words, "Traits", campaign.units[index].get("traits", []), UiTheme.BRASS_LIGHT)
    _add_marks(words, "Scars", campaign.units[index].get("scars", []), UiTheme.WARNING)
    if entry.base_models() > 1:
        var strength := _say(words, strength_text(index), UiTheme.SMALL, UiTheme.DIM_TEXT if left == entry.base_models() else UiTheme.WARNING)
        strength.name = "Strength"
    if campaign.stage == Campaign.Stage.REFIT:
        _add_refit(line, index)
    return panel


## "Traits: Quick, Steady", with what each does in its tooltip; nothing for none.
func _add_marks(to: Control, caption: String, ids: Array, color: Color) -> void:
    if ids.is_empty():
        return
    var label := _say(to, "%s: %s" % [caption, ", ".join(PackedStringArray(ids.map(CampaignTraits.name_of)))], UiTheme.SMALL, color)
    label.name = caption
    label.tooltip_text = "\n".join(PackedStringArray(ids.map(mark_text)))
    label.mouse_filter = Control.MOUSE_FILTER_STOP


## "Quick: +1 Movement".
static func mark_text(id: String) -> String:
    return "%s: %s" % [CampaignTraits.name_of(id), CampaignTraits.about(id)]


## "10 of 12 models", "4 of 5 models, without its leader", "None left: stays out of the match".
func strength_text(index: int) -> String:
    var left := campaign.strength(index)
    if left == 0:
        return "None left. It can't fight until you replace someone."
    return "%d of %d models%s" % [left, campaign.entry(index).base_models(), ", without its leader" if 0 in campaign.missing(index) else ""]


func _add_refit(line: Control, index: int) -> void:
    var entry := campaign.entry(index)
    if not campaign.missing(index).is_empty():
        var price := CampaignRules.model_price(entry)
        var button := _press(line, "Replace", "Replace one: %d" % price, func() -> void: _step_taken(campaign.replace_model(index)), false)
        button.disabled = price > campaign.salvage
        button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    for scar: String in campaign.repairable(index):
        var repair := _press(line, "Repair_%s" % scar, "Repair %s: %d" % [CampaignTraits.name_of(scar), CampaignRules.REPAIR_PRICE],
            func() -> void: _step_taken(campaign.repair_scar(index, scar)), false)
        repair.disabled = CampaignRules.REPAIR_PRICE > campaign.salvage
        repair.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    var upgrades := CampaignRules.upgrades_for(entry, campaign.units[index].get("options", []))
    if upgrades.is_empty():
        return
    var popup := _menu(line, "Upgrade", "Upgrade").get_popup()
    for option in upgrades:
        popup.add_item("%s: %d" % [option.option_name, option.cost])
        popup.set_item_disabled(-1, option.cost > campaign.salvage)
        popup.set_item_tooltip(-1, option.summary)
    popup.index_pressed.connect(func(at: int) -> void:
        _step_taken(campaign.buy_upgrade(index, String(upgrades[at].option_id))))


func _build_choice() -> void:
    var sites := campaign.sites()
    _heading(step_rows, "Match %d of %d%s" % [campaign.number, CampaignRules.MATCHES, ": choose your road" if sites.size() > 1 else ""])
    if campaign.joined_free > 0:
        _say(step_rows, "Your company was too small to go on, so %s joined free." % ("a basic squad" if campaign.joined_free == 1 \
            else "%d basic squads" % campaign.joined_free), UiTheme.BODY, UiTheme.BRASS_LIGHT)
    _add_paper()
    _add_piece_choice()
    for i in sites.size():
        var rows := _site_card(i)
        _press(rows, "March%d" % i, "March to %s" % sites[i].name, func() -> void: _step_taken(campaign.choose_site(i)))


## RHI's papers for the way to the coming match; the first needs none.
func _add_paper() -> void:
    var text := StoryText.paper(campaign.number)
    if text.is_empty():
        return
    var rows := _card(step_rows)
    var look := UiTheme.style(PAPER, PAPER_EDGE)
    look.set_content_margin_all(11.0)
    rows.get_parent().add_theme_stylebox_override("panel", look)
    _say(rows, text, UiTheme.BODY, INK).name = "Paper"


## Which Probe piece goes to the coming match, and who carries it, if the player holds any.
func _add_piece_choice() -> void:
    if campaign.pieces.is_empty():
        return
    var rows := _card(step_rows)
    var line := HBoxContainer.new()
    line.add_theme_constant_override("separation", 12)
    rows.add_child(line)
    var brought := campaign.brought
    _say(line, "You bring no Probe piece" if brought < 0 else "You bring a Probe piece: %s" % _stage_name(campaign.pieces[brought]),
        UiTheme.HEADING, UiTheme.TEXT, UiTheme.HEADING_FONT).name = "Brought"
    var is_carried := ProbePieces.is_carried(campaign.faction)
    var able := range(campaign.units.size()).filter(func(i: int) -> bool: return campaign.strength(i) > 0)
    if is_carried and brought >= 0:
        var carriers := _menu(line, "Carrier", "Carried by %s" % CampaignRules.name_of(campaign.faction, campaign.units, campaign.bearer))
        for i: int in able:
            carriers.get_popup().add_item(CampaignRules.name_of(campaign.faction, campaign.units, i))
        carriers.get_popup().index_pressed.connect(func(at: int) -> void: _step_taken(campaign.bring_piece(brought, able[at])))
    var choice := _menu(line, "Bring", "Change")
    choice.get_popup().add_item("None")
    for age in campaign.pieces:
        choice.get_popup().add_item(_stage_name(age))
    choice.get_popup().index_pressed.connect(func(at: int) -> void:
        _step_taken(campaign.bring_piece(at - 1, maxi(campaign.bearer, able[0]) if is_carried else -1)))
    if brought >= 0:
        _say(rows, ProbePieces.about(campaign.faction, campaign.pieces[brought]), UiTheme.SMALL, UiTheme.BRASS_LIGHT)


## "Helpful, match 2 with you".
static func _stage_name(age: int) -> String:
    return "%s, match %d with you" % [ProbePieces.STAGE_NAMES[ProbePieces.stage_of(age)], age + 1]


func _site_card(index: int) -> VBoxContainer:
    var site: Dictionary = campaign.sites()[index]
    var rows := _card(step_rows)
    _say(rows, "%s, %s" % [site.name, site.world], UiTheme.HEADING, UiTheme.TEXT, UiTheme.HEADING_FONT)
    _say(rows, site.about, UiTheme.SMALL, UiTheme.DIM_TEXT)
    _say(rows, StoryText.briefing(site.name, campaign.faction)).name = "Briefing"
    _say(rows, "%s. %s" % [site.scenario.scenario_name, site.scenario.mission], UiTheme.SMALL, UiTheme.BRASS_LIGHT)
    var enemy := campaign.enemy_at(index)
    var brings := campaign.enemy_force(index).map(func(entry: ForceEntry) -> String: return squad_text(entry.create_squad_data()))
    _say(rows, "%s: %s%s" % ["Your rival" if enemy == campaign.rival else "Enemy", _faction_name(enemy), ". %s." % ", ".join(PackedStringArray(brings))],
        UiTheme.BODY, UiTheme.player_text(TurnManager.PLAYER_TWO))
    if enemy == campaign.rival:
        _add_commander(rows)
    if campaign.number < CampaignRules.MATCHES:
        _say(rows, "If you win: %s" % ("a Probe piece" if campaign.has_piece(index) else "%d more salvage" % CampaignRules.SITE_SALVAGE)).name = "Reward"
    return rows


## Who leads the rival's force, and what the matches so far have made of them.
func _add_commander(to: Control) -> void:
    var who := _say(to, "Led by %s. %s" % [CampaignRules.commander_title(campaign.rival), CampaignRules.COMMANDERS[campaign.rival].about])
    who.name = "Commander"
    for id: String in campaign.commander.get("traits", []):
        _say(to, "Trait. %s" % _commander_mark(id), UiTheme.SMALL, UiTheme.player_text(TurnManager.PLAYER_TWO))
    for id: String in campaign.commander.get("scars", []):
        _say(to, "Scar. %s" % _commander_mark(id), UiTheme.SMALL, UiTheme.BRASS_LIGHT)


## The same for the rival's commander, whose own rival is the player.
static func _commander_mark(id: String) -> String:
    return mark_text(id).replace("its rival's", "your")


func _build_fight() -> void:
    _heading(step_rows, "Match %d of %d" % [campaign.number, CampaignRules.MATCHES])
    if campaign.brought >= 0:
        _add_piece_choice()
    var rows := _site_card(campaign.route[-1])
    _press(rows, "Fight", "Fight", fight)
    _say(step_rows, "Leaving the match brings you back here, and it starts again from the beginning.", UiTheme.SMALL, UiTheme.DIM_TEXT)


## What the last match brought and cost.
func _add_report() -> void:
    var report := campaign.report
    _heading(step_rows, "Match %d %s, %d to %d" % [campaign.number, result_word(campaign.results[-1]), report.score[0], report.score[1]])
    var rows := _card(step_rows)
    rows.get_parent().name = "Report"
    if campaign.number < CampaignRules.MATCHES:
        _say(rows, "+%d salvage%s" % [report.salvage + report.reward + report.get("scavenged", 0),
            (", %d of it from Scavengers" % report.scavenged if report.get("scavenged", 0) else "") + (", and a Probe piece" if report.piece else "")],
            UiTheme.BODY, UiTheme.BRASS_LIGHT)
    for loss in report.losses:
        _say(rows, loss_text(loss))
    if report.losses.is_empty():
        _say(rows, "You lost nobody.")
    var fate := commander_text(report.get("commander", {}))
    if fate:
        _say(rows, fate, UiTheme.BODY, UiTheme.player_text(TurnManager.PLAYER_TWO)).name = "Fate"


## "Jorah Kell fell, and will return with a scar. Limp: -1 Movement."; "" if nothing
## happened to the commander.
func commander_text(fate: Dictionary) -> String:
    var who: String = CampaignRules.COMMANDERS[campaign.rival].name
    var words := PackedStringArray()
    if campaign.stage == Campaign.Stage.ENDED:
        if fate.has("fell"):
            words.append("%s %s." % [who, "is dead" if fate.fell else "lives to fight again"])
        return " ".join(words)
    if fate.get("fell", false):
        words.append("%s fell, and will return%s." % [who, " with a scar. %s" % _commander_mark(fate.scar) if fate.has("scar") else ""])
    if fate.has("trait"):
        words.append("%s %s. %s." % [who, "grows stronger from your defeat" if campaign.results[-1] < 0 else "lived, and grows stronger", _commander_mark(fate.trait)])
    return " ".join(words)


## "Tribal Levy 1 lost 5: 3 returned, 2 are gone."
func loss_text(loss: Dictionary) -> String:
    var title := CampaignRules.name_of(campaign.faction, campaign.units, loss.unit)
    if campaign.entry(loss.unit).base_models() == 1:
        return "%s fell, and returned%s." % [title, " with a scar. %s" % mark_text(loss.scar) if loss.has("scar") else ""]
    var gone: int = loss.fallen - loss.returned
    var end := "." if not loss.has("traits_lost") else ". Wiped out, it lost what it had earned: %s." \
        % ", ".join(PackedStringArray(loss.traits_lost.map(CampaignTraits.name_of)))
    if gone == 0:
        return "%s lost %d: all returned%s" % [title, loss.fallen, end]
    return "%s lost %d: %s returned, %d %s gone%s" % [title, loss.fallen, loss.returned if loss.returned else "none", gone,
        "is" if gone == 1 else "are", end]


## A card for each trait, with the squads that may have it.
func _build_award() -> void:
    _add_report()
    _heading(step_rows, "Award one trait")
    _say(step_rows, "One squad that fought and was not wiped out gets better for the rest of the campaign. A squad can hold two traits, " \
        + "and loses them if it is wiped out. Heroes and vehicles keep theirs.")
    for id: String in CampaignTraits.TRAITS:
        var able := range(campaign.units.size()).filter(func(i: int) -> bool: return id in campaign.open_traits(i))
        if able.is_empty():
            continue
        var line := HBoxContainer.new()
        line.add_theme_constant_override("separation", 12)
        _card(step_rows).add_child(line)
        var words := VBoxContainer.new()
        words.add_theme_constant_override("separation", 1)
        words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        line.add_child(words)
        _say(words, CampaignTraits.name_of(id), 18, UiTheme.TEXT, UiTheme.HEADING_FONT)
        _say(words, CampaignTraits.about(id), UiTheme.SMALL, UiTheme.DIM_TEXT)
        var menu := _menu(line, "Award_%s" % id, "Award to")
        for i: int in able:
            menu.get_popup().add_item(CampaignRules.name_of(campaign.faction, campaign.units, i))
        menu.get_popup().index_pressed.connect(func(at: int) -> void: _step_taken(campaign.award(able[at], id)))


static func _menu(to: Control, node_name: String, text: String) -> MenuButton:
    var menu := MenuButton.new()
    menu.name = node_name
    menu.text = text
    menu.flat = false
    menu.focus_mode = Control.FOCUS_NONE
    menu.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    to.add_child(menu)
    return menu


func _build_offer() -> void:
    _add_report()
    _heading(step_rows, "Two squads want to join. Take one")
    var offers := campaign.offers()
    for i in offers.size():
        var entry := CampaignRules.entry_of(campaign.faction, offers[i])
        var data := CampaignRules.squad_of(entry, offers[i])
        var rows := _card(step_rows)
        var line := HBoxContainer.new()
        line.add_theme_constant_override("separation", 12)
        rows.add_child(line)
        _add_picture(line, data)
        var words := VBoxContainer.new()
        words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        line.add_child(words)
        _say(words, squad_text(data), UiTheme.HEADING, UiTheme.TEXT, UiTheme.HEADING_FONT)
        _say(words, _about(entry, offers[i], data), UiTheme.SMALL, UiTheme.DIM_TEXT)
        _press(rows, "Take%d" % i, "Take %s" % entry.squad.display_name, func() -> void: _step_taken(campaign.take_offer(i)))


## What a squad on offer carries, and its options.
func _about(entry: UnitEntry, unit: Dictionary, data: SquadData) -> String:
    var weapons := PackedStringArray()
    for model in data.models:
        for weapon: WeaponProfile in [model.weapon] + model.alternate_weapons + [model.melee_weapon]:
            if weapon and weapon.weapon_name not in weapons:
                weapons.append(weapon.weapon_name)
    for id: String in unit.get("options", []):
        var option := entry.option_of(id)
        if option.summary:
            weapons.append("%s: %s" % [option.option_name, option.summary])
    return "%s. %s" % ["Vehicle" if data.vehicle else UnitEntry.TYPE_NAMES[entry.type], ", ".join(weapons)]


func _build_refit() -> void:
    _add_report()
    _heading(step_rows, "Refit your company")
    _say(step_rows, "Spend salvage on lost models, weapons, leader upgrades and a vehicle's scars in the list on the left, or keep it for later. " \
        + "A squad's leader comes back first. Your whole company fights in the next match, whatever its strength.")
    for i in campaign.pieces.size():
        _add_piece(i)
    _press(step_rows, "MoveOn", "On to match %d" % (campaign.number + 1), func() -> void: _step_taken(campaign.move_on()))


## A Probe piece held: what it will do if it is kept, and the way to give it up.
func _add_piece(index: int) -> void:
    var age := campaign.pieces[index]
    var rows := _card(step_rows)
    _say(rows, "Probe piece. Next match: %s" % _stage_name(age), 18, UiTheme.TEXT, UiTheme.HEADING_FONT)
    _say(rows, ProbePieces.about(campaign.faction, age), UiTheme.SMALL, UiTheme.BRASS_LIGHT)
    var line := HBoxContainer.new()
    line.add_theme_constant_override("separation", 12)
    rows.add_child(line)
    _press(line, "Wish%d" % index, "%s: %d salvage, and a better victory" % [ProbePieces.WISHES[campaign.faction], CampaignRules.WISH_SALVAGE],
        func() -> void: _step_taken(campaign.fulfil_wish(index)), false)


func _build_end() -> void:
    _add_report()
    var won := campaign.results.count(1)
    _heading(step_rows, "The campaign is %s" % ("won" if campaign.results[-1] > 0 else "lost" if campaign.results[-1] < 0 else "undecided"))
    _say(step_rows, "%s, %d of %d matches won. The last one decides the campaign." % [_faction_name(campaign.faction), won, CampaignRules.MATCHES])
    if campaign.wishes > 0:
        _say(step_rows, "You gave up %s as your people wished." % _pieces(campaign.wishes)).name = "Wishes"
    if not campaign.pieces.is_empty():
        _say(step_rows, "You still hold %s." % _pieces(campaign.pieces.size()))
    _press(step_rows, "Ending", "See how it ends", _turn_to.bind(EndPage.ENDING))


func _turn_to(end_page: EndPage) -> void:
    _end_page = end_page
    refresh()


## The ending, and then the last scene, with nothing else beside them.
func _build_story() -> void:
    var is_last := _end_page == EndPage.LAST_SCENE
    var box := _box("", STORY_RECT, true)
    box.caption_row.visible = false
    var rows := box.add_scroll()
    rows.add_theme_constant_override("separation", 22)
    _say(rows, StoryText.LAST_SCENE if is_last else StoryText.ending(campaign), STORY_TEXT).name = "Story"
    if is_last:
        _press(rows, "Again", "New campaign", new_campaign)
        _press(rows, "Report", "Back to the last match", _turn_to.bind(EndPage.REPORT), false)
    else:
        _press(rows, "GoOn", "Go on", _turn_to.bind(EndPage.LAST_SCENE))
