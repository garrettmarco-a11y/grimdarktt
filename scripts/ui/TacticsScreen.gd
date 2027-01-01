extends Control
class_name TacticsScreen
## The tactics cards over the match screen: picking before deployment, and looking
## at one's cards later. With two people at the screen, a cover that names who may
## look comes before either, so that neither sees the other's cards. A computer's
## picks and cards are never shown. It only sends orders to the TacticsController.

enum Page { HIDDEN, COVER, PICK, HAND }

const PANEL := Rect2(40.0, 54.0, 1520.0, 836.0)
## The strip above and left of this, with Music and Menu, stays in reach.
const TOP_STRIP_END := Vector2(1212.0, 48.0)
const CARD_SIZE := Vector2(284.0, 190.0)
## On the PICK page, whose columns hold up to four.
const PICK_SIZE := Vector2(284.0, 148.0)

var page := Page.HIDDEN
## The player whose cards are on show, or are about to be.
var player := TurnManager.NO_PLAYER
## The cards chosen so far on the PICK page.
var chosen: Array[Tactics.Card] = []
var title: Label
var text: Label
## Card -> its button on the PICK page.
var card_buttons := {}
## What each of uses_offered is played with on the HAND page, in the same order.
var use_buttons: Array[Button] = []
## Goes on: shows the cards, confirms the picks, or closes.
var next_button: Button

var _tactics: TacticsController
var _panel: TacticsPanel
var _after_cover := Page.HIDDEN
var _cards: HBoxContainer


func _init() -> void:
    name = "TacticsScreen"
    visible = false
    set_anchors_preset(Control.PRESET_FULL_RECT)
    mouse_filter = Control.MOUSE_FILTER_STOP
    # Past the design, for a window of another shape, but not over the top strip.
    var far := UiTheme.DESIGN_SIZE
    for area: Rect2 in [Rect2(-far.x, TOP_STRIP_END.y, far.x * 3.0, far.y * 2.0),
            Rect2(TOP_STRIP_END.x, -far.y, far.x, far.y + TOP_STRIP_END.y)]:
        var shade := ColorRect.new()
        shade.color = Color(UiTheme.BACKGROUND, 0.8)
        shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
        shade.position = area.position
        shade.size = area.size
        add_child(shade)
    var box := UiBox.new("Tactics", true)
    box.position = PANEL.position
    box.size = PANEL.size
    add_child(box)
    title = UiTheme.label(28, UiTheme.TEXT, UiTheme.HEADING_FONT)
    box.rows.add_child(title)
    text = UiTheme.label(16, UiTheme.DIM_TEXT)
    box.rows.add_child(text)
    _cards = HBoxContainer.new()
    _cards.size_flags_vertical = Control.SIZE_EXPAND_FILL
    _cards.add_theme_constant_override("separation", 14)
    box.rows.add_child(_cards)
    next_button = UiTheme.button()
    next_button.size_flags_horizontal = Control.SIZE_SHRINK_END
    next_button.custom_minimum_size = Vector2(300.0, 44.0)
    next_button.add_theme_font_size_override("font_size", UiTheme.HEADING)
    UiTheme.make_primary(next_button)
    next_button.pressed.connect(_on_next)
    box.rows.add_child(next_button)


func _has_point(point: Vector2) -> bool:
    return point.x >= TOP_STRIP_END.x or point.y >= TOP_STRIP_END.y


func bind(tactics: TacticsController, panel: TacticsPanel) -> void:
    _tactics = tactics
    _panel = panel
    tactics.picking_changed.connect(_on_picking_changed)
    panel.cards_requested.connect(func(of: int) -> void:
        if of != TurnManager.NO_PLAYER:
            _open(Page.HAND, of))
    # What can be played changes with the match; a person's cards stay open meanwhile.
    tactics.question_changed.connect(_on_match_changed)
    tactics.readied_changed.connect(_on_match_changed)


func _on_picking_changed() -> void:
    var picking := _tactics.picking_player()
    if picking == TurnManager.NO_PLAYER or _tactics.seats.is_computer(picking):
        close()
    else:
        _open(Page.PICK, picking)


func _on_match_changed() -> void:
    if page == Page.HAND:
        _show(Page.HAND)


## Shows `to` for `of`, behind the cover if the other player can see the screen.
func _open(to: Page, of: int) -> void:
    player = of
    chosen.clear()
    _after_cover = to
    _show(Page.COVER if _tactics.is_shared_screen() else to)


func close() -> void:
    _show(Page.HIDDEN)


func _on_next() -> void:
    match page:
        Page.COVER:
            _show(_after_cover)
        Page.PICK:
            # The next player's cover takes its place at once, if there is one.
            _tactics.pick(player, chosen.duplicate())
        Page.HAND:
            close()


