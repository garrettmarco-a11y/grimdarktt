extends RefCounted
## Someone who plays one seat of a match. Subclasses override choose().

const BotDecision := preload("BotDecision.gd")

## For players that choose at random; seeded by the match.
var rng := RandomNumberGenerator.new()


## The index in `decision.options` of the option chosen. Must not change
## anything in `decision.game`.
func choose(_decision: BotDecision) -> int:
    return 0
