extends Resource
class_name SquadData
## Identity, affiliation and statistics of one squad. Data only: how the squad
## is drawn and selected lives in SquadToken.
##
## `models` lists the squad's models; the first is the leader. One UnitProfile
## still describes all of them until models carry their own profiles.

## Stable identifier, unique among squads in a battle.
@export var squad_id: StringName = &""
@export var display_name: String = ""
## Which of UnitArt.UNITS it looks like; empty for plain discs.
@export var art: StringName = &""
## Owning player: TurnManager.PLAYER_ONE or TurnManager.PLAYER_TWO.
@export var player: int = 0
@export var profile: UnitProfile
## The squad's models; the first entry is the leader.
@export var models: Array[SquadModel] = []
## Set only for a vehicle: a squad of one model that follows the vehicle rules.
@export var vehicle: VehicleProfile
## How it sounds on the move, one of SoundPlayer.MOVES: boots unless set.
@export var move_sound := "march"
## Its faction's special rule; null if it has none.
@export var rules: FactionRules
## Speed Burst: a charge roll too low to reach the target is rolled once more,
## and the second roll stands (ChargeController).
@export var has_speed_burst := false
## Added to its charge rolls (a war drum).
@export var charge_bonus := 0
## Added to its faction rule's improvement of its armor save (deeper adaptation).
@export var adaptation_bonus := 0
## It adapts when it first loses a wound, not only a model.
@export var adapts_to_wounds := false
## It takes no morale tests.
@export var is_fearless := false
## A hero on foot, whom nearby squads shield from shooting (AbilityRules.shield_of).
@export var is_lone_hero := false
## It commands its faction's other squads (FactionRules.commander_range).
@export var is_commander := false
## Its shooting ignores light cover (a targeting link).
@export var ignores_light_cover := false
## Added to its Strength in close combat in a round when it charged (momentum).
@export var charge_strength := 0
## How many models each of its models counts as for objectives, and nothing else.
@export var objective_count := 1
## How far ahead of its player's deployment zone it may deploy (DeploymentRules.zone_for_squad).
@export var forward_deployment := 0.0
## The round that opens with it coming onto the battlefield (DeploymentRules); 0 if it
## deploys before round 1 like the rest.
@export var arrival_round := 0
## True if it grows a lost model back as each round after the first opens (Regrowth).
@export var regrows := false
## True if it shoots at whoever charges it (ReturnFire).
@export var returns_fire := false
## True if it can neither be bought with a transport nor get into one.
@export var never_rides := false
## From here on, what only a campaign gives a squad (CampaignTraits). The ids of its traits
## and scars, for display; their effects are in its profile and the fields below.
@export var campaign_marks: Array[String] = []
## Difficult ground costs it nothing extra, as with FactionRules.ignores_difficult_ground.
@export var is_sure_footed := false
## Once a match, in the first shooting attack in which at least half its hit rolls fail, it
## makes those rolls again (ShootingRules).
@export var has_sharp_eyes := false
## The first wound it would lose is ignored (SquadState.ignore_wound).
@export var is_hard_to_kill := false
## It rolls its hit rolls of 1 again, in shooting and close combat.
@export var holds_grudge := false
## Its first model starts with one wound fewer, but at least 1. It can be regained.
@export var starts_wounded := false
## The first round in which it may charge.
@export var first_charge_round := 1
## A campaign's named enemy commander, whose drawing has a leader's ring.
@export var is_named := false
## What a campaign's Probe piece means for it, for the squad panel; "" for nothing.
@export var probe_note := ""
