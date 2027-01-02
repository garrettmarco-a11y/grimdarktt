extends RefCounted
class_name FactionText
## The words the interface uses for faction rules (FactionRules). Pure; it
## decides nothing.


## "Bioadaptation: +1 armor save after its first loss", with " (active)" while
## the rule is changing the squad's numbers; "" for a squad without one.
static func rule_line(state: SquadState) -> String:
    var rules := state.data.rules if state.data else null
    if rules == null:
        return ""
    var active := state.adapted or (state.is_below_half_strength() and rules.below_half_leadership != -1)
    if state.is_commander():
        return "%s: %s" % [rules.rule_name, rules.commander_summary]
    active = active or MoraleRules.command_modifier(state) != 0
    return "%s: %s%s" % [rules.rule_name, rules.summary, " (active)" if active else ""]


## "Agile (free turns), Speed Burst (charge reroll)": the traits of
## `state`'s own unit, then its abilities, a line each; "" for most.
static func traits_line(state: SquadState) -> String:
    var traits := PackedStringArray()
    if VehicleRules.is_agile(state):
        traits.append("Agile (free turns)")
    if state.data and state.data.has_speed_burst:
        traits.append("Speed Burst (charge reroll)")
    if state.is_vehicle() and state.data.vehicle.has_breakaway:
        traits.append("Breakaway (leaves combat, still shoots and charges)")
    if state.is_vehicle() and state.data.vehicle.is_ruin_walker:
        traits.append("Ruin Walker (enters ruins)")
    if state.is_vehicle() and state.data.vehicle.hovers:
        traits.append("Hover (passes over models, vehicles and low terrain)")
    if TransportRules.is_transport(state):
        traits.append("Carries a squad (%d places)" % state.data.vehicle.capacity)
        if state.data.vehicle.is_open_top:
            traits.append("Open Top (the squad inside may shoot)")
    if VehicleRules.can_reverse(state):
        traits.append("Reverses (double cost)")
    if state.is_vehicle() and state.data.vehicle.fires_every_gun:
        traits.append("Fires all its guns")
    if state.is_vehicle() and state.data.vehicle.ram_weapon:
        traits.append("Rams when it charges")
    return "\n".join(PackedStringArray([", ".join(traits)] if not traits.is_empty() else []) + AbilityText.lines(state) \
        + PackedStringArray([CampaignTraits.marks_line(state)] if state.data and not state.data.campaign_marks.is_empty() else []) \
        + PackedStringArray([state.data.probe_note] if state.data and state.data.probe_note else []))


## "Ld 8 (6, +1 below half, +1 Command Net)" for a morale test.
static func leadership(result: MoraleResult) -> String:
    var changes := PackedStringArray()
    if result.below_half:
        changes.append("%+d below half" % result.below_half_modifier)
    if result.command_modifier != 0:
        changes.append("%+d %s" % [result.command_modifier, result.squad.data.rules.rule_name])
    if changes.is_empty():
        return "Ld %d" % result.leadership
    return "Ld %d (%d, %s)" % [result.leadership, result.base_leadership, ", ".join(changes)]


## True if `squad` was the last commander, on foot, and has been destroyed. (The
## report of a vehicle's destruction speaks for itself.)
static func lost_on_foot(squad: SquadState) -> bool:
    return squad.is_destroyed() and not squad.is_vehicle() and squad.is_last_commander()


## "ISO Frame lost: its squads test in the next Morale phase".
static func commander_lost(commander: SquadState) -> String:
    return "%s lost: its squads test in the next Morale phase" % commander.data.display_name


## "Pressure-Born adapt: armor save now 5+", for a squad that just has.
static func adaptation(state: SquadState) -> String:
    if state.is_vehicle():
        return "%s adapts: armor save now %s front, %s rear" % [state.data.display_name,
            VehicleText.save_name(VehicleRules.armor_save(state, VehicleRules.Zone.FRONT)),
            VehicleText.save_name(VehicleRules.armor_save(state, VehicleRules.Zone.REAR))]
    return "%s adapt: armor save now %d+" % [state.data.display_name, TerrainRules.majority_armor_save(state)]
