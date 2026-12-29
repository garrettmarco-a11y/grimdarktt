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
    return "%s: %s%s" % [rules.rule_name, rules.summary, " (active)" if active else ""]


## "Pressure-Born adapt: armor save now 5+", for a squad that just has.
static func adaptation(state: SquadState) -> String:
    return "%s adapt: armor save now %d+" % [state.data.display_name, TerrainRules.majority_armor_save(state)]
