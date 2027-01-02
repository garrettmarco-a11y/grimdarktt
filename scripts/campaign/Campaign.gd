extends RefCounted
class_name Campaign
## One campaign under way: the company, how far along the road it is, and what
## happened in its last match. CampaignRules has the rules' numbers and
## CampaignStore saves it. A step that is not allowed now changes nothing and
## returns false.

## CHOOSE a site and march; FIGHT the match there, which cannot be swapped for
## the other site any more; AWARD a trait; take a squad on OFFER; REFIT; and after the last
## match, ENDED.
enum Stage { CHOOSE, FIGHT, AWARD, OFFER, REFIT, ENDED }

var faction: StringName
var rival: StringName
## The factions that wait at the two sites of match 2.
var others: Array[StringName] = []
## For each match, the index of the site with a Probe piece.
var piece_sites: Array[int] = []
var stage := Stage.CHOOSE
## The match that comes next, or that has just been fought; from 1.
var number := 1
## The site chosen for each match so far.
var route: Array[int] = []
## Each match's result: 1 won, 0 drawn, -1 lost.
var results: Array[int] = []
var salvage := 0
## The age of each Probe piece held, oldest first (ProbePieces).
var pieces: Array[int] = []
## The index in `pieces` of the one brought to the coming match, or -1; and, for a faction
## that has a squad carry it, that unit's index, or -1.
var brought := -1
var bearer := -1
## How many pieces were given up the faction's own way.
var wishes := 0
## The company, in the order it joined; nothing ever leaves it. Each {"unit":
## UnitEntry's id, "options": UnitOption ids, "missing": indices of the models it
## lacks, "traits" and "scars": CampaignTraits ids}, all but the first left out if empty.
var units: Array[Dictionary] = []
## The last match: {"score": [ours, theirs], "salvage": int, "reward": int, "piece": bool,
## "losses": [{"unit": index in units, "fallen": int, "returned": int, and if so "scar": the
## one it returned with, "traits_lost": those it lost}], "standing": [indices of the units that
## fought and were not wiped out], "scavenged": int, "commander": {"fell": bool, left out if
## they did not fight, and if so "scar" and "trait": what they gained}}; empty before the first.
var report := {}
## How many basic squads joined free before the coming match.
var joined_free := 0
## The rival's commander: "traits" and "scars" (CampaignTraits ids), left out if empty, and
## "dead": true once killed in the last match.
var commander := {}
var dice := DiceRoller.new()


## A new campaign for `faction` against `rival`, one of the others, or a
## rolled one if it is empty.
static func begin(own: StringName, rival_faction: StringName = &"", random := RandomNumberGenerator.new()) -> Campaign:
    var made := Campaign.new()
    made.faction = own
    var left: Array[StringName] = []
    for force in ArmyRules.FACTIONS:
        if force.faction_id != own:
            left.append(force.faction_id)
    made.rival = rival_faction if rival_faction in left else left[random.randi() % left.size()]
    left.erase(made.rival)
    if random.randi() % 2:
        left.reverse()
    made.others = left
    for sites in CampaignRules.ROAD:
        made.piece_sites.append(random.randi() % sites.size())
    made.units.assign(CampaignRules.STARTING[own].duplicate(true))
    return made


func sites() -> Array:
    return CampaignRules.ROAD[number - 1]


## The site of the match chosen or just fought.
func site() -> Dictionary:
    return sites()[route[number - 1]]


## The faction that waits at site `index` of the coming match.
func enemy_at(index: int) -> StringName:
    match number:
        2:
            return others[index]
        4:
            return others[1 - route[1]]
    return rival


func has_piece(index: int) -> bool:
    return number < CampaignRules.MATCHES and piece_sites[number - 1] == index


func choose_site(index: int) -> bool:
    if stage != Stage.CHOOSE or index < 0 or index >= sites().size():
        return false
    route.append(index)
    stage = Stage.FIGHT
    return true


## How many squads have a model left.
func units_able() -> int:
    var able := 0
    for i in units.size():
        able += 1 if strength(i) > 0 else 0
    return able


func entry(index: int) -> UnitEntry:
    return CampaignRules.entry_of(faction, units[index])


func missing(index: int) -> Array:
    return units[index].get("missing", [])


## How many models unit `index` has.
func strength(index: int) -> int:
    return entry(index).base_models() - missing(index).size()


