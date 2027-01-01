extends RefCounted
class_name VehicleSystems
## The system damage one vehicle is carrying (runtime only; see
## SystemDamageRules). Each system has one condition: the longest-lasting
## result it has taken, never a sum. Owned by the vehicle's SquadState.

enum System { LEGS, WEAPONS, PLATING }
enum Severity { NONE, MINOR, MAJOR, CATASTROPHIC }

## Minor damage lasts for the rest of its round and all of the next.
const MINOR_ROUNDS := 2

const SYSTEM_NAMES := ["Legs", "Weapons", "Plating"]
const SEVERITY_NAMES := ["none", "minor", "major", "catastrophic"]

var _severity := {System.LEGS: Severity.NONE, System.WEAPONS: Severity.NONE, System.PLATING: Severity.NONE}
## Alter Surge: minor and major damage takes nothing from the vehicle this round.
var is_surging := false
## System -> rounds its minor damage still lasts, this one included.
var _minor_rounds := {}


## "Legs", or what this type moves on (VehicleProfile.drive_name).
static func name_of(vehicle: SquadState, system: System) -> String:
    return vehicle.data.vehicle.drive_name if system == System.LEGS else SYSTEM_NAMES[system]


func severity_of(system: System) -> Severity:
    return _severity[system]


func is_damaged(system: System) -> bool:
    return _severity[system] != Severity.NONE


## The damage to `system` that counts now: none that a surge ignores.
func felt_severity(system: System) -> Severity:
    return Severity.NONE if is_surging and _severity[system] != Severity.CATASTROPHIC else _severity[system]


## Applies a result to `system`. A result that lasts no longer than the present
## one changes nothing, except that a new minor result starts its time afresh.
func damage(system: System, severity: Severity) -> void:
    if severity < _severity[system]:
        return
    _severity[system] = severity
    if severity == Severity.MINOR:
        _minor_rounds[system] = MINOR_ROUNDS
    else:
        _minor_rounds.erase(system)


## The systems with major damage, which the crew can repair.
func repairable() -> Array[System]:
    var systems: Array[System] = []
    for system in _severity:
        if _severity[system] == Severity.MAJOR:
            systems.append(system)
    return systems


## Repairs major damage to `system`. Returns false if it has none.
func repair(system: System) -> bool:
    if _severity[system] != Severity.MAJOR:
        return false
    _severity[system] = Severity.NONE
    return true


## A new round begins: minor damage that has lasted its time ends.
func start_round() -> void:
    is_surging = false
    for system in _minor_rounds.keys():
        _minor_rounds[system] -= 1
        if _minor_rounds[system] <= 0:
            _minor_rounds.erase(system)
            _severity[system] = Severity.NONE
