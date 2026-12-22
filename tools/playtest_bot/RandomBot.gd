extends "res://scripts/computer/BotPlayer.gd"
## Picks any legal order: first a type of option, then one of that type, both
## evenly, so that a single "end" or "regroup" is not drowned out by dozens of
## possible moves.


func choose(decision: BotDecision) -> int:
    var by_type := {}
    for i in decision.options.size():
        var type: String = decision.options[i].type
        if not by_type.has(type):
            by_type[type] = []
        by_type[type].append(i)
    var types := by_type.keys()
    var indices: Array = by_type[types[rng.randi_range(0, types.size() - 1)]]
    return indices[rng.randi_range(0, indices.size() - 1)]
