extends RefCounted
class_name CampaignRules
## The campaign's fixed facts and sums: its road, each faction's starting troops
## and the squads on offer, prices, and who the enemy fields. Nothing here
## changes a campaign (Campaign does).
##
## Rules (approved by the project lead):
##   - Five matches against the computer on a road that branches before matches
##     2, 3 and 4. The rival's faction is met in matches 1, 3 and 5, the other two
##     factions in between. A defeat never ends the campaign.
##   - No points: a company starts with a fixed set of squads, and after each of
##     the first four matches gains one of two on offer, won or lost. All of it
##     fights in every match, with whatever models it has.
##   - Each model lost returns on a 4+. At least one of an HQ squad does, and a
##     vehicle or other single model always does, with a scar. A squad that is wiped
##     out loses its traits.
##   - After each match but the last the player awards one trait to a squad that fought and
##     was not wiped out (CampaignTraits has the traits and scars).
##   - Salvage pays for lost models, weapons, leader upgrades and the repair of a
##     vehicle's scars. It is gained after every match, more for a better result.
##   - A company with fewer than LEAST_UNITS squads able to fight gets basic ones free.
##   - The rival's force is led by its faction's commander. After a match in which the
##     commander fought and lived, or that the company lost, the commander gains a
##     trait, two at most. One who falls returns with a scar, but not from the last match.
##   - The enemy's squads are set here too, and it leaves the last one gained at home
##     if the company is short of squads.

const MATCHES := 5
const LEAST_UNITS := 3
## A lost model returns on this roll or more.
const RETURN_ROLL := 4
const SALVAGE_WIN := 90
const SALVAGE_DRAW := 75
const SALVAGE_LOSS := 60
## For winning at a site that holds no Probe piece; for selling a piece; and for giving it
## up as the faction wishes (ProbePieces.WISHES).
const SITE_SALVAGE := 30
const PIECE_SALVAGE := 30
const WISH_SALVAGE := 50
## What a squad of Scavengers brings, and what the repair of one scar costs.
const SCAVENGED := 15
const REPAIR_PRICE := 20

const FIXED := preload("res://data/scenarios/fixed_scenario.tres")
const OFFSET := preload("res://data/scenarios/offset_front.tres")
const LONG := preload("res://data/scenarios/long_front.tres")
const CORNERS := preload("res://data/scenarios/opposite_corners.tres")
const SIGNAL := preload("res://data/scenarios/dead_signal.tres")

## The sites of each match, first to last: two where the road branches.
const ROAD := [
    [{"name": "The RHI arcology", "world": "Mars", "scenario": FIXED,
        "about": "An abandoned, half-built capital. Its ruins can be seen from orbit, and gangs have been stripping it for years."}],
    [{"name": "Lastlight", "world": "Earth", "scenario": OFFSET,
        "about": "A city outside the Moon's shadow, burned by what fell from the sky."},
    {"name": "The Scoured Face", "world": "Venus", "scenario": CORNERS,
        "about": "The side of Venus that was wiped clean. The pressure is wrong here, and nobody can say why."}],
    [{"name": "The deep vaults", "world": "Luna", "scenario": SIGNAL,
        "about": "Vaults from before the collapse, far below the surface. Some of their relays still answer."},
    {"name": "The belt mines", "world": "Asteroid belt", "scenario": LONG,
        "about": "Mining machines that nobody has given an order in years. They have not stopped."}],
    [{"name": "Kaon's arks", "world": "Asteroid belt", "scenario": OFFSET,
        "about": "Habitats that shelter the plants and animals of Earth. No place for a battle."},
    {"name": "The Jovian wreck", "world": "Jupiter", "scenario": CORNERS,
        "about": "The broken superstructure around Jupiter, and whatever lives in its systems."}],
    [{"name": "The black site", "world": "Titan", "scenario": SIGNAL,
        "about": "A station on no map, as far from the war as anyone could go."}],
]

