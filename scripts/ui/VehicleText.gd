extends RefCounted
class_name VehicleText
## The words the interface uses for vehicles: armor zones, system damage and
## its effects. Pure; it decides nothing.

const ZONE_NAMES := ["front", "rear"]


static func save_name(save: int) -> String:
    return "%d+" % save if DamageRules.can_be_saved(save) else "none"


## "3+ front, 5+ rear": vehicle `state`'s armor saves now.
static func saves(state: SquadState) -> String:
    return "%s front, %s rear" % [save_name(VehicleRules.armor_save(state, VehicleRules.Zone.FRONT)),
        save_name(VehicleRules.armor_save(state, VehicleRules.Zone.REAR))]


## "Rear, save 5+": what an attack on `zone` of `target` meets before AP and cover.
static func zone_label(target: SquadState, zone: VehicleRules.Zone) -> String:
    return "%s, save %s" % [ZONE_NAMES[zone].capitalize(), save_name(VehicleRules.armor_save(target, zone))]


## "2 at its front (save 3+), 1 at its rear (save 5+)" for `zones` (zone -> how
## many models would strike it).
static func zones_struck(target: SquadState, zones: Dictionary) -> String:
    var parts := PackedStringArray()
    for zone in VehicleRules.Zone.values():
        if zones.has(zone):
            parts.append("%d at its %s (save %s)" % [zones[zone], ZONE_NAMES[zone],
                save_name(VehicleRules.armor_save(target, zone))])
    return ", ".join(parts)


## What `severity` damage does to `system`.
static func effect(system: VehicleSystems.System, severity: VehicleSystems.Severity) -> String:
    var catastrophic := severity == VehicleSystems.Severity.CATASTROPHIC
    match system:
        VehicleSystems.System.LEGS:
            return "cannot move" if catastrophic else "half movement"
        VehicleSystems.System.WEAPONS:
            return "a weapon is destroyed" if catastrophic else "hits on 1 higher"
    return "saves 2 worse" if catastrophic else "saves 1 worse"


## "legs are" or "drive is", as in "its legs are beyond repair".
static func drive_is(state: SquadState) -> String:
    var drive := state.data.vehicle.drive_name.to_lower()
    return "%s %s" % [drive, "are" if drive.ends_with("s") else "is"]


## "walked", or "drove" for one without legs.
static func moved(state: SquadState) -> String:
    return "walked" if state.data.vehicle.drive_name == "Legs" else "drove"


## One line per damaged system of vehicle `state`: "Legs: major (half
## movement)"; destroyed weapons are named. "Systems: all working" if none.
static func systems(state: SquadState) -> String:
    var lines := PackedStringArray()
    for system in VehicleSystems.System.values():
        var severity := state.systems.severity_of(system)
        if severity == VehicleSystems.Severity.NONE:
            continue
        var what := effect(system, severity)
        if system == VehicleSystems.System.WEAPONS and severity == VehicleSystems.Severity.CATASTROPHIC:
            var names := PackedStringArray()
            for model in state.get_models():
                for weapon in model.destroyed_weapons:
                    names.append(weapon.weapon_name)
            what = "%s destroyed" % ", ".join(names)
            var model := state.get_leader()
            if model and model.is_using_fallback_melee():
                what += "; %s in close combat" % model.get_melee_weapon().weapon_name
        lines.append("%s: %s (%s)" % [VehicleSystems.name_of(state, system), VehicleSystems.SEVERITY_NAMES[severity], what])
    return "\n".join(lines) if not lines.is_empty() else "Systems: all working"


static func _severity_dice(roll: SystemDamageRules.Roll) -> String:
    if roll.weak_spot > 0:
        return "%d+%d=%d (Weak Spot +%d)" % [roll.severity_die, roll.bonus, roll.total(), roll.weak_spot]
    return "%d+%d=%d" % [roll.severity_die, roll.bonus, roll.total()] if roll.bonus > 0 else str(roll.severity_die)


## The roll and its result: "System damage: 4+1=5, major. Die 2: legs, half
## movement until repaired".
static func system_damage(roll: SystemDamageRules.Roll) -> String:
    var what := effect(roll.system, roll.severity)
    if roll.destroyed_weapon:
        what = "%s destroyed" % roll.destroyed_weapon.weapon_name
        if roll.weapon_die > 0:
            what += " (die %d)" % roll.weapon_die
    elif roll.system == VehicleSystems.System.WEAPONS and roll.severity == VehicleSystems.Severity.CATASTROPHIC:
        return "System damage: %s, catastrophic. Die %d: weapons, none left to destroy" % [_severity_dice(roll),
            roll.system_die]
    var lasts: String = {VehicleSystems.Severity.MINOR: " to the end of next round",
        VehicleSystems.Severity.MAJOR: " until repaired"}.get(roll.severity, " for good")
    return "System damage: %s, %s. Die %d: %s, %s%s" % [_severity_dice(roll), VehicleSystems.SEVERITY_NAMES[roll.severity],
        roll.system_die, (roll.system_name if roll.system_name else VehicleSystems.SYSTEM_NAMES[roll.system]).to_lower(), what, lasts]


