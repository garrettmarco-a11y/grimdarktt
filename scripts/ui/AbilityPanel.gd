extends HFlowContainer
class_name AbilityPanel
## The abilities the player may use now (AbilityController), under the
## activation buttons: a menu of squads for a Surgeon, a Catalyst, a Frame crew
## or a linked cyborg, one for a campaign's Probe piece, and a button for the Strategist, pressed while two activations in a row are asked
## for. Hidden while there are none. It only sends orders to the AbilityController.

var surgeon_menu: MenuButton
var catalyst_menu: MenuButton
var repair_menu: MenuButton
var link_menu: MenuButton
var probe_menu: MenuButton
var strategist_button: Button

var _abilities: AbilityController
var _probe: ProbeController
var _probe_uses: Array[ProbeController.Use] = []
var _activation: ActivationController
var _selection: SelectionManager
var _seats := SeatSettings.new()
## What each menu offers, in its order: SquadModel.Ability -> uses.
var _offered := {}


func _init() -> void:
    name = "AbilityPanel"
    visible = false
    surgeon_menu = _menu("Surgeon: heal", SquadModel.Ability.SURGEON, "Gives a squad within 6 one lost wound back, once a round")
    catalyst_menu = _menu("Catalyst: adapt", SquadModel.Ability.CATALYST, "Improves the armor save of a squad within 6 for good, once a match")
    repair_menu = _menu("Repair a Frame", SquadModel.Ability.REPAIR, "Repairs major damage on a Frame within 3, or gives it a lost wound back. This is the crew's activation")
    link_menu = _menu("Link to a Frame", SquadModel.Ability.LINK, "A Frame within 6 rerolls its hit rolls of 1 for the rest of the round, once a round")
    probe_menu = _menu_button("Probe piece", "")
    probe_menu.get_popup().index_pressed.connect(func(index: int) -> void: _probe.apply(_probe_uses[index]))
    strategist_button = UiTheme.button("Strategist: act twice")
    strategist_button.toggle_mode = true
    strategist_button.tooltip_text = "After this activation you act again before your opponent, once a round"
    strategist_button.pressed.connect(_on_strategist_pressed)
    add_child(strategist_button)


func _menu(text: String, ability: SquadModel.Ability, tip: String) -> MenuButton:
    var menu := _menu_button(text, tip)
    menu.get_popup().index_pressed.connect(func(index: int) -> void: _abilities.apply(_offered[ability][index]))
    return menu


func _menu_button(text: String, tip: String) -> MenuButton:
    var menu := MenuButton.new()
    menu.text = text
    menu.flat = false
    menu.focus_mode = Control.FOCUS_NONE
    menu.tooltip_text = tip
    add_child(menu)
    return menu


func bind(abilities: AbilityController, activation: ActivationController, selection: SelectionManager, battle: BattleState) -> void:
    _abilities = abilities
    _activation = activation
    _selection = selection
    activation.activation_changed.connect(refresh)
    selection.selection_changed.connect(func(_state): refresh())
    abilities.ability_used.connect(func(_use): refresh())
    abilities.strategist_changed.connect(refresh)
    # A move can bring a squad into reach, or take it out.
    battle.squad_added.connect(func(state: SquadState) -> void: state.movement_changed.connect(func(_state): refresh()))
    for state in battle.get_squads():
        state.movement_changed.connect(func(_state): refresh())
    refresh()


func bind_probe(probe: ProbeController) -> void:
    _probe = probe
    probe.piece_used.connect(func(_use): refresh())
    refresh()


func bind_seats(seats: SeatSettings) -> void:
    _seats = seats
    refresh()


func refresh() -> void:
    if _abilities == null:
        return
    var player := _activation.get_active_player()
    var may_act := player != TurnManager.NO_PLAYER and not _seats.is_computer(player) and not _activation.locked
    var squad := _activation.active_squad if _activation.active_squad else _selection.selected_squad
    var uses: Array[AbilityController.Use] = []
    if may_act:
        uses = _abilities.uses_for(squad)
    for pair in [[SquadModel.Ability.SURGEON, surgeon_menu], [SquadModel.Ability.CATALYST, catalyst_menu],
            [SquadModel.Ability.REPAIR, repair_menu], [SquadModel.Ability.LINK, link_menu]]:
        var offered := uses.filter(func(use: AbilityController.Use) -> bool: return use.ability == pair[0])
        _offered[pair[0]] = offered
        var popup: PopupMenu = pair[1].get_popup()
        popup.clear()
        for use: AbilityController.Use in offered:
            popup.add_item(AbilityText.target_item(use))
        pair[1].visible = not offered.is_empty()
    _refresh_probe(squad if may_act else null)
    var asked := _abilities.is_strategist_asked(player)
    strategist_button.set_pressed_no_signal(asked)
    strategist_button.visible = may_act and (asked or _abilities.can_ask_strategist(player))
    visible = surgeon_menu.visible or catalyst_menu.visible or repair_menu.visible or link_menu.visible or probe_menu.visible or strategist_button.visible


## The menu names the odds, so that they are seen before each use.
func _refresh_probe(squad: SquadState) -> void:
    _probe_uses.clear()
    if _probe and squad:
        _probe_uses = _probe.uses_for(squad)
    probe_menu.visible = not _probe_uses.is_empty()
    if not probe_menu.visible:
        return
    probe_menu.text = "Probe piece: %d use%s%s" % [_probe.uses_left, "" if _probe.uses_left == 1 else "s",
        ", fails %s" % ProbePieces.risk_text(_probe.failing_roll) if _probe.failing_roll > 0 else ""]
    probe_menu.tooltip_text = "After a use roll a D6: %s, this unit can't act in the next round" % ProbePieces.risk_text(_probe.failing_roll) \
        if _probe.failing_roll > 0 else "Using it costs nothing now"
    probe_menu.get_popup().clear()
    for use in _probe_uses:
        probe_menu.get_popup().add_item(AbilityText.piece_item(use))


func _on_strategist_pressed() -> void:
    var player := _activation.get_active_player()
    if _abilities.is_strategist_asked(player):
        _abilities.take_back_strategist(player)
    else:
        _abilities.ask_strategist(player)
    refresh()
