extends RefCounted
## Checks that a match in progress still obeys the rules. Each returns what is
## wrong, or an empty array. Scoring is recounted here from model positions
## rather than through ObjectiveRules, so a fault there would show.


## Bases overlapping, off the board or on impassable terrain, and destroyed
## squads left on the battlefield. The rules leave destroyed squads in place
## until every casualty of an engagement is settled, so call it only then.
static func battlefield(game: Main) -> PackedStringArray:
    var squads := game.battle.get_squads()
    var problems := ModelPlacement.layout_errors(squads, game.game_board.board_size, game.terrain)
    for squad in squads:
        if squad.get_model_count() == 0:
            problems.append("%s has no models left but is still on the battlefield" % squad.squad_id)
    for squad in game.battle.get_all_squads():
        if game.battle.is_aboard(squad) and (squad.transport.is_destroyed() or squad.transport not in squads \
                or squad.transport.passengers != squad or squad.board_position != squad.transport.board_position):
            problems.append("%s is inside a transport that is not there" % squad.squad_id)
    return problems


## Models of `state`, which has just made an ordinary move, standing within
## MovementRules.ENEMY_GAP of an enemy model, edge to edge. Measured here
## rather than through MovementRules, so a fault there would show.
static func movement_gap(game: Main, state: SquadState) -> PackedStringArray:
    var problems := PackedStringArray()
    for model in state.get_living_models():
        for other in game.battle.get_squads():
            if other.get_player() == state.get_player():
                continue
            for enemy in other.get_living_models():
                var gap := ModelPlacement.model_gap(model, enemy)
                if gap <= MovementRules.ENEMY_GAP:
                    problems.append("%s ended a move %.3f from %s" % [ModelPlacement.describe(state, model), gap,
                        ModelPlacement.describe(other, enemy)])
    return problems


## `score`, just made, against who controls each objective now.
static func round_score(game: Main, score: VictoryRules.RoundScore, previous: Dictionary) -> PackedStringArray:
    var problems := PackedStringArray()
    var expected := {TurnManager.PLAYER_ONE: 0, TurnManager.PLAYER_TWO: 0}
    var scoring := game.objectives
    if game.scenario.scores_in_pairs:
        scoring = game.relays.live_in(score.round)
        problems.append_array(relay_pair(game, score.round))
    for objective in scoring:
        var present := {TurnManager.PLAYER_ONE: 0, TurnManager.PLAYER_TWO: 0}
        for squad in game.battle.get_squads():
            if squad.morale_status == SquadState.MoraleStatus.BROKEN:
                continue
            for model in squad.get_living_models():
                if model.get_footprint().gap_to_point(model.position, objective.position) \
                        <= objective.control_radius + ModelPlacement.CONTACT_TOLERANCE:
                    # A walker counts as its remaining wounds.
                    present[squad.get_player()] += model.wounds_remaining if squad.is_vehicle() else squad.data.objective_count
        for player in expected:
            if present[player] > present[TurnManager.other_player(player)]:
                expected[player] += 1
    for player in expected:
        if score.points[player] != expected[player]:
            problems.append("player %d scored %d in round %d but controls %d that score" % [player,
                score.points[player], score.round, expected[player]])
        if score.totals[player] != previous[player] + score.points[player]:
            problems.append("player %d's total is %d after round %d, not %d" % [player, score.totals[player],
                score.round, previous[player] + score.points[player]])
    return problems


## The pair live in `round`, against the scenario's own data and the round before.
static func relay_pair(game: Main, round: int) -> PackedStringArray:
    var problems := PackedStringArray()
    var ids := game.relays.live_in(round).map(func(o: ObjectiveSetup) -> String: return String(o.objective_id))
    if ids.size() != 2 or ids[0] == ids[1]:
        problems.append("round %d has %s live, not two relays" % [round, ids])
    for pair in game.scenario.never_paired:
        if pair[0] in ids and pair[1] in ids:
            problems.append("%s are live together in round %d" % [ids, round])
    if round > 1 and ids == game.relays.live_in(round - 1).map(func(o: ObjectiveSetup) -> String: return String(o.objective_id)):
        problems.append("%s are live in rounds %d and %d" % [ids, round - 1, round])
    return problems


## The final result against the last totals.
static func final_result(result: VictoryRules.GameResult, totals: Dictionary) -> PackedStringArray:
    if result == null:
        return ["the game is over but has no result"]
    var lead: int = totals[TurnManager.PLAYER_ONE] - totals[TurnManager.PLAYER_TWO]
    var winner := TurnManager.NO_PLAYER
    if lead != 0:
        winner = TurnManager.PLAYER_ONE if lead > 0 else TurnManager.PLAYER_TWO
    if result.winner != winner or result.scores != totals:
        return ["the result is winner %d with %s, but the rounds add up to %s" % [result.winner, result.scores, totals]]
    return []
