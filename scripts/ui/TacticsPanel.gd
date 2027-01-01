extends HFlowContainer
class_name TacticsPanel
## Tactics cards in the "Your move" box: playing one now, taking back one made
## ready, answering a question of the TacticsController's, and looking at one's
## cards. With two people at the screen it never says what a player holds: every
## choice is then made on the TacticsScreen, once the other looks away. It only
## reads state and sends orders to the TacticsController.

## Open the cards of `player` (TacticsScreen).
signal cards_requested(player: int)

## Opens the player's cards.
var cards_button: Button
var take_back_button: Button
## Answers a question without a card.
var keep_button: Button
## A button for each card that can be played now: one that plays it, or a menu of
## squads.
var card_buttons: Array[Button] = []

var _tactics: TacticsController
var _activation: ActivationController
var _selection: SelectionManager
var _deployment: DeploymentController
var _turn_manager: TurnManager
var _casualties: CasualtyAllocator


func _init() -> void:
    name = "TacticsPanel"
    visible = false
    keep_button = UiTheme.button("Play no card")
    keep_button.pressed.connect(func() -> void: _tactics.answer(null))
    take_back_button = UiTheme.button()
    take_back_button.pressed.connect(func() -> void: _tactics.take_back(_activation.active_squad))
    cards_button = UiTheme.button()
    cards_button.pressed.connect(func() -> void: cards_requested.emit(viewer()))
    for button in [keep_button, take_back_button, cards_button]:
        add_child(button)


func bind(tactics: TacticsController, turn_manager: TurnManager, activation: ActivationController, selection: SelectionManager,
        deployment: DeploymentController, battle: BattleState, casualties: CasualtyAllocator) -> void:
    _tactics = tactics
    _turn_manager = turn_manager
    _activation = activation
    _selection = selection
    _deployment = deployment
    _casualties = casualties
    for changed in [activation.activation_changed, tactics.question_changed, tactics.readied_changed, tactics.picking_changed,
            deployment.deployment_changed]:
        changed.connect(refresh)
    turn_manager.game_ended.connect(func(_turn): refresh())
    selection.selection_changed.connect(func(_state): refresh())
    tactics.tactic_played.connect(func(_play): refresh())
    casualties.allocation_required.connect(func(_result, _wounds_left): refresh())
    casualties.resolved.connect(func(_result): refresh())
    casualties.queue_resolved.connect(func(_results): refresh())
    # A move ends the moment for some cards, and a repair begins another's.
    battle.squad_added.connect(func(state: SquadState) -> void: state.movement_changed.connect(func(_state): refresh()))
    for state in battle.get_squads():
        state.movement_changed.connect(func(_state): refresh())
    refresh()


## The person whose cards may be looked at now, or NO_PLAYER: the one person in a
## match against the computer, else whoever must act.
func viewer() -> int:
    if _tactics == null or _tactics.picking_player() != TurnManager.NO_PLAYER or _turn_manager.is_game_over():
        return TurnManager.NO_PLAYER
    var acting := _activation.get_active_player()
    if _tactics.question:
        acting = _tactics.question.player
    elif _deployment.is_deploying():
        acting = _deployment.current_player
    if _tactics.is_shared_screen():
        return acting
    for player in [TurnManager.PLAYER_ONE, TurnManager.PLAYER_TWO]:
        if not _tactics.seats.is_computer(player):
            return player
    return TurnManager.NO_PLAYER


## What `player` could play now: the answers to the question, or the cards for the
## active or the selected squad.
func uses_now(player: int) -> Array[TacticsController.Use]:
    var none: Array[TacticsController.Use] = []
    if _tactics.question:
        return _tactics.question.uses if _tactics.question.player == player else none
    var squad := _activation.active_squad if _activation.active_squad else _selection.selected_squad
    return _tactics.uses_for(squad) if squad and squad.get_player() == player else none


func refresh() -> void:
    if _tactics == null:
        return
    for button in card_buttons:
        remove_child(button)
        button.queue_free()
    card_buttons.clear()
    var player := viewer()
    var held := _tactics.hand(player)
    var asked := _tactics.question != null and _tactics.question.player == player
    if not _tactics.is_shared_screen() and player != TurnManager.NO_PLAYER:
        _add_card_buttons(uses_now(player), asked)
    var active := _activation.active_squad
    take_back_button.visible = active != null and active.readied != Tactics.Card.NONE and active.get_player() == player \
        and not _tactics.is_waiting()
    if take_back_button.visible:
        take_back_button.text = "%s is ready: take it back" % ("A card" if _tactics.is_shared_screen() else Tactics.name_of(active.readied))
    keep_button.visible = asked
    keep_button.text = "Play no card" if _tactics.is_shared_screen() else "Keep it"
    cards_button.visible = _tactics.may_have_cards(player)
    cards_button.text = "Player %d's tactics" % player if _tactics.is_shared_screen() else "Your tactics (%d)" % held.size()
    # The buttons for a big squad's wounds need the whole box.
    visible = (cards_button.visible or keep_button.visible or take_back_button.visible) and not _casualties.is_pending()


## A button for each card among `uses`, before the others.
func _add_card_buttons(uses: Array[TacticsController.Use], asked: bool) -> void:
    var by_card := {}
    for use in uses:
        by_card.get_or_add(use.card, []).append(use)
    for card: Tactics.Card in by_card:
        var offered: Array = by_card[card]
        var button: Button
        if offered.size() == 1:
            button = UiTheme.button(TacticText.use_line(offered[0], asked))
            button.pressed.connect(_choose.bind(offered[0]))
        else:
            var menu := MenuButton.new()
            menu.text = "%s: choose %s" % [Tactics.name_of(card), "a relay" if offered[0].relay else "a squad"]
            menu.flat = false
            menu.focus_mode = Control.FOCUS_NONE
            for use: TacticsController.Use in offered:
                menu.get_popup().add_item(TacticText.squad_line(use))
            menu.get_popup().index_pressed.connect(func(index: int) -> void: _choose(offered[index]))
            button = menu
        button.tooltip_text = Tactics.effect_of(card)
        UiTheme.make_primary(button)
        add_child(button)
        move_child(button, card_buttons.size())
        card_buttons.append(button)


func _choose(use: TacticsController.Use) -> void:
    if _tactics.question:
        _tactics.answer(use)
    else:
        _tactics.play(use)
