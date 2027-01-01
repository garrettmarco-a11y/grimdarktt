extends RefCounted
class_name MoraleResult
## One morale test and its consequences, for the HUD and tests. A FALL_BACK
## result records a forced fall-back with no test (no dice).

enum Kind { ORDINARY, RALLY, ASSAULT_LOSS, CHARGED, FALL_BACK }

var squad: SquadState
var kind := Kind.ORDINARY
var dice: Array[int] = []
var total := 0
var base_leadership := 0
## Leadership after the modifiers below.
var leadership := 0
var below_half := false
## What being below half strength added (usually -1).
var below_half_modifier := -1
## What a commander in reach added.
var command_modifier := 0
## An ordinary test taken because the squad's commander was destroyed.
var commander_lost := false
var passed := false
## It failed, but Stand Your Ground keeps it from breaking.
var stood_ground := false
var status_before := SquadState.MoraleStatus.STEADY
var status_after := SquadState.MoraleStatus.STEADY
var fell_back := false
var fallback_edge := MoraleRules.Edge.WEST
var fallback_from := Vector2.ZERO
var fallback_to := Vector2.ZERO
## True if the fall-back took the squad off the battlefield.
var removed := false
