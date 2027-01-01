extends Node
class_name ComputerController
## Plays the seats that SeatSettings gives to the computer. Whenever the match
## waits for a choice by such a seat, it finds the legal options
## (MatchDecisions), judges them in the seat's style (BotPlayer) and gives the
## best as an order through the game's controllers, as a person's would be. It
## has no other access to the game: no bonuses, and no sight of future dice.
##
##   - Thinking is spread over frames, at most THINKING_BUDGET_MSEC in each
##     (one step of the work can overrun it), or LONG_THINKING_BUDGET_MSEC once
##     a choice has taken LONG_THINKING_MSEC: a hard one is then made several
##     times sooner, at a lower but steady frame rate. A move is judged by where it
##     would take the squad's leader, and only the best is checked in full,
##     which may mean planning every model's way (MatchDecisions.advance_confirm):
##     if it fails, it is dropped and the next best is checked.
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
const LONG_THINKING_MSEC := 400.0
const LONG_THINKING_BUDGET_MSEC := 25.0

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
## The choice being thought about, the scores of the options judged so far, and
## the best of them.
var _decision: BotDecision
var _scores := PackedFloat64Array()
var _best := 0
## When thinking about the choice began, in ticks (msec).
var _thinking_since := 0


func bind(game: Main, seat_settings: SeatSettings) -> void:
    _game = game
    seats = seat_settings
    decisions = MatchDecisions.new(game)
    decisions.sampler.randomize()
    for player in [TurnManager.PLAYER_ONE, TurnManager.PLAYER_TWO]:
        if seats.is_computer(player):
            _players[player] = STYLES[seats.get_seat(player)].new()
            _players[player].rng.randomize()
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
    if _decision == null:
        _thinking_since = Time.get_ticks_msec()
    var budget := THINKING_BUDGET_MSEC if Time.get_ticks_msec() - _thinking_since < LONG_THINKING_MSEC \
        else LONG_THINKING_BUDGET_MSEC
    while not _is_decided():
        if not _think():
            return  # nothing to choose from now; look again next frame
        if not instant and Time.get_ticks_usec() - started >= budget * 1000.0:
            return
    # Nobody is to notice that it could have played a card and kept it.
    if instant or _decision.options[_best].type == "keep" or _waited >= _delay and not _is_animating():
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
    return _decision != null and (_decision.options.size() == 1 or _is_judged()) \
        and not _decision.options[_best].get("unconfirmed", false)


func _is_judged() -> bool:
    return _scores.size() == _decision.options.size()


## One small step of thinking. Returns false if there is nothing to choose.
func _think() -> bool:
    if _decision == null:
        var found := decisions.next_decision(false)
        if found == null or found.options.is_empty():
            return false
        _decision = found
        _start_judging()
        return true
    if _is_judged() or _decision.options.size() == 1:
        return _confirm_best()
    var player: BotPlayer = _players[_decision.player]
    var option := _decision.options[_scores.size()]
    if not player.prepare(_decision, option):
        return true
    _scores.append(player.score_option(_decision, option))
    if _is_judged():
        _find_best()
    return true


## A step of checking the best option in full. Not a legal order after all (a
## move would end near an enemy): the next best takes its place. Returns false
## if none is left.
func _confirm_best() -> bool:
    if not decisions.advance_confirm(_decision, _decision.options[_best]) or not decisions.confirm_failed():
        return true
    _decision.options.remove_at(_best)
    if _best < _scores.size():
        _scores.remove_at(_best)
    if _decision.options.is_empty():
        _drop_decision()
        return false
    _find_best()
    return true


## The first of the highest scores.
func _find_best() -> void:
    _best = 0
    for i in _scores.size():
        if _scores[i] > _scores[_best]:
            _best = i


func _start_judging() -> void:
    _scores.clear()
    _best = 0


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
    if not _game.hud.results.is_settled():
        return true
    return _game.squad_layer.get_tokens().any(func(token: SquadToken) -> bool: return token.is_moving())
