extends RefCounted
class_name SeatSettings
## The choices made before a match: the match size, who plays each seat and with
## which army, and how fast the computer gives its orders. Without an army a
## player has a fixed force: the scenario's own (the Standard force, with an
## armored walker if asked) or a faction's. Only tests and the playtest bot use
## those; the scenario-selection screen offers armies. One object
## is handed from the scenario-selection screen to the match and on to every
## rematch, so the choices last until they are changed.

signal speed_changed

enum Seat { PERSON, OBJECTIVE, AGGRESSIVE }
## The fixed force a player without an army deploys: the scenario's own, or a
## faction's.
enum Force { STANDARD, TRIBES, ALCHEMISTS, HTO, TRUE_SONS }
enum Speed { SLOW, NORMAL, FAST }

## Shown on the scenario-selection screen, by Seat.
const SEAT_NAMES := ["Person", "Computer (Objective)", "Computer (Aggressive)"]
## Each faction's force, by Force.
const FORCE_DATA := {
    Force.TRIBES: preload("res://data/forces/tribes_of_the_last_earth.tres"),
    Force.ALCHEMISTS: preload("res://data/forces/venusian_alchemists.tres"),
    Force.HTO: preload("res://data/forces/hto_remnant.tres"),
    Force.TRUE_SONS: preload("res://data/forces/true_sons_of_aries.tres"),
}
const SPEED_NAMES := ["Slow", "Normal", "Fast"]
## Seconds the computer waits between orders, by Speed.
const SPEED_DELAYS := [2.0, 1.0, 0.25]

var speed := Speed.NORMAL:
    set(value):
        speed = value
        speed_changed.emit()

## Each player with the Standard force also deploys an armored walker.
var armored_walkers := false

## The most points either army may cost.
var match_size: int = ArmyRules.SIZES.Standard

var _armies := {TurnManager.PLAYER_ONE: null, TurnManager.PLAYER_TWO: null}
## Whether the scenario-selection screen picks the player's army at random while
## the computer has the seat. False once a person has chosen it.
var _random_armies := {TurnManager.PLAYER_ONE: true, TurnManager.PLAYER_TWO: true}
var _seats := {TurnManager.PLAYER_ONE: Seat.PERSON, TurnManager.PLAYER_TWO: Seat.PERSON}
var _forces := {TurnManager.PLAYER_ONE: Force.STANDARD, TurnManager.PLAYER_TWO: Force.STANDARD}


func set_seat(player: int, seat: Seat) -> void:
    _seats[player] = seat


func get_seat(player: int) -> Seat:
    return _seats.get(player, Seat.PERSON)


## The army `player` fields; null for the fixed force set_force chose.
func set_army(player: int, army: ArmyData) -> void:
    _armies[player] = army


func get_army(player: int) -> ArmyData:
    return _armies.get(player)


func set_random_army(player: int, on: bool) -> void:
    _random_armies[player] = on


## True if `player` is the computer and gets an army picked at random.
func has_random_army(player: int) -> bool:
    return is_computer(player) and _random_armies[player]


func set_force(player: int, force: Force) -> void:
    _forces[player] = force


func get_force(player: int) -> Force:
    return _forces.get(player, Force.STANDARD)


## The faction force `player` deploys, or null for the scenario's own.
func get_force_data(player: int) -> ForceData:
    return FORCE_DATA.get(get_force(player))


## "Standard", or the faction's name.
static func force_name(force: Force) -> String:
    return FORCE_DATA[force].force_name if FORCE_DATA.has(force) else "Standard"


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