func own_force() -> Array[ForceEntry]:
    var force := CampaignRules.entries_for(faction, units, TurnManager.PLAYER_ONE,
        stage == Stage.FIGHT and enemy_at(route[-1]) == rival)
    if brought >= 0 and ProbePieces.is_carried(faction):
        ProbePieces.burden(force, pieces[brought], bearer_squad())
    return force


## The squad id of the unit that carries the piece brought, or "".
func bearer_squad() -> StringName:
    return CampaignRules.squad_id_of(units, bearer, TurnManager.PLAYER_ONE) if bearer >= 0 else &""


## Brings piece `index` to the coming match, or none for -1, carried by unit `carrier` if
## the faction needs that.
func bring_piece(index: int, carrier := -1) -> bool:
    if stage not in [Stage.CHOOSE, Stage.FIGHT] or index < -1 or index >= pieces.size():
        return false
    if index >= 0 and ProbePieces.is_carried(faction):
        if carrier < 0 or carrier >= units.size() or strength(carrier) == 0:
            return false
        bearer = carrier
    else:
        bearer = -1
    brought = index
    return true


## Brings the newest piece, unless its price is paid whether it is used or not.
func _bring_newest() -> void:
    if pieces.is_empty() or ProbePieces.is_carried(faction) and pieces[-1] > 0:
        return
    var able := range(units.size()).filter(func(i: int) -> bool: return strength(i) > 0)
    bring_piece(pieces.size() - 1, able[0])


## What the enemy fields at site `index` of the coming match.
func enemy_force(index: int) -> Array[ForceEntry]:
    var enemy := enemy_at(index)
    return CampaignRules.entries_for(enemy, CampaignRules.enemy_units(enemy, number, units_able(), faction,
        commander_unit() if enemy == rival else {}), TurnManager.PLAYER_TWO, enemy == rival)


## The rival's commander as a unit, traits and scars included.
func commander_unit() -> Dictionary:
    return CampaignRules.commander_unit(rival, commander)


## Gives both seats of `seats` their forces for the match at the site chosen:
## the company is Player 1, the computer Player 2.
func fill_seats(seats: SeatSettings) -> void:
    seats.set_seat(TurnManager.PLAYER_ONE, SeatSettings.Seat.PERSON)
    seats.set_seat(TurnManager.PLAYER_TWO, SeatSettings.Seat.OBJECTIVE)
    seats.set_company(TurnManager.PLAYER_ONE, ArmyRules.faction_of(faction), own_force())
    var index := route[number - 1]
    seats.set_company(TurnManager.PLAYER_TWO, ArmyRules.faction_of(enemy_at(index)), enemy_force(index))


## The models left in `battle` and in the squads still `waiting` to arrive, for finish_match.
static func survivors_in(battle: BattleState, waiting: Array[SquadState] = []) -> Dictionary:
    var left := {}
    for state in battle.get_all_squads() + waiting:
        left[state.squad_id] = state.get_living_models().map(func(model: ModelState) -> int: return model.model_id)
    return left


## Ends the match under way, won by `winner`. `survivors` holds the model ids
## left of each squad, by squad id; a squad that is not in it is gone.
## Rolls for the fallen and adds the salvage. The rival's commander learns or suffers too.
func finish_match(winner: int, scores: Dictionary, survivors: Dictionary) -> bool:
    if stage != Stage.FIGHT:
        return false
    var result := 0 if winner == TurnManager.NO_PLAYER else 1 if winner == TurnManager.PLAYER_ONE else -1
    var losses: Array[Dictionary] = []
    var standing: Array[int] = []
    for i in units.size():
        if strength(i) > 0:
            var living: Array = survivors.get(CampaignRules.squad_id_of(units, i, TurnManager.PLAYER_ONE), [])
            if not living.is_empty():
                standing.append(i)
            var loss := _settle_losses(i, living)
            if loss:
                losses.append(loss)
    var last := number == CampaignRules.MATCHES
    var scavengers := standing.filter(func(i: int) -> bool: return "scavengers" in units[i].get("traits", [])).size()
    var scavenged := 0 if last else scavengers * CampaignRules.SCAVENGED
    var piece := result > 0 and has_piece(route[number - 1])
    var reward := CampaignRules.SITE_SALVAGE if result > 0 and not piece and not last else 0
    var gained := 0 if last else CampaignRules.salvage_for(result)
    report = {"score": [scores[TurnManager.PLAYER_ONE], scores[TurnManager.PLAYER_TWO]], "salvage": gained,
        "reward": reward, "piece": piece, "losses": losses,
        "standing": standing, "scavenged": scavenged, "commander": _settle_commander(result, survivors)}
    results.append(result)
    salvage += gained + reward + scavenged
    for i in pieces.size():
        pieces[i] += 1
    if piece:
        pieces.append(0)
    brought = -1
    bearer = -1
    joined_free = 0
    stage = Stage.ENDED if last else Stage.AWARD
    if stage == Stage.AWARD and range(units.size()).all(func(i: int) -> bool: return open_traits(i).is_empty()):
        stage = Stage.OFFER
    return true


