extends RefCounted
class_name SeatSettings
## The choices made before a match: who plays each seat, how fast the computer
## gives its orders, and whether both sides bring an armored walker. One object
## is handed from the scenario-selection screen to the match and on to every
## rematch, so the choices last until they are changed.

signal speed_changed

enum Seat { PERSON, OBJECTIVE, AGGRESSIVE }
enum Speed { SLOW, NORMAL, FAST }

## Shown on the scenario-selection screen, by Seat.
const SEAT_NAMES := ["Person", "Computer (Objective)", "Computer (Aggressive)"]
const SPEED_NAMES := ["Slow", "Normal", "Fast"]
## Seconds the computer waits between orders, by Speed.
const SPEED_DELAYS := [2.0, 1.0, 0.25]

var speed := Speed.NORMAL:
    set(value):
        speed = value
        speed_changed.emit()

## Each player deploys an armored walker besides the scenario's force.
var armored_walkers := false

var _seats := {TurnManager.PLAYER_ONE: Seat.PERSON, TurnManager.PLAYER_TWO: Seat.PERSON}


func set_seat(player: int, seat: Seat) -> void:
    _seats[player] = seat


func get_seat(player: int) -> Seat:
    return _seats.get(player, Seat.PERSON)


func is_computer(player: int) -> bool:
    return get_seat(player) != Seat.PERSON


func has_computer() -> bool:
    return is_computer(TurnManager.PLAYER_ONE) or is_computer(TurnManager.PLAYER_TWO)


## Seconds between the computer's orders at the current speed.
func delay() -> float:
    return SPEED_DELAYS[speed]


## Slow, Normal, Fast, then Slow again.
func next_speed() -> void:
    speed = ((speed + 1) % SPEED_NAMES.size()) as Speed


## "Player 2", or "Player 2 (computer)" and "Player 1 (person)" in a match with
## a computer in it.
func label(player: int) -> String:
    if not has_computer():
        return "Player %d" % player
    return "Player %d (%s)" % [player, "computer" if is_computer(player) else "person"]
