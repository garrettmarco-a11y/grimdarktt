extends Node
class_name ComputerController
## Plays the seats that SeatSettings gives to the computer. Whenever the match
## waits for a choice by such a seat, it finds the legal options
## (MatchDecisions), judges them in the seat's style (BotPlayer) and gives the
## best as an order through the game's controllers, as a person's would be. It
## has no other access to the game: no bonuses, and no sight of future dice.
##
##   - Thinking is spread over frames, at most THINKING_BUDGET_MSEC in each
##     (one step of the work can overrun it). Checking a move option in full,
##     which may mean planning it (MatchDecisions.confirm), is such a step: an
##     option that fails is dropped before it is judged.
##   - An order is given once the current speed's delay has passed since the
##     last one, models have finished gliding and dice have finished rolling.
##   - While a person must choose (their turn, or their squad's casualties in
##     the computer's turn) it waits.
##   - Everything runs in _process, so nothing outlives a match that is left.

## Whose choice the match waits for changed, or whether that is the computer's.
signal choosing_changed
signal order_given(decision: BotDecision, option: Dictionary)

const BotDecision := preload("BotDecision.gd")
const BotPlayer := preload("BotPlayer.gd")
const MatchDecisions := preload("MatchDecisions.gd")
const STYLES := {
    SeatSettings.Seat.OBJECTIVE: preload("ObjectiveBot.gd"),
    SeatSettings.Seat.AGGRESSIVE: preload("AggressiveBot.gd"),
}
const THINKING_BUDGET_MSEC := 6.0

var seats: SeatSettings
var decisions: MatchDecisions
## For tests: give orders without waiting for the delay or for animations.
var instant := false

var _game: Main
var _players := {}
## The last player the match waited for (see choosing_changed).
var _choosing := TurnManager.NO_PLAYER
## Seconds since the last order, or since the choice became the computer's.
var _waited := 0.0
## The delay in force: a new speed applies from the next order.
var _delay := 0.0
## The choice being thought about, the next option to judge, and the best yet.
var _decision: BotDecision
var _next_option := 0
var _best := 0
var _best_score := -INF


func bind(game: Main, seat_settings: SeatSettings) -> void:
    _game = game
    seats = seat_settings
    decisions = MatchDecisions.new(game)
    decisions.sampler.randomize()
    for player in [TurnManager.PLAYER_ONE, TurnManager.PLAYER_TWO]:
        if seats.is_computer(player):
            _players[player] = STYLES[seats.get_seat(player)].new()
    set_process(not _players.is_empty())


## True while the match waits for a choice that is the computer's to make. A
## person may then give no orders.
func is_choosing() -> bool:
    return seats != null and seats.is_computer(decisions.choosing_player())


func _process(delta: float) -> void:
    if _game.turn_manager.is_game_over():
        _drop_decision()
        set_process(false)
        return
    _follow_choosing()
    if not is_choosing():
        return
    _waited += delta
    var started := Time.get_ticks_usec()
    while not _is_decided():
        if not _think():
            return  # nothing to choose from now; look again next frame
        if not instant and Time.get_ticks_usec() - started >= THINKING_BUDGET_MSEC * 1000.0:
            return
    if instant or _waited >= _delay and not _is_animating():
        _give_order()


func _follow_choosing() -> void:
    var player := decisions.choosing_player()
    if player == _choosing:
        return
    _choosing = player
    _drop_decision()
    _restart_wait()
    choosing_changed.emit()


func _restart_wait() -> void:
    _waited = 0.0
    _delay = seats.delay()


func _drop_decision() -> void:
    _decision = null


func _is_decided() -> bool:
    return _decision != null and (_decision.options.size() == 1 or _next_option == _decision.options.size())


## One small step of thinking. Returns false if there is nothing to choose.
func _think() -> bool:
    if _decision == null:
        var found := decisions.next_decision(false)
        if found == null or found.options.is_empty():
            return false
        _decision = found
        _start_judging()
        return true
    var player: BotPlayer = _players[_decision.player]
    var option := _decision.options[_next_option]
    if not decisions.confirm(_decision, option):
        # Not a legal order after all (a move would end near an enemy). The
        # options judged so far, and the best of them, keep their places.
        _decision.options.remove_at(_next_option)
        if _decision.options.is_empty():
            _drop_decision()
            return false
        return true
    if not player.prepare(_decision, option):
        return true
    var score := player.score_option(_decision, option)
    if score > _best_score:
        _best = _next_option
        _best_score = score
    _next_option += 1
    return true


func _start_judging() -> void:
    _next_option = 0
    _best = 0
    _best_score = -INF


func _give_order() -> void:
    var decision := _decision
    var option := decision.options[_best]
    var refusal := decisions.apply(decision, option)
    if refusal:
        # Only legal orders are offered, so this is a fault; try the others
        # rather than leave the match waiting for ever.
        push_error("ComputerController: the game refused an order (%s): %s" % [refusal, BotDecision.describe(option)])
        decision.options.remove_at(_best)
        if decision.options.is_empty():
            _drop_decision()
        else:
            _start_judging()
        return
    _drop_decision()
    _restart_wait()
    order_given.emit(decision, option)


func _is_animating() -> bool:
    var dice := _game.hud.dice_sidebar
    if dice.result != null and not dice.is_settled():
        return true
    return _game.squad_layer.get_tokens().any(func(token: SquadToken) -> bool: return token.is_moving())
