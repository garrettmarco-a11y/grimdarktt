extends RefCounted
class_name ChargeResult
## The outcome of one charge declaration that was accepted: the roll, how far
## the models could go, and whether contact with the declared target was made.

var charger: SquadState
var target: SquadState
## The D6 rolled for the squad; with Speed Burst or an Aura, the second if there was one.
var roll := 0
## The first D6, too low to reach the target, if it was rolled again; and
## the distance it gave.
var short_roll := 0
var short_distance := 0.0
## The second roll came from the card Storm the Objective, which added to it.
var is_storming := false
## What Snares took off the distance.
var snared := 0
## The squad whose Aura gave the second roll; null with Speed Burst of its own.
var aura: SquadState
## Added to the roll because the squad shot the target with an Assault weapon.
var assault_bonus := 0
## The All-Out Charge card added to the roll.
var is_all_out := false
## Movement + roll: the most each model could move.
var distance := 0.0
## How much of `distance` a vehicle spent on turning.
var turn_cost := 0.0
## True if something in the way of a vehicle's hull stopped its turn.
var turn_blocked := false
var succeeded := false
## Charging models that ended in base contact with the target squad.
var models_in_contact := 0
## The engagement the charge joined or created; null for a failed charge.
var engagement: EngagementTracker.Engagement
## model_id -> [start, end] for every charging model.
var paths := {}
## The target's charged-squad morale test, if it was Broken when successfully
## charged; else null.
var target_test: MoraleResult