## Each faction's first squads: {"unit": UnitEntry's id, "options": ids}.
const STARTING := {
    &"tribes": [{"unit": "lone_hero", "options": ["killer"]}, {"unit": "tribal_levy"}, {"unit": "tribal_levy"}],
    &"alchemists": [{"unit": "command_squad", "options": ["surgeon", "warden"]}, {"unit": "pressure_born"}, {"unit": "chrysalids"}],
    &"hto": [{"unit": "kill_team_officer"}, {"unit": "compliance_troopers"}, {"unit": "compliance_troopers"}, {"unit": "recon_team"}],
    &"true_sons": [{"unit": "linked_cyborg"}, {"unit": "enclave_warband"}, {"unit": "dust_riders"}],
}
## The squads on offer after each of the first four matches, two at a time.
const OFFERS := {
    &"tribes": [
        [{"unit": "machine_breakers"}, {"unit": "hunters"}],
        [{"unit": "council_of_elders", "options": ["ward"]}, {"unit": "ambushers"}],
        [{"unit": "hunters"}, {"unit": "machine_breakers"}],
        [{"unit": "machine_breakers"}, {"unit": "tribal_levy"}]],
    &"alchemists": [
        [{"unit": "acid_gardeners"}, {"unit": "chrysalids"}],
        [{"unit": "armored_walker"}, {"unit": "hydroids"}],
        [{"unit": "acid_gardeners"}, {"unit": "chrysalids"}],
        [{"unit": "perfected_body"}, {"unit": "armored_walker"}]],
    &"hto": [
        [{"unit": "suppression_team"}, {"unit": "elite_iso_frame", "options": ["plasma_gun"]}],
        [{"unit": "compliance_troopers"}, {"unit": "suppression_team"}],
        [{"unit": "elite_iso_frame", "options": ["rotary_cannon"]}, {"unit": "suppression_team"}],
        [{"unit": "hto_tank"}, {"unit": "iso_frame"}]],
    # Its last second choice is the Frame passed over after match 1 (offers_for).
    &"true_sons": [
        [{"unit": "blade_frame"}, {"unit": "long_range_frame"}],
        [{"unit": "gangsters"}, {"unit": "speeder", "options": ["lance"]}],
        [{"unit": "dust_riders"}, {"unit": "enclave_warband"}],
        [{"unit": "elite_alter_frame"}, {"unit": "long_range_frame"}]],
}
## The commander of each faction as the rival, who takes the place of its first starting squad.
## One with others in the squad is its first model.
const COMMANDERS := {
    &"tribes": {"name": "Dunmore Hask", "unit": {"unit": "lone_hero", "options": ["killer"]},
        "about": "A strongman who lost his city to the falling pieces. Brave, right about the danger, and cruel."},
    &"alchemists": {"name": "Sister Calyx", "unit": {"unit": "sister_calyx"},
        "about": "A Chrysalid who chose the spider's body and loves it. Curious, courteous, and a little too interested in the piece."},
    &"hto": {"name": "Amity Voss", "title": "Coordinator", "unit": {"unit": "kill_team_officer"},
        "about": "Never raises her voice. Offers food, medicine and surrender terms before every battle, and means it."},
    &"true_sons": {"name": "Jorah Kell", "title": "the Long Rider", "unit": {"unit": "jorah_kell"},
        "about": "A Dust Rider captain who believes the relic is holy, and may defy Nilen to keep it."},
}
## Which of each two the enemy takes.
const ENEMY_PICKS := {&"tribes": [0, 0, 0, 0], &"alchemists": [1, 0, 0, 0], &"hto": [0, 0, 0, 0], &"true_sons": [0, 1, 0, 0]}
## What joins a company that has too few squads left.
const BASIC := {&"tribes": "tribal_levy", &"alchemists": "pressure_born", &"hto": "compliance_troopers", &"true_sons": "enclave_warband"}


static func entry_of(faction: StringName, unit: Dictionary) -> UnitEntry:
    return ArmyRules.entry_of(ArmyRules.faction_of(faction), unit)


## The two squads `faction` is offered after match `number`, given the units it
## has; none after the last.
static func offers_for(faction: StringName, number: int, units: Array[Dictionary]) -> Array[Dictionary]:
    var offered: Array[Dictionary] = []
    if number < MATCHES:
        offered.assign(OFFERS[faction][number - 1].duplicate(true))
        if faction == &"true_sons" and number == MATCHES - 1 \
                and units.any(func(unit: Dictionary) -> bool: return unit.unit == "long_range_frame"):
            offered[1] = {"unit": "blade_frame"}
    return offered


static func salvage_for(result: int) -> int:
    return SALVAGE_WIN if result > 0 else SALVAGE_LOSS if result < 0 else SALVAGE_DRAW


## Salvage for one lost model of `entry`: half what one costs in the army
## builder, rounded up.
static func model_price(entry: UnitEntry) -> int:
    return ceili(entry.base_cost / (2.0 * entry.base_models()))


