extends Resource
class_name FactionRules
## A faction's special rule, shared by its squads (SquadData.rules). Data only:
## each field is one point where the core rules ask whether a squad differs,
## and its default leaves the core rule as it is. A vehicle takes no part.

@export var rule_name := ""
## What the rule does, in a few words, for the squad panel.
@export var summary := ""
## Added to Leadership while the squad is below half its starting strength
## (MoraleRules.below_half_modifier).
@export var below_half_leadership := -1
## How much better the squad's armor save becomes, for the rest of the match,
## once it has lost its first model (SquadState.adapted_save).
@export var first_loss_save_bonus := 0