## What the match did to the rival's commander, who may not have been there: a scar for
## falling, a trait for living or for the company's defeat. After the last match only
## death is left. Returns the line in the report.
func _settle_commander(result: int, survivors: Dictionary) -> Dictionary:
    var fate := {}
    var unit := commander_unit()
    if enemy_at(route[-1]) == rival:
        fate["fell"] = 0 not in survivors.get(CampaignRules.squad_id_of([unit], 0, TurnManager.PLAYER_TWO), [])
    if number == CampaignRules.MATCHES:
        if fate.fell:
            commander["dead"] = true
        return fate
    var type := CampaignRules.entry_of(rival, unit)
    var scars := CampaignTraits.open_scars(type, unit, true)
    if fate.get("fell", false) and not scars.is_empty():
        fate["scar"] = scars[dice.pick(scars.size())]
        commander.get_or_add("scars", []).append(fate.scar)
    # Salvage means nothing to the enemy, as after the last match.
    var traits := CampaignTraits.open_traits(type, unit, CampaignRules.MATCHES)
    if (not fate.get("fell", true) or result < 0) and not traits.is_empty():
        fate["trait"] = traits[dice.pick(traits.size())]
        commander.get_or_add("traits", []).append(fate.trait)
    return fate


## Takes the models of unit `index` that are not among `living` (their places
## in the squad as it was fielded) off it, but for those that return. A single model
## returns with a scar, and a squad without any left loses its traits. Returns its line in
## the report, or {} if it lost none.
func _settle_losses(index: int, living: Array) -> Dictionary:
    var unit := units[index]
    var whole := entry(index).base_models()
    var lacking := missing(index).duplicate()
    var fielded := range(whole).filter(func(i: int) -> bool: return i not in lacking)
    var fallen := []
    for i in fielded.size():
        if i not in living:
            fallen.append(fielded[i])
    if fallen.is_empty():
        return {}
    var gone := []
    if whole > 1:
        gone = fallen.filter(func(_i: int) -> bool: return dice.roll_d6() < CampaignRules.RETURN_ROLL)
        if gone.size() == fielded.size() and entry(index).type == UnitEntry.Type.HQ:
            gone.pop_front()
    lacking.append_array(gone)
    _set_missing(unit, lacking)
    var loss := {"unit": index, "fallen": fallen.size(), "returned": fallen.size() - gone.size()}
    var scars := CampaignTraits.open_scars(entry(index), unit)
    if not scars.is_empty():
        loss["scar"] = scars[dice.pick(scars.size())]
        unit.get_or_add("scars", []).append(loss.scar)
    if whole > 1 and fallen.size() == fielded.size() and unit.has("traits"):
        loss["traits_lost"] = unit.traits
        unit.erase("traits")
    return loss


static func _set_missing(unit: Dictionary, lacking: Array) -> void:
    lacking.sort()
    if lacking.is_empty():
        unit.erase("missing")
    else:
        unit["missing"] = lacking


## The traits unit `index` may be awarded now; none if it did not fight or was wiped out.
func open_traits(index: int) -> Array[String]:
    if stage != Stage.AWARD or index not in report.standing:
        return []
    return CampaignTraits.open_traits(entry(index), units[index], number + 1)


func award(index: int, trait_id: String) -> bool:
    if index < 0 or index >= units.size() or trait_id not in open_traits(index):
        return false
    units[index].get_or_add("traits", []).append(trait_id)
    stage = Stage.OFFER
    return true


func offers() -> Array[Dictionary]:
    return CampaignRules.offers_for(faction, number, units)


## Takes the squad at `index` of those on offer.
func take_offer(index: int) -> bool:
    if stage != Stage.OFFER or index < 0 or index >= offers().size():
        return false
    units.append(offers()[index])
    stage = Stage.REFIT
    return true


