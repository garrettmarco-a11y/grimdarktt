extends SceneTree
## Plays whole campaigns with the computer in both seats and writes one line of
## data per campaign, then a short summary. See README.md in this folder.
##
##   godot --headless --path . -s res://tools/playtest_bot/run_campaign.gd -- --faction=hto --campaigns=5
##
## The company's choices outside the matches (road, traits, squads on offer) are random
## by seed, and it brings its newest Probe piece. In each refit it gives up pieces that have gone
## wrong as its faction wishes, replaces what it can, most depleted squad first, repairs its
## vehicles' scars and buys upgrades with what is left.
## Exits with 0 if every match finished, 1 if any did not, 2 on a bad option.

const BotMatch := preload("BotMatch.gd")

var _options := {"faction": "hto", "campaigns": "1", "seed": "1", "out": "", "tactics": "", "summarize": ""}


func _initialize() -> void:
    _main.call_deferred()


func _main() -> void:
    for argument in OS.get_cmdline_user_args():
        var parts := argument.trim_prefix("--").split("=", true, 1)
        if not _options.has(parts[0]):
            printerr("Unknown option %s" % argument)
            quit(2)
            return
        _options[parts[0]] = parts[1] if parts.size() > 1 else "yes"
    var records := []
    if _options.summarize:
        for path in _options.summarize.split(","):
            for line in FileAccess.get_file_as_string(path).split("\n", false):
                records.append(JSON.parse_string(line))
        _summarize(records)
        quit(0)
        return
    if ArmyRules.faction_of(StringName(_options.faction)) == null:
        printerr("Unknown faction %s" % _options.faction)
        quit(2)
        return
    # The match saves the campaign as it ends; the player's own stays as it is.
    CampaignStore.path = "user://bot_campaign_%d.json" % OS.get_process_id()
    var file: FileAccess = null
    if _options.out:
        DirAccess.make_dir_recursive_absolute(_options.out.get_base_dir())
        file = FileAccess.open(_options.out, FileAccess.WRITE)
    for i in int(_options.campaigns):
        var record := await _play(StringName(_options.faction), int(_options.seed) + i)
        records.append(record)
        if file:
            file.store_line(JSON.stringify(record))
            file.flush()
        print("%s, seed %d: %s %s" % [record.faction, record.seed, record.results, record.problem])
    DirAccess.remove_absolute(CampaignStore.path)
    _summarize(records)
    quit(1 if records.any(func(r: Dictionary) -> bool: return r.problem != "") else 0)


func _play(faction: StringName, campaign_seed: int) -> Dictionary:
    var random := RandomNumberGenerator.new()
    random.seed = campaign_seed
    var campaign := Campaign.begin(faction, &"", random)
    campaign.dice = DiceRoller.new(campaign_seed)
    var record := {"faction": String(faction), "rival": String(campaign.rival), "seed": campaign_seed, "problem": "",
        "results": [], "units": [], "strength": [], "enemy_units": [], "salvage": [], "free": 0, "gone": 0, "fallen": 0,
        "traits": [], "scars": [], "traits_lost": 0, "repairs": 0, "commander": [], "ages": [], "piece_uses": {}, "wishes": 0}
    while campaign.stage != Campaign.Stage.ENDED:
        campaign.choose_site(random.randi() % campaign.sites().size())
        record.ages.append(campaign.pieces[campaign.brought] if campaign.brought >= 0 else -1)
        record.units.append(campaign.units_able())
        record.strength.append(snappedf(_share_left(campaign), 0.01))
        record.enemy_units.append(campaign.enemy_force(campaign.route[-1]).size())
        record.salvage.append(campaign.salvage)
        var bot_match := BotMatch.new()
        bot_match.tactics = _options.tactics != ""
        bot_match.before_start = func(game: Main) -> void:
            game.campaign = campaign
            campaign.fill_seats(game.seats)
            game.seats.set_seat(TurnManager.PLAYER_ONE, SeatSettings.Seat.PERSON)
            game.seats.set_seat(TurnManager.PLAYER_TWO, SeatSettings.Seat.PERSON)
        # Any two factions: the campaign's forces take their place.
        var played: Dictionary = await bot_match.play(self, campaign.site().scenario, campaign.site().name, "objective",
            "objective", campaign_seed * 10 + campaign.number, false, [SeatSettings.Force.TRIBES, SeatSettings.Force.HTO])
        if played.status != "finished" or campaign.stage == Campaign.Stage.FIGHT:
            record.problem = "match %d: %s" % [campaign.number, played.problem if played.problem else "no result"]
            return record
        for loss in campaign.report.losses:
            record.fallen += loss.fallen
            record.gone += loss.fallen - loss.returned
            record.traits_lost += loss.get("traits_lost", []).size()
            if loss.has("scar"):
                record.scars.append(loss.scar)
        for use: String in played.stats.abilities if played.get("stats") else {}:
            if use.begins_with("Probe piece"):
                record.piece_uses[use] = record.piece_uses.get(use, 0) + played.stats.abilities[use]
        record.commander.append(campaign.report.commander)
        if campaign.stage == Campaign.Stage.AWARD:
            record.traits.append(_award(campaign, random))
        if campaign.stage == Campaign.Stage.OFFER:
            campaign.take_offer(random.randi() % 2)
            record.repairs += _refit(campaign)
            campaign.move_on()
            record.free += campaign.joined_free
    record.results = campaign.results
    record.wishes = campaign.wishes
    return record


