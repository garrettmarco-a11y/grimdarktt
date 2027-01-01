extends RefCounted
class_name SeatSettings
## The choices made before a match: the match size, who plays each seat and with
## which army, and how fast the computer gives its orders. Without an army a
## player has a fixed force: the scenario's own (the Standard force) or a
## faction's. The scenario-selection screen offers armies and, to try vehicles
## out, the test army: the Standard force with the vehicles chosen for it. The
## other fixed forces are for tests and the playtest bot. One object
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
## The vehicles a test army may add, one of each. The speeder is one of
## SPEEDERS, by its gun.
enum TestVehicle { TRANSPORT, TANK, SPEEDER, WALKER }
const TEST_VEHICLE_NAMES := ["Transport", "Tank", "Speeder", "Armored walker"]
const TRANSPORT := preload("res://data/forces/transport.tres")
const TANK := preload("res://data/forces/tank.tres")
const ARMORED_WALKER := preload("res://data/forces/armored_walker.tres")
const SPEEDERS := [preload("res://data/forces/speeder_hunter.tres"), preload("res://data/forces/speeder_harasser.tres")]
const SPEEDER_GUN_NAMES := ["Lance (hunts vehicles)", "Twin repeater (harasses infantry)"]
const SPEED_NAMES := ["Slow", "Normal", "Fast"]
## Seconds the computer waits between orders, by Speed.
const SPEED_DELAYS := [2.0, 1.0, 0.25]

var speed := Speed.NORMAL:
    set(value):
        speed = value
        speed_changed.emit()

## Each player with the Standard force also deploys an armored walker.
var armored_walkers := false

## Both players pick and play tactics cards (Tactics). The scenario-selection screen
## turns it on to begin with; without that screen a match has none.
var tactics := false

## The most points either army may cost.
var match_size: int = ArmyRules.SIZES.Standard

var _armies := {TurnManager.PLAYER_ONE: null, TurnManager.PLAYER_TWO: null}
## Whether the scenario-selection screen picks the player's army at random while
## the computer has the seat. False once a person has chosen it.
var _random_armies := {TurnManager.PLAYER_ONE: true, TurnManager.PLAYER_TWO: true}
## A campaign's force for each seat: {"faction": ForceData, "entries": Array[ForceEntry]}.
var _companies := {}
var _seats := {TurnManager.PLAYER_ONE: Seat.PERSON, TurnManager.PLAYER_TWO: Seat.PERSON}
var _test_armies := {TurnManager.PLAYER_ONE: false, TurnManager.PLAYER_TWO: false}
var _test_vehicles := {TurnManager.PLAYER_ONE: {}, TurnManager.PLAYER_TWO: {}}
var _speeder_guns := {TurnManager.PLAYER_ONE: 0, TurnManager.PLAYER_TWO: 0}
var _forces := {TurnManager.PLAYER_ONE: Force.STANDARD, TurnManager.PLAYER_TWO: Force.STANDARD}


func set_seat(player: int, seat: Seat) -> void:
    _seats[player] = seat


func get_seat(player: int) -> Seat:
    return _seats.get(player, Seat.PERSON)


## The army `player` fields; null for the fixed force set_force chose.
func set_army(player: int, army: ArmyData) -> void:
    _armies[player] = army
    if army:
        _test_armies[player] = false


func get_army(player: int) -> ArmyData:
    return _armies.get(player)


## Has `player` field exactly `entries`, of `faction`, whatever army or force is
## chosen: a campaign's squads, which no army rule covers.
func set_company(player: int, faction: ForceData, entries: Array[ForceEntry]) -> void:
    _companies[player] = {"faction": faction, "entries": entries}


func has_company(player: int) -> bool:
    return _companies.has(player)


func company_entries(player: int) -> Array[ForceEntry]:
    return _companies[player].entries


## Has `player` field the test army, in place of any other, or no longer.
func set_test_army(player: int, on: bool) -> void:
    _test_armies[player] = on
    if on:
        _armies[player] = null
        _forces[player] = Force.STANDARD


func has_test_army(player: int) -> bool:
    return _test_armies[player]


## The choice of vehicles is kept while the player has another army.
func set_test_vehicle(player: int, vehicle: TestVehicle, on: bool) -> void:
    _test_vehicles[player][vehicle] = on


func has_test_vehicle(player: int, vehicle: TestVehicle) -> bool:
    return _test_vehicles[player].get(vehicle, false)


## `gun` is an index in SPEEDERS.
func set_speeder_gun(player: int, gun: int) -> void:
    _speeder_guns[player] = gun


func get_speeder_gun(player: int) -> int:
    return _speeder_guns[player]


## The vehicles `player`'s test army adds; none without a test army.
func test_vehicles(player: int) -> Array[SquadData]:
    var vehicles: Array[SquadData] = []
    if has_test_army(player):
        for vehicle in TestVehicle.values():
            if has_test_vehicle(player, vehicle):
                vehicles.append({TestVehicle.TRANSPORT: TRANSPORT, TestVehicle.TANK: TANK,
                    TestVehicle.SPEEDER: SPEEDERS[_speeder_guns[player]], TestVehicle.WALKER: ARMORED_WALKER}[vehicle])
    return vehicles


func set_random_army(player: int, on: bool) -> void:
    _random_armies[player] = on


## True if `player` is the computer and gets an army picked at random.
func has_random_army(player: int) -> bool:
    return is_computer(player) and _random_armies[player] and not has_test_army(player)


func set_force(player: int, force: Force) -> void:
    _forces[player] = force


func get_force(player: int) -> Force:
    return _forces.get(player, Force.STANDARD)


## The faction force `player` deploys, or null for the scenario's own.
func get_force_data(player: int) -> ForceData:
    return FORCE_DATA.get(get_force(player))


## The faction `player` fields, by the army or the force chosen; null for neither.
func get_faction(player: int) -> ForceData:
    if has_company(player):
        return _companies[player].faction
    var army := get_army(player)
    return ArmyRules.faction_of(army.faction) if army else get_force_data(player)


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
