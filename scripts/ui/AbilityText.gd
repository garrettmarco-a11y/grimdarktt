extends RefCounted
class_name AbilityText
## The words the interface uses for abilities (AbilityRules). Pure; it decides
## nothing.

const NAMES := {
    SquadModel.Ability.AURA: "Aura",
    SquadModel.Ability.STRATEGIST: "Strategist",
    SquadModel.Ability.WARD: "Ward",
    SquadModel.Ability.SURGEON: "Surgeon",
    SquadModel.Ability.CATALYST: "Catalyst",
    SquadModel.Ability.REPAIR: "Frame crew",
    SquadModel.Ability.LINK: "Frame link",
}
const SUMMARIES := {
    SquadModel.Ability.AURA: "your other squads within 6 roll a failed charge again",
    SquadModel.Ability.STRATEGIST: "once a round, two of your squads act back to back",
    SquadModel.Ability.WARD: "prevents the first unsaved hit of each phase on a squad within 6",
    SquadModel.Ability.SURGEON: "once a round, a squad within 6 regains 1 lost wound",
    SquadModel.Ability.CATALYST: "once a match, a squad within 6 adapts at once",
    SquadModel.Ability.REPAIR: "instead of shooting, repairs major damage on a Frame within 3 or gives it 1 lost wound back",
    SquadModel.Ability.LINK: "once a round, a Frame within 6 rerolls its hit rolls of 1 until the round ends",
}


## "Surgeon: once a round, ..." for each ability `state` still has.
static func lines(state: SquadState) -> PackedStringArray:
    var found := PackedStringArray()
    for ability: SquadModel.Ability in NAMES:
        if AbilityRules.has(state, ability):
            found.append("%s: %s" % [NAMES[ability], SUMMARIES[ability]])
    if AbilityRules.marks(state):
        found.append("Mark: instead of shooting, marks an enemy squad it sees within 18; attacks on it add 1 to hit this round")
    if state.data.is_lone_hero:
        found.append("Lone hero: can't be shot within 3 of a friendly squad of 3 or more models, unless it is the closest target")
    if state.data.adapts_to_wounds:
        found.append("Adapts when it first loses a wound")
    if state.data.is_fearless:
        found.append("Fearless: takes no morale tests")
    if state.data.charge_bonus > 0:
        found.append("War drum: +%d to charge rolls" % state.data.charge_bonus)
    if state.data.charge_strength > 0:
        found.append("Momentum: +%d Strength in close combat in a round when it charged" % state.data.charge_strength)
    if state.data.ignores_light_cover:
        found.append("Targeting link: its shooting ignores light cover")
    if state.data.objective_count > 1:
        found.append("Holds ground: each model counts as %d for objectives" % state.data.objective_count)
    if state.data.forward_deployment > 0.0:
        found.append("Forward deployment: may deploy up to %d ahead of your zone" % roundi(state.data.forward_deployment))
    if DeploymentRules.arrives_later(state):
        found.append("Ambush: not deployed. Arrives as round %d begins, within %d of any edge, outside the enemy's zone and over %d from every enemy" % [
            state.data.arrival_round, int(DeploymentRules.ARRIVAL_DEPTH), int(DeploymentRules.ARRIVAL_GAP)])
    if state.data.regrows:
        found.append("Regrowth: gets one lost model back as each round begins, unless Broken or inside a transport")
    if state.data.returns_fire:
        found.append("Return fire: when charged, every gun that sees the chargers fires before their roll, at any distance, unless Broken or already in close combat")
    if state.data.never_rides:
        found.append("On foot: never rides in a transport")
    if state.data.adaptation_bonus > 0:
        found.append("Deeper adaptation: its armor save improves by %d more" % state.data.adaptation_bonus)
    return found


## "Chrysalids 1 (4 of 9 wounds)", or the save a squad would have.
static func target_item(use: AbilityController.Use) -> String:
    var target := use.target
    if use.system >= 0:
        return "%s: repair %s" % [target.data.display_name, VehicleSystems.name_of(use.target, use.system).to_lower()]
    if use.ability not in [SquadModel.Ability.CATALYST, SquadModel.Ability.LINK]:
        var left := 0
        for model in target.get_living_models():
            left += model.wounds_remaining
        return "%s (%d of %d wounds)" % [target.data.display_name, left, target.get_model_count() * target.data.profile.wounds]
    return target.data.display_name


## What `use` did.
static func used(use: AbilityController.Use) -> String:
    match use.ability:
        SquadModel.Ability.SURGEON:
            return "%s regain 1 wound" % use.target.data.display_name
        SquadModel.Ability.CATALYST:
            return FactionText.adaptation(use.target)
        SquadModel.Ability.REPAIR:
            return "%s: %s" % [use.target.data.display_name, "1 wound restored" if use.system < 0
                else "%s repaired" % VehicleSystems.name_of(use.target, use.system).to_lower()]
        SquadModel.Ability.LINK:
            return "%s rerolls hit rolls of 1 this round" % use.target.data.display_name
    return "Player %d acts again" % use.squad.get_player()


## "Repair the legs", "Roll its misses again": what the Probe piece can do.
static func piece_item(use: ProbeController.Use) -> String:
    match use.kind:
        ProbeController.Kind.REPAIR:
            return "Repair its %s" % VehicleSystems.name_of(use.squad, use.system).to_lower()
        ProbeController.Kind.HEAL:
            return "Regain 1 wound"
        ProbeController.Kind.REROLL:
            return "Roll its misses again in its next shot"
        ProbeController.Kind.DAMAGE:
            return "%s: minor system damage" % use.target.data.display_name
    return "%s: hits on 1 more in its next shooting" % use.target.data.display_name


## What `use` of the Probe piece did, a line each.
static func piece_used(use: ProbeController.Use) -> PackedStringArray:
    var unit := use.squad.data.display_name
    var lines := PackedStringArray()
    match use.kind:
        ProbeController.Kind.REPAIR:
            lines.append("%s repaired" % VehicleSystems.name_of(use.squad, use.system))
        ProbeController.Kind.HEAL:
            lines.append("1 wound restored")
        ProbeController.Kind.REROLL:
            lines.append("It rolls its misses again in its next shot")
        ProbeController.Kind.DAMAGE:
            lines.append("%s: minor damage to its %s" % [use.target.data.display_name, VehicleSystems.name_of(use.target, use.system).to_lower()])
        ProbeController.Kind.JAM:
            lines.append("%s: hits on 1 more in its next shooting" % use.target.data.display_name)
    if use.roll > 0:
        lines.append("Rolled %d for its price: %s" % [use.roll, "%s can't act in round %d" % [unit, use.squad.idle_round] if use.failed else "nothing happens"])
    return lines


## "Ward of Council of Elders prevents 1 hit".
static func ward(result: CombatResult) -> String:
    return "%s ward off 1 unsaved hit" % result.warded_by.data.display_name


## What kept the target from losing wounds that got past its armor: a Ward, or being hard
## to kill; a line each.
static func prevented(result: CombatResult) -> PackedStringArray:
    var lines := PackedStringArray()
    if result.warded_by:
        lines.append(ward(result))
    if result.wound_ignored:
        lines.append("%s: hard to kill, 1 wound ignored" % result.target_squad.data.display_name)
    return lines


## Why `firing` may not shoot lone hero `target`.
static func shielded(target: SquadState, shield: SquadState) -> String:
    return "%s is shielded by %s: it can't be shot unless it is the closest target" % [target.data.display_name,
        shield.data.display_name if shield else "a nearby squad"]
