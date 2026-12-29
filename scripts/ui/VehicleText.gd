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
        lines.append("%s: %s (%s)" % [VehicleSystems.SYSTEM_NAMES[system], VehicleSystems.SEVERITY_NAMES[severity], what])
    return "\n".join(lines) if not lines.is_empty() else "Systems: all working"


## "System damage 4+1=5: legs, major": the roll in short, for the dice sidebar.
static func system_roll(roll: SystemDamageRules.Roll) -> String:
    return "System damage %s: %s, %s" % [_severity_dice(roll), VehicleSystems.SYSTEM_NAMES[roll.system].to_lower(),
        VehicleSystems.SEVERITY_NAMES[roll.severity]]


static func _severity_dice(roll: SystemDamageRules.Roll) -> String:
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
        roll.system_die, VehicleSystems.SYSTEM_NAMES[roll.system].to_lower(), what, lasts]


## "Destroyed 4+2=6: explodes" or "Destroyed 3, die 2: no explosion": the
## roll in short, for the dice sidebar.
static func destruction_roll(roll: ExplosionRules.Destruction) -> String:
    var text := "Destroyed %s" % _destruction_dice(roll)
    if roll.explosion_die > 0:
        text += ", die %d" % roll.explosion_die
    return text + (": explodes" if roll.exploded else ": no explosion")


## The roll and what the blast did, one line each: "Destroyed: 4+2=6,
## catastrophic: it explodes", then a line per squad it reached (see blast).
static func destruction_lines(roll: ExplosionRules.Destruction) -> PackedStringArray:
    var line := "Destroyed: %s" % _destruction_dice(roll)
    if roll.is_catastrophic():
        line += ", catastrophic: it explodes"
    else:
        line += ". Die %d: %s" % [roll.explosion_die, "it explodes" if roll.exploded else "no explosion"]
    var lines := PackedStringArray([line])
    if roll.vehicle and roll.vehicle.is_commander():
        lines.append(FactionText.commander_lost(roll.vehicle))
    if roll.exploded:
        lines.append_array(blast(roll))
    return lines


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
        elif hit.removed > 0:
            line += ", %d removed" % hit.removed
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
