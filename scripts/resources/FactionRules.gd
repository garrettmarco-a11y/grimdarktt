extends Resource
class_name FactionRules
## A faction's special rule, shared by its squads (SquadData.rules). Data only:
## each field is one point where the core rules ask whether a squad differs,
## and its default leaves the core rule as it is. A vehicle takes no part, except
## as the commander (commander_range).

@export var rule_name := ""
## What the rule does, in a few words, for the squad panel.
@export var summary := ""
## Added to Leadership while the squad is below half its starting strength
## (MoraleRules.below_half_modifier).
@export var below_half_leadership := -1
## How much better the squad's armor save becomes, for the rest of the match,
## once it has lost its first model (SquadState.adapted_save).
@export var first_loss_save_bonus := 0
## True if the squad's moves pay nothing extra for difficult ground
## (SquadState.ignores_difficult_ground).
@export var ignores_difficult_ground := false
## Above 0 if the vehicle with this rule is its faction's commander: the
## player's other squads with the rule add commander_leadership while any of
## their models is within this range of it, base to base
## (MoraleRules.command_modifier). When it is destroyed they all test in the
## next Morale phase (BattleState.remove_squad).
@export var commander_range := 0.0
@export var commander_leadership := 0
## `summary` for the commander itself.
@export var commander_summary := ""