## Replaces one lost model of unit `index`, the leader first.
func replace_model(index: int) -> bool:
    if stage != Stage.REFIT or missing(index).is_empty() or not _pay(CampaignRules.model_price(entry(index))):
        return false
    _set_missing(units[index], missing(index).slice(1))
    return true


func buy_upgrade(index: int, option_id: String) -> bool:
    if stage != Stage.REFIT:
        return false
    for option in CampaignRules.upgrades_for(entry(index), units[index].get("options", [])):
        if String(option.option_id) == option_id and _pay(option.cost):
            units[index].get_or_add("options", []).append(option_id)
            return true
    return false


## Repairs a scar of unit `index`, a vehicle.
func repair_scar(index: int, scar: String) -> bool:
    if stage != Stage.REFIT or scar not in repairable(index) or not _pay(CampaignRules.REPAIR_PRICE):
        return false
    units[index].scars.erase(scar)
    if units[index].scars.is_empty():
        units[index].erase("scars")
    return true


## The scars of unit `index` that salvage can repair: a vehicle's.
func repairable(index: int) -> Array:
    return units[index].get("scars", []) if entry(index).squad.vehicle else []


func sell_piece(index: int) -> bool:
    return _give_up(index, CampaignRules.PIECE_SALVAGE)


## Gives piece `index` up as the faction wishes, which counts toward its ending.
func fulfil_wish(index: int) -> bool:
    if not _give_up(index, CampaignRules.WISH_SALVAGE):
        return false
    wishes += 1
    return true


func _give_up(index: int, price: int) -> bool:
    if stage != Stage.REFIT or index < 0 or index >= pieces.size():
        return false
    pieces.remove_at(index)
    salvage += price
    return true


func _pay(price: int) -> bool:
    if price > salvage:
        return false
    salvage -= price
    return true


## Ends the refit: basic squads make up a company that is too small, and the
## road goes on to the next match.
func move_on() -> bool:
    if stage != Stage.REFIT:
        return false
    joined_free = maxi(CampaignRules.LEAST_UNITS - units_able(), 0)
    for i in joined_free:
        units.append({"unit": CampaignRules.BASIC[faction]})
    number += 1
    stage = Stage.CHOOSE
    _bring_newest()
    return true


func to_dictionary() -> Dictionary:
    return {"faction": String(faction), "rival": String(rival), "others": others.map(func(id: StringName) -> String: return String(id)),
        "piece_sites": piece_sites, "stage": Stage.keys()[stage], "number": number, "route": route, "results": results,
        "salvage": salvage, "pieces": pieces, "brought": brought, "bearer": bearer, "wishes": wishes,
        "units": units.duplicate(true), "report": report.duplicate(true),
        "joined_free": joined_free, "commander": commander.duplicate(true)}


## The campaign `data` describes, or null if this version cannot go on with it.
static func from_dictionary(data: Variant) -> Campaign:
    if not data is Dictionary:
        return null
    # JSON has only one kind of number.
    data = _whole_numbers(data)
    for key in ["others", "piece_sites", "route", "results", "units"]:
        if not data.get(key) is Array:
            return null
    # Older saves only count the pieces.
    if data.get("pieces") is int:
        var held := []
        held.resize(clampi(data.pieces, 0, CampaignRules.MATCHES))
        held.fill(0)
        data.pieces = held
    for key in ["number", "salvage", "joined_free"]:
        if not data.get(key) is int or data[key] < 0:
            return null
    for pair in [["brought", -1], ["bearer", -1], ["wishes", 0]]:
        if not data.get_or_add(pair[0], pair[1]) is int or data[pair[0]] < pair[1]:
            return null
    if not data.get("pieces") is Array or not data.pieces.all(func(age: Variant) -> bool: return age is int and age >= 0):
        return null
    if not data.get("report") is Dictionary or not data.get("commander", {}) is Dictionary or not Stage.has(data.get("stage")):
        return null
    var ids := ArmyRules.FACTIONS.map(func(force: ForceData) -> String: return String(force.faction_id))
    var named: Array = [data.get("faction"), data.get("rival")] + data.others
    named.sort_custom(func(a: Variant, b: Variant) -> bool: return str(a) < str(b))
    ids.sort()
    if named != ids:
        return null
    var made := Campaign.new()
    made.faction = StringName(data.faction)
    made.rival = StringName(data.rival)
    for id in data.others:
        made.others.append(StringName(id))
    made.stage = Stage[data.stage]
    made.number = data.number
    made.salvage = data.salvage
    made.pieces.assign(data.pieces)
    made.brought = data.brought
    made.bearer = data.bearer
    made.wishes = data.wishes
    made.joined_free = data.joined_free
    made.report = data.report
    made.commander = data.get("commander", {})  # older saves have none
    if not _has_sense(made, data):
        return null
    made.piece_sites.assign(data.piece_sites)
    made.route.assign(data.route)
    made.results.assign(data.results)
    made.units.assign(data.units)
    return made