## The roll and what the blast did, one line each: "Destroyed: 4+2=6,
## catastrophic: it explodes", then a line per squad it reached (see blast).
static func destruction_lines(roll: ExplosionRules.Destruction) -> PackedStringArray:
    var line := "Destroyed: %s" % _destruction_dice(roll)
    if roll.is_catastrophic():
        line += ", catastrophic: it explodes"
    else:
        line += ". Die %d: %s" % [roll.explosion_die, "it explodes" if roll.exploded else "no explosion"]
    var lines := PackedStringArray([line])
    if roll.vehicle and roll.vehicle.is_last_commander():
        lines.append(FactionText.commander_lost(roll.vehicle))
    if roll.passengers:
        lines.append(passengers_lost(roll))
    if roll.exploded:
        lines.append_array(blast(roll))
    return lines


## "Line Squad inside (10): 1 3 4 6 2 5 1 1 2 3, 3 lost; 7 get out, no shooting or
## charging this round".
static func passengers_lost(roll: ExplosionRules.Destruction) -> String:
    var losses := roll.passengers
    var line := "%s inside (%d): " % [losses.squad.data.display_name, losses.models]
    if roll.is_catastrophic():
        return line + "all lost"
    line += "%s, %d lost" % [" ".join(losses.rolls.map(func(die: int) -> String: return str(die))), losses.lost]
    if losses.without_room > 0:
        line += ", %d more for lack of room" % losses.without_room
    var left := losses.models - losses.removed()
    return line + ("; %d get%s out, no shooting or charging this round" % [left, "s" if left == 1 else ""] if left > 0 else "")


## Why a squad may not get into a transport, or out of it.
static func transport_refusal(squad: SquadState, result: TransportRules.Result) -> String:
    var squad_name := squad.data.display_name if squad else "A squad"
    match result:
        TransportRules.Result.OCCUPIED:
            return "Another squad is inside"
        TransportRules.Result.TOO_BIG:
            return "%s is too big for it" % squad_name
        TransportRules.Result.TOO_FAR:
            return "Every model of %s must be within %d of it" % [squad_name, int(TransportRules.REACH)]
        TransportRules.Result.BROKEN:
            return "%s is Broken: it cannot get in" % squad_name
        TransportRules.Result.TRANSPORT_ENGAGED:
            return "Nobody can get in while an enemy touches it"
        TransportRules.Result.SAME_ROUND:
            return "%s got out this round: it cannot get in again" % squad_name
        TransportRules.Result.NEVER_RIDES:
            return "%s never rides in a transport" % squad_name
        TransportRules.Result.NO_ROOM:
            return "There is no room for all of %s to get out" % squad_name
    return "%s cannot do that now" % squad_name


## One line per squad the blast reached: "Blast on Player 1's Line Squad: 3
## hit, 1 saved, 2 removed"; a vehicle's system damage or destruction follows
## its line. "Blast: nothing within 3.0" if it reached nobody.
static func blast(roll: ExplosionRules.Destruction) -> PackedStringArray:
    var lines := PackedStringArray()
    if roll.hits.is_empty():
        lines.append("Blast: nothing within %.1f" % roll.radius)
    for hit in roll.hits:
        var line := "Blast on Player %d's %s: %d hit, %d saved" % [hit.squad.get_player(), hit.squad.data.display_name,
            hit.models_hit, hit.saves]
        if hit.squad.is_vehicle():
            line += ", %d wound%s lost" % [hit.wounds_lost, "" if hit.wounds_lost == 1 else "s"] if hit.wounds_lost > 0 else ""
        elif hit.removed > 0 or hit.warded:
            line += ", %d removed%s" % [hit.removed, ", 1 warded off" if hit.warded else ""]
        if hit.ignored:
            line += ", 1 wound ignored (Hard to kill)"
        if hit.destroyed:
            line += ", destroyed"
        lines.append(line)
        if hit.adapted:
            lines.append(FactionText.adaptation(hit.squad))
        if hit.system_damage:
            lines.append(system_damage(hit.system_damage))
        if hit.destruction:
            lines.append_array(destruction_lines(hit.destruction))
    return lines


static func _destruction_dice(roll: ExplosionRules.Destruction) -> String:
    return "%d+%d=%d" % [roll.severity_die, roll.bonus, roll.total()] if roll.bonus > 0 \
        else str(roll.severity_die)