func _show(to: Page) -> void:
    page = to
    visible = page != Page.HIDDEN
    card_buttons.clear()
    use_buttons.clear()
    for child in _cards.get_children():
        _cards.remove_child(child)
        child.queue_free()
    title.add_theme_color_override("font_color", UiTheme.player_text(player))
    match page:
        Page.COVER:
            title.text = "Player %d's tactics" % player
            text.text = "Only Player %d should look at the screen now. Player %d, look away." % [player,
                TurnManager.other_player(player)]
            next_button.text = "I am Player %d: show my cards" % player
            next_button.disabled = false
        Page.PICK:
            title.text = "Player %d: pick your tactics" % player
            text.text = "Pick up to %d cards, at most one of each type. You play each once, at its moment. Your opponent does not see them." \
                % Tactics.MAX_PICKS
            _build_pick()
        Page.HAND:
            title.text = "Player %d's tactics" % player
            text.text = "You have played: %s.\nPlayer %d has played: %s." % [TacticText.played(_tactics, player),
                TurnManager.other_player(player), TacticText.played(_tactics, TurnManager.other_player(player))]
            next_button.text = "Close"
            next_button.disabled = false
            _build_hand()


# --- Picking ---

func _build_pick() -> void:
    for type: Tactics.Type in Tactics.Type.values():
        var column := VBoxContainer.new()
        column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        column.add_theme_constant_override("separation", 10)
        _cards.add_child(column)
        var heading := UiTheme.label(UiTheme.HEADING, UiTheme.BRASS_LIGHT, UiTheme.HEADING_FONT)
        heading.text = Tactics.TYPE_NAMES[type]
        column.add_child(heading)
        for card in _tactics.available(player):
            if Tactics.type_of(card) != type:
                continue
            var button := UiTheme.button()
            button.toggle_mode = true
            button.custom_minimum_size = PICK_SIZE
            button.pressed.connect(toggle.bind(card))
            _fill_card(button, card)
            column.add_child(button)
            card_buttons[card] = button
    _refresh_pick()


## Picks `card`, in place of one of the same type, or puts it back.
func toggle(card: Tactics.Card) -> void:
    if card in chosen:
        chosen.erase(card)
    else:
        var others := chosen.filter(func(c: Tactics.Card) -> bool: return Tactics.type_of(c) != Tactics.type_of(card))
        if others.size() < Tactics.MAX_PICKS:
            chosen.assign(others + [card])
    _refresh_pick()


func _refresh_pick() -> void:
    for card: Tactics.Card in card_buttons:
        var button: Button = card_buttons[card]
        var is_chosen := card in chosen
        button.set_pressed_no_signal(is_chosen)
        # A full hand takes only a swap within a type.
        button.disabled = not is_chosen and chosen.size() == Tactics.MAX_PICKS and not chosen.any(
            func(c: Tactics.Card) -> bool: return Tactics.type_of(c) == Tactics.type_of(card))
        button.modulate.a = 0.45 if button.disabled else 1.0
    next_button.disabled = false
    next_button.text = "Play without tactics" if chosen.is_empty() else "Take %d of %d cards" % [chosen.size(), Tactics.MAX_PICKS] \
        if chosen.size() < Tactics.MAX_PICKS else "Take these %d cards" % chosen.size()


# --- Looking at one's cards ---

func _build_hand() -> void:
    var uses := _panel.uses_now(player)
    for card in _tactics.hand(player):
        var column := VBoxContainer.new()
        column.custom_minimum_size.x = CARD_SIZE.x
        column.add_theme_constant_override("separation", 8)
        _cards.add_child(column)
        var face := PanelContainer.new()
        face.custom_minimum_size = CARD_SIZE
        face.add_theme_stylebox_override("panel", UiTheme.style(UiTheme.BUTTON, UiTheme.BUTTON_BORDER))
        _fill_card(face, card, true)
        column.add_child(face)
        for use in uses.filter(func(u: TacticsController.Use) -> bool: return u.card == card):
            var button := UiTheme.button("Play on %s" % TacticText.squad_line(use))
            UiTheme.make_primary(button)
            button.pressed.connect(func() -> void:
                close()
                if _tactics.question:
                    _tactics.answer(use)
                else:
                    _tactics.play(use))
            column.add_child(button)
            use_buttons.append(button)


## The face of `card`: its name, its moment and what it does.
func _fill_card(holder: Control, card: Tactics.Card, with_type := false) -> void:
    var margin := MarginContainer.new()
    margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
    margin.set_anchors_preset(Control.PRESET_FULL_RECT)
    for side in ["left", "right", "top", "bottom"]:
        margin.add_theme_constant_override("margin_" + side, 12)
    holder.add_child(margin)
    var rows := VBoxContainer.new()
    rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
    margin.add_child(rows)
    for line in [[Tactics.TYPE_NAMES[Tactics.type_of(card)], UiTheme.SMALL, UiTheme.BRASS_LIGHT, null],
            [Tactics.name_of(card), UiTheme.HEADING, UiTheme.TEXT, UiTheme.HEADING_FONT],
            [Tactics.when_of(card), 14, UiTheme.DIM_TEXT, null], [Tactics.effect_of(card), UiTheme.BODY, UiTheme.TEXT, null]]:
        if line[0] == Tactics.TYPE_NAMES[Tactics.type_of(card)] and not with_type:
            continue
        var label := UiTheme.label(line[1], line[2], line[3])
        label.text = line[0]
        rows.add_child(label)