## Whether the lists in `data` fit each other, the road and the game's units.
static func _has_sense(made: Campaign, data: Dictionary) -> bool:
    if made.number < 1 or made.number > CampaignRules.MATCHES or data.piece_sites.size() != CampaignRules.MATCHES:
        return false
    var fought: int = made.number if made.stage in [Stage.AWARD, Stage.OFFER, Stage.REFIT, Stage.ENDED] else made.number - 1
    if data.results.size() != fought or data.route.size() != (made.number - 1 if made.stage == Stage.CHOOSE else made.number):
        return false
    for list in [data.route, data.piece_sites]:
        for i in list.size():
            if not list[i] is int or list[i] < 0 or list[i] >= CampaignRules.ROAD[i].size():
                return false
    if not data.results.all(func(result: Variant) -> bool: return result is int and absi(result) <= 1) or data.units.is_empty():
        return false
    for unit in data.units:
        if not unit is Dictionary or not unit.get("unit") is String:
            return false
        var found := CampaignRules.entry_of(made.faction, unit)
        var lacking: Variant = unit.get("missing", [])
        var taken: Variant = unit.get("options", [])
        if found == null or not lacking is Array or not taken is Array \
                or not lacking.all(func(i: Variant) -> bool: return i is int and i >= 0 and i < found.base_models()) \
                or not taken.all(func(id: Variant) -> bool: return id is String and found.option_of(id) != null) \
                or not CampaignTraits.is_list(unit.get("traits", []), CampaignTraits.TRAITS) \
                or not CampaignTraits.is_list(unit.get("scars", []), CampaignTraits.SCARS):
            return false
    if made.brought >= made.pieces.size() or made.bearer >= data.units.size() \
            or (made.bearer >= 0) != (made.brought >= 0 and ProbePieces.is_carried(made.faction)):
        return false
    if not CampaignTraits.is_list(made.commander.get("traits", []), CampaignTraits.TRAITS) \
            or not CampaignTraits.is_list(made.commander.get("scars", []), CampaignTraits.SCARS) or not made.commander.get("dead", false) is bool:
        return false
    if fought == 0:
        return true
    var report: Dictionary = made.report
    # Campaigns saved before there were traits have neither list nor sum.
    var standing: Variant = report.get("standing", null if made.stage == Stage.AWARD else [])
    if not standing is Array or not standing.all(func(i: Variant) -> bool: return i is int and i >= 0 and i < data.units.size()) \
            or not report.get("scavenged", 0) is int:
        return false
    var fate: Variant = report.get("commander", {})
    if not fate is Dictionary or not fate.get("fell", false) is bool \
            or not CampaignTraits.is_list([fate.scar] if fate.has("scar") else [], CampaignTraits.SCARS) \
            or not CampaignTraits.is_list([fate.trait] if fate.has("trait") else [], CampaignTraits.TRAITS):
        return false
    return report.get("score") is Array and report.score.size() == 2 and report.get("salvage") is int and report.get("reward") is int \
        and report.get("piece") is bool and report.get("losses") is Array and report.losses.all(func(loss: Variant) -> bool:
            return loss is Dictionary and loss.get("unit") is int and loss.unit >= 0 and loss.unit < data.units.size() \
                and loss.get("fallen") is int and loss.get("returned") is int \
                and CampaignTraits.is_list([loss.scar] if loss.has("scar") else [], CampaignTraits.SCARS) \
                and CampaignTraits.is_list(loss.get("traits_lost", []), CampaignTraits.TRAITS))


static func _whole_numbers(value: Variant) -> Variant:
    if value is float:
        return int(value)
    if value is Array:
        return value.map(_whole_numbers)
    if value is Dictionary:
        var made := {}
        for key in value:
            made[key] = _whole_numbers(value[key])
        return made
    return value
