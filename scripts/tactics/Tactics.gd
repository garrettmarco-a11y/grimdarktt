extends RefCounted
class_name Tactics
## The tactics cards as data, and the rules for picking them. What each card does
## is applied by TacticsController and the controllers of the moments it names.
##
## Rules (approved by the project lead):
##   - Before deployment each player picks up to MAX_PICKS cards, at most one of
##     each Type, for no points. The opponent does not see them.
##   - Each card is played once a match, at the moment it names.
##   - Every player may pick any of the BASE cards.

enum Type { MOVEMENT, SHOOTING, MORALE, CLOSE_COMBAT, DEFENSE }
enum Card { NONE, FORCED_MARCH, FIELD_REPAIRS, CONCENTRATED_FIRE, WEAK_SPOT, HOLD_THE_LINE, RALLY_CRY, ALL_OUT_CHARGE,
    PRESS_THE_ADVANTAGE, SMOKE, BRACE }

const MAX_PICKS := 3
const TYPE_NAMES := ["Movement", "Shooting", "Morale", "Close Combat", "Defense"]
const BASE: Array[Card] = [Card.FORCED_MARCH, Card.FIELD_REPAIRS, Card.CONCENTRATED_FIRE, Card.WEAK_SPOT, Card.HOLD_THE_LINE,
    Card.RALLY_CRY, Card.ALL_OUT_CHARGE, Card.PRESS_THE_ADVANTAGE, Card.SMOKE, Card.BRACE]

## Forced March: the least and the most it adds to a move, each step as likely.
const MARCH_MIN := 3
const MARCH_MAX := 6
## Weak Spot: added to the system damage roll, and if a model fired from behind.
const WEAK_SPOT_BONUS := 1
const WEAK_SPOT_REAR_BONUS := 2
const ALL_OUT_BONUS := 3
const PRESS_DISTANCE := 5.0
## Smoke and Brace: how much higher the attacker must roll to hit.
const SMOKE_PENALTY := 1
const BRACE_PENALTY := 1

const _TEXT := {
    Card.FORCED_MARCH: [Type.MOVEMENT, "Forced March", "As your squad on foot starts its move",
        "Roll 3-6 and move that much further. This round it cannot charge, and can shoot only Assault weapons."],
    Card.FIELD_REPAIRS: [Type.MOVEMENT, "Field Repairs", "As your vehicle repairs major damage",
        "It may still move, turn and charge this round."],
    Card.CONCENTRATED_FIRE: [Type.SHOOTING, "Concentrated Fire", "Before your squad shoots",
        "It rolls its misses again, once."],
    Card.WEAK_SPOT: [Type.SHOOTING, "Weak Spot", "Before your squad shoots at a vehicle",
        "If the vehicle loses wounds, add 1 to the system damage roll, or 2 if any model that fired was behind it."],
    Card.HOLD_THE_LINE: [Type.MORALE, "Hold the Line", "When your squad fails a test in the Morale phase",
        "It passes instead."],
    Card.RALLY_CRY: [Type.MORALE, "Rally Cry", "After the tests in the Morale phase",
        "One Shaken squad becomes Steady, or one Broken squad becomes Shaken."],
    Card.ALL_OUT_CHARGE: [Type.CLOSE_COMBAT, "All-Out Charge", "Before your squad declares a charge",
        "Add 3 to its charge roll. This also counts for how far away it can declare."],
    Card.PRESS_THE_ADVANTAGE: [Type.CLOSE_COMBAT, "Press the Advantage", "In Consolidation, after your squad wins a combat",
        "It moves up to 5 instead of 2."],
    Card.SMOKE: [Type.DEFENSE, "Smoke", "When the enemy chooses your squad on foot as a shooting target",
        "Shots at it need 1 more to hit until the phase ends."],
    Card.BRACE: [Type.DEFENSE, "Brace", "When the enemy declares a charge on your squad",
        "The charging squad needs 1 more to hit in close combat this round."],
}


static func type_of(card: Card) -> Type:
    return _TEXT[card][0]


static func name_of(card: Card) -> String:
    return _TEXT[card][1]


static func when_of(card: Card) -> String:
    return _TEXT[card][2]


static func effect_of(card: Card) -> String:
    return _TEXT[card][3]


## Why `cards` may not be picked from `available`, or "".
static func pick_error(cards: Array[Card], available: Array[Card]) -> String:
    if cards.size() > MAX_PICKS:
        return "no more than %d cards" % MAX_PICKS
    var types := {}
    for card in cards:
        if card not in available:
            return "a card that is not available"
        if types.has(type_of(card)):
            return "only one %s card" % TYPE_NAMES[type_of(card)]
        types[type_of(card)] = true
    return ""


## Every full pick from `available`: as many cards as the rules allow.
static func full_picks(available: Array[Card]) -> Array[Array]:
    var picks: Array[Array] = [[]]
    for type: Type in Type.values():
        var of_type := available.filter(func(card: Card) -> bool: return type_of(card) == type)
        for pick in picks.duplicate():
            for card in of_type if pick.size() < MAX_PICKS else []:
                picks.append(pick + [card])
    var most: int = picks.map(func(pick: Array) -> int: return pick.size()).max()
    return picks.filter(func(pick: Array) -> bool: return pick.size() == most)
