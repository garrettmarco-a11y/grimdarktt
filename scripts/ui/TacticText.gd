extends RefCounted
class_name TacticText
## The words the interface uses for tactics cards (Tactics). Pure; it decides
## nothing.


## "Player 2 plays Smoke".
static func title(play: TacticsController.Play) -> String:
    return "Player %d plays %s" % [play.use.player, Tactics.name_of(play.use.card)]


## What `play` did, and to whom.
static func effect(play: TacticsController.Play) -> String:
    var squad := play.use.squad.data.display_name if play.use.squad else ""
    var enemy := play.use.enemy.data.display_name if play.use.enemy else ""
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
            return "%s needs 1 more to hit in close combat this round." % enemy
        Tactics.Card.STAND_YOUR_GROUND:
            return "%s cannot become Broken by losing a close combat this round." % squad
        Tactics.Card.THROUGH_THE_GAPS:
            return "Difficult ground costs %s nothing extra this move." % squad
        Tactics.Card.OPENING_VOLLEY:
            return "%s: its guns reach 6 further." % squad
        Tactics.Card.STORM_THE_OBJECTIVE:
            return "%s rolls its charge again and adds 2." % squad
        Tactics.Card.SCRAMBLE_THE_RELAYS:
            return "%s does not score next round after all. %s does instead." % [play.use.relay.display_name,
                play.replacement.display_name]
        Tactics.Card.ANCESTORS_FURY:
            return "Each model of %s that can strike makes one more attack." % squad
        Tactics.Card.SNARES:
            return "Rolled %d: %s charges %d less far." % [play.roll, enemy, play.roll]
        Tactics.Card.CAUSTIC_BLOOD:
            return "%s lost %d model%s: a die for each, and each 4+ wounds %s." % [squad, play.use.lost,
                "" if play.use.lost == 1 else "s", enemy]
        Tactics.Card.HARDENED_SHELLS:
            return "%s has a save 1 better, to 2+ at best, until the next round ends." % squad
        Tactics.Card.CROSSFIRE_GRID:
            return "The next other squad of Player %d's to shoot %s this phase needs 1 less to hit." % [play.use.player, enemy]
        Tactics.Card.COMMAND_OVERRIDE:
            return "%s: Steady again." % names_of(play.use.steadied)
        Tactics.Card.ALTER_SURGE:
            return "%s ignores minor and major system damage until the round ends." % squad
        Tactics.Card.HIT_AND_RUN:
            return "%s may move up to %s, ignoring difficult ground. It cannot charge this round." % [squad,
                String.num(play.use.squad.movement_allowance, 1).trim_suffix(".0")]
    return ""


## "Line Squad, Raiders".
static func names_of(squads: Array[SquadState]) -> String:
    return ", ".join(squads.map(func(squad: SquadState) -> String: return squad.data.display_name))


## What a button that plays `use` says; `long` names the squad too.
static func use_line(use: TacticsController.Use, long := true) -> String:
    var line := Tactics.name_of(use.card)
    return "%s: %s" % [line, squad_line(use)] if long else line


## "Line Squad (failed 9 vs 7)" or "Raiders (Broken)": the squad of `use`, and why it
## is offered; or what else it is played on.
static func squad_line(use: TacticsController.Use) -> String:
    if use.relay:
        return use.relay.display_name
    var squad := use.squad.data.display_name
    match use.card:
        Tactics.Card.COMMAND_OVERRIDE:
            return names_of(use.steadied)
        Tactics.Card.CAUSTIC_BLOOD:
            return "%s (lost %d) on %s" % [squad, use.lost, use.enemy.data.display_name]
        Tactics.Card.CROSSFIRE_GRID:
            return use.enemy.data.display_name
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
            return "The morale tests are taken. You may play a tactics card."
        TacticsController.Moment.AFTER_SHOT:
            return "%s has shot %s. You may play a tactics card before its activation ends." % [asked.attacker.data.display_name,
                asked.target.data.display_name]
        TacticsController.Moment.SHORT_CHARGE:
            return "%s can go %s: too short to reach %s, which is at an objective. You may play a tactics card." % [
                asked.attacker.data.display_name, String.num(asked.distance, 1).trim_suffix(".0"), asked.target.data.display_name]
        TacticsController.Moment.STRIKES:
            return "The strikes are about to be rolled. You may play a tactics card on a squad below half strength."
        TacticsController.Moment.AFTER_STRIKES:
            return "The strikes are over. You may play a tactics card for a squad that lost models."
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
