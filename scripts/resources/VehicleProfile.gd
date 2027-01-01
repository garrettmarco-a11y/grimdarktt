extends Resource
class_name VehicleProfile
## What makes a squad's single model a vehicle, set per vehicle type. A squad
## whose SquadData has one follows the vehicle rules (VehicleRules): it must
## turn to move, has a front and a rear, takes system damage and never tests
## morale. Its other characteristics stay in its UnitProfile, whose armor_save
## is the save against attacks from the front.

## Degrees turned for each unit of movement spent.
@export var degrees_per_unit := 45.0
## Agile: turning costs nothing, and it moves in any direction without changing
## its facing (degrees_per_unit is not used).
@export var is_agile := false
## Breakaway: it may still shoot and charge in a round in which it walked out of
## close combat.
@export var has_breakaway := false
## Ruin Walker: it may enter terrain that bars vehicles, such as ruins.
@export var is_ruin_walker := false
## Hover: low terrain (TerrainPiece.is_low) costs it nothing extra, and it passes
## over models and vehicles of either side, but may not end on one
## (MovementRules.may_pass).
@export var hovers := false
## It may drive straight backward, at VehicleRules.REVERSE_FACTOR times the cost.
@export var can_reverse := false
## It fires each of its guns once in its Shooting activation, each at a target
## of its own (ShootingController).
@export var fires_every_gun := false
## The places it has for a squad to ride in (TransportRules); 0 if it carries none.
@export var capacity := 0
## Open Top: the squad it carries may shoot from inside.
@export var is_open_top := false
## What it moves on, as the interface names it: "Legs" or "Drive".
@export var drive_name := "Legs"
## True for a Frame, which a Frame crew can repair (AbilityRules).
@export var is_frame := false
## Width of the rear armor zone, centred directly behind the vehicle. The rest
## of the circle is its front; the exact boundary counts as front.
@export var rear_arc_degrees := 120.0
## Armor save against attacks from the rear zone (as UnitProfile.armor_save);
## -1 if it is the same as from the front.
@export var rear_armor_save := -1
## Toughness against attacks from the rear zone; -1 if it is the same.
@export var rear_toughness := -1
## Width of the arc it cannot shoot into, centred directly behind it (0: it
## shoots in every direction). The exact boundary may be shot at.
@export var blind_arc_degrees := 0.0
## True if it counts as as many models as it has wounds left, for objectives
## and combat scoring; otherwise it counts as one model.
@export var counts_as_wounds := false
## How far its explosion reaches when it is destroyed, from its centre, in
## board units: every other model whose base is wholly or partly within it
## takes one wound (ExplosionRules).
@export var blast_radius := 3.0
## The melee weapon it strikes with in a round in which it charged, in place of
## any other; null if it does not ram. It is never destroyed.
@export var ram_weapon: WeaponProfile
## The melee weapon it strikes with when it has no melee weapon left (its own
## destroyed by system damage); null if it then cannot strike.
@export var fallback_melee_weapon: WeaponProfile
