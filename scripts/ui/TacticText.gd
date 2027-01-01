extends RefCounted
class_name TacticText
## The words the interface uses for tactics cards (Tactics). Pure; it decides
## nothing.


## "Player 2 plays Smoke".
static func title(play: TacticsController.Play) -> String:
    return "Player %d plays %s" % [play.use.player, Tactics.name_of(play.use.card)]


## What `play` did, and to whom.
static func effect(play: TacticsController.Play) -> String:
    var squad := play.use.squad.data.display_name
    match play.use.card:
        Tactics.Card.FORCED_MARCH:
            return "%s rolled %d: it can move %d further. This round it cannot charge, and can shoot only Assault weapons." % [
                squad, play.roll, play.roll]
        Tactics.Card.FIELD_REPAIRS:
            return "%s may still move, turn and charge this round." % squad
        Tactics.Card.CONCENTRATED_FIRE:
            return "%s rolls its misses again, once." % squad
        Tactics.Card.WEAK_SPOT:
            return "If %s wounds the vehicle, it adds 1 to the system damage roll, or 2 if any model that fired was behind it." % squad
        Tactics.Card.HOLD_THE_LINE:
            return "%s passes its morale test instead." % squad
        Tactics.Card.RALLY_CRY:
            return "%s is now %s." % [squad,
                SquadState.MoraleStatus.keys()[play.use.squad.morale_status].capitalize()]
        Tactics.Card.ALL_OUT_CHARGE:
            return "%s adds 3 to its charge roll." % squad
        Tactics.Card.PRESS_THE_ADVANTAGE:
            return "%s moves up to 5 in this Consolidation." % squad
        Tactics.Card.SMOKE:
            return "Shots at %s need 1 more to hit until the phase ends." % squad
        Tactics.Card.BRACE:
            return "%s needs 1 more to hit in close combat this round." % play.use.enemy.data.display_name
    return ""


## What a button that plays `use` says; `long` names the squad too.
static func use_line(use: TacticsController.Use, long := true) -> String:
    var line := Tactics.name_of(use.card)
    return "%s: %s" % [line, squad_line(use)] if long else line


## "Line Squad (failed 9 vs 7)" or "Raiders (Broken)": the squad of `use`, and why it
## is offered.
static func squad_line(use: TacticsController.Use) -> String:
    var squad := use.squad.data.display_name
    if use.test:
        return "%s (failed: %d vs %d)" % [squad, use.test.total, use.test.leadership]
    if use.card == Tactics.Card.RALLY_CRY:
        return "%s (%s)" % [squad, SquadState.MoraleStatus.keys()[use.squad.morale_status].capitalize()]
    return squad


## What the match waits for, without saying what the player holds.
static func question(asked: TacticsController.Question) -> String:
    match asked.moment:
        TacticsController.Moment.SHOT:
            return "%s is about to shoot %s. You may answer with a tactics card." % [asked.attacker.data.display_name,
                asked.target.data.display_name]
        TacticsController.Moment.CHARGE:
            return "%s charges %s. You may answer with a tactics card before it rolls." % [asked.attacker.data.display_name,
                asked.target.data.display_name]
        TacticsController.Moment.MORALE:
            return "The morale tests are taken. You may play a tactics card on a squad that failed or is shaken."
    return "Consolidation is next. You may play a tactics card on a squad that won its combat."


## "Kept cards: Player 1: Smoke, Brace. Player 2: none."
static func kept(tactics: TacticsController) -> String:
    var parts := PackedStringArray()
    for player in [TurnManager.PLAYER_ONE, TurnManager.PLAYER_TWO]:
        var names := PackedStringArray(tactics.hand(player).map(Tactics.name_of))
        parts.append("Player %d: %s." % [player, ", ".join(names) if not names.is_empty() else "none"])
    return "Tactics cards never played. %s" % " ".join(parts)


## The cards `player` has played, for everyone: "Smoke (round 2)".
static func played(tactics: TacticsController, player: int) -> String:
    var names := PackedStringArray()
    for play in tactics.plays:
        if play.use.player == player:
            names.append("%s (round %d)" % [Tactics.name_of(play.use.card), play.turn])
    return ", ".join(names) if not names.is_empty() else "none yet"