## The weapons and upgrades a squad with the options `taken` may still buy, each
## for its cost in the army builder.
static func upgrades_for(entry: UnitEntry, taken: Array) -> Array[UnitOption]:
    var counts := {}
    for id_text: String in taken:
        var option := entry.option_of(id_text)
        counts[option.kind] = counts.get(option.kind, 0) + 1
    return entry.options.filter(func(option: UnitOption) -> bool:
        match option.kind:
            UnitOption.Kind.SPECIAL:
                return counts.get(option.kind, 0) < entry.most_specials(entry.base_models())
            UnitOption.Kind.LEADER, UnitOption.Kind.SWAP:
                return not counts.has(option.kind)
        return false)


## The squad `unit` fields: the whole one without the models in unit.missing
## (indices in the whole squad). Those left close up, so the formation has no holes.
static func squad_of(entry: UnitEntry, unit: Dictionary) -> SquadData:
    var whole := entry.squad_with(entry.base_models(), unit.get("options", []))
    var missing: Array = unit.get("missing", [])
    if missing.is_empty():
        return whole
    var made: SquadData = whole.duplicate()
    var left: Array[SquadModel] = []
    for i in whole.models.size():
        if i not in missing:
            var model: SquadModel = whole.models[i].duplicate()
            model.formation_offset = whole.models[left.size()].formation_offset
            left.append(model)
    made.models = left
    return made


## The units `faction` fields as the enemy in match `number` against a company
## with `units_able` squads able to fight. `commander` is the rival's (commander_unit), or
## empty for any other enemy.
static func enemy_units(faction: StringName, number: int, units_able: int, company: StringName, commander := {}) -> Array[Dictionary]:
    var units: Array[Dictionary] = []
    units.assign(STARTING[faction].duplicate(true))
    for i in number - 1:
        units.append(offers_for(faction, i + 1, units)[ENEMY_PICKS[faction][i]])
    if number > 1 and units_able < STARTING[company].size() + number - 1:
        units.pop_back()
    if commander:
        units[0] = commander
    return units


## The unit that `rival`'s commander is or leads, with the `marks` they have: {"traits",
## "scars"}, either left out if empty.
static func commander_unit(rival: StringName, marks: Dictionary) -> Dictionary:
    var unit: Dictionary = COMMANDERS[rival].unit.duplicate(true)
    unit["name"] = COMMANDERS[rival].name
    for kind in ["traits", "scars"]:
        if marks.has(kind):
            unit[kind] = marks[kind]
    return unit


## "Coordinator Amity Voss", "Jorah Kell, the Long Rider".
static func commander_title(rival: StringName) -> String:
    var who: Dictionary = COMMANDERS[rival]
    var title: String = who.get("title", "")
    if title.begins_with("the "):
        return "%s, %s" % [who.name, title]
    return ("%s %s" % [title, who.name]).strip_edges()


## The deployment entries that give `units` to `player`. Those without a model
## left are out. Each keeps the number of its place among all of its kind. `faces_rival`:
## they are to fight the rival's faction.
static func entries_for(faction: StringName, units: Array[Dictionary], player: int, faces_rival := false) -> Array[ForceEntry]:
    var made: Array[ForceEntry] = []
    for i in units.size():
        var squad := CampaignTraits.apply(squad_of(entry_of(faction, units[i]), units[i]), units[i], faces_rival)
        if squad.models.is_empty():
            continue
        var entry := ForceEntry.new()
        entry.squad = squad
        if units[i].has("name"):
            entry.squad = squad.duplicate()
            entry.squad.is_named = true
        entry.player = player
        entry.squad_id = squad_id_of(units, i, player)
        entry.display_name = name_of(faction, units, i)
        made.append(entry)
    return made


static func squad_id_of(units: Array[Dictionary], index: int, player: int) -> StringName:
    return StringName("p%d_%s_%d" % [player, units[index].unit, _number_of(units, index)])


## "Tribal Levy 2", or without a number if it is the only one; a commander's own name.
static func name_of(faction: StringName, units: Array[Dictionary], index: int) -> String:
    if units[index].has("name"):
        return units[index].name
    var title := entry_of(faction, units[index]).squad.display_name
    var alike := units.filter(func(unit: Dictionary) -> bool: return unit.unit == units[index].unit).size()
    return title if alike == 1 else "%s %d" % [title, _number_of(units, index)]


static func _number_of(units: Array[Dictionary], index: int) -> int:
    return units.slice(0, index + 1).filter(func(unit: Dictionary) -> bool: return unit.unit == units[index].unit).size()