## The share of the company's models that are fit to fight.
func _share_left(campaign: Campaign) -> float:
    var left := 0
    var whole := 0
    for i in campaign.units.size():
        left += campaign.strength(i)
        whole += campaign.entry(i).base_models()
    return float(left) / whole


## Awards a random trait to a random squad that may have one. Returns the trait.
func _award(campaign: Campaign, random: RandomNumberGenerator) -> String:
    var able := range(campaign.units.size()).filter(func(i: int) -> bool: return not campaign.open_traits(i).is_empty())
    var index: int = able[random.randi() % able.size()]
    var traits := campaign.open_traits(index)
    var chosen := traits[random.randi() % traits.size()]
    campaign.award(index, chosen)
    return chosen


## Returns how many scars it repaired.
func _refit(campaign: Campaign) -> int:
    for i in range(campaign.pieces.size() - 1, -1, -1):
        if campaign.pieces[i] >= ProbePieces.Stage.WRONG:
            campaign.fulfil_wish(i)
    var order := range(campaign.units.size())
    order.sort_custom(func(a: int, b: int) -> bool:
        return float(campaign.strength(a)) / campaign.entry(a).base_models() < float(campaign.strength(b)) / campaign.entry(b).base_models())
    for i in order:
        while campaign.replace_model(i):
            pass
    var repairs := 0
    for i in campaign.units.size():
        for scar: String in campaign.repairable(i).duplicate():
            repairs += 1 if campaign.repair_scar(i, scar) else 0
    for i in campaign.units.size():
        for option in CampaignRules.upgrades_for(campaign.entry(i), campaign.units[i].get("options", [])):
            campaign.buy_upgrade(i, option.option_id)
    return repairs


func _summarize(records: Array) -> void:
    var played := records.filter(func(r: Dictionary) -> bool: return r.problem == "")
    print("%d campaigns, %d stuck or failed" % [records.size(), records.size() - played.size()])
    var groups := {"all": played}
    for record in played:
        groups.get_or_add(record.faction, []).append(record)
    for group in groups:
        var list: Array = groups[group]
        if list.is_empty():
            continue
        print("%s (%d)" % [group, list.size()])
        for i in CampaignRules.MATCHES:
            var wins := list.filter(func(r: Dictionary) -> bool: return r.results[i] > 0).size()
            var draws := list.filter(func(r: Dictionary) -> bool: return r.results[i] == 0).size()
            var mean := func(key: String) -> float:
                return list.reduce(func(sum: float, r: Dictionary) -> float: return sum + r[key][i], 0.0) / list.size()
            print("  match %d: won %d, drawn %d, lost %d; %.1f squads at %d%% against %.1f; %d salvage kept" % [i + 1, wins, draws,
                list.size() - wins - draws, mean.call("units"), roundi(100 * mean.call("strength")), mean.call("enemy_units"), mean.call("salvage")])
        var sum := func(key: String) -> int:
            return list.reduce(func(total: int, r: Dictionary) -> int: return total + (r[key].size() if r[key] is Array else int(r[key])), 0)
        print("  %d scars, %d repaired; %d traits awarded, %d lost" % [sum.call("scars"), sum.call("repairs"), sum.call("traits"), sum.call("traits_lost")])
        var fell := [0, 2, 4].map(func(i: int) -> int:
            return list.filter(func(r: Dictionary) -> bool: return r.get("commander", []) and r.commander[i].fell).size())
        print("  the rival's commander fell in %d, %d and %d of the matches 1, 3 and 5" % fell)
        for result in [1, 0, -1]:
            var after := list.filter(func(r: Dictionary) -> bool: return r.results[0] == result)
            print("  match 1 %s: %d of %d won match 5, %d drew it" % [["drawn", "won", "lost"][result], after.filter(func(r: Dictionary) -> bool:
                return r.results[4] > 0).size(), after.size(), after.filter(func(r: Dictionary) -> bool: return r.results[4] == 0).size()])
