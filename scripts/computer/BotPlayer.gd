extends RefCounted
## Someone who plays one seat of a match. Subclasses override choose().

const BotDecision := preload("BotDecision.gd")

## For players that choose at random; seeded by the match.
var rng := RandomNumberGenerator.new()


## Does a little of the slow work that judging `option` needs, and returns true
## when none is left. The computer opponent calls it until then before
## score_option, so that thinking is spread over several frames; choose() does
## not need it. `decision` must be the same object until a choice is made.
func prepare(_decision: BotDecision, _option: Dictionary) -> bool:
    return true


## How good `option` is: higher is better.
func score_option(_decision: BotDecision, _option: Dictionary) -> float:
    return 0.0


## The index in `decision.options` of the option chosen. Must not change
## anything in `decision.game`.
func choose(_decision: BotDecision) -> int:
    return 0
