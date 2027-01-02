extends RefCounted
## One choice put to a player: who must choose, what about, and every option
## offered. This is the whole hookup between a match (BotMatch) and whoever
## plays it (BotPlayer.choose returns an index into `options`).
##
## Options are Dictionaries with a "type" and the values that type needs:
##   DEPLOY          place: squad, to (Vector2), steps (formation rotation); for a
##                   transport also inside: the squad that starts in it, if any
##   ACTIVATE        activate: squad | strategist
##   MOVE            move: to (Vector2), unconfirmed (only from
##                   MatchDecisions.next_decision(false): see confirm) | regroup | end
##                   get_in: transport | get_out: to (Vector2)
##                   vehicles also: turn: degrees | repair: system
##   SHOOT           shoot: target, weapon, in_range, and double (true or false) where
##                   the squad must choose between single and double shots | end
##                   MOVE and SHOOT also: ability: use (AbilityController.Use)
##   CHARGE          charge: target | end
##   ASSAULT_TARGET  target: target
##   ALLOCATE        wound: model_id
##                   and for a campaign's playtest bots: piece: use (ProbeController.Use)
##   PICK            pick: cards (Array of Tactics.Card)
##   TACTIC          tactic: use (TacticsController.Use) | keep
##                   MOVE, SHOOT and CHARGE also: tactic: use

enum Kind { DEPLOY, ACTIVATE, MOVE, SHOOT, CHARGE, ASSAULT_TARGET, ALLOCATE, PICK, TACTIC }

var kind := Kind.ACTIVATE
var player := TurnManager.NO_PLAYER
## The squad the choice is about; null when the choice is which squad.
var squad: SquadState
var options: Array[Dictionary] = []
## The match being played, for reading the battlefield. Players must not
## change it: a choice is only ever made by returning an option's index.
var game: Main


static func kind_name(of: Kind) -> String:
    return String(Kind.keys()[of]).to_lower()


## One readable line for `option`.
static func describe(option: Dictionary) -> String:
    match option.type:
        "place":
            return "place %s at (%.3f, %.3f), rotated %d degrees%s" % [option.squad.squad_id, option.to.x, option.to.y,
                DeploymentRules.facing_degrees(option.steps),
                " with %s inside" % option.inside.squad_id if option.has("inside") else ""]
        "activate":
            return "activate %s" % option.squad.squad_id
        "move":
            return "move to (%.3f, %.3f)%s" % [option.to.x, option.to.y, " in reverse" if option.get("reverse", false) else ""]
        "get_in":
            return "get into %s" % option.transport.squad_id
        "get_out":
            return "get out towards (%.3f, %.3f)" % [option.to.x, option.to.y]
        "turn":
            return "turn %d degrees" % option.degrees
        "repair":
            return "repair %s" % VehicleSystems.SYSTEM_NAMES[option.system].to_lower()
        "shoot":
            return "shoot %s with %s%s%s" % [option.target.squad_id, option.weapon.weapon_name,
                (", double shots" if option.double else ", single shots") if option.has("double") else "",
                "" if option.in_range else " (out of range)"]
        "piece":
            return "the Probe piece: %s on %s" % [ProbeController.Kind.keys()[option.use.kind].to_lower(), option.use.target.squad_id]
        "ability":
            return "%s helps %s" % [SquadModel.Ability.keys()[option.use.ability].to_lower(), option.use.target.squad_id]
        "pick":
            return "pick %s" % ", ".join(option.cards.map(Tactics.name_of))
        "tactic":
            return "play %s on %s" % [Tactics.name_of(option.use.card),
                option.use.squad.squad_id if option.use.squad else option.use.relay.objective_id]
        "keep":
            return "play no card"
        "charge":
            return "charge %s" % option.target.squad_id
        "target":
            return "fight %s" % option.target.squad_id
        "wound":
            return "wound to model %d" % option.model_id
    return option.type
