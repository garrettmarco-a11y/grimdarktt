# Grimdark TT — Game Design Document

| | |
|---|---|
| **Version** | 0.80 |
| **Status** | Consolidated design baseline (living document) |
| **Last updated** | January 2, 2027 |
| **Engine** | Godot 4.7.2 |
| **Repository** | `garrettmarco-a11y/grimdarktt` |

This is the canonical, living design document for Grimdark TT. It records the
approved rules and decisions, and how far each is implemented. See the
[README](../README.md) for how to run the project and its tests.

**How to read this document**

- Each section carries a status:
  - **Implemented**: present in the code on `main` and covered by the test suite.
  - **Designed, not implemented**: approved but not yet built.
  - **Undecided**: still to be designed.
- **Implementation notes** record details the code defines more precisely than the
  design text, such as tie-breaks and tolerances. They describe current behaviour
  and do not change the approved rules.
- Open design questions, ideas kept for later and ideas decided against are listed in
  [section 16](#16-remaining-design-and-development-work).
- [Revision history](#revision-history) is at the end.

Contents:

1. [Game Overview](#1-game-overview)
2. [Battlefield and Spatial Model](#2-battlefield-and-spatial-model)
3. [Model and Weapon Statistics](#3-model-and-weapon-statistics)
4. [Turn and Activation Structure](#4-turn-and-activation-structure)
5. [Movement](#5-movement)
6. [Shooting](#6-shooting)
7. [Morale](#7-morale)
8. [Terrain, Line of Sight, and Cover](#8-terrain-line-of-sight-and-cover)
9. [Charge and Engagement](#9-charge-and-engagement)
10. [Assault](#10-assault)
11. [Consolidation](#11-consolidation)
12. [Objectives and Victory Conditions](#12-objectives-and-victory-conditions)
13. [User Interface](#13-user-interface)
14. [Technical Architecture and Testing](#14-technical-architecture-and-testing)
15. [Implementation Status](#15-implementation-status)
16. [Remaining Design and Development Work](#16-remaining-design-and-development-work)
17. [Roadmap](#17-roadmap)

---

## 1. Game Overview

Grimdark TT is a 2D, top-down tactical miniatures wargame. It uses a continuous
battlefield and squad-based alternating activation. Individual models keep
their own positions and take part in movement and combat individually.

The game is being developed in Godot and is playable from deployment to the final
result, by two people at one computer or against the computer:

- five scenarios: the Fixed Scenario, Offset Front, Long Front, Opposite Corners and Dead Signal ([section 12](#12-objectives-and-victory-conditions));
- four factions, each with infantry, heroes and vehicles ([section 3](#faction-forces));
- armies built from points and slots, or ready-made ones ([Army building](#army-building)).

What is not built yet is in [section 16](#16-remaining-design-and-development-work).

Core design priorities:

- Squad-level activation with model-level positioning and combat.
- Clear, deterministic rules.
- A continuous battlefield rather than a movement grid.
- Separation of authoritative game state from visual presentation.
- Testable rules and predictable phase progression.

### Setting

The game takes place in the Wyrd Star setting, which comes from the project's lore
master. It is the Sol system, roughly a century after the Shattering:

- A human and AGI government, the Hegemony, woke the sun into a mind. A Probe from a
  distant star broke that mind, destroyed the ruling AGI and shattered itself.
- Its electromagnetic wave crippled electronics across the inner system. Populations fell
  to the millions, and trade between the worlds collapsed.
- Warlords, surviving AGI and isolated communities now fight over what still works.

The tone is salvage, isolation and broken machines. The exact year is left open.

| Faction | Who they are | How they play |
|---|---|---|
| Tribes of the Last Earth | Luddites who were right about the machines | Numbers, hammers and heroes |
| Venusian Alchemists | Bodies remade for a ruined world | Tough and short-ranged; they adapt when hurt |
| HTO Remnant | The Hegemony's security arm, without a Hegemony | Few and well armored; they rely on their commander |
| True Sons of Aries | Martian clans learning to be a nation | Fast raiders and hero machines |

"HTO Remnant", "Tribes of the Last Earth" and most unit names were invented for this game.
The factions' names, units and rules here are approved; other proposals in the lore
master's handoff are not.

## 2. Battlefield and Spatial Model

**Status: Implemented.**

- The initial battlefield is 48 × 32 game units, with the origin at the top-left.
- Coordinates are continuous 2D. The grid drawn on the battlefield is a visual
  aid only and never constrains movement or positioning.
- Each model has a circular base, except the driven vehicles. Standard bases have a
  radius of 0.5 game units; some models use larger bases (the Support Squad's are 0.75).
- Driven vehicles (tanks, transports and speeders) stand on their
  [hull](#hulls-of-the-driven-vehicles): a box with rounded corners that turns with them.
  Wherever these rules speak of a model's base or its edge, a hull counts the same way.
- Models may not overlap. Exact base-to-base contact is legal.
- Board boundaries and impassable terrain must respect the full base footprint.
- Individual model positions are authoritative.
- Models on foot and enemy vehicles do not block line of sight. A squad's own side's
  vehicles do.

*Implementation notes:*

- **Base radius:** 0.5 is the default (`SquadModel.base_radius`); a model definition
  can override it, as the Support Squad's larger bases (radius 0.75) do.
- **Footprints:** every distance from an edge goes through one class, `Footprint`
  (`scripts/movement/`), for circles and hulls alike. `SquadModel.hull_size` makes a hull;
  its `base_radius` is then the radius of the corners.
- **Contact tolerance:** a tolerance of 0.00001 game units only absorbs
  floating-point rounding in overlap checks.
- **Engagement contact:** bases count as in contact for engagements when their edges
  are at most 0.001 apart.
- **Board size:** set by the scenario (`ScenarioData.board_size`); the fixed
  scenario uses 48 × 32.
- **Starting layout:** validated before the game starts. An invalid layout (bases
  off the board, overlapping each other, or overlapping impassable terrain) is
  rejected whole and the game does not start.

### Distance conventions

Different rules measure distance differently. These are design rules:

| What is measured | How |
|---|---|
| Shooting range | Base edge to base edge: the shortest distance between the firing model's base and the nearest target model's base. |
| Line of sight | A line between model centres; only terrain line-of-sight geometry and the shooter's own side's vehicles obstruct it. |
| Base contact (engagements) | Bases touching, edge to edge. |
| Charge reach (M + 6) and each charging model's target | Base edge to base edge. |
| Assault support (1.0) and cohesion (1.0) | Base edge to base edge, between models of the same squad. |
| Distance from the enemy after a move (1.0) | Base edge to base edge, between each model of the moving squad and every enemy model. |
| Objective presence | Any part of a model's base within the objective's control radius. |
| Movement, charge, fall-back and consolidation distance | Along the path of the model's centre. |

## 3. Model and Weapon Statistics

**Status: Implemented.** The profiles below are starting values, not yet
balance-tested.

Model profiles use:

- **M:** Movement.
- **Q:** Quality, used for hit rolls.
- **T:** Toughness.
- **W:** Wounds.
- **Ld:** Leadership.
- **Armor Save:** the model's armor save target.

Weapon profiles use:

- **S:** Strength.
- **AP:** Armor penetration.
- **A:** Number of attacks.
- **Range:** Maximum shooting distance.
- **D:** Damage, the wounds each unsaved hit takes ([section 6](#6-shooting)).
  It is 1 unless a weapon says otherwise.

A model may carry several ranged weapons. Each time its squad shoots it fires
only one of them, chosen by the player for the whole squad
([section 6](#6-shooting)).

**Squad leader (sergeant).** The first model of a squad is its sergeant. While
the sergeant is alive it adds +1 to the squad's Leadership. If the sergeant is
removed, the next surviving model becomes the leader, as movement anchor, under
the movement rules, but the +1 is lost for the rest of the game.

### Fixed forces

**Status: Implemented.** This is the Standard force, three squads. It is the **test
army**: a player can pick it on the scenario-selection screen, in place of a faction,
to try out new vehicles. Faction players field armies instead
([Army building](#army-building)). Automated tests and the playtest bot also keep this
force as a baseline.

**The test army.** Each player who picks it may add any of a transport, a tank, a speeder and an
armored walker, one of each, and chooses the speeder's gun. It costs no points and
ignores the match size. The factions have transports of their own ([below](#the-factions-transports)); HTO also has a tank and the True Sons a speeder.

| Squad | Models | M | Q | T | W | Sv | Ld | Weapons |
|---|---|---|---|---|---|---|---|---|
| Line Squad | 10 | 6 | 5+ | 3 | 1 | 5+ | 5 (6 with sergeant) | Standard rifle; Combat blade |
| Assault Squad | 5 | 8 | 4+ | 3 | 1 | 6+ | 5 (6 with sergeant) | Pistol; Heavy combat blade |
| Support Squad | 3, larger bases | 4 | 4+ | 3 | 2 | 5+ | 5 (6 with sergeant) | Heavy weapon or Support rifle; Combat blade |

All three squads have base Leadership 5, and their sergeant adds 1 while it is
alive. The Line Squad's ten models and the Assault Squad's Leadership were
reconciled with the approved unit decisions in version 0.18. That was a
force-profile reconciliation, not a balance pass.

| Weapon | Range | S | AP | Attacks |
|---|---|---|---|---|
| Standard rifle | 18 | 3 | 0 | Assault 1 |
| Pistol | 12 | 3 | 0 | Pistol 1 |
| Support rifle | 24 | 3 | 0 | Assault 2 |
| Heavy weapon | 30 | 5 | -1 | Heavy 3 |
| Combat blade (Line) | Melee | 3 | 0 | Melee 1 |
| Heavy combat blade | Melee | 4 | -1 | Melee 1 |
| Combat blade (Support) | Melee | 3 | 0 | Melee 2 |

- The **Line Squad** is ordinary human infantry with basic training, a
  serviceable firearm and flak armor.
- The **Assault Squad** is fast, lightly protected close-combat infantry.
- Each **Support Squad** model is a two-person weapons team on a larger base:
  three physical models (not six), each with two wounds, carrying both the Heavy
  weapon and the Support rifle.

*Implementation notes:*

- **Profiles:** each squad has one profile (`UnitProfile`) for all its models. A
  model may override its armor save individually.
- **Sergeant bonus:** stored per model (`SquadModel.leadership_bonus`, 1 on each
  squad's first model). A squad's Leadership is its profile's plus the largest
  bonus among its living models.
- **Weapons:**
  - A model has a main ranged weapon (`weapon`), any alternates
    (`alternate_weapons`) and one melee weapon. A weapon with range 0 is not a
    ranged weapon.
  - **AP convention:** the force sheet's AP -1 is stored as `armor_piercing = 1`,
    which worsens the save by one.
  - **Weapon types:** a gun's type is in its data (`WeaponProfile.type`); the rules
    are [below](#weapon-types). This test force keeps its old guns: only its Heavy
    weapon and its vehicles' guns have a type, and the words in the Attacks column
    above are attack counts. The Heavy combat blade is a melee weapon, not a Heavy one.
- **Data:** the squads are `data/forces/*.tres`, their weapons are
  `data/forces/weapons/`, and the Support Squad's bases are radius 0.75 (1.5
  across).
- **Earlier placeholders:** the two placeholder squads (`data/squads/`) and their
  weapons (`data/weapons/`) remain for the test suite.

### Weapon types

**Status: Implemented.** Approved on December 31, 2026 and January 1, 2027.

Every gun of the factions has one of four types, and each type has one rule. The type and
the range belong to the weapon. A type has a standard range for new weapons to start from,
which any weapon may depart from. Melee weapons have no type rule.

| Type | Standard range | Rule |
|---|---|---|
| Pistol | 12 | One more close combat attack in a round in which its squad charges or is charged |
| Assault | 18 | 1 more on the charge roll against a squad it shot this round |
| Rifle | 24 | Twice the shots within half range, but then the squad cannot charge this round |
| Heavy | 30 | 1 better to hit if its squad stood still, but the squad cannot charge this round |

| Type | Guns |
|---|---|
| Pistol | Scrap pistol, Firebombs, Wrecking charge, Dart gun, Acid spitter, Rider pistol, Street pistol |
| Assault | Scrap gun, Harpoon gun, Acid sprayer, Compliance carbine, Plasma carbine, Heavy carbine, Rotary cannon, Rider carbine, Link carbine, Scatter gun, Street gun, both Alter cannons, Hull gun, Lance, Twin repeater |
| Rifle | Hunting gun, Long rifle, Plasma gun, Clan rifle, Rail rifle, Marksman rifle, Light autogun |
| Heavy | Acid mortar, Autocannon, Suppression gun, Breach cannon, Rail cannon, Battle cannon |

- **Pistol.** Each model with a Pistol that may strike in the Assault phase makes one
  attack more, with the Pistol's Strength and AP. It is always one attack, however many
  shots the Pistol fires, and happens once a round even if the squad is charged twice. It is
  rolled with the squad's other attacks, and what adds to those (Momentum, for example)
  adds to it. Later rounds of the same fight have none.
- **Assault.** At least one model must have rolled attack dice with an Assault weapon; it
  does not have to hit. The bonus counts only against the squad shot, adds to a war drum's,
  and counts for how far away a charge may be declared. It is never more than 1.
- **Rifle.** Each model measures from its own base to the nearest model of the target squad,
  and exactly half the weapon's range counts. The player chooses single or double shots for
  the whole squad before it fires. If any model fires double, the whole squad cannot charge
  for the rest of the round; it still fights if charged.
- **Heavy.** Standing still means that no model of the squad moved in this round's Movement
  phase. Getting out of a transport is a move, and so is turning a vehicle.
- **Mixed squads.** Each model uses the rule of the gun it fires. One model's Heavy weapon or
  double shots hold the whole squad, and one Assault weapon is enough for the charge bonus.
- **Vehicles** follow the same rules, but may charge after firing Heavy weapons or double
  shots. Nothing is given up, so their Rifles always fire double within half range. A squad
  that could not charge anyway, such as one inside a transport, does the same.

### Faction forces

**Status: Implemented.** Four factions: the **Tribes of the Last Earth**, the
**Venusian Alchemists**, the **HTO Remnant** and the **True Sons of Aries**. Both
players may choose the same one. The tables give each unit at its base size;
[Army building](#army-building) says how units make up an army. The numbers of squads
in the tables are the fixed forces of earlier versions, which only tests and the
playtest bot still field. All numbers are starting values, not balance-tested.

**Tribes of the Last Earth.** Their only vehicle is the War Wagon, a transport.

| Squad | Models | M | Q | T | W | Sv | Ld | Weapons |
|---|---|---|---|---|---|---|---|---|
| Tribal Levy (two squads) | 12 | 6 | 5+ | 3 | 1 | 6+ | 6 (7 with leader) | Scrap gun; Club |
| Ambushers | 6 | 7 | 4+ | 3 | 1 | 6+ | 6 (7 with leader) | Scrap pistol; Hatchets |
| Machine-Breakers | 6 | 7 | 4+ | 3 | 1 | 6+ | 7 (8 with leader) | Breaker hammer |
| Hunters | 5 | 6 | 4+ | 3 | 1 | 6+ | 6 (7 with leader) | Hunting gun; Club |
| Lone Hero | 1 | 7 | 3+ | 4 | 4 | 5+ | 8 | Scrap gun; Chain-axe |
| Council of Elders | 3 | 6 | 4+ | 3 | 2 | 6+ | 7 (8 with leader) | Club |

| Weapon | Range | S | AP | Attacks | D |
|---|---|---|---|---|---|
| Scrap gun | 12 | 3 | 0 | 1 | 1 |
| Scrap pistol | 12 | 3 | 0 | 1 | 1 |
| Hunting gun | 24 | 4 | -1 | 1 | 1 |
| Club | Melee | 3 | 0 | 1 | 1 |
| Hatchets | Melee | 3 | 0 | 2 | 1 |
| Breaker hammer (Rending) | Melee | 6 | -2 | 1 | 2 |
| Chain-axe | Melee | 4 | -1 | 3 | 1 |
| Great hammer (Rending) | Melee | 6 | -2 | 4 | 2 |
| Leader's hammer (Rending) | Melee | 6 | -2 | 2 | 2 |
| Firebombs | 12 | 4 | 0 | 3 | 1 |
| Long rifle | 30 | 6 | -2 | 1 | 1 |
| Wrecking charge | 6 | 6 | -2 | 1 | 1 |

*Last Tribe Standing:* a Tribes squad below half strength adds 1 to its
Leadership instead of subtracting 1. Exactly half strength is not below it.

*Ambushers* are the Tribes' second Troop, chosen on January 1, 2027. They miss round 1 and
arrive along an edge as round 2 opens ([section 4](#deployment)). They have no special
weapons or leader upgrades yet.

**Venusian Alchemists.** They may bring an armored walker, and Grown Hulls as transports.

| Squad | Models | M | Q | T | W | Sv | Ld | Weapons |
|---|---|---|---|---|---|---|---|---|
| Pressure-Born | 6 | 5 | 4+ | 4 | 2 | 6+ | 6 (7 with leader) | Dart gun; Pressure claws |
| Hydroids | 5 | 6 | 4+ | 4 | 1 | 6+ | 6 (7 with leader) | Dart gun; Tendrils |
| Acid Gardeners | 3, larger bases | 5 | 4+ | 4 | 2 | 6+ | 6 (7 with leader) | Acid sprayer; Pressure claws |
| Chrysalids | 3, larger bases | 7 | 4+ | 4 | 3 | none | 6 (7 with leader) | Chrysalid limbs |
| Command Squad | 3 | 5 | 3+ | 4 | 2 | 6+ | 7 (8 with leader) | Dart gun; Pressure claws |
| Perfected Body | 1, larger base | 8 | 3+ | 5 | 5 | none | none | Great claws |

| Weapon | Range | S | AP | Attacks | D |
|---|---|---|---|---|---|
| Dart gun | 12 | 4 | 0 | 1 | 1 |
| Acid sprayer | 18 | 3 | -2 | 2 | 1 |
| Pressure claws | Melee | 4 | 0 | 1 | 1 |
| Tendrils | Melee | 4 | 0 | 2 | 1 |
| Chrysalid limbs | Melee | 5 | 0 | 3 | 1 |
| Great claws | Melee | 6 | -1 | 5 | 1 |
| Heavy claws | Melee | 5 | -1 | 3 | 1 |
| Hooked talons | Melee | 5 | -1 | 3 | 1 |
| Harpoon gun | 18 | 5 | -2 | 1 | 1 |
| Acid spitter | 12 | 3 | -2 | 2 | 1 |
| Acid mortar | 24 | 4 | -1 | 1 | 1 |

*Regrowth* (Hydroids only): as each round after the first opens, before squads arrive and
before the roll for who acts first, a squad that has lost models gets one back with all its
wounds. Places are found by the game: the free one nearest the leader, within 1 of a squad mate
and more than 1 from every enemy. The last model in the squad's order returns first, so a lost
leader returns last and then leads again. Nothing returns while the squad is Broken, inside a
transport or without room, and a destroyed squad is gone. The armor Bioadaptation gave stays.
In the campaign, models that grew back count as survivors. Hydroids are the Alchemists' second
Troop, approved on January 1, 2027; the name is a working one, and they have no upgrades.

*Bioadaptation:* when an Alchemist squad first loses a model, its armor save
improves by 1 for the rest of the match, so a squad without one gets a 6+. It
happens once, by itself, whatever removed the model, and counts from the next
attack: hits already rolled are not saved again. The Grown Hull adapts when it first loses a
wound, front and rear. The walker does not adapt.

**HTO Remnant.** Both ISO Frames are vehicles, and so are their Tank and their transport, the Armored Carrier.

| Squad | Models | M | Q | T | W | Sv | Ld | Weapons |
|---|---|---|---|---|---|---|---|---|
| Compliance Troopers (three squads) | 3 | 6 | 4+ | 3 | 1 | 4+ | 6 (7 with leader) | Compliance carbine; Shock baton |
| Recon Team | 3 | 7 | 4+ | 3 | 1 | 5+ | 6 (7 with leader) | Compliance carbine; Shock baton |
| Suppression Team | 3, larger bases | 4 | 4+ | 3 | 2 | 4+ | 6 (7 with leader) | Suppression gun; Shock baton |
| Kill-Team Officer | 3 | 6 | 3+ | 3 | 2 | 4+ | 7 (8 with leader) | Heavy carbine; Power baton (officer), Shock baton (others) |
| Elite ISO Frame | 1, base radius 1.0 | 7 | 4+ | 5 | 3 | 3+ front, 4+ rear | none | Rotary cannon or Plasma gun, chosen in the army builder; Frame fist (Stomp without it) |
| ISO Frame | 1, base radius 1.0 | 7 | 3+ | 5 | 4 | 3+ front, 4+ rear | none | Rotary cannon or Plasma gun; Frame fist (Stomp without it) |

| Weapon | Range | S | AP | Attacks | D |
|---|---|---|---|---|---|
| Compliance carbine | 18 | 3 | 0 | 2 | 1 |
| Suppression gun | 30 | 4 | -1 | 3 | 1 |
| Shock baton | Melee | 3 | 0 | 1 | 1 |
| Rotary cannon | 18 | 5 | 0 | 4 | 1 |
| Plasma gun | 24 | 6 | -3 | 1 | 2 |
| Frame fist | Melee | 5 | 0 | 3 | 1 |
| Plasma carbine | 18 | 5 | -2 | 1 | 1 |
| Marksman rifle | 30 | 4 | -2 | 1 | 1 |
| Breach cannon | 24 | 7 | -2 | 1 | 1 |
| Heavy carbine | 18 | 4 | -1 | 2 | 1 |
| Power baton | Melee | 4 | -1 | 3 | 1 |

*Hold ground:* each Compliance Trooper counts as two models for objectives
([section 12](#12-objectives-and-victory-conditions)). *Recon Teams* deploy ahead of their
zone ([section 4](#deployment)). Both rules were chosen on January 1, 2027 to help HTO hold
ground with few models.

*Command Net:* the ISO Frame and the Kill-Team Officer are commanders.

- An HTO squad adds 1 to its Leadership while any of its models is within 6 of a
  commander, base to base: for the officer, of any model of the kill team. Two in reach
  add no more than one, and one commander's reach helps the other on foot. This adds to
  the other modifiers.
- When the last commander is destroyed, every HTO squad takes an ordinary morale test in
  the next Morale phase, even if it lost nobody. A squad that also lost models takes only
  one. A Broken squad skips it. Losing one while another is left changes nothing.
- The bonus reaches neither into a transport nor out of one. An officer inside still counts
  as alive.

The ISO Frame is Agile ([below](#agile-vehicles)) and has Speed Burst. The Elite ISO
Frame is Agile and a Ruin Walker, but has neither Speed Burst nor Command Net.

**True Sons of Aries.** All four of their Frames are vehicles, and so are their Speeder and their transport, the Raider Truck.

| Squad | Models | M | Q | T | W | Sv | Ld | Weapons |
|---|---|---|---|---|---|---|---|---|
| Enclave Warband | 8 | 7 | 5+ | 3 | 1 | 5+ | 6 (7 with leader) | Clan rifle; Knife |
| Gangsters | 6 | 6 | 5+ | 3 | 1 | 6+ | 5 (6 with leader) | Street gun; Knife |
| Dust Riders (two squads) | 3, larger bases | 10 | 4+ | 3 | 2 | 5+ | 6 (7 with leader) | Rider pistol; Dust lance |
| Linked Cyborg | 1 | 7 | 3+ | 4 | 4 | 4+ | 8 | Link carbine; Cyborg fist |
| Blade Frame | 1, base radius 1.0 | 8 | 4+ | 5 | 4 | 3+ front, 4+ rear | none | Scatter gun; Great blade (Stomp without it) |
| Long-Range Frame | 1, base radius 1.0 | 8 | 4+ | 5 | 4 | 3+ front, 4+ rear | none | Rail cannon; Stomp |
| Elite Alter Frame | 1, base radius 1.0 | 8 | 4+ | 5 | 4 | 3+ front, 4+ rear | none | Light Alter cannon; Alter blade (Stomp without it) |
| Nilen's Alter Frame | 1, base radius 1.0 | 8 | 3+ | 5 | 6 | 3+ front, 4+ rear | none | Alter cannon; Alter blade (Stomp without it) |

| Weapon | Range | S | AP | Attacks | D |
|---|---|---|---|---|---|
| Clan rifle | 18 | 3 | 0 | 1 | 1 |
| Knife | Melee | 3 | 0 | 1 | 1 |
| Rider pistol | 12 | 3 | 0 | 2 | 1 |
| Dust lance | Melee | 4 | -1 | 2 | 1 |
| Alter cannon | 24 | 6 | -2 | 2 | rolled, 1 to 3 |
| Light Alter cannon | 24 | 6 | -2 | 2 | 1 |
| Alter blade | Melee | 6 | -2 | 4 | 1 |
| Rail rifle | 24 | 5 | -2 | 1 | 1 |
| Rider carbine | 18 | 4 | -1 | 1 | 1 |
| Saber | Melee | 4 | -1 | 3 | 1 |
| Street gun | 12 | 3 | 0 | 2 | 1 |
| Street pistol | 12 | 3 | 0 | 1 | 1 |
| Street blade | Melee | 3 | 0 | 2 | 1 |
| Paired blades | Melee | 3 | 0 | 3 | 1 |
| Two-hander | Melee | 6 | -2 | 3 | 1 |
| Link carbine | 18 | 4 | -1 | 2 | 1 |
| Cyborg fist | Melee | 5 | -1 | 4 | 1 |
| Scatter gun | 12 | 4 | 0 | 3 | 1 |
| Great blade | Melee | 7 | -2 | 5 | 1 |
| Rail cannon | 36 | 7 | -3 | 2 | 1 |

*Return fire* (Gangsters only): when an enemy declares a charge at them, and before the charge
roll, every model with a gun that sees a charging model fires it once, at any distance. It is
otherwise an ordinary shooting attack: the charger's owner places the wounds and its losses
count for its Morale test. It does not use up the squad's shooting, and happens at every charge
declared at it, but not while the squad is Broken, already fighting this round or in contact
with an enemy. If the shots destroy the charger there is no charge. Tactics cards for the charge
are played first; none can answer the shots.

*Gangsters* are the True Sons' second Troop, approved on January 1, 2027. The whole squad has
street guns and knives, or for no points street pistols and blades, or paired blades and no gun.

*Dust-Born:* the Warband, the Gangsters, the Dust Riders and the Linked Cyborg pay nothing extra for difficult
ground in any move, charges included. Impassable terrain still blocks them, and they gain
cover as usual. The Frames pay for difficult ground.

*Breakaway* (Nilen only): after walking out of close combat, the Alter Frame may still
shoot and charge that round. The move must end more than 1 from every enemy, as any
move, and it may charge the squad it just left. All the True Sons' Frames are Agile Ruin Walkers.

**Speed Burst** is a trait any unit may have; only the ISO Frame does. When its charge
roll is too low to reach the target, it rolls once more and the second roll stands. A
first roll of 6 is never too low.

**Rending** is a weapon rule any weapon may have; only the Tribes' three hammers do.
A natural 6 on its wound roll has AP -4 in place of the weapon's own AP. The other
wounds of the attack keep the weapon's AP, and cover helps against both.

**The armored walker setting** gives each player with the Standard force a walker. Only
tests and the playtest bot use it; on screen, the test army has its own choice.

*Implementation notes:*

- **Forces:** `SeatSettings` holds each player's choice. A faction is a `ForceData`
  (`data/forces/tribes_of_the_last_earth.tres`,
  `data/forces/venusian_alchemists.tres`); `Main.chosen_forces()` puts it in
  place of the scenario's squads for that player. Scenarios are not changed.
  Squads a force has twice are numbered ("Tribal Levy 1").
- **Rules:** `SquadData.rules` holds a `FactionRules` (`data/forces/rules/`): the
  Leadership change below half strength, and the save gained at the first loss.
  `SquadState.adapted` records that a squad has adapted. A save never gets better
  than 2+. All saves against one explosion use the armor from before it.
- **Rending:** `WeaponProfile.is_rending`; `DamageRules` gives each wound its own
  save target. Saves are rolled together, in the order of the wounds.
- **Commanders:** squads with `SquadData.is_commander`.
  `BattleState` puts the player's other squads with the same rule under them
  (`SquadState.commanders`) and marks them for a test when the last is destroyed;
  `MoraleRules.command_modifier` gives the bonus.
- **Traits:** `VehicleProfile.is_agile`, `has_breakaway` and `is_ruin_walker`,
  `SquadData.has_speed_burst`, `FactionRules.ignores_difficult_ground`.

### Army building

**Status: Implemented.** Costs were tuned with computer matches, again on January 1, 2027
with the weapon types, and stay drafts until people have played them. In 240 matches of random
500-point armies at these costs (the Dust Riders' Saber cost 10, not 5), the Tribes won 53%, HTO 52%,
the Alchemists 48% and the True Sons 47%, a draw counting half. Before, the Tribes had won 59%
of 480 with the weapon types, and 61% of 240 without them, so costs fell for the other three. No cost rose, so
a saved army that fitted its match size still does.

- **Match size:** both players share one: Small 350, Standard 500 or Large 750 points.
  An army may not cost more.
- **Slots:** every unit is an HQ, Troop, Elite or Support unit, and fills one slot of
  its type however many models it has. Each faction has its own limits.
- **Size:** a unit's base cost buys its base number of models. Each extra model costs
  more, up to the unit's most. Extra models are copies of the unit's ordinary model.
- **Special weapons:** a Troop unit may give one model a special weapon, and an Elite
  unit one for every 3 models. A Support unit swaps the weapons of all its models.
- **Leader upgrade:** a leader may take a weapon or the faction's squad bonus, not both.
  The weapon is lost with the leader; the bonus stays with the squad. HQ units have none.
- **Roles:** some HQ units must take a role, or one for each attendant.
- **Only one Nilen** in an army, one Blade Frame, one Long-Range Frame and one Tank.
- **Elite ISO Frame and Speeder:** each has one gun, chosen when it is bought, at no extra cost.
- **Units set aside:** a unit can be kept in the game without being offered. An army with one
  can't be fielded. The True Sons' Frame Crew is set aside ([below](#set-aside-the-frame-crew)),
  and so are Jorah Kell and Sister Calyx, whom only the campaign's enemy fields.
- **Transports:** a squad that fits inside at its size may be bought with its faction's
  transport ([The factions' transports](#the-factions-transports)). It costs points but fills no
  slot, and an army has at most two.
- **Legality:** an army that breaks a rule can be saved, but not fielded.

| Faction | HQ | Troop | Elite | Support |
|---|---|---|---|---|
| Tribes of the Last Earth | 1 to 2 | 2 to 5 | up to 3 | up to 1 |
| Venusian Alchemists | 1 to 2 | 1 to 3 | up to 3 | up to 2 |
| HTO Remnant | 1 to 2 | 2 to 4 | up to 2 | up to 2 |
| True Sons of Aries | 1 to 2 | 1 to 3 | up to 1 | up to 3 |

| Unit | Type | Models | Base cost | Extra model |
|---|---|---|---|---|
| Lone Hero | HQ | 1 | 80, and a role | |
| Council of Elders | HQ | 3 | 70, and a role | |
| Tribal Levy | Troop | 12 to 16 | 90 | 7 |
| Ambushers | Troop | 6 to 10 | 60 | 10 |
| Machine-Breakers | Elite | 6 to 10 | 110 | 18 |
| Hunters | Elite | 5 to 8 | 100 | 20 |
| Command Squad | HQ | 3 | 65, and two roles | |
| Perfected Body | HQ | 1 | 130 | |
| Pressure-Born | Troop | 6 to 8 | 110 | 18 |
| Hydroids | Troop | 5 to 6 | 75 | 18 |
| Chrysalids | Elite | 3 to 5 | 75 | 25 |
| Acid Gardeners | Support | 3 to 5 | 55 | 20 |
| Armored Walker (Alchemists) | Support | 1 | 130 | |
| Kill-Team Officer | HQ | 3 | 85 | |
| Elite ISO Frame | Elite | 1 | 95 | |
| ISO Frame | HQ | 1 | 140 | |
| Compliance Troopers | Troop | 3 to 5 | 60 | 19 |
| Recon Team | Troop | 3 to 5 | 45 | 14 |
| Tank | Support | 1 | 175 | |
| Suppression Team | Support | 3 to 4 | 100 | 32 |
| Linked Cyborg | HQ | 1 | 110 | |
| Blade Frame | Support | 1 | 125 | |
| Long-Range Frame | Support | 1 | 135 | |
| Elite Alter Frame | Elite | 1 | 130 | |
| Nilen's Alter Frame | HQ | 1 | 210 | |
| Enclave Warband | Troop | 8 to 12 | 95 | 11 |
| Gangsters | Troop | 6 to 10 | 55 | 11 |
| Speeder | Support | 1 | 80, with either gun | |
| Dust Riders | Support | 3 to 5 | 95 | 31 |

| Transport, bought with a squad | Faction | Cost |
|---|---|---|
| War Wagon | Tribes of the Last Earth | 70 |
| Grown Hull | Venusian Alchemists | 75 |
| Armored Carrier | HTO Remnant | 80 |
| Raider Truck | True Sons of Aries | 65 |

| Option | Units | Cost |
|---|---|---|
| Firebombs | Tribal Levy, one model | 10 |
| Wrecking charge | Machine-Breakers, one for every 3 models | 10 each |
| Long rifle | Hunters, one for every 3 models | 10 each |
| Chain-axe | Leader of a Tribal Levy or Hunters | 10 |
| Leader's hammer | Leader of Machine-Breakers | 10 |
| War drum: adds 1 to the squad's charge rolls | Tribes leaders | 15 |
| Harpoon gun | Pressure-Born, one model | 10 |
| Acid spitter | Chrysalids, one for every 3 models | 15 each |
| Acid mortars | Acid Gardeners, the whole squad | 5 |
| Hooked talons | Alchemist leaders | 10 |
| Deeper adaptation: armor improves by 2 instead of 1 | Alchemist leaders | 10 |
| Plasma carbine | Compliance Troopers or Recon Team, one model | 5 |
| Marksman rifle | Recon Team, one model, instead of the plasma carbine | 10 |
| Breach cannons | Suppression Team, the whole squad | 5 |
| Power baton | HTO leaders | 5 |
| Targeting link: the squad's shooting ignores light cover | HTO leaders | 10 |
| Rail rifle | Enclave Warband, one model | 10 |
| Rider carbines | Dust Riders, the whole squad | 15 |
| Saber | Leader of an Enclave Warband or Dust Riders | 5 |
| Street pistols and blades, or Paired blades | Gangsters, the whole squad | 0 |
| Two-hander | Leader of Gangsters | 10 |
| Momentum: adds 1 to the squad's Strength in close combat in a round when it charged | Leader of an Enclave Warband or Dust Riders | 15 |
| Killer | Lone Hero's role | 20 |
| Aura, or Strategist | Lone Hero's role | 5 |
| Ward | Council of Elders' role | 15 |
| Mark | Council of Elders' role | 5 |
| A role | Command Squad, two | 10 each |

*Implementation notes:*

- **Data:** each faction's `ForceData` lists its units (`UnitEntry`: squad, type,
  costs, sizes), its slots, and at least two ready-made armies
  (`ArmyData`) for each match size.
- **Rules:** `ArmyRules` gives an army's cost, its slots and every rule it breaks, in
  words, and turns it into deployment entries.
- **Saving:** `ArmyStore` keeps the armies in `user://armies.json`. It writes a second
  file first and then swaps it in. A file it cannot read is copied aside, and units
  it does not know are kept.
- **Formation:** extra models stand in the next places of the ranks of five
  ([section 4](#deployment)).

### HQ units and abilities

**Status: Implemented.** Unless it says otherwise, an ability reaches squads of
its own faction with a model within 6, base to base, and never vehicles. It is lost
with the last model that has it.

- **Lone Hero** takes one role:
  - *Killer:* a great hammer.
  - *Aura:* other squads in reach roll a failed charge once more, as with Speed Burst.
  - *Strategist:* once a round, two of the player's squads act back to back. The player
    asks for it on their own turn, and it counts as used only when it happens.
- **Shielding:** a Lone Hero cannot be shot while within 3 of a friendly squad of 3 or
  more models that is not a vehicle, unless no other enemy squad is closer to the
  squad that shoots. Close combat ignores this.
- **Council of Elders** takes one of two builds:
  - *Ward:* prevents the first unsaved hit of each phase on a squad in reach, the elders
    included. The whole hit is lost, whatever its Damage. That is one hit a phase for each
    council, not for each squad.
  - *Mark:* instead of shooting, the elders mark one enemy squad they see within 18. Until
    the round ends, every attack on it by its enemies needs 1 less to hit, in shooting and
    close combat. It may be fighting or shielded, but not marked already.
- **Command Squad:** a master and two attendants, each with a role. Both may have the same.
  - *Surgeon:* once a round, a squad in reach regains 1 lost wound. Lost models stay lost.
  - *Catalyst:* once a match, a squad in reach adapts at once.
  - *Warden:* heavy claws. *Sprayer:* an acid sprayer.
  - The Surgeon and the Catalyst act during their squad's activation in the Movement or
    Shooting phase, their own squad included, and not while it is Broken. The squad may
    still move or shoot.
- **Perfected Body:** a large creature without vehicle rules. It adapts when it first loses
  a wound, and takes no morale tests.
- **Kill-Team Officer:** carries Command Net ([above](#faction-forces)) for as long as any
  model of the kill team is left.
- **Linked Cyborg:** a lone hero, shielded like the Tribes'. Once a round, during its
  activation in the Movement or Shooting phase, it links to one friendly Frame within 6. For
  the rest of the round the Frame rolls each hit roll of 1 again, once, in shooting and in
  close combat. The cyborg may still move, shoot and fight. No Frame is linked twice in a
  round, and a Broken cyborg can't link.

*Implementation notes:*

- **Options:** `UnitOption`, listed by `UnitEntry.options`; `UnitEntry.squad_with` applies
  them to a copy of the squad. Armies save them by id.
- **Abilities:** `SquadModel.ability`, with the rules in `AbilityRules`. `AbilityController`
  handles what a player chooses to use. A mark is a weapon (`WeaponProfile.is_mark`), and
  `CasualtyAllocator` applies Wards.
- **Traits:** `SquadData.is_lone_hero`, `adapts_to_wounds`, `is_fearless`, `is_commander`,
  `charge_bonus`, `adaptation_bonus`, `charge_strength` and `ignores_light_cover`;
  `VehicleProfile.is_frame`.
- **Set aside:** `ForceData.set_aside`. Moving the entry back to `units` offers the unit again.

#### Set aside: the Frame Crew

An HQ unit of 3 models for 70 points: M7, Q4+, T3, W1, save 5+, Leadership 6 (7 with its
leader), Dust-Born, armed with heavy tools (melee, Strength 5, AP -1, 2 attacks). As its
activation in the Shooting phase it repairs one system of a friendly Frame within 3 that has
major damage, or gives the Frame back 1 lost wound. In 24 computer matches it made 2 repairs,
because Frames are seldom damaged. Its data, code and tests are kept.

### Vehicles: the armored walker

**Status: Implemented.** All vehicle rules are in this section. Where it says
nothing, a vehicle follows the same rules as a squad. The Alchemists
can field an armored walker as a Support unit ([Army building](#army-building)), and
the test army ([Fixed forces](#fixed-forces)) can add one. The
[tank, the speeder and the transport](#the-tank-the-speeder-and-the-transport) follow these rules except where
their own section says otherwise.

| Unit | Models | M | Q | T | W | Sv front | Sv rear | Ld | Weapons |
|---|---|---|---|---|---|---|---|---|---|
| Armored Walker | 1, base radius 1.25 | 6 | 4+ | 6 | 6 | 3+ | 5+ | none | Autocannon; Power fist (Stomp without it) |

| Weapon | Range | S | AP | Attacks | D |
|---|---|---|---|---|---|
| Autocannon | 24 | 5 | -1 | 4 | 1 |
| Power fist | Melee | 8 | -3 | 4 | 2 |
| Stomp | Melee | 6 | 0 | 2 | 1 |

These are starting numbers, not yet balance-tested.

**What belongs to the type.** The turning rate, the width of the rear zone, what
is weaker there (armor save, Toughness or both), the directions it cannot shoot
in, whether it counts as one model or as its wounds, how far its explosion
reaches and what it strikes with when it has no melee weapon left are data on
each vehicle type. The rules below give the armored walker's values; a larger
vehicle may have a larger blast.

**Ruins.** A vehicle may not enter ruins, in any move or when it is deployed, unless
its type has the *Ruin Walker* trait. Every Frame has it; the
armored walker does not. A vehicle has light cover at most
([section 8](#8-terrain-line-of-sight-and-cover)).

**Facing and turning**

- A vehicle moves only in a straight line, the way it faces. It turns first, and
  turning costs movement: 1 unit for every 45°, in proportion for smaller
  angles. Difficult terrain does not raise the cost of turning.
- It may turn on the spot without moving, and turn and move several times while
  it has movement left.
- It never slides sideways round an obstacle.
- Its rotation when it is deployed is its first facing. A vehicle starts its
  deployment facing the opponent's deployment zone: from the centre of its own
  zone towards the centre of theirs, to the nearest 15° rotation step. The
  player may rotate it before placing it, as any squad. On the
  Fixed Scenario and Offset Front, Player 1's walker starts facing 0° (towards Player 2) and
  Player 2's 180°.

**Armor zones.** The rear is the 120° behind it; the front is the other 240°.
The zone is found for each attacking model, from the centre of its base; exactly
on the line is the front. The rear has a worse save and the same Toughness.
Strikes in close combat follow the same rule.

**Shooting.** It shoots in every direction except its rear 120°. Models there
cannot be aimed at. The target squad needs at least one model in the arc of
the weapon fired, but the unsaved wounds may then go to any model of the target
squad, in the arc or not, as for any shooting
([section 6](#6-shooting)).

**System damage.** Each attack that makes it lose wounds (one squad's shooting,
or one squad's strikes) also damages one system, if it survives:

1. Roll a D6 and add 1 for every wound lost after the first (Damage beyond its
   last wound is not a wound lost): 1 to 3 is minor,
   4 or 5 is major, 6 or more is catastrophic.
2. Roll a D6 for the system: 1 or 2 legs, 3 or 4 weapons, 5 or 6 plating.

| System | Minor or major | Catastrophic |
|---|---|---|
| Legs | Half movement and half charge distance | It cannot move or charge |
| Weapons | Its hit rolls need 1 more | One weapon is destroyed |
| Plating | Both saves are 1 worse | Both saves are 2 worse |

- Minor damage recovers at the end of the round after the one in which it was
  received, so its effect can span two rounds. Major damage lasts until it is
  repaired. Catastrophic damage cannot be repaired.
- Results on the same system do not add up: the longest-lasting one applies.
- A die picks the destroyed weapon: 1 to 3 the gun, 4 to 6 the fist. A second
  catastrophic weapons result destroys the other one. A third finds nothing left
  to destroy.
- A walker that cannot move may still turn, using half its Movement.
- In close combat, system damage is rolled after the whole engagement is
  resolved.

**Destruction and explosion.** When the attack that destroys it resolves, it
still rolls the severity die as for system damage: a D6, +1 for every wound it
lost in that attack after the first. Damage beyond its last wound is not a wound
lost, so it adds nothing: a power fist hit of Damage 2 on its last wound counts
as one wound lost.

- On 6 or more it is a **catastrophic destruction**: it explodes.
- Otherwise roll another D6: on a 6 it explodes.

The explosion:

- Every other model, of both players and other vehicles included, whose base is
  wholly or partly within 3 (the vehicle type's blast radius) of the walker's
  centre takes one wound.
- Each such model takes exactly its own wound, never more: the blast has
  Damage 1. The player does not allocate them. It may save it with its own
  armor save, AP 0. Cover gives no save against it.
- A vehicle saves with the zone that faces the exploding walker's centre.
- The blast is one damaging attack on each squad it wounds. A walker that loses
  wounds to it and survives rolls system damage as usual; a walker it destroys
  rolls for its own explosion, which can set off another.
- A squad that loses models to it takes its ordinary test in the next Morale
  phase, as for shooting casualties ([section 7](#7-morale)). In the Assault
  phase that is the next round's Morale phase.
- Squads it destroys are removed as usual. The game goes on to its round limit
  even if no squad is left on either side.
- Timing: in shooting, after the attack's wounds are allocated; the attacking
  squad may be caught in the blast. In close combat, after the whole engagement
  is resolved (scored and its loss tests taken), alongside its system damage:
  the blast does not change the engagement's result.

A squad inside a destroyed transport follows
[its own rules](#the-tank-the-speeder-and-the-transport).

Reach is measured from the centre of the destroyed vehicle, whatever its shape, to any
part of the other model's base or hull.

**Repair.** In its Movement activation, a vehicle with major damage may repair
one system instead of moving. It always works. That round it cannot move, turn
or charge, but it may shoot.

**Charging and close combat**

- Its charge distance (M + D6) also pays for turning towards its target. If it
  cannot finish the turn, it turns as far as it can and stays there.
- When it is charged, it does not turn. Melee attacks need no line of sight
  and have no arc: it strikes any enemy it touches, whatever its facing, and
  never turns to do so.
- With no melee weapon left (its power fist destroyed by catastrophic weapons
  damage) it strikes with its Stomp: S 6, AP 0, 2 attacks, Damage 1.
- It may move out of close combat in its Movement activation. Enemy models still
  block it, and that round it cannot shoot or charge. The move must end more
  than 1 from every enemy model, as any move ([section 5](#5-movement)). With
  half movement it therefore cannot leave while it faces the enemy it touches:
  it has to turn away first and leave in a later round.
- Turning on the spot and repairing are not moves: it may do either while in
  contact with an enemy or within 1 of one, and stays where it is.
- Consolidation pays for turning out of its 2 units; leg damage does not shorten
  them. A walker that cannot move does not consolidate.

**Morale.** It takes no morale tests and is never Shaken or Broken.

**Numbers.** It counts as as many models as it has wounds left, for objectives
and for outnumbering in close combat. Each wound it loses there counts as one
model lost. Sections [10](#10-assault) and
[12](#12-objectives-and-victory-conditions) state these rules for every model.

#### Agile vehicles

Every Frame is Agile:

- Turning costs no movement. They move in any direction and keep their facing.
- They may turn at any point in their Movement activation, even with no movement
  left, so the activation lasts until the player ends it.
- When they charge or consolidate, they turn to face their target.
- Their armor zones and the rear they cannot shoot into still apply. One that has
  turned cannot repair that round, as any vehicle.

Everything else is as the armored walker: system damage, repair, the explosion, the
Stomp, no morale tests, and counting as its remaining wounds.

#### The tank, the speeder and the transport

**Status: Implemented.** Approved on December 31, 2026. These three are the test army's;
the factions' own [transports](#the-factions-transports), tank and speeder are built on them.
The numbers are starting points.

| Unit | Hull | M | Q | T | W | Sv front | Sv rear | Turns per 1 M | Blast | Weapons |
|---|---|---|---|---|---|---|---|---|---|---|
| Tank | 4.0 × 2.5 | 5 | 4+ | 7 | 8 | 2+ | 5+ | 45° | 4 | Battle cannon and Hull gun; Tank ram |
| Speeder | 2.5 × 1.3 | 12 | 4+ | 5 | 4 | 4+ | 5+ | 90° | 2 | Lance or Twin repeater; Speeder ram |
| Transport | 3.5 × 2.1 | 8 | 4+ | 6 | 6 | 4+ | 5+ | 45° | 3 | Light autogun; Transport ram |

| Weapon | Range | S | AP | Attacks | D | Fires |
|---|---|---|---|---|---|---|
| Battle cannon (tank's turret) | 30 | 8 | -3 | 2 | 3 | All round |
| Hull gun (tank) | 18 | 4 | 0 | 4 | 1 | Front 120° only |
| Lance (speeder, against vehicles) | 12 | 7 | -3 | 2 | 2 | All but the rear 120° |
| Twin repeater (speeder, against infantry) | 18 | 3 | 0 | 6 | 1 | All but the rear 120° |
| Light autogun (transport) | 24 | 4 | 0 | 3 | 1 | All but the rear 120° |
| Tank ram | Melee | 8 | -2 | 4 | 2 | |
| Speeder ram | Melee | 5 | 0 | 2 | 1 | |
| Transport ram | Melee | 6 | -1 | 3 | 1 | |
| Hull and crew (all three) | Melee | 4 | 0 | 2 | 1 | |

- **Ramming.** Each strikes with its ram in the round in which it made a successful
  charge. In any other round it strikes with its Hull and crew. Neither can be
  destroyed. All three may drive out of close combat, as the walker walks out.
- **Reversing.** All three may drive straight backward at double cost: each unit costs 2, and
  4 in difficult terrain. To back up to a place that is not straight behind it, it first
  turns its rear that way, at the usual cost. A charge never goes backward. The armored
  walker and the Frames cannot reverse.
- **Hover (speeder).** Low terrain, which is craters, scrubland, rough ground and barricades,
  does not slow it. It passes over models and vehicles of either side, in a move, a turn or a
  charge, at no extra cost. It may not end on one, and a move must still end more than 1 from
  enemies. So enemies beside it cannot hold it, and it can charge over a screen if there is
  room to stop against its target. Ruins and solid blocks stop it, as they stop the tank and
  the transport. Hover is a trait that any vehicle type can have.
- **The speeder's gun** is chosen before the match.
- **The tank's two guns** both fire in its Shooting activation, in either order, each at
  a target of its own. They are two separate attacks, so each can damage a vehicle's
  system. Its activation ends once the gun left has nothing it can hit; the player may
  also end it sooner.
- **System damage.** What the walker calls legs is their drive. A catastrophic weapons
  result on the tank destroys the turret gun on 1 to 3 and the hull gun on 4 to 6. The
  speeder and the transport lose their only gun.

**The transport carries one squad** of up to 10 models. A model on a base larger than a
line trooper's (radius 0.5) takes 2 places, so a Support Squad takes 6. Vehicles do not
get in. Distances are measured from the transport's edge to the model's edge.

- **Getting in.** In its Movement activation, before or after it moves, a squad gets in if
  every model is within 3 of the transport. That ends its activation. It cannot get in
  while it is Broken, while an enemy touches the transport, or in the round it got out.
- **Starting inside.** A squad may start the match inside. The two are placed together, as
  one placement.
- **Getting out.** A squad gets out in its own Movement activation; choosing to stay inside
  uses that activation up. The player points at a place, and the game puts every model
  within 3 of the transport, in cohesion and more than 1 from every enemy model. If they do
  not all fit, the squad stays inside.
  - If the transport has not moved this round, the squad then acts normally: it may move,
    shoot and charge.
  - If it has moved, the squad may shoot, but not move further or charge. Turning and
    repairing count as moving.
- **Inside**, a squad cannot be shot, charged or hit by an explosion, does not count for
  objectives, uses no abilities and does not shoot. It still takes its Morale tests.
- **Open Top** is a trait of a vehicle type: the whole squad inside may shoot, in any
  direction, with ranges measured from the transport's edge. It cannot while the transport
  is in close combat or has left it this round. The basic transport does not have the
  trait; the Tribes' War Wagon and the True Sons' Raider Truck do.
- **When it is destroyed**, roll a D6 for each model inside: for every 4 or more its side
  loses one model, the leader last. The rest get out as above, on the side away from the
  nearest enemy, and a model without room is lost. The survivors cannot shoot or charge for
  the rest of the round, and the losses count for the next Morale test. If the wreck
  explodes after an ordinary severity roll, the blast does not hit them. A catastrophic
  destruction kills everyone inside.

#### Hulls of the driven vehicles

**Status: Implemented.** Approved on December 31, 2026. Walkers, Frames and infantry keep their
round bases.

| Vehicle | Length × width | Corner radius |
|---|---|---|
| Tank, HTO's Tank | 4.0 × 2.5 | 0.5 |
| Transport and the factions' four | 3.5 × 2.1 | 0.4 |
| Speeder, the True Sons' Speeder | 2.5 × 1.3 | 0.3 |

- **From the hull's nearest edge:** shooting range, contact, the distance to keep from enemies,
  objectives, and getting in and out of a transport.
- **From its centre:** front and rear armor, the arcs of its guns, line of sight and cover, and
  the reach of its own explosion. Another vehicle is caught in a blast if any part of its hull
  is within reach.
- **Driving:** the whole hull must fit all along the path, forward or in reverse. When it is
  placed, the whole hull must be on the battlefield and in the deployment zone.
- **Turning:** a turn stops at whatever the hull touches: an enemy, a friendly vehicle,
  impassable terrain or the edge of the battlefield. It pays only for the angle it turned.
  - On the spot, it turns as far as it can. A move that needs a turn it cannot finish is
    refused before it starts.
  - It stops just short of an enemy it is not touching: turning alone never starts close
    combat. Turning out of contact with every enemy counts as driving out of the combat.
  - The hull may swing through friendly models on foot, but not end on one. With Hover it
    swings over everyone.
- **Charging:** if anything but the target stops the turn, the vehicle stays there and the
  charge fails. If its hull meets the target while it turns, the charge succeeds.
- **Held by troops:** enemies touching a vehicle can stop it turning. It must then drive
  straight ahead or reverse, and if both ways are blocked it is stuck.

#### The factions' transports

**Status: Implemented.** Approved on December 31, 2026. Each is the transport above, but with
Toughness 5 and 4 wounds, and with one strength of its own. Names, numbers and costs are drafts.
Garrett lowered both on December 31, 2026, because the computer's matches had destroyed only 7 of
384 transports at Toughness 6 with 6 wounds. With the lower numbers it was 22 of 192.

| Unit | Faction | M | Sv front | Sv rear | Strength of its own |
|---|---|---|---|---|---|
| War Wagon | Tribes of the Last Earth | 8 | 4+ | 5+ | Open Top |
| Grown Hull | Venusian Alchemists | 8 | 4+ | 5+ | Both saves improve by 1 once it first loses a wound |
| Armored Carrier | HTO Remnant | 7 | 3+ | 5+ | Its front armor |
| Raider Truck | True Sons of Aries | 10 | 5+ | 5+ | Open Top, and its speed |

- Any friendly squad that fits may ride in one, whoever bought it. Starting inside is a choice.
- A Recon Team never rides in one, and can't be bought with one.
- A Tribal Levy never fits, nor does an Enclave Warband of more than 10 models.
- The Elders' Ward does not prevent losses inside a destroyed transport. A squad with
  Bioadaptation that loses a model there adapts as usual. Dust-Born helps squads on foot, not
  the truck they ride in.

**HTO's Tank** is the tank above with a front save of 3+ instead of 2+. An army has one at
most. **The True Sons' Speeder** is the speeder above, its gun chosen in the army builder. Both
are Support units.

*Implementation notes:*

- **The factions' transports:** `ForceData.transport` is what a squad may be bought with, and
  `ArmyData` marks the unit that buys one (`"transport": true`). `ArmyRules.transport_problem`
  says why a squad may not. In the match each is a unit of its own, listed after the squads.
- **Transport:** `data/forces/transport.tres`, with `VehicleProfile.capacity` and
  `is_open_top`. `TransportRules` (`scripts/transport/`) holds the rules and arranges the
  models that get out; `TransportController` carries out the orders. `BattleState.embark`
  and `disembark` move a squad off and onto the battlefield: `get_squads` leaves out the
  squads inside, `get_all_squads` includes them. `SquadState.exit` records how a squad got
  out this round.
- **Tank and speeder:** `data/forces/tank.tres`, `speeder_hunter.tres` and
  `speeder_harasser.tres`. Their traits are `VehicleProfile.can_reverse`, `hovers`,
  `fires_every_gun`, `ram_weapon` and `drive_name`, and `WeaponProfile.front_arc_degrees`
  for the hull gun. `TerrainPiece.is_low` marks the ground a hovering vehicle ignores;
  `TerrainMap.vehicle_view` gives each kind of vehicle its own view of the terrain.
  `ShootingController` keeps the tank's activation open for its second gun, and
  `SquadState.fired_guns` records what it has fired.
- **Hulls:** `HullTurn` (`scripts/vehicles/`) finds how far a hull can turn and what stops it.
  `MovementController.possible_turn` gives it to the buttons, the preview and the computer,
  which is offered only turns that are possible.
- **Data:** `SquadData.vehicle` holds the type (`VehicleProfile`); it is empty
  for every other squad. The walker is `data/forces/armored_walker.tres`.
- **Rules:** `VehicleRules` (turning, zones, saves), `SystemDamageRules` (the
  rolls), `VehicleSystems` (each system's damage and how long it lasts) and
  `ExplosionRules` (the roll when it is destroyed, and the blast), all in
  `scripts/vehicles/`. `VehicleProfile.blast_radius` is the blast's reach and
  `VehicleProfile.fallback_melee_weapon` the Stomp
  (`data/forces/weapons/stomp.tres`). The `CasualtyAllocator` rolls for a
  destroyed vehicle and removes the squads its blast destroys; in close combat
  the `EngagementController` asks it to once the engagement is scored. `Main` adds the
  vehicles of a test army (`SeatSettings.test_vehicles`), and walkers when
  `SeatSettings.armored_walkers` is set, to the scenario's forces; the scenarios are not
  changed.

## 4. Turn and Activation Structure

**Status: Implemented.**

The phase sequence of each round is:

1. Movement
2. Shooting
3. Morale
4. Charge
5. Assault
6. Consolidation

Squads are the activation unit. Individual models move and fight according to
their own positions and eligibility.

**Who acts first.** At the start of every round, including round 1,
each player rolls a D6. The higher roll has priority: that player acts first for
the whole round. Equal rolls are rolled again. Nothing modifies the roll, and the
winner may not choose to go second.

Squads engaged in combat (committed to an engagement this round, or in base
contact with an enemy now) may not activate in the Movement, Shooting or
Charge phase. One exception: a Broken squad blocked only by engagement may
still take its Movement activation to attempt its ordinary rally
([section 7](#7-morale)). The exception allows the rally test and nothing else:
no Movement, Shooting or Charge action.

A squad that begins the Movement phase engaged and is freed during it, for
example because the Broken enemy it was fighting falls back, may activate in
that same phase. The activation is its own: no other squad loses one.

The initial scenario uses a five-round limit. The round limit is configurable.

### Deployment

**Status: Implemented.** Before round 1, the players deploy their forces:

- Player 2 deploys first; then the players alternate, placing one squad at a
  time. A player with nothing left to place is skipped.
- A player may place any of their remaining squads.
- A squad is placed with its sergeant at the chosen point and its other models in
  their formation around it.
- Every model's whole base must lie inside the player's deployment zone and on
  the battlefield. Normal base collision and impassable terrain apply.
- All squads must be placed before round 1 begins. No squad may activate during
  deployment.
- **Forward deployment:** a Recon Team may also be placed up to 8 ahead of its zone, towards
  the opponent's, or both ways where the armies start in corners. It stays out of the
  opponent's zone; nothing else keeps it from the enemy.
- **Arriving later:** Ambushers are not deployed and take no part in round 1. Round 2 opens,
  before the roll for who acts first, with their players placing them, in turns as in
  deployment. Every model must be wholly within 4 of one edge of the battlefield, outside the
  opponent's deployment zone and more than 9 from every enemy model, base to base. They then
  act normally in round 2, charging included. A squad with nowhere to stand comes a round later.
- Once deployment is complete, round 1 begins with the roll for
  priority, so nobody knows who acts first while placing squads.

*Implementation notes:*

- **Phase types:**
  - Movement, Shooting and Charge are activation phases: the players alternate
    squad activations, starting with the priority player, and a player with no
    activations left is skipped.
  - Morale, Assault and Consolidation are automatic procedure phases with no
    squad activations. Morale resolves its ordinary tests at once
    ([section 7](#7-morale)) and the game moves on to Charge.
- **Priority:** rolled once per round, before the Movement phase, and held for
  every phase of that round. How many squads each player has does not matter. If
  the priority player has no squad able to act in a phase, the other player acts.
- **Phase eligibility:** Movement and Shooting: every squad on the battlefield.
  Charge: only squads that may declare a charge (see
  [section 9](#9-charge-and-engagement)). No squad activates in Morale.
- **Engaged squads:** a waiting squad that becomes restricted mid-phase (for
  example by being charged) loses its activation. The rally exception applies
  only in the Movement phase, to a Broken squad that has not yet attempted its
  rally this turn.
- **No enemies left to charge:** if a charge destroys the last enemy squad, the
  squads still waiting to activate in the Charge phase lose their activations,
  so the phase ends.
- **Empty phases:** a phase with no eligible activations passes at once. At most one
  new round starts within such a chain, and the next starts on the following frame.
  This holds even when no squad of either side is left (for example after an
  explosion): the empty rounds pass to the round limit and the game ends as
  usual. Only without a round limit (in tests) does an empty battlefield stop
  the phases.
- **Round limit:** the scenario sets it (`ScenarioData.round_limit`) and it must be
  a positive integer. An invalid limit stops the game starting.
- **Deployment mechanics:**
  - The game's turn state stays "not started" throughout deployment, so the
    existing activation rules refuse every activation.
  - Each squad uses its formation as defined in its data.
  - **Formation rotation:** before placing, the deploying player may rotate
    the squad's whole formation about its centre (the mean of its models'
    slots) in 15° steps: Q/E turn it 15° counter-clockwise/clockwise,
    Shift+Q/Shift+E 90°, and the "Your move" box has the same four buttons.
    Every model keeps its position relative to the others, and a full turn
    returns every model exactly. Unrotated, the sergeant stands at the chosen
    point. Each player has their own rotation, which starts facing the
    opponent's zone (`DeploymentRules.default_steps`), so 0° for Player 1 and
    180° for Player 2 where the zones are the short ends, 90° and 270° on Long Front, and 30°
    and 210° on Opposite Corners. It carries over to their next squad.
    Player 2's formation is turned, not mirrored. Rotating is always allowed:
    models it takes out of the zone, off the board, onto another model or onto
    impassable terrain are drawn red (the squad's other models amber), and the
    placement is refused until they are clear. The preview shows the facing as
    an arrow from the formation's centre.
  - **Facing:** each placed squad, or one that starts inside a transport,
    stores the rotation as its facing (`SquadState.facing_degrees`, clockwise
    on screen from +x, the way an unrotated front rank faces). For ordinary
    squads it has no combat effect. Movement reads it only to keep the squad's
    deployed orientation ([section 5](#5-movement)), and no move changes it. A
    vehicle's facing matters, and it turns as it moves
    ([section 3](#vehicles-the-armored-walker)).
  - **Vehicle rotation:** each player also has a rotation for vehicles, which
    applies, and which the rotation keys change, while a vehicle is in hand. It
    starts facing the opponent's zone in the same way and carries over to the
    player's next vehicle; the formation rotation is left as it was. The
    computer tries that facing for half of its sampled placements of a vehicle.
  - **Small-base formation (5×N):** squads of small-based models (base radius
    0.5) stand in ranks five wide, with as many ranks as they need: five models
    form one rank of five, ten form two ranks of five, fifteen three. Within a
    rank the models stand 1.2 apart (bases 0.2 apart, well inside cohesion),
    the sergeant in the middle, then ±1.2 and ±2.4 along y. Each further rank
    stands 1.2 behind the one before it along −x. `FormationRules.ranks_of_five`
    gives the offsets, and the force data uses them: the Assault Squad is one
    rank of five and the Line Squad two ranks of five. The Support Squad's
    larger bases keep their own three-model column. Units grown in the army
    builder follow the same ranks, larger bases with the same gap between them.
  - **Line Squad placement:** the formation spans y ±2.9 and x −1.7 to +0.5
    around the sergeant, so the sergeant can be placed between y 2.9 and 29.1,
    and between x 41.7 and 47.5 in Player 2's zone (1.7 and 7.5 in Player 1's).
    Elsewhere a trooper's base would leave the board or its zone, and the
    placement preview draws that trooper red.
  - **Formation and cohesion are different things.** The formation is only the
    preferred arrangement: where models are deployed and the slots followers
    head for when the squad moves. Models may end anywhere around it.
    Cohesion is the enforced rule ([section 5](#5-movement)).
  - **Terrain in a zone:** terrain may stand in a deployment zone. A squad may be
    placed on any of it that it could enter: not on a solid block, and a vehicle
    without Ruin Walker not in ruins ([section 8](#8-terrain-line-of-sight-and-cover)).
  - **The computer's order:** it places the squad that needs most room first. When
    its army would nearly fill the zone, it packs squads along it from one end, so
    that the last still fits.
- **Terminology:** this document uses *round* throughout, and so does the
  screen.

### Tactics cards

**Status: Implemented.**

Each player secretly picks a few cards before the match and plays each once.

- **Picking:** after the armies are chosen and before anything is deployed. Each player takes up
  to three cards, at most one of each type, free of points, from 13: the ten base cards, the card
  of the scenario being played and the two of their faction. With two people at one screen they
  pick one after the other, and a cover page comes before each player's cards. Rematch asks for
  new picks.
- **The setting:** "Tactics cards" on the scenario screen turns them on or off for both players.
  It starts on. Off, a match plays as it did before them.
- **Playing:** a card can be played only at its own moment, and is offered only then. Playing it
  uses no activation. Its owner may always keep it for later. When both players could play a card
  at the same moment, the one who acts first this round decides first.
- **What the other player sees:** nothing until a card is played. Then both see the card, its
  squad and its effect, and the report keeps it. Cards never played are shown when the match ends.
- **Limits:** no card works on a squad inside a transport. Effects add to other bonuses and
  penalties. No die is rolled again twice.

Base cards, for everyone:

| Type | Card | When | Effect |
|---|---|---|---|
| Movement | Forced March | A squad on foot starts its move | It rolls 3 to 6 and may move that much further. This round it cannot charge, and shoots only Assault weapons |
| Movement | Field Repairs | A vehicle repairs major damage | It may still move, turn and charge this round |
| Shooting | Concentrated Fire | Before a squad shoots | It rolls its misses again, once |
| Shooting | Weak Spot | Before a squad shoots at a vehicle | If the vehicle loses wounds, add 1 to the system damage roll, or 2 if any model that fired was behind it |
| Morale | Hold the Line | A squad fails a test in the Morale phase | It passes instead |
| Morale | Rally Cry | After the tests in the Morale phase | One Shaken squad becomes Steady, or one Broken squad becomes Shaken |
| Close Combat | All-Out Charge | Before a squad declares a charge | Add 3 to its charge roll, which also counts for how far away it can declare |
| Close Combat | Press the Advantage | In Consolidation, after a squad wins a combat | It moves up to 5 instead of 2 |
| Defense | Smoke | The enemy chooses a squad on foot as a shooting target | Shots at it need 1 more to hit until the phase ends |
| Defense | Brace | The enemy declares a charge on a squad | The charging squad needs 1 more to hit in close combat this round |

Scenario cards, for both players of that scenario. A squad is at an objective when any of its
models is inside the circle:

| Scenario | Type | Card | When | Effect |
|---|---|---|---|---|
| Fixed Scenario | Morale | Stand Your Ground | After the tests in the Morale phase | Choose a squad at an objective. It cannot become Broken by losing a close combat this round |
| Offset Front | Movement | Through the Gaps | A squad on foot starts its move | Difficult ground costs it nothing extra this move |
| Long Front | Shooting | Opening Volley | In round 1, before a squad shoots | Its guns reach 6 further. Half range for Rifles does not change |
| Opposite Corners | Close Combat | Storm the Objective | A charge roll is too low to reach an enemy at an objective | Roll again and add 2. The new result stands |
| Dead Signal | Morale | Scramble the Relays | In the Morale phase, except in the last round | Choose one relay due to score next round. A random relay that was not due replaces it |

Faction cards:

| Faction | Type | Card | When | Effect |
|---|---|---|---|---|
| Tribes | Close Combat | Ancestors' Fury | Before strikes are rolled, for a squad below half strength | Each of its models that can strike makes one more attack |
| Tribes | Defense | Snares | An enemy declares a charge on a squad | Take 2 to 6 off the charge distance, or 1 to 3 if the charged squad is below half strength |
| Alchemists | Close Combat | Caustic Blood | After strikes, for a squad that lost models | Roll a die for each model lost. Each 4+ is a wound on an enemy squad it fought; armor can save. Who won does not change |
| Alchemists | Morale | Hardened Shells | After the tests in the Morale phase, for a squad that has adapted | Its save is 1 better, to 2+ at best, until the next round ends |
| HTO Remnant | Shooting | Crossfire Grid | After a squad shoots an enemy squad | The next HTO squad to shoot that enemy this phase needs 1 less to hit |
| HTO Remnant | Morale | Command Override | After the tests in the Morale phase | Every Shaken HTO squad within 8 of a commander becomes Steady |
| True Sons | Movement | Alter Surge | A Frame starts its move | It ignores minor and major system damage until the round ends |
| True Sons | Shooting | Hit and Run | After a squad shoots | It moves up to half its Movement, ignoring difficult ground. It cannot charge this round |

*Implementation notes:*

- Hold the Line is offered once all of the phase's tests are rolled, for a squad that became Shaken.
- Concentrated Fire and Weak Spot are made ready first and can be taken back. They count as played
  when the shot is ordered, and cover that one shot order: one gun of a vehicle that fires several.
  Weak Spot stays in hand if the squad then shoots a squad on foot. All-Out Charge works the same
  way and counts as played when the charge is declared.
- With Press the Advantage, only models still touching an enemy after Broken squads have fallen
  back stay where they are. The card is not offered when no enemy of that combat is left.
- Getting out of a transport counts as a move, so Forced March cannot follow it. Marking an enemy
  is not shooting. Smoke does not add up with itself.
- Scramble the Relays never makes a pair the scenario rules out, nor this round's pair again.
- Storm the Objective comes before the squad's own second roll (Speed Burst, an Aura) and takes
  its place. It is offered only if a 6 would be enough.
- Opening Volley is made ready like Concentrated Fire, but covers every gun a vehicle fires in
  that activation.
- Crossfire Grid and Hit and Run need at least one shot fired. Crossfire Grid helps another squad
  than the one that played it, for one shot order.
- Hit and Run is for vehicles too, unless they cannot move or have repaired themselves this round.
  The squad may move in several steps, ends more than 1 from every enemy as always, and does not
  shoot again.
- Alter Surge also covers minor and major damage the Frame takes later in the round. Nothing is
  repaired: what has not run out counts again next round.
- Caustic Blood comes after the combat is scored and its morale tests are taken. A squad that was wiped
  out may still use it. A Ward can stop its first wound. Its losses cause no morale test.
- With Stand Your Ground the squad still takes the test, but failing it does nothing.
- Through the Gaps is not offered to a squad that ignores difficult ground already.
- With two people at one screen, each player is asked whether to play a Morale, Close Combat or (after
  a shot) Shooting card whenever a card of that type would have a use, even if they hold none, unless
  the cards they have already played rule it out, so that the question gives nothing
  away. Their card buttons are behind the cover page too. The question for a Defense card comes
  only when one can be played, so that pause can be noticed.
- `TacticsController` (`scripts/tactics/`) holds the picks and asks the questions. The phase
  controllers hand it the rest of their work, which it carries out once the answer is in.

## 5. Movement

**Status: Implemented.**

Movement is squad-activated but model-resolved.

The squad leader is the movement anchor. Other models try to keep formation
around the leader using formation slots, and each living model keeps its own
position.

Movement must respect:

- Enemy models, friendly vehicles and models of the same squad as obstacles.
  Models of other friendly squads on foot may be passed through (see below).
- Impassable terrain, which for most vehicles includes ruins
  ([section 8](#8-terrain-line-of-sight-and-cover)).
- Board boundaries.
- Each model's available movement allowance.
- Difficult terrain.

**Friendly squads:** a model may move through models of its player's other
squads on foot, in every kind of move (voluntary, charge, fall-back and consolidation),
but may never end a move overlapping one. A model that cannot get clear stops at
that friendly model, or slides round it, as at any other base. Passing through
costs nothing extra. In a move order, a follower whose place in the formation is
taken by a friendly model goes to free ground beside it, so that the squad is
not held back. Enemy models and friendly vehicles (walkers and Frames included)
always block, except for a vehicle with Hover, which passes over everyone.

**Keeping clear of the enemy:** a move in the Movement phase may not end with
any model of the squad within 1.0 game unit of an enemy model, edge to edge.
Every model must end more than 1.0 away. Models may pass closer during the
move; enemy models still block. A squad that is already that close may stay
where it is, but any move it makes must end clear. Only charges
([section 9](#9-charge-and-engagement)) and consolidation
([section 11](#11-consolidation)) bring models into close combat. Fall-back
moves and deployment are not affected.

Difficult terrain doubles movement cost. Overlapping difficult terrain does not
stack. Movement cost is calculated along the path actually travelled,
including multiple movement legs.

Shaken models have their movement allowance halved.

Formation movement is deliberately limited. Followers step toward the
formation's slots, which keep the squad's deployed orientation. Followers
may slide once around an obstruction, and then stop if blocked. In a voluntary
move, three bounded measures reduce congestion within those limits (see the implementation notes): followers are matched to the
nearest slots, a blocked model may take a few fixed detour steps that bring
it closer, and a model blocked only by moving squad-mates waits for them.
This is not general-purpose pathfinding, and models never teleport.

Cohesion is measured as a connected chain of squad members, with a maximum
edge-to-edge gap of 1.0 game unit. A single model is always in cohesion.

A voluntary move may not break cohesion. A squad in cohesion when the order is
given is still in cohesion when the move ends: a model whose next step would
leave the chain waits, or stops short, instead. A squad already out of
cohesion may close up but may not spread further apart. Being out of cohesion
imposes no other penalty.

If the squad leader is removed, the next surviving model in the original model
order becomes the leader. The anchor transfers and formation offsets are
rebased, while surviving models keep their world positions.

*Implementation notes:*

- **Allowance:** every model's allowance for the turn is the squad profile's M.
- **Steps:** models move together in steps of at most 0.2 game units, in a fixed
  front-to-back order with ties broken by model ID. Paths are swept continuously.
- **Order validation:** a move order is checked for the leader: its whole base must
  stay on the battlefield, its straight path must not overlap impassable
  terrain or an enemy model, and it may not end on another squad's model or
  within 1.0 of an enemy model.
- **Ending clear of the enemy:** the move is then planned in full, and refused
  if any model would end too close to an enemy model. That includes a model
  that does not move. The HUD says "Must end more than 1 from the enemy", and a
  drag preview draws a red ring where each such model would end. A gap of
  1.001 or less counts as too close (1.0 plus a 0.001 tolerance, as cohesion
  counts a gap of 1.001 as linked). So exactly 1.0 is refused however rounding
  falls, and 1.01 is allowed. Every ordinary move order goes through this
  check: clicks, drags and the computer opponent's moves
  (`MovementController.check_move`).
- **Places taken by friendly models (move orders only):** `SquadMover._clear_slots` looks, in
  rings up to 4 units round each follower's taken slot, for the nearest place that is within
  that model's own movement, off every base and slot, more than 1.0 from enemies and
  linked to the squad. If one of them finds none, all keep their own slots and the next
  rule decides.
- **Passing through friendly squads:** the move is first worked out as if the
  player's other squads were not there. If models end on some of their models,
  each such model has those, and only those, put in its way, and the whole move
  is worked out again, until no model ends on one. During the move bases may
  cross; the finished layout never has an overlap. Cohesion holds throughout, so
  a squad whose rear cannot get clear may be held back with it.
- **Formation slots:** the formation's slots are each living model's slot
  relative to the current leader's slot, turned to the squad's facing
  (`SquadMover.formation_offset`) and placed at the leader's destination. A
  squad rotated at deployment therefore keeps that orientation when it moves.
  A player cannot rotate a squad during movement; only vehicles turn. The leader always takes its own slot. In a voluntary move
  (`SquadMover.assign_slots`), the followers are matched to the other slots so
  that the total of the squared distances they travel is least (Hungarian
  algorithm; ties keep the lower model ID on the earlier slot). A squad
  already standing in its formation that simply moves keeps every model's own
  slot, because a pure translation is the unique best match. A squad out of
  formation (after a charge, casualties or a turn) no longer sends models
  across one another's paths. Charges, fall-back and consolidation are
  unchanged.
- **Congestion handling (voluntary moves only):**
  - **Why squads congested:** each model headed for its own slot, so a squad
    out of formation crossed itself, and models that arrived first walled off
    the rest. Any model that could not progress, by its straight step or its
    one slide, stopped for good, even when its way was blocked only by a
    squad-mate that was about to move. Models behind it then piled up, and
    the leader, which may not slide, stopped behind its own squad-mates.
  - **Detours:** a model whose straight step and slide are both blocked tries
    steps turned 30°, 60° and 85° to either side, and takes the one that
    brings it closest to its slot, if any brings it strictly closer. So detours
    never go back and forth, and every detour step is an ordinary step:
    obstacles, terrain, the board edge, allowance, path cost and cohesion all
    apply. A detour step never snaps onto the target.
  - **The leader** may detour only round its own squad-mates; its ordered line
    was checked against everything else.
  - **Waiting:** a model blocked only by squad-mates that are still moving
    waits for them instead of stopping. The move ends when no model can make
    progress.
  - **Cohesion first:** a model held back by cohesion never detours; it waits,
    as before.
  - **Slides:** a slide never snaps onto the target, as that jump was not
    checked. This holds in every movement procedure, not only voluntary moves:
    in fall-back a follower whose target lay just inside contact with a base
    beside its line could be snapped onto it, overlapping that base by up to
    about 0.002; it now stops in contact, short of its target. Charges and
    consolidation aim at enemy model centres, which a slide never comes within
    a step of, so their movement is unchanged.
- **Cohesion during movement (`SquadMover`):**
  - The solver measures a squad's *cohesion deficit*: the total amount by which
    the links of the shortest chain joining every model exceed 1.0. It is zero
    exactly when the squad is in cohesion.
  - The limit is the deficit when the order is given, computed over every
    living model, moving or not. Every step of every model is kept within it
    along its whole length, so cohesion holds throughout the move, not only
    at its end. (The deficit can rise and fall again within one step, as a
    model's nearest links change, so checking only where a step ends is not
    enough. Each step is instead checked against fixed spanning trees, whose
    total is convex along a straight step, so a tree within the limit at
    both ends of a part of the step is within it all along that part.) A squad in
    cohesion therefore stays in cohesion; a squad out of cohesion may improve
    during the order but never ends it worse than it began.
  - A step that would exceed the limit is shortened to the furthest point that
    does not. A model held back this way waits rather than stopping, and
    continues once the rest of the squad catches up; the leader may wait for
    the squad too. A model blocked by terrain, another model or the board edge
    still stops, and the others then stop at the edge of cohesion with it.
  - The move ends when no model can make progress; the squad keeps its
    remaining allowance for further legs. Path cost, difficult terrain and
    Shaken halving are unchanged: a model pays only for the path it actually
    travels.
  - The order is reported as falling short, with "held back to keep cohesion"
    when cohesion stopped a model.
  - Only voluntary moves enforce cohesion. Charges, fall-back moves,
    consolidation and casualties can still leave a squad out of cohesion, and
    the next voluntary move may then close it up.
  - **Limitations:**
    - Obstruction handling is local: one slide and a few detour steps, each of
      which must bring the model closer to its slot. A slot behind or under
      another squad, or behind a cluster of enemy bases that cannot be passed
      without first moving away, is not reached. Such a model stops in
      contact, and cohesion may then hold its squad-mates near it. A squad
      can therefore still stop short of where a player could arrange it by
      hand.
    - A model that has reached its slot does not step aside for a squad-mate.
    - Slot matching ignores obstacles: it can give a model a slot that
      another squad or terrain makes unreachable.
    - The leader is not rerouted round enemy squads or terrain.
    - The step check is conservative. It accepts a part of a step only when one
      of a few fixed spanning trees covers it, so it may stop a model a little
      earlier than the furthest position that would in theory keep cohesion.
      The next step checks again from there.
    - A squad out of cohesion is not moved back together automatically.
    - Formations are not mirrored for Player 2, by decision; they start turned
      to face Player 1's zone instead. Each player may rotate their own (see
      section 4's deployment notes).
- **Drag orders (interface behaviour, not a rule):**
  - **Starting a drag:** in the Movement phase the player drags from a model of
    the squad they had selected *before* pressing. The press only selects, as a
    click does, and a press that moves less than a few pixels stays a click.
  - **Destination:** the squad moves by the drag's offset: the leader's
    destination is where it stands plus (release point − press point).
  - **Preview:** while dragging, the battlefield shows every model's path and
    projected base, and the leader's remaining range. Releasing would move the
    squad exactly there. An invalid destination, or a squad that cannot move
    now, shows a red line and cross, and the HUD gives the reason. The preview
    is the same validation and the same SquadMover plan as the order itself,
    computed without changing anything.
  - **Release:** the move is checked again. A refused move activates nothing.
    Otherwise a squad that has not activated is activated through the
    ordinary activation path, then the order is given through the ordinary
    move order.
  - **Further legs:** the squad may take more legs while movement remains.
    End activation finishes it early. When a drag leaves it with no movement,
    its activation ends by itself; click orders keep their existing behaviour
    and never end the activation.
  - **Broken squads:** a drag does not activate a Broken squad that has not yet
    tried to rally this turn. Its activation takes the rally test first, which
    can halve its movement or make it fall back, so no preview could show the
    move. The player activates it with the button, then drags.
  - **Cancelling:** a right-click during the drag cancels it, and that
    right-click is not also taken as an order. A selection or phase change,
    the squad leaving or the game ending also clear the preview.
  - **Double-click:** a double-click now takes effect on its release, and not at
    all if the press became a drag.
  - **Click orders:** right-click move orders still work as before.

## 6. Shooting

**Status: Implemented.**

Shooting is resolved at the model level within a squad activation.

- Friendly fire is prohibited.
- Models in a currently engaged connected group cannot be selected as shooting
  targets.
- A squad that was committed to an engagement earlier in the round but is no
  longer physically engaged may be shot.
- Models on foot and enemy vehicles do not block line of sight. A squad's own side's
  vehicles do.

Each model fires one ranged weapon per shot. For a squad whose models carry
more than one, the player chooses the weapon before shooting, and every model
carrying it fires it; a model without it fires its main weapon.

A hit succeeds when the D6 result is equal to or greater than the shooter's
Quality. A natural 1 is not an automatic hit failure. A Heavy weapon whose squad stood
still needs 1 less.

A Rifle may fire twice its shots at a target within half its range
([weapon types](#weapon-types)). If at least one model could, the player chooses between
double and single shots before the squad fires.

Wounds are resolved using the Strength-versus-Toughness table:

| Strength | Required roll |
|---|---:|
| Strength at least twice Toughness | 2+ |
| Strength greater than Toughness | 3+ |
| Strength equal to Toughness | 4+ |
| Strength lower than Toughness | 5+ |
| Strength no greater than half Toughness | 6+ |

A natural 1 fails.

Armor saves use the model's armor save, modified by weapon AP and, against
shooting, by cover. A natural 1 fails. Against a Rending weapon, a wound rolled on a natural 6 has AP -4
([section 3](#faction-forces)). A target worse than 6+ receives no save, except that
cover may grant a 6+ save to an otherwise unarmored model.

Each unsaved wound is one unsaved hit on a model. It takes as many wounds from
that model as the weapon's Damage, which is 1 for most weapons. Models are
removed when they reach zero wounds.

**Damage.** A weapon has a fixed Damage, or, for a few special
weapons, rolls it:

- A rolled Damage is 1 to 3: a D6 for each unsaved hit, where 1 or 2 gives 1, 3
  or 4 gives 2, and 5 or 6 gives 3.
- All of an attack's Damage dice are rolled together, after every save and before
  the defender allocates anything. The hits are allocated in the order rolled.
- Damage beyond the model's remaining wounds is lost. One hit never harms two
  models.
- The Tribes' three hammers, the Plasma gun, the Lance, the Power fist and the Tank ram
  have Damage 2, and the Battle cannon 3. The Alter cannon rolls its Damage. Every other
  weapon has 1.

The defender allocates unsaved wounds to living models in the target squad. The
model receiving a wound does not have to be the model that was hit, and does
not need to be in the attacker's range or line of sight, nor in a firing
vehicle's arc.

**Sequential allocation.** Within a single damage resolution:
- The defender chooses which living model receives the first unsaved wound.
- Once a model has received a wound, every further unsaved wound of that
  resolution goes to it until it is destroyed.
- When it is destroyed, the defender chooses another living model for the
  remaining wounds, and the same rule applies to that model.
- Nothing spills over beyond a model's remaining wounds.

A damage resolution is one attack's unsaved wounds: one shooting order, or one
squad's strike in an assault. Nothing carries over between resolutions. A model
that survived an earlier resolution with wounds remaining is a free choice again
in the next one. With one-wound models every wound removes a model, so the
defender's choice is effectively unchanged.

If the leader is removed, leader succession follows the movement rules above.
A squad with no living models is removed.

Non-assault casualties can trigger an ordinary morale test.

*Implementation notes:*

- **Firing models:** each model is checked on its own. A model without a ranged
  weapon, out of range, or without line of sight to an in-range target model adds
  no shots, but never stops the rest of the squad firing.
- **Range:** weapon range is measured base edge to base edge, to the nearest living
  model of the target squad. A target exactly at the weapon's range is in range.
  Line of sight is traced between model centres (see the distance conventions in
  [section 2](#2-battlefield-and-spatial-model)).
- **Valid targets:** a target squad may be chosen only if at least one living firing
  model has line of sight to one of its living models. The target rings in the
  Shooting phase use the same check as an actual order. Each model's
  in-range or out-of-range result, shown in the shot report (counted by reason
  when the shot hits nothing), comes from the same
  authoritative range calculation.
- **Target feedback (display only):** each offered target's ring shows whether the
  shot would actually reach it. The rings never change which orders are accepted:
  an order at an out-of-range target is still accepted and still spends the
  activation. Each living firing model is judged as an actual shot judges it,
  with the squad's selected weapon if it carries it, otherwise its main weapon:
  - **Full ring:** at least one model can fire at the target (in range, with line
    of sight).
  - **Faint dashed ring:** no model can fire, but at least one is held back only
    by range.
  - **No ring:** no model can fire for any other reason, such as blocked line of
    sight or no usable ranged weapon. Friendly, engaged and unseen squads also
    get no ring, as before.
- **Refused orders:** an order refused for target reasons (friendly, engaged, not
  visible) does not spend the activation. An accepted order always resolves and
  spends the activation, even if no model can fire.
- **Shot report (interface behaviour, not a rule):** every shot is summarised in
  a few lines read from its resolved model results. The dice themselves, and
  the numbers they needed, are beside it in the results box
  ([section 13](#13-user-interface)).
  - **No shots fired:** if no model fired, the report says so and counts the
    models by reason, most common first. For example: "No shots fired — 2 no
    line of sight, 1 out of range".
  - **Shots fired, no hits:** if models fired but every roll missed, the report
    gives the number of shots, for example "No hits — 5 shots missed". It adds
    the hit target and how many models fired, with the reasons any could not.
  - **At least one hit:** the report gives the hit target, how many models
    fired (with the reasons any could not, as above), the attack and wound
    totals, the casualties and the target's state. It does not list each
    model; the full report of a close combat does.
- **Shooting interaction (interface behaviour, not a rule):**
  - **Implicit activation:** with one of their squads selected, the player
    right-clicks an enemy squad. If that squad has not yet activated, the click
    activates it through the ordinary activation checks (player, phase,
    eligibility, engagement, activation history), then orders the shot. A
    refused activation fires nothing and changes nothing. While a squad is
    active it is always the one that fires. Selecting a squad never activates
    it.
  - **Out-of-range confirmation:** a target that no model could hit from
    where it stands (out of range, or otherwise unable to fire) is only marked
    by the first click: a heavy solid ring and a prompt. Nothing is activated
    or spent yet. A second right-click on the same target confirms: the squad
    activates if needed, and the shot is ordered and spends the activation as
    before.
  - **Choosing single or double shots:** if the squad could fire double shots and would
    give up a charge for them, the first click only marks the target and asks. A
    second click on it fires double shots, and two buttons under the prompt fire
    either. The prompt and the button both say that double shots give up the charge.
  - **Cancelling a pending shot:** a right-click anywhere else (open ground or
    another squad) cancels the pending shot without starting a new one. The
    pending shot is also dropped when:
    - the selection or phase changes;
    - the squad can no longer act;
    - either squad leaves the battlefield;
    - the game ends.

    A pending target that has become invalid is never fired at. Every refusal,
    on the first click or on confirmation, and every pending shot dropped
    because its squad can no longer act, shows the reason: the usual order
    message for a target, or why the squad cannot act.
  - **Weapon choice:** a squad with a real choice of weapons must have its
    weapon chosen (with the Weapon button, now also offered for a selected
    squad before it activates) before a target click fires it. The click
    otherwise asks for the choice and activates nothing.
  - **Automatic passes:** when the player entitled to act has no waiting squad
    with a useful target, one that the target feedback would ring, in range or
    out of range, their first waiting squad in battle order is activated and
    ended at once. The HUD says it passed. This repeats one activation at a
    time, so the players still alternate and every activation count is spent
    as usual.
    - A player with any useful squad left chooses for themselves.
    - Nothing passes while an activation is open, locked, or waiting for wound
      allocation.
    - Holding a squad that could shoot is still the Activate / End activation
      buttons.
- **Hit cap:** a hit target above 6 cannot be hit; there is no automatic hit on a 6.
- **Best save:** the best possible save is 2+.
- **Engagement context:** the engaged-target check always uses every squad on the
  authoritative battlefield.
- **Wound allocation:** the activation stays open while the defender allocates
  unsaved wounds.
- **Where the allocation rule lives:** sequential allocation is enforced in the
  shared rules (`DamageRules.validate_allocation`) and applies to shooting and
  assault alike. The model that must continue is derived from the resolution's
  own allocation record. A refused choice is reported as `MUST_FINISH_MODEL` and
  leaves the wound pending.
- **Forced wounds are allocated automatically (interface convenience, not a
  rule):** whenever exactly one living model may legally take the next unsaved
  wound, the shared `CasualtyAllocator` gives it that wound without asking, by
  the same path and with the same record as a chosen wound. This covers a squad
  with one model left and the wounds that must finish an already-wounded model.
  The defender is asked only when two or more models are eligible. Each damage
  resolution (each shot, and each assault strike) starts afresh, so its first
  wound is still the defender's choice whenever more than one model is alive.

## 7. Morale

**Status: Implemented.**

Morale states are **Steady**, **Shaken** and **Broken**.

Leadership tests use 2D6. A result equal to or below Leadership succeeds.
Squads below half strength suffer a -1 modifier to the test (the Tribes gain +1
instead, and HTO squads near their commander add 1, [section 3](#faction-forces)).

Ordinary morale tests follow non-assault losses. Assault losses are handled
separately by the assault resolution rules.

### Shaken

A failed ordinary morale test makes the squad Shaken. A Shaken squad:

- Has its movement allowance halved.
- Suffers a +1 penalty to its required hit roll when shooting or fighting.
- Cannot declare charges.
- Can use Regroup to clear Shaken.

Regrouping consumes the squad's activation, allows half movement, and prevents
shooting or initiating an assault for the rest of that turn.

### Broken

A squad that becomes Broken attempts to rally at its first activation in a
turn.

- A successful rally clears Broken, allows half movement, and prevents shooting
  or initiating an assault for the rest of that turn.
- A failed rally leaves the squad Broken and makes it fall back toward the
  nearest board edge using its normal movement allowance.
- A Broken squad can attempt to rally again on a later turn.
- A squad that exits the battlefield during fallback is removed.
- A Broken squad that is engaged may still attempt this rally when its Movement
  activation is blocked only by engagement ([section 4](#4-turn-and-activation-structure)).
  The rally test is all it gains. On a pass, Broken clears and the usual
  restriction (no shooting or initiating an assault this turn) applies, but the
  squad does not move, because it is still engaged. On a fail, it falls back as
  after any failed rally.

**Charged while Broken.** A Broken squad that is successfully charged
immediately takes a morale test. This is a special response to being charged,
not an ordinary rally attempt or fallback. It is taken as soon as the charge
makes contact, before anything about the Assault is decided:

- **Pass:** the squad rallies immediately: it loses its Broken status, becomes
  Steady, and fights normally in the resulting assault. No special
  no-shooting or no-charging restriction is attached; the phase sequence and its
  engagement commitment already prevent those actions for the rest of the
  turn. If it then loses the assault, it takes the ordinary assault-loss test,
  as any Steady squad does.
- **Fail:** the squad is destroyed automatically and removed from the battlefield.

A squad takes this test at most once per charge resolution. After a pass it is
no longer Broken, so a further charge that turn does not test it again. After a
fail it is gone.

A Broken squad that fights, for example in an ongoing engagement, may attack
only with models in actual base contact, and receives no support attacks.

A failed assault-loss morale test makes a squad Broken. The squad falls back in
the Consolidation phase ([section 11](#11-consolidation)), not immediately. A
squad that is already Broken when its side loses takes no assault-loss test: it
stays Broken and falls back once at Consolidation.

*Implementation notes:*

- **When each test happens:**
  - *Ordinary tests,* automatically at the start of the Morale phase, with no
    activations:
    - Every squad flagged with non-assault losses when the phase begins is
      tested once, and its flag clears. A Broken squad skips the test, but its
      flag still clears.
    - Tests alternate between the players, starting with the priority player,
      each player's squads in battle order. When one player has none left, the
      other's follow.
    - The HUD then reports every test of the phase together: squad, player,
      both dice and total, Leadership (with the below-half modifier), passed or
      failed, and the resulting status. A Morale phase with no tests reports
      nothing.
    - The phase then moves on to Charge.
  - *Rally tests,* at a Broken squad's first activation in a turn (normally its
    Movement activation).
  - *Charged-while-Broken tests,* during the Charge phase, as soon as the charge
    makes contact.
  - *Assault-loss tests,* during Assault resolution.
  - Only the ordinary tests are automatic; the timing of the others is
    unchanged.
- **Regroup:** happens during the squad's Movement activation; the activation stays
  open for its half move.
- **Fallback:** the leader moves its full normal Movement straight toward the
  nearest battlefield edge (ties go west, east, north, south). Fallback cannot cross
  impassable terrain and ignores difficult terrain.
- **Fallback with no test:** the Consolidation-phase fallback is a forced move. It
  rolls no dice, and the HUD reports it as "… is Broken: falls back".

## 8. Terrain, Line of Sight, and Cover

**Status: Implemented.**

Terrain properties are independent. A terrain piece may define:

- A footprint polygon.
- A line-of-sight-blocking polygon.
- An impassable polygon.
- Difficult terrain.
- A cover category, and whether it also covers what is behind it.
- Whether it bars vehicles.

The footprint, line-of-sight obstruction, and impassable area do not have to be
identical.

Terrain footprints cannot have positive-area overlap; edge or vertex contact is
allowed. An invalid terrain configuration is rejected whole, never partially
accepted, and prevents the game from starting, as invalid squad layouts,
objective setups and round limits do.

Difficult terrain doubles movement cost. Fallback movement ignores difficult
terrain.

**The pieces**

| Piece | Cover | Protects | Movement | Sight |
|---|---|---|---|---|
| Barricade | Light | Inside or behind | Difficult | Open |
| Ruins | Heavy | Inside or behind | Difficult; vehicles need Ruin Walker | Blocked |
| Solid block | None of its own | | Impassable | Blocked |
| Crater | Light | Inside only | Difficult | Open |
| Scrubland | Light | Inside or behind | Difficult | Open |
| Rough ground | None | | Difficult | Open |

**What cover does**

- **None:** no benefit.
- **Light:** +1 to armor saves.
- **Heavy:** +1 to armor saves and -1 to enemy hit rolls.

Cover counts only against shooting, never in close combat. A vehicle has light
cover at most, so it is never harder to hit.

**Who has cover**

- A model has cover from a shot if it stands in a piece that gives cover, or if the
  shot crosses a piece that also covers what is behind it.
- The shot is traced from the leader of the shooting squad to each model of the
  target. The same squad can have cover from one enemy and none from another.
- A piece within 1 of the shooting leader's base, or that the leader stands in,
  protects nobody behind it: the squad fires over it. Models standing in it keep
  their cover.
- Only the best piece counts. Covers never add up.
- The squad has the cover that most of its living models have. Ties go to the
  weaker cover.

Mixed armor saves use the majority armor value, and ties use the worse save. The
armor-save calculation incorporates AP and cover, and cover is applied once per
shot. The defender allocates unsaved wounds as described in the shooting rules.

**Ruins and vehicles:** a vehicle without the *Ruin Walker* trait treats ruins as
impassable when it moves, charges, consolidates or is deployed. Infantry and
vehicles with the trait enter them as difficult terrain.

*Implementation notes:*

- **Cover from a shot:** `TerrainRules.shot_cover`. The squad box shows only the
  cover of the ground a squad stands in, which holds from every side.
- **Shared boundaries:** on a boundary shared by touching footprints the less
  protective cover applies.
- **Sight through ruins:** a squad wholly behind ruins cannot be shot at all. Their
  cover behind matters for a squad that some shooters see past the edge while its
  leader's line crosses them.
- **Heavy cover hit modifier:** applied as a required hit roll one higher.
- **Line of sight:** only obstruction crossed between the two endpoints counts, so
  a model inside blocking terrain can see out and be seen.
- **Invalid terrain feedback:** an invalid configuration places no terrain. The
  on-screen message names the overlapping pieces ("Invalid terrain setup: Terrain
  footprints overlap: …").

## 9. Charge and Engagement

**Status: Implemented.**

Charges occur in the Charge phase and use alternating squad activations.

Shaken and Broken squads cannot declare charges, nor can a squad that is
engaged, or that regrouped or attempted a rally this turn.

**Heavy weapons and double shots.** If any model of an infantry squad fires a Heavy
weapon, or double shots with a Rifle, the whole squad cannot charge for the rest of that
round. Vehicles are exempt. A squad held this way fights as usual if it is charged.

A squad declares one target squad. Its charge distance is its Movement
characteristic plus 1D6, using a fresh charge movement allowance. It adds 1 to the roll
against a squad it shot with an Assault weapon this round.

**Return fire.** Gangsters shoot at a squad that declares a charge at them, before its roll
([section 3](#faction-forces)). If the charger survives, the charge goes on from where its models stand.

At the start of the charge, each charging model selects the nearest living
model in the declared target squad, with ties resolved by model ID. These
individual targets stay fixed for that charge.

A charge succeeds if at least one charging model reaches base contact with the
declared target. A failed charge still spends the activation and moves the
models as far as they can legally go. No engagement commitment is created if no
model makes contact.

The maximum possible charge range is M + 6, and any bonus to the roll. Invalid declarations do not
consume the activation. Models may not make incidental contact with a
non-target enemy squad during a charge.

Engagements are connected groups formed by enemy base contact. Friendly models
do not connect an engagement by themselves. Multiple charges may merge groups.

Engagement commitment is tracked separately from current physical contact.
Commitment lasts for the round, even if models later stop being in base
contact. This distinction matters for activation restrictions and shooting
eligibility.

Chargers remain committed to their original target. Other squads may join an
existing engagement.

A Broken squad that is successfully charged takes the charged-while-Broken
morale test described in [section 7](#7-morale).

*Implementation notes:*

- **Who may charge:** a squad must be Steady, not restricted this turn (by Regroup
  or a rally test), not committed to an engagement this round, and not in base
  contact with an enemy.
- **Heavy weapons and double shots:** a model fired if it rolled attack dice. An order in which no
  model could fire its Heavy weapon (out of range, no line of sight) does not stop
  the squad charging. The restriction ends when the next round starts. The Weapon
  button warns of it, and in the Charge phase the panel, the prompt and a refused
  click give it as the reason.
- **Valid declarations:** a declaration is valid only if some living charging model
  is within M + 6, with any bonus, of some living target model, edge to edge in a straight line.
- **Charge distance:** the roll is made once per squad. The distance is each model's
  maximum, independent of its Movement-phase allowance. Difficult terrain doubles
  its cost.
- **Charged squads:** a squad successfully charged before it has activated in the
  Charge phase loses that activation.
- **Timing of the charged-while-Broken test:** taken in the Charge phase, as soon
  as the charge is recorded and before the charge result is reported. It is
  therefore always resolved before the Assault takes its eligibility snapshot.
- **Charge reach display:** in the Charge phase the overlay shows the selected
  squad's maximum charge reach (M + 6) and rings each enemy squad it could legally
  declare against.
- **Charge interaction (interface behaviour, not a rule):**
  - **Preview, not declaration:** with one of their squads selected, the player
    right-clicks an enemy squad. If the squad could act (active, or able to
    activate) and the declaration would be valid, a pending **maximum-reach
    preview** opens. Nothing is activated, rolled, moved or committed.
  - **What the preview shows:**
    - each charging model's path and projected final base. The base is solid
      where the model would reach base contact with the target, dashed where it
      would fall short;
    - a heavy ring on the target;
    - the maximum distance (M + 6);
    - how many models would reach contact.

    It is labelled as the maximum reach, not the result.
  - **Same calculation as the real charge:** the preview is computed by the
    function that moves models in a real charge (`ChargePlan`, over
    `SquadMover.plan_charge`), at M + 6 instead of the rolled distance. Model
    assignments (nearest living target model, fixed at the start), terrain,
    the board edge, base collisions and the keep-out from non-target enemies
    therefore all apply.
  - **Confirmation:** a second right-click on the same target re-checks
    everything, activates the squad if needed and declares the charge. The
    D6 is rolled only then, once, and the models move for the rolled distance,
    which can differ from the preview. Success, failure, commitment and the
    Assault follow exactly as before.
  - **Cancelling:** a right-click anywhere else cancels without rolling or
    spending anything. A change of selection or phase also drops the preview,
    as do the charger becoming unable to act, the target becoming invalid,
    either squad leaving or game over. Every refusal, on the first click or
    on confirmation, and every dropped preview shows the reason.

## 10. Assault

**Status: Implemented.**

Assault is resolved engagement by engagement.

Before attacks resolve, each participating squad declares one target squad
within the engagement. Declarations alternate, using player priority and squad
ID to set the order. If only one target is possible, it is selected
automatically.

A model is eligible to attack if it:

- Is alive.
- Has a melee weapon.
- Is in base contact with an enemy model, or is within 1.0 game unit edge to
  edge of a same-squad model that is in base contact.

Support eligibility is based on contact with the engagement, not proximity to
the squad's declared target.

Broken models may attack only while in actual base contact. Shaken models
suffer their hit penalty. A Broken squad that passed its charged-while-Broken
test is no longer Broken and fights normally.

In a round in which the squad charged or was charged, each of its eligible models with a
Pistol makes one attack more ([weapon types](#weapon-types)). A charge that falls short
does not count.

Attacks are simultaneous. Eligibility is snapshotted before casualties are
resolved, so models killed during the exchange still make their eligible
attacks. Hits, wounds, saves and casualty allocations are all resolved before
removals are applied.

The assault score is calculated for each side across the whole engagement:

- Enemy models lost. Each wound an enemy vehicle loses counts as one model lost.
- Plus an outnumbering bonus based on surviving model counts:
  - +1 for having more surviving models.
  - +2 for having at least twice as many surviving models.
  - These bonuses are mutually exclusive.
  - A vehicle counts as as many models as it has wounds left.

The higher score wins, and a tie is a draw. A side that is wiped out loses
automatically; if both sides are wiped out, the result is a draw.

Every surviving squad on the losing side tests morale and becomes Broken on
failure. This includes squads that were not individually targeted or did not
suffer casualties. Destroyed squads do not test morale, and a vehicle never
does. Squads that are already
Broken do not test again: they stay Broken and fall back at Consolidation. A
squad that rallied to Steady by passing its charged-while-Broken test is not
Broken, so it tests.

Engagements are resolved in charge order for newly created engagements,
followed by ongoing engagements in player-priority and squad-ID order.

*Implementation notes:*

- **Target lock:** a charger keeps the target it declared when charging.
- **Order of strikes and tests:** strikes are rolled and allocated in turn order
  (alternating players, priority player first, each player's squads by squad ID).
  Losers' tests run in squad ID order.
- **Melee hits:** use the same hit rule as shooting, Quality plus the Shaken
  modifier, with no automatic natural-1 miss. Neither line of sight nor cover
  applies to melee.
- **Resolution:** an engagement is marked resolved only after scoring and every
  loss test, and after the explosion of any vehicle it destroyed
  ([section 3](#vehicles-the-armored-walker)). Then the next engagement begins.
- **Declaration feedback (interface behaviour, not a rule):**
  - **What is shown:** while a squad must declare its target, the battlefield
    rings each of its living models in solid violet. Each of its valid targets
    gets a dashed mint ring with ticks on every living model.

    Those targets are exactly the EngagementController's `get_target_options`
    for that squad; the display judges nothing itself. Both colours differ from
    the selection, active, engagement and morale markers.
  - **Updating and clearing:** the highlights move to the next declarer after
    each declaration. They clear when the strikes are rolled, when the Assault
    phase ends and when the game ends. The declaring squad is not made the
    selected squad.
  - **Invalid clicks:** a right-click on a squad that is not a valid target
    leaves the declaration pending and explains why: a friendly squad, or an
    enemy outside the engagement, naming the valid choices and their player.
    The target-declaration panel remains as a fallback.
  - **Unchanged:** automatic assignment of a single possible target, charge
    target locks, declaration order and every combat rule.

## 11. Consolidation

**Status: Implemented.**

After an engagement resolves, every surviving non-Broken participant may
consolidate, including winners and sides that drew. Each living model may move
up to 2.0 game units:

- Models already in base contact stay in place.
- Models move toward their declared target.
- If that target has been destroyed, they move toward the nearest living enemy in
  the engagement, with ties broken by squad ID.
- Movement respects collisions, impassable terrain and board boundaries.
- Difficult terrain is ignored.
- Consolidation does not consume the squad's normal movement allowance or change
  its movement-completion state.

Consolidation can create new contact with other enemy squads. Such contact
becomes an engagement in the next round, not a retroactive addition to the
engagement just resolved.

Every Broken squad that took part in an engagement falls back rather than
consolidating. This applies whether it was already Broken before the Assault
phase or became Broken during it, for example through a failed assault-loss
test. Fallback uses the normal fallback rules ([section 7](#7-morale)). A squad
destroyed by its charged-while-Broken test is already gone and does not fall
back.

*Implementation notes:*

- **When it runs:** consolidation is the automatic Consolidation phase, after every
  Assault engagement has resolved. Squads go in engagement resolution order, and
  each engagement's squads in turn order.
- **Order:**
  1. The contact snapshot is captured at the beginning of the phase.
  2. Every Broken participant falls back, once each, in engagement resolution
     order and turn order.
  3. Every eligible non-Broken participant consolidates, using the original
     snapshot.
- **Contact snapshot:** the snapshot fixes which models stay put because they were
  in contact. A winner keeps its eligibility to consolidate when its opponent falls
  back. Its models that were in contact at the start of the phase stay where they
  are, and its other models consolidate. Contact made by an earlier squad's
  consolidation never stops a later model moving.

## 12. Objectives and Victory Conditions

**Status: Implemented.**

The initial scenario uses three fixed objectives: A, B and C. Each objective
has a radius of 3.0 game units.

- The entire objective circle must be inside the board.
- Objective circles may not overlap.
- Any part of a model's base inside the objective radius counts as presence.
- Steady and Shaken models count.
- Broken models do not count.
- Engaged models still count.
- Every model counts as one, except a vehicle, which counts as as many models as
  it has wounds left, and a **Compliance Trooper, which counts as two**. That is for
  objectives only: in close combat each is one.

Control is determined by presence:

- No eligible models: uncontrolled.
- Equal nonzero presence: contested.
- Otherwise, the side with more eligible models controls the objective.

At the end of each round, after Consolidation, each controlled objective awards
1 victory point. On Dead Signal only two of the five objectives score in each
round ([below](#dead-signal-fifth-scenario)).

The initial scenario has a five-round limit. There is no score-limit victory
condition. Eliminating the opposing army does not end the game early.

At the end of the final round, the higher score wins; equal scores produce a
draw.

*Implementation notes:*

- **Scenario setup:** objectives are scenario data (`ObjectiveSetup` resources in
  the `ScenarioData`), each with a unique ID, a display name, a position and a
  control radius. The fixed scenario places A at (16, 24), B at (24, 16) and C at
  (32, 24); Offset Front places A at (14, 8), B at (24, 16) and C at (34, 24).
  The other scenarios' objectives are listed with them below.
- **Placement validation:** the whole objective set is rejected, and the game does
  not start, for any of these:
  - an empty or duplicate ID;
  - a radius that is not a positive number;
  - a circle not entirely on the board;
  - overlapping circles (touching is allowed);
  - a centre inside impassable terrain.
  Objective centres may otherwise stand on any terrain.
- **Presence:** boundary contact counts. Commitment, activation, regrouping and
  rallying never affect eligibility.
- **Control state:** not remembered between checks. When no eligible model remains
  in range, the objective becomes uncontrolled.
- **Scoring:** happens when the Consolidation phase ends, before the next round can
  begin. Each objective scores at most once per checkpoint, and a checkpoint never
  changes an earlier score.
- **Game end:** after the final round's checkpoint, the game is over: no further
  round, phase or activation can begin, and it cannot be restarted. A **Rematch**
  button then starts a fresh match of the same scenario, and a **Choose
  scenario** button returns to the scenario-selection screen.

### The fixed scenario

**Status: Implemented** (`data/scenarios/fixed_scenario.tres`).

- **Battlefield and timing:** 48 × 32, symmetrical around x = 24, five rounds.
- **Forces:** each player's own army ([section 3](#army-building)).
- **Deployment zones:** Player 1 deploys in x 0–8 and Player 2 in x 40–48, across
  the full height of the battlefield.
- **Objectives:** A, B and C as above.
- **Terrain:** 22 pieces on brown dust, every one mirrored across x = 24. What each
  piece does is in [section 8](#8-terrain-line-of-sight-and-cover). Every objective
  has cover inside or beside its circle, and two solid blocks break the long line of
  sight through the middle. Scrubland, a barricade and a solid block stand in each
  deployment zone.

![The Fixed Scenario in play](images/terrain-fixed-scenario.png)

| Terrain | Positions | Size |
|---|---|---|
| Barricade | (18.6, 24) turned 90°, (29.4, 24) turned 90°, (6.8, 25) turned 90°, (41.2, 25) turned 90° | 4 × 0.5 |
| Barricade (short) | (21.7, 16) turned 90°, (26.3, 16) turned 90° | 3.5 × 0.5 |
| Ruins | (13.5, 28.6), (34.5, 28.6) | 5 × 4 |
| Ruins (small) | (17.5, 8), (30.5, 8) | 4.5 × 4 |
| Crater | (14, 20.8), (34, 20.8) | Radius 1.5, as an octagon |
| Scrubland | (11.5, 12.5), (36.5, 12.5), (4, 6.5), (44, 6.5) | 4 × 3 |
| Rough ground | (24, 8), (24, 26) | Irregular, 7 × 4 |
| Solid block (narrow) | (6.2, 16), (41.8, 16) | 2 × 4 |
| Solid block (wide) | (18, 16.5), (30, 16.5) | 3.5 × 3 |

**Rematch:** a rematch rebuilds everything from the scenario: both forces,
model positions and casualties, morale and activation state, objective control
and scores, the round and phase, deployment, and the game-over state.

### Offset Front (second scenario)

**Status: Implemented** (`data/scenarios/offset_front.tres`, chosen on the
scenario-selection screen).

- **Unchanged from the fixed scenario:** the 48 × 32 battlefield, five rounds,
  the same choice of armies, deployment zones (Player 1 in x 0–8, Player 2 in
  x 40–48, full height), Player 2 deploying first, objective
  radius 3, and every rule.
- **Objectives:** an offset diagonal instead of the fixed scenario's row.
  - A is at (14, 8), B at (24, 16) and C at (34, 24).
  - The contest runs from the north-west to the south-east, with a central
    objective and one outer objective nearer each side.
  - The set is fair by construction: a half turn about the centre (24, 16) maps
    A onto C and B onto itself, and A and C are each 6 units from the nearer
    deployment zone.
  - The suggested coordinates were kept: none sits in impassable terrain, the
    circles do not overlap and all lie on the board.
- **Terrain:** 23 pieces on gray ash, deliberately not mirrored, with no footprints
  overlapping.
  - **A and C** each have ruins on their outer edge and a barricade on the side
    facing the enemy.
  - **B** has a crater on its north-east edge and a slanted barricade to its
    south-west.
  - **Between them,** solid blocks and one large ruin break the long lines of sight,
    from different places on each side.
  - **Each deployment zone** has scrubland, a barricade and a solid block.
  - **Balance:** tested only in matches between computers, which seldom look for
    cover. Player 1 won 57% of the decided matches here and on the mirrored
    fixed scenario, so that lead does not come from this layout. It has not been
    balanced by people playing.

![Offset Front in play](images/terrain-offset-front.png)

| Terrain | Positions | Size |
|---|---|---|
| Barricade | (16.7, 9) turned 90°, (22.2, 17.8) turned 135°, (31.3, 23.5) turned 90°, (6.8, 7) turned 90°, (41.2, 25) turned 90° | 4 × 0.5 |
| Ruins | (15, 3.6), (36.2, 28.4) | 5 × 4 |
| Ruins (large) | (33.5, 12.2) | 5 × 5 |
| Crater | (25.6, 13.6), (11, 25), (31.4, 27.6) | Radius 1.5, as an octagon |
| Scrubland | (37, 8), (11, 14.5), (4.5, 17) turned 90°, (43.5, 15) turned 90° | 4 × 3 |
| Rough ground | (30, 5), (20, 26.5) | Irregular, 7 × 4 |
| Solid block (narrow) | (6, 25.5), (42, 6.5) | 2 × 4 |
| Solid block (short) | (27, 22.5) turned 90°, (38, 20) | 2.5 × 4 |
| Solid block (square) | (16.5, 18.5) | 3.5 × 3.5 |
| Solid block (long) | (22, 9) | 5 × 2.5 |

**Launching it:** run the project and choose **Offset Front** on the
scenario-selection screen. For development, `scenes/core/OffsetFront.tscn`
still opens it directly (**Run Current Scene**, F6), skipping the selection
screen. **Rematch** stays in the scenario being played.

### Long Front (third scenario)

**Status: Implemented** (`data/scenarios/long_front.tres`).

- **Unchanged from the fixed scenario:** the battlefield's size, five rounds, the choice of
  armies, Player 2 deploying first, objective radius 3, and every rule.
- **Deployment zones:** Player 1 deploys along the top edge (y 0–6) and Player 2 along the
  bottom (y 26–32), both across the full width. The armies start 20 apart instead of 32.
- **Objectives:** four, in a wide line: A (8, 16), B (19, 13), C (29, 19), D (40, 16). B is
  nearer Player 1 and C nearer Player 2.
- **Terrain:** 21 pieces on brown dust. A half turn about the centre maps the zones,
  objectives and pieces onto themselves, so both sides face matching ground.

![Long Front before deployment](images/terrain-long-front.png)

| Terrain | Positions, each with its half-turn partner | Size |
|---|---|---|
| Barricade | (18.5, 16.6) and (29.5, 15.4); (24, 5) and (24, 27) | 4 × 0.5 |
| Ruins | (14, 12) and (34, 20) | 5 × 4 |
| Ruins (small) | (38, 8.5) and (10, 23.5) | 4.5 × 4 |
| Crater | (8.5, 18) and (39.5, 14) | Radius 1.5, as an octagon |
| Scrubland | (28.5, 11.5) and (19.5, 20.5); (12, 3.5) and (36, 28.5) | 4 × 3 |
| Rough ground | (24, 16), alone in the centre | Irregular, 7 × 4 |
| Solid block (narrow) | (33, 10.5) and (15, 21.5); (34, 3.5) and (14, 28.5) | 2 × 4 |
| Solid block (square) | (24, 9) and (24, 23) | 3.5 × 3.5 |

### Opposite Corners (fourth scenario)

**Status: Implemented** (`data/scenarios/opposite_corners.tres`).

- **Unchanged from the fixed scenario:** as for Long Front.
- **Deployment zones:** two corners, 14 × 14 each. Player 1 deploys top left (x 0–14,
  y 0–14) and Player 2 bottom right (x 34–48, y 18–32), about 20 apart at the nearest.
- **Objectives:** A (32, 6), B (24, 16) and C (16, 26), across the line between the zones. A
  is nearer Player 2, C nearer Player 1, and B is in the middle.
- **Terrain:** 26 pieces on gray ash, matched by a half turn as on Long Front.

![Opposite Corners before deployment](images/terrain-opposite-corners.png)

| Terrain | Positions, each with its half-turn partner | Size |
|---|---|---|
| Barricade | (21, 18.5) and (27, 13.5) turned 45°; (29.5, 6) and (18.5, 26) turned 90°; (11, 10.5) and (37, 21.5) turned 90° | 4 × 0.5 |
| Ruins | (20, 9) and (28, 23) | 5 × 4 |
| Ruins (small) | (36, 4.5) and (12, 27.5) | 4.5 × 4 |
| Crater | (26, 8) and (22, 24) | Radius 1.5, as an octagon |
| Scrubland | (33, 10.5) and (15, 21.5); (4, 9) and (44, 23) | 4 × 3 |
| Rough ground | (41, 11) and (7, 21) turned 180° | Irregular, 7 × 4 |
| Solid block (narrow) | (9, 4) and (39, 28) | 2 × 4 |
| Solid block (short) | (44, 5) and (4, 27) | 2.5 × 4 |
| Solid block (wide) | (18, 15) and (30, 17) | 3.5 × 3 |
| Solid block (long) | (23, 3) and (25, 29) | 5 × 2.5 |

**Balance of both.** In 860 matches between computers with ready-made armies of every size,
Player 1 won 53% of the decided matches on Long Front and Player 2 won 54% on Opposite Corners.
In the large matches on Opposite Corners Player 2 won 62%, because the computer packed an army
that nearly fills its zone at the front of Player 2's corner and the back of Player 1's. It now
packs both from the back. In 192 more large matches on each map, Player 1 then won 54% on
Opposite Corners, and the two were even on Long Front (84 to 85). HTO won least on both maps, about 38% with a draw
counting half. People have not played either map yet.

### Dead Signal (fifth scenario)

**Status: Implemented** (`data/scenarios/dead_signal.tres`).

Five old Hegemony relays still transmit, but only two score in any round. Players choose
between holding the live pair and moving early to the next one.

- **Unchanged from the fixed scenario:** the battlefield's size, five rounds, the choice of
  armies, the deployment zones at the two short ends, Player 2 deploying first, and every rule
  except which objectives score.
- **Relays:** five objectives of radius 3, held as any other: A (15, 7), B (33, 7), C (24, 16),
  D (15, 25) and E (33, 25). A and D are nearer Player 1, and B and E nearer Player 2.
- **Scoring:** at the end of each round, each of the round's two live relays gives 1 point to
  the side holding it. The other three give nothing.
- **Which are live:** the first round's pair is rolled before deployment. Each later pair is
  rolled at the start of the round before, and shown at once. The last round shows no next pair.
- **Allowed pairs:** A and D are never live together, nor B and E, because both would be on one
  player's side. That leaves eight pairs, all equally likely, except that the same pair is never
  live twice running. One relay of a pair may stay live.
- **Terrain:** 28 pieces on gray ash, mirrored across x = 24 as on the fixed scenario.

![Dead Signal in round 2: B and D are live, D and E are next](images/dead-signal-relays.png)

| Terrain | Positions, each with its mirror image | Size |
|---|---|---|
| Barricade | (18.6, 7.5), (18.6, 24.5), (29.4, 7.5) and (29.4, 24.5) turned 90°; (6.8, 26) and (41.2, 26) turned 90° | 4 × 0.5 |
| Barricade (short) | (21.6, 16) and (26.4, 16) turned 90° | 3.5 × 0.5 |
| Ruins | (15, 2.6), (15, 29.4), (33, 2.6) and (33, 29.4) | 5 × 4 |
| Crater | (11.5, 16.2) and (36.5, 16.2) | Radius 1.5, as an octagon |
| Scrubland | (12, 11.6), (12, 20.4), (36, 11.6) and (36, 20.4); (4, 7) and (44, 7) | 4 × 3 |
| Rough ground | (24, 8.6) and (24, 23.4), both on the centre line | Irregular, 7 × 4 |
| Solid block (narrow) | (6, 16) and (42, 16) | 2 × 4 |
| Solid block (wide) | (17.5, 16) and (30.5, 16) | 3.5 × 3 |
| Solid block (long) | (24, 4.2) and (24, 27.8), both on the centre line | 5 × 2.5 |

*Implementation notes:*

- **Scenario data:** `ScenarioData.scores_in_pairs` turns the rule on, and `never_paired` lists
  the pairs that never score together. `RelaySchedule` rolls the pairs and says which are live.
  Everywhere else every objective is live in every round.
- **Display:** a live relay has a second, bright ring, a filled marker and the tag "LIVE". The
  next pair is tagged "NEXT", and a relay in both pairs "LIVE + NEXT". The rest are gray without
  a tag, whoever stands there. Each round's report names both pairs, and the scoring report
  lists only the relays that were live.
- **Computer, Objective style:** it weighs what a squad could score this round and the next
  against the distance, so a squad that cannot reach a live relay in time goes for the next.
- **Computer, Aggressive style:** it still goes for the enemy, and prefers enemies at a live relay.

**Balance.** In 440 matches between computers with ready-made armies of every size, Player 1 won
179, Player 2 won 153 and 108 were drawn: 54% of the decided matches to Player 1. Each
faction won 48 to 54% with a draw counting half. Both sides scored in 396 of them.
A quarter were drawn, more than on Long Front (9%) and Opposite Corners (10%): the computer
seldom takes a relay on the other player's side, so C, in the middle, mostly decides. People have not
played the map yet.

### Salvage Run

**Status: Designed, not implemented, and set aside** by the project lead on January 1, 2027, in
favor of tactics. The rules were approved the same day. The name is a working name.
It is one fixed map with one mission, on the same battlefield for five rounds.

Three crates lie across the middle of the map.

- **Picking up:** in its Movement activation, before or after it moves, a squad with a model
  within 1 of a crate may pick it up. It must be on foot, not Broken and not in close combat.
  A squad carries one crate at most, and each crate can be picked up once a round. Vehicles,
  squads inside transports and Dust Riders cannot carry.
- **Carrying:** the leader holds it. The squad acts as usual but cannot get into a transport
  or put the crate down by choice.
- **Dropping:** it drops where the leader stood when the squad breaks, is destroyed or is on
  the losing side of a close combat. Either side may pick it up.
- **Scoring:** each crate carried at the end of a round scores 1 point. A squad that ends a
  move in the Movement phase with its leader in its own deployment zone delivers its crate for
  3 points, and the crate is gone. Once all three are delivered, the match ends with the round.

### The campaign

**Status: Designed. The road and the company, traits and scars, named enemy commanders and the
powers of the Probe pieces are implemented. The last part, the briefings and endings, is in review.** The rules were approved on January 1, 2027.

Five matches against the computer, with one company that carries its losses from each to the
next. A match itself plays by the ordinary rules.

- **No points.** Each faction starts with a fixed set of three or four squads. After each of
  the first four matches, won or lost, the player takes one of two squads on offer. The whole
  company fights in every match, with whatever models it has.
- **The road.** It branches before matches 2, 3 and 4. Each site is one of the five scenarios
  and shows who waits there. March, and there is no turning back.

| Match | Site | Scenario |
|---|---|---|
| 1 | The RHI arcology, Mars | Fixed Scenario |
| 2 | Lastlight, Earth, or The Scoured Face, Venus | Offset Front or Opposite Corners |
| 3 | The deep vaults, Luna, or The belt mines | Dead Signal or Long Front |
| 4 | Kaon's arks or The Jovian wreck | Offset Front or Opposite Corners |
| 5 | The black site, Titan | Dead Signal |

- **The enemy.** The rival's faction, chosen or rolled at the start, is met in matches 1, 3
  and 5. The other two are met in matches 2 and 4. The enemy has its own starting set and one
  more squad for each match fought, always at full strength. If the company has fewer squads
  able to fight than it should by then, the enemy leaves its newest squad out.
- **Losses.** Each model lost returns on a 4+. At least one model of an HQ squad always does,
  and so does every unit of a single model, with a scar. Wounds heal between matches.
- **Salvage.** A win brings 90, a draw 75 and a defeat 60. It replaces lost models, for half
  their cost in the army builder rounded up and the leader first, buys special weapons and
  leader upgrades at their army builder cost, and repairs a vehicle's scar for 20. It does not
  buy squads.
- **Winning at a site** also brings a Probe piece or 30 salvage; the screen says which.
- **Never out of the fight.** A company with fewer than three squads able to fight is joined by
  basic squads, free, until it has three. No defeat ends the campaign, and the last match
  decides it. It brings no salvage.

- **After a match** the steps always come in this order: losses and scars, salvage, the trait,
  one of two squads on offer, the refit.

**Traits.** After each of the first four matches, won or lost, the player awards one trait to
one squad that fought and was not wiped out. A squad holds at most two, never the same twice. A
squad that is wiped out loses its traits, though some of its models return. Heroes and vehicles,
which pay with a scar instead, keep theirs.

| Trait | Effect | Who can have it |
|---|---|---|
| Steady | +1 Leadership | Infantry and heroes that take morale tests |
| Quick | +1 Movement | Any |
| Sure-footed | Difficult ground costs it nothing extra | Infantry and heroes that don't ignore it already |
| Sharp eyes | Once a match, rolls its misses again | Any with a gun |
| Hard to kill | Once a match, ignores the first wound it would lose | Any |
| Grudge | Rolls its hit rolls of 1 again, shooting and in close combat, against the rival's faction | Any |
| Scavengers | 15 salvage after each match it fights in and survives | Any, but not after match 4, as the last match brings no salvage |

Sharp eyes and Hard to kill work by themselves. Sharp eyes come at the first shooting attack
in which at least half of the squad's shots miss, return fire included. No die is rolled more than
twice. Hard to kill takes one wound off the first hit that gets through, so a hit of Damage 2
still takes one.

**Scars.** A unit of a single model, a hero or a vehicle, that is destroyed returns at once with
one scar, rolled from those it can have, each as likely. It holds at most two, never the same twice; with
two it simply returns. A hero's scars stay for good.

| Scar | Effect | Who can have it |
|---|---|---|
| Limp | -1 Movement | Any |
| Old wound | Starts each match with 1 wound fewer | Any with 2 or more wounds |
| Bad nerves | -1 Leadership | Heroes that take morale tests |
| Slow to start | Can't charge in the first two rounds | Any |

Whatever gives a wound back in a match, such as a crew's repair, can make up for an Old wound until
the match ends. Ordinary matches know neither traits nor scars, and of the enemy only the rival's
commander has any.

*Implementation notes:* `CampaignTraits` holds both lists, who can have what, and turns them into
fields of the squad's own `SquadData`, which the core rules read. A campaign saved before this
step can be continued.

**The rival's commander.** The rival's force is the same company at each meeting, larger each time,
and one named commander leads it in matches 1, 3 and 5 in place of its first HQ unit.

| Rival | Commander | Fights as |
|---|---|---|
| Tribes | Dunmore Hask | The Lone Hero, as a Killer |
| Alchemists | Sister Calyx | A unit of its own, below |
| HTO | Coordinator Amity Voss | The officer of the Kill-Team Officer's squad |
| True Sons | Jorah Kell, the Long Rider | A unit of its own, below |

- A commander who fights and lives gains a trait, and so does one whose rival, the player, loses
  any match, fought against them or not. One trait for each match, and two at most, from the
  list above without Scavengers.
- A commander who falls in match 1 or 3 returns with a scar, two at most. In match 5 they die.
  One who falls while the player loses gets both.
- Voss falls when the officer does, whoever else of the squad lives. Traits and scars
  hold for the whole squad, but an Old wound is Voss's alone.
- The screen shows who leads the rival, with every trait and scar, before the player marches.

| | M | Q | T | W | Save | Ld | Weapons | Rules |
|---|---|---|---|---|---|---|---|---|
| Jorah Kell | 10 | 3+ | 4 | 5 | 4+ | 8 | Rider pistol (12, A2 S3), Long lance (A4 S4 AP-2) | Lone hero, Dust-Born, Aura, +1 Strength in close combat after charging |
| Sister Calyx | 8 | 3+ | 4 | 6 | none | 8 | Acid spitter (12, A2 S3 AP-2), Spider limbs (A4 S5 AP-1) | Lone hero, Surgeon, adapts at the first wound |

Neither can be put in an army. In computer matches between campaign forces (90 first and 36
third matches each, draws half), the True Sons won 49% and 51% led by Kell, against 43% and 43%
led by the Linked Cyborg; the Alchemists won 42% and 46% led by Calyx, against 37% and 44% led
by the Command Squad.

In 24 computer-played campaigns with random choices, all of which finished, the player won 7 of
the last matches, drew 5 and lost 12. The commander fell in 17 of 72 meetings, 5 of them the
last, and had gained both traits in 20 of the campaigns. Nobody has played against them by hand.

**Probe pieces.** A piece has power, and a price that grows with the number of matches it has
been held for, brought or not. The player brings one piece at most to a match, chosen before
marching; the newest comes along unless the player changes it. It is used during a unit's activation in the Movement or
Shooting phase: a vehicle repairs a system with major damage or regains 1 wound, or, in the
Shooting phase, a squad rolls the misses of its next shooting attack again.

| Stage | When | Uses in a match | Price |
|---|---|---|---|
| Quiet | First match held | 1 | None |
| Helpful | Second | 2 | After each use a D6: on a 1, that unit can't act in the next round |
| Wrong | Third and later | 2 | The same, on 1 to 3 |

- A unit that can't act is not activated in Movement, Shooting or Charge. It still fights in close
  combat and consolidates.
- **The Tribes** have one squad carry the piece. Once a match an enemy vehicle within 12 of it
  takes minor damage to a rolled system, or an enemy squad there with guns hits on 1 more in its next shooting. No
  roll follows. In the second match the squad that carries it has -1 Leadership throughout, and from
  the third all their squads do, used or not. They bring a piece past its first match only if the
  player says so.
- **In the refit** each piece shows its next stage. It can be given up for 50 salvage
  as the faction wishes, which counts toward a better victory: the Tribes destroy it, the
  Alchemists study it, HTO locks it away and the True Sons trade it.
- The computer holds no pieces. Its commander grows instead.

In 24 computer-played campaigns with pieces, all of which finished, the player won 8 of the last
matches, drew 3 and lost 13, much as without them (7, 5 and 12). Pieces were used 42 times, and 8 of those kept a
unit from acting. These players give a piece up before its third match, so the last stage has only been
tried in tests. Nobody has used a piece by hand.

**The story.** The lore keeper wrote its 49 texts, and the game shows them word for word but for one American spelling.

- **Briefings.** Each site shows an order from the player's own side, one for each faction. It
  names neither the enemy nor its commander, who stand beside it.
- **Passage papers.** RHI's papers come before matches 2 to 5, the same for every faction. The
  fourth match's are unsigned, and the last were issued long before anyone asked. That is
  deliberate, and nothing in the game remarks on it.
- **Endings.** Each faction has three: a victory with its wish fulfilled, by at least one piece given
  up its way, a victory without, and one for a last match lost or drawn, in which the site is not taken.
- **The last scene** closes every ending. After match 5 the player reads the report, then the
  ending, then the last scene.

**Starting sets and offers**

| Faction | Starts with | After match 1 | After match 2 | After match 3 | After match 4 |
|---|---|---|---|---|---|
| Tribes | Lone Hero, two Tribal Levies | Machine-Breakers or Hunters | Council of Elders or Ambushers | Hunters or Machine-Breakers | Machine-Breakers or Tribal Levy |
| Alchemists | Command Squad, Pressure-Born, Chrysalids | Acid Gardeners or Chrysalids | Armored walker or Hydroids | Acid Gardeners or Chrysalids | Perfected Body or armored walker |
| HTO | Kill-Team Officer, two Compliance Troopers, Recon Team | Suppression Team or Elite ISO Frame | Compliance Troopers or Suppression Team | Elite ISO Frame or Suppression Team | HTO tank or ISO Frame |
| True Sons | Linked Cyborg, Enclave Warband, Dust Riders | Blade Frame or Long-Range Frame | Gangsters or speeder | Dust Riders or Enclave Warband | Elite Alter Frame or the Frame passed over after match 1 |

**First numbers, not tuned.** In 48 campaigns with the computer in both seats, twelve for each
faction, the company won 21 of the last matches, drew 4 and lost 23, and won 9 of 18 after losing
the first match. It reached match 5 with 7 or 8 squads at 99% strength and 125 salvage unspent, so
salvage is probably too generous. HTO won only 5 of its 36
matches from the third on, but 15 of 36 in twelve more campaigns: behind, by less than it first
looked. With its two new rules, and a Recon Team in place of its third Trooper squad, it won 49, drew
18 and lost 53 of 120 campaign matches. With the Recon Team on top of all three it won 71.

With traits and scars, and traits awarded at random, 24 campaigns (six for each faction) all ended.
The company won 10 of the last matches, drew 5 and lost 9, and won 6 of 15 after losing the first. It
took 28 scars, of which 8 were repaired, and lost 29 of its 93 traits. It still had 138 salvage unspent
before match 5. That is too few campaigns to compare traits or factions.

**Saving.** There is one campaign at a time, saved after every step and as soon as a match
ends, so its rolls cannot be made again. A match left early starts again from the beginning
with the same site and enemy. A save that cannot be read is set aside, not overwritten.

## 13. User Interface

**Status: Implemented for the current prototype.**

The interface should communicate:

- Current phase and round.
- Current score.
- Squad activation state and available actions.
- Movement and charge ranges.
- Terrain and objective locations.
- Shooting and target-selection feedback.
- Casualty allocation.
- Morale and engagement state.
- Scoring checkpoints and final game result.

UI elements reflect authoritative game state and must not independently decide
rules outcomes.

*Implementation notes (current prototype):*

- **Music:** one track plays on the scenario-selection screen and in the army builder,
  and three others in turn during a match (`MusicPlayer`, loaded once with the game). A
  Music button on the selection screen and in a match's top strip steps through Off,
  Low, Medium and High; the choice is kept in `user://settings.cfg`. Sources and
  license: `assets/music/README.md`.
- **Sound effects:** heavy and grim, for fighting, movement, match events and buttons. They
  change no rule, and nothing waits for them.
  - **Weapons:** every weapon has one of 14 kinds of sound (`WeaponProfile.sound`), shared
    by all factions. A volley sounds small, medium or large by its number of shots. One
    attack or fight plays at most three kinds, those with the most attacks.
  - **Attacks follow the dice:** the weapon fires with the Hits dice, each row of dice
    rattles, and armor and fallen models are heard once the Saves dice settle.
  - **Events:** a bell for each round, a horn at round end if an objective has a new
    holder, and sounds for a tactics card, a squad that breaks, a destroyed or exploding
    vehicle and the end of the match.
  - **Movement:** a squad is heard while it glides across the board, for at least half a
    second, then fades. `SquadData.move_sound` names its kind: marching boots for most
    squads, bike engines for the Dust Riders, many legs for the Chrysalids, heavy steps for
    walkers and Frames, a whine for speeders and an engine for other vehicles. Boots run at
    a charge. Deployment and turning on the spot are silent.
  - **Limits:** at most eight sounds play at once, besides movement; a louder one replaces
    the quietest.
  - **Volume:** a Sound button beside the Music button, with the same four steps, kept
    separately.
  - `MatchSounds` chooses the sounds and `SoundPlayer` plays them. Sources:
    `assets/sfx/README.md`.
- **Attack animations:** who attacks whom, and what came of it, shown on the battlefield in
  both views. They change no rule, nothing waits for them, and they keep time with the dice
  and the sounds.
  - **Shots:** one for each attack die, from the model that fires, looking like its kind of
    weapon (`WeaponProfile.sound`). Hits land on the target; misses fly past it. Which model
    a shot is drawn towards says nothing about who takes the wound.
  - **Close combat:** each figure that attacks steps towards its enemy and back, with an arc
    where it strikes.
  - **Once the Saves dice settle:** a pale arc for each wound that armor stops, a red flash on
    a model that loses a wound, and models that fall fade away where they stood. Losses the
    defender still has to place show as they are placed.
  - **In words over the target:** "Missed", "No wounds", "Saved", "Warded", or what it lost
    ("1 wound", "3 lost", "Destroyed"), underlined in its player's color. A fight's attacks on
    one squad count together.
  - **Explosions** spread to their real blast radius. A wreck that does not explode gets a
    small burst.
  - `AttackEffects` draws them, with random numbers of its own.
- **Scenario selection:** the application opens on a scenario-selection screen
  (`scenes/core/ScenarioSelect.tscn`).
  - **Scenario cards:** one per scenario, showing its name, a short description, how
    it scores, a summary (objectives, terrain pieces, rounds) and a small map. The map shows the
    scenario's own terrain, objectives and deployment zones, drawn from its data by
    the same code as the battlefield. The selected card has a brass border and name;
    clicking a card selects it. The cards stand three in a row.
  - **Player boxes:** for each player, who plays the seat, the faction, the army and
    what it costs, and the squads it brings, with their models (wounds, for a
    vehicle). The armies offered are the ready-made ones for the match size and
    every saved army of the faction. One that is not legal at that size cannot be
    chosen, and pointing at it says why.
  - **The test army:** the last entry in the faction list, "Standard force (test army)".
    Switches for its vehicles and the speeder's gun take the place of the army list.
  - **The computer's army:** a computer player gets one of its faction's ready-made
    armies for the match size at random, and the box names it. Its list starts with
    "Random"; choosing that again picks again. A person can choose any other army for it
    instead. The pick is made anew each time this screen opens or the faction, the match size
    or the computer's style changes. A rematch keeps both armies.
  - **Match size** and **Army builder** are at the bottom left.
  - **Start Match** starts a match of the selected scenario, which begins with
    deployment as usual.
  - **Offered scenarios:** the Fixed Scenario, Offset Front, Long Front, Opposite
    Corners and Dead Signal, listed explicitly in the scene. There is no file discovery.
  - **Returning to it:** through **Choose scenario** after a game ends, or
    **Leave match** during one (see Computer opponent below). The scenario just
    played is selected to begin with.
- **Army builder** (`ArmyScreen`): opens from the scenario-selection screen.
  - Side by side: the saved and ready-made armies, the faction's units, the army so
    far, and the chosen unit with its size, options, characteristics and weapons. A squad on
    foot has a switch for its faction's transport, or the reason why it cannot have one.
  - The points, the slots and every rule the army breaks always show at the bottom.
  - Armies can be named, saved, copied, changed and deleted. Deleting asks first, and
    so does leaving changes unsaved. Opening a ready-made army starts a new one from it.
- **Match screen:** every box has a fixed place. None moves, grows, covers another
  box or covers the battlefield, whatever it has to say.
  - **Top strip** (above the battlefield): the round, who acts first, all six phases
    with the current one lit, the score (which changes only at scoring checkpoints),
    and the Menu button that leaves the match. In a match with a computer the speed
    button is there too.
  - **Your move** (top right): who must act and what, one instruction, and every
    button and choice of the moment.
  - **Squad** (below it): the selected squad; while wounds are allocated, the squad
    taking them; during deployment, the squad in hand.
  - **What just happened** (bottom right): the results.
  - **Army strip** (under the battlefield): every squad of both sides.
- **Terrain (display only):** drawn by the game in muted colors, to exactly the outline
  the rules use, on the scenario's own ground (`ScenarioData.ground`).
  - **Pointing at a piece** shows its name and what it does beside the mouse. A squad
    standing there hides the label.
  - **Cover before a shot:** pointing at an enemy the squad may shoot shows, in "Your
    move", the cover that enemy has from this squad ("Raider Squad: light cover from
    Line Squad (saves +1)"). It stays while a shot waits for its confirming click.
- **Look:** dark iron boxes. Brass marks what to do next, and blue and red mean only
  the two players. Headings are in Barlow Condensed and text in Barlow, shipped with
  the game under the SIL Open Font License (`assets/fonts/barlow/OFL.txt`). No text is
  smaller than 13 at the design size.
- **Your move (interface behaviour, not a rule):**
  - **Heading and instruction:** the player who must act and the task ("Player 1:
    move Line Squad"), then how to do it with the mouse or keys. Everything said is
    read from the controllers: the phase and game over, the selection, who may act
    and why not, and the pending shot, charge preview, Assault declaration, wound
    allocation or deployment. It holds no state and rules nothing.
  - **Refusals and previews** take the instruction's place until something changes.
    They never touch the last result.
  - **Deployment:** the facing and the legal zone, four rotation buttons, and a button
    that places another squad first. The board highlights the placing player's zone
    and previews the squad's bases at the mouse: all green where the placement would
    be accepted. Otherwise the models at fault are red and the rest amber. An arrow
    shows the facing.
  - **Activation phases:** Activate or End activation, Regroup, the Weapon button for a
    squad with a choice of weapons, and a vehicle's turning and repair buttons. A
    squad that cannot act gets its reason. A squad with nothing it can shoot is told
    so before it is asked to choose a weapon.
  - **Wound allocation:** a button for each model, twelve without scrolling, shown only
    when the defender has a real choice. Models the next wound may not go to are
    disabled. Hovering a button rings that model on the battlefield in cyan until the
    pointer leaves or the options change, without affecting the choice.
  - **Assault declaration:** a button for each valid target, as well as the
    right-click.
  - **Computer's turn:** the computer's style and the squad it is playing, and no
    buttons.
  - **Game over:** the result, Rematch and Choose scenario.
- **What just happened (interface behaviour, not a rule):**
  - **Outcome first:** each result gives its title, its dice and what came of it.
    "Model by model" opens the full report in the same box, which scrolls.
  - **Dice:** shooting and close combat show their dice as D6 faces, in stages: Hits
    (every attack die), Wounds (one die per hit) and Saves (one die per wound that
    could be saved). A weapon that rolls its Damage adds a fourth, with a die for each
    unsaved hit. Beside each stage are its tally and the number needed ("2 of 4, on
    4+"); where models needed different numbers, each is listed once ("on 4+/3+").
    A stage without dice says why.
  - The dice are always those of the result beside them, with the outcomes resolution
    recorded. The display rolls no game dice and judges nothing. It appears as soon
    as the dice are rolled and never waits for the allocation.
  - Each stage rolls for about a third of a second and settles; successes are pale
    dice and failures dark, outlined ones. A newer result waits until the dice on show
    have settled and been seen for a moment.
  - **Earlier results:** arrows step through every result of the match. A new result
    returns to the latest.
  - **What is a result:** a shot, a strike, an engagement (with the dice of every
    strike in it), a squad's movement, a charge, the Morale phase, a rally test, a
    regroup, consolidation, and the end of a round with its scoring, its close combats
    and the roll for who acts first, including any tie that was rolled again.
- **Army strip:** each squad shows its models left (its wounds, for a vehicle). Squads
  that have acted this phase are dimmed, Shaken and Broken ones marked, and destroyed
  ones stay in place, crossed out. Clicking one selects its squad, or takes it in hand
  during deployment.
- **Battlefield grid (display only):** faint lines every 3 board units and stronger
  lines every 6, aligned to the board's coordinates. It never constrains positions
  or changes any distance.
- **Movement overlay:** shows the selected squad's remaining movement range only
  while it could be given an ordinary move order: in the Movement phase, while it is
  the activated squad, its movement is not complete and engagement does not hold it.
  A squad yet to activate, one whose activation is over, and a rally-only activation
  show no range; the line from where it began the turn stays. It also shows the
  selected squad's charge reach in the Charge phase, and rings on valid shooting
  targets in the Shooting phase: full where the shot would reach, faint and dashed
  where the target is visible but out of range ([section 6](#6-shooting)).
- **Unit art (display only):** every unit has two looks, which the View button and
  the V key switch between at any moment for the whole battlefield. The art view, used at
  first, shows figures seen from above; the tactical view shows white symbols on the players'
  colors. The choice is kept in the settings file.
  - Bases and hulls are drawn at the size the rules measure; guns and limbs may reach past them.
  - Figures on foot turn to face the way their squad moved, the squad it shot at or the enemy it
    fights. This is drawing only: the facing the rules keep is untouched, and vehicles turn by
    the rules alone. Symbols on foot stay upright.
  - Looks: HTO wears clean, patched pale armor, and ISO Frames never show a cockpit or pilot; the
    True Sons wear bright rust cloaks that vary within a squad; the Alchemists have green skin
    and brass tanks, and Chrysalids are people who chose a spider's body; the Tribes wear undyed
    canvas, hides and work clothes, with no electronics.
  - A model with a special weapon shows it: a weapon bought as an option in the army builder,
    for one model, the leader or the whole squad. In the tactical view the model has a white
    dot instead. Vehicles show their chosen gun in the art view and get no dot, since each has one.
  - The squad box shows the squad's leader, and the army builder every unit, in the view last
    used (`UnitPicture`). The chosen unit shows its leader, an ordinary model and each model
    armed differently. The army builder draws everyone in Player 1's blue.
  - `SquadData.art` names the drawing. `UnitFigures` and `UnitSymbols` hold them, and `UnitAtlas`
    draws each once, at twice its size on the screen, into one picture the tokens copy from.

  ![The art view, with every marker shown](images/units-art-view.png)

  ![The tactical view of the same moment](images/units-tactical-view.png)

  ![Each unit as it comes and with its special weapons, in both views](images/units-special-weapons.png)

  ![The army builder](images/units-army-builder.png)

- **Squad tokens (display only):**
  - The selected squad has a thin gold ring around every living model, whatever
    its size or state; it follows casualties and clears when the selection changes.
  - In an activation phase, squads that can still act this phase keep full colour.
    Squads that cannot (already activated, engagement-restricted, or otherwise
    ineligible) are dimmed. The active squad has a white ring at its leader, and an
    engagement-restricted squad a dashed red-orange ring there.
  - Deployment, procedure steps and game over show no availability: every token is
    drawn plainly.
  - The Shaken arc and Broken cross stay on the leader, drawn above the dimming.
  - Availability is read from the activation controller; it never decides it.
- **Objective markers:** show live control (neutral, player colour, or contested in
  both colours), independently of the score.
- **Weapon types on screen:** a gun's type stands beside its name in the squad box, on the
  Weapon button and in the army builder, which also explains each type the chosen unit
  has. Results name what a type added: double shots, standing still, the Assault bonus of
  a charge and the Pistol attacks.
- **Damage on screen:** the squad box names each weapon above Damage 1, and the
  Weapon button gives its Damage. During allocation the instruction says how many
  wounds the next hit takes, and reports give the hits and the wounds they took
  separately.
- **Controls:**
  - during deployment, right-click inside your zone places the squad in hand.
    Q/E rotate it 15° and Shift+Q/Shift+E 90°;
  - left-click selects a squad. In the Movement phase, dragging from a model of
    the selected squad previews and, on release, orders its move, activating
    it if needed ([section 5](#5-movement));
  - double-click activates one of your squads (on release, and not if the press
    became a drag). It uses the same path as the
    Activate button, so the same checks apply: wrong player, already activated,
    ineligible this phase, deployment and game over all refuse it. Clicks on
    interface panels never reach the battlefield;
  - right-click on the battlefield orders a move;
  - right-click on an enemy squad targets it when shooting, charging or declaring
    an Assault target (in Assault, a squad that is not a valid target is
    explained and the declaration stays pending). In the Shooting phase this also activates the selected
    squad if needed, and a target out of reach needs a second right-click to
    confirm ([section 6](#6-shooting)). In the Charge phase the first right-click
    shows a maximum-reach preview and the second confirms and rolls
    ([section 9](#9-charge-and-engagement)). A right-click elsewhere cancels.
- **Display:**
  - During an Assault target declaration, the declaring squad is ringed in
    solid violet and its valid targets in dashed mint ([section 10](#10-assault)).
  - The interface is laid out for a 1600 × 900 design size and scales with the
    window: canvas-items stretching with the "expand" aspect. The battlefield is
    1200 × 800 of it. At 1920 × 1080 the battlefield and models are the same size as
    in the earlier 1280 × 720 layout.
  - At 16:9 sizes (1920 × 1080, 2560 × 1440) it fills the window exactly.
  - Other shapes add empty space instead of black bars, with the whole screen
    centred in it.
  - The window opens maximized and can be resized.
  - Display scaling never changes board units, model sizes or any distance.

### Vehicles on screen

**Status: Implemented.** The rules are in
[section 3](#vehicles-the-armored-walker).

- **Facing:** in the tactical view an arrow on the token points to its front, and a dark band
  marks its rear; in the art view the figure itself faces its front. The driven vehicles are
  drawn as their hull, at its true shape and size.
  Selection, hover and target outlines follow it, and a click anywhere on it selects it.
- **Moving:** the outline shows where it can get to with turning paid for.
  Dragging previews the turn, the path, and the movement each uses.
- **Reversing:** a Reverse button, or R, has the next move of a tank, a speeder or a transport go
  backward. The outline shrinks to where it can back up to, and the preview gives the
  cost of the turn and of reversing. After that move it drives forward again.
- **Gun arcs:** in Shooting, the selected vehicle's gun shows the area it can fire into,
  out to its range. For a tank it is the gun that fires next; the weapon button changes
  which goes first. Until it has been pressed, or the tank activated, "Your move" says to
  choose the first gun, because a click on a target is refused.
- **Turning on the spot:** in Movement, Q and E turn it 15° and Shift+Q and
  Shift+E 90°, as do four buttons in the "Your move" box. It happens at once. Hovering over a button
  shows where the turn would leave the vehicle.
- **A turn that is blocked:** the preview draws the hull in red where it would stop, with a
  red ring round a model in its way, and "Your move" says why.
- **A drive beyond repair:** "Your move" says the vehicle cannot move, and whether it can
  still turn on the spot.
- **Repair:** the "Your move" box has a button for each system with major
  damage, only in Movement and only before it has moved.
- **Zone struck:** shooting and charge previews mark the zone that would be
  struck, with its save.
- **Deploying:** a walker in hand starts facing the opponent's zone; the
  preview arrow and the facing in "Your move" show it.
- **Damage:** the squad box lists wounds, both saves and the damaged systems,
  and names the Stomp once the walker strikes with it ("Weapons: catastrophic
  (Power fist destroyed; Stomp in close combat)"). The dice show the
  save each zone needed, and the outcome gives the system damage roll and its effect.
- **Destruction:** the report gives the roll and whether it exploded ("Destroyed:
  4+2=6, catastrophic: it explodes", or "Destroyed: 3. Die 6: it explodes"),
  then a line for each squad the blast reached ("Blast on Player 1's Line Squad:
  3 hit, 1 saved, 2 removed"), each walker's system damage or own destruction
  under its line. In close combat the lines follow the engagement result.
- **Long reports** scroll inside the results box.

### Factions on screen

**Status: Implemented.** The rules are in [section 3](#faction-forces).

- **Choosing an army:** a faction and one of its armies, in each player's box on the
  scenario-selection screen, with the squads it brings.
- **Squad box:** names the squad's rule and whether it is active, marks Rending
  weapons, and shows the armor save and Leadership the squad has now, for every
  squad.
- **Weapon button:** marks a Rending weapon.
- **Reports:** give the number of Rending wounds and the save they left, and say
  when a squad adapts. The dice show the save each wound needed.
- **Abilities:** buttons under Activate list the squads a Surgeon or a Catalyst can help
  and the Frames a Linked Cyborg can link to, and ask for a Strategist's second activation. Selecting a squad with an ability draws a
  dashed line as far as it reaches. The squad box lists its abilities.
- **Marks:** the elders mark with a right-click, as if shooting. A marked squad has four
  pink ticks around its leader and "Marked" in the army strip.
- **Linked Frames:** have three pale green arcs around them and "Linked" in the army strip. Reports
  say how many rolls of 1 were rolled again; the dice show the second rolls.
- **Shielded heroes:** are not ringed as targets, and the screen names the squad that
  shields them.
- **Wards:** the report says when one prevented a hit.
- **Commander:** selecting the ISO Frame or the Kill-Team Officer draws a dashed ring as far as its command
  reaches. Morale reports show the bonus ("+1 Command Net") and mark tests taken
  because it was lost. The report of its destruction announces them.
- **Charges:** the report shows both rolls when Speed Burst is used, and the charge
  preview mentions it.
- **Agile vehicles:** the drag preview and the turn buttons say that turning is free.
- **Breakaway:** the drag preview, and the report once it has moved, say that the
  Alter Frame can still shoot and charge.
- **Casualties:** a squad of more than six models gets its buttons in three columns
  instead of two, and one of more than twelve in four, so that they fit without scrolling.
  Names are never cut off: a long one takes a second line.

### Computer opponent

**Status: Implemented.** The computer can play either seat, or both. It follows
the same rules as a person, gets no bonuses and cannot see dice in advance.

- **Choosing it:** the scenario-selection screen sets each seat to Person,
  Computer (Objective) or Computer (Aggressive). Both start as Person. Rematch
  and Choose scenario keep the choices.
- **Styles:** Objective moves to take and hold objectives, and charges only when
  it expects to come out ahead. Aggressive closes with the enemy and charges
  when it would arrive on a 4 or more. They are styles, not difficulty levels.
  Both look one order ahead.
- **Pacing:** its orders play automatically. The speed button (Slow, Normal,
  Fast) sets the wait between them to 2, 1 or 0.25 seconds. It also waits for
  models to finish moving and dice to finish rolling. There is no pause or step.
- **Orders:** while a choice is the computer's, the mouse and keyboard give no
  orders, but squads can still be selected. Each side removes its own
  casualties, whoever's turn it is.
- **Who is acting:** on the computer's turn the "Your move" box names its style and
  the squad it is playing, and offers no buttons.
- **Thinking:** it judges a move by where the squad's leader would stand, as if the
  squad were one shape, and works out every model's way only for the move it picks.
  If that move turns out not to be allowed, it takes the next best. The orders are
  the same as when every move was worked out in full.
- **Vehicles:** both styles deploy, move, turn, repair, shoot and
  charge with every vehicle, and fight against them. They
  also reverse where that is the better place or facing, fire both of the tank's guns, and count
  on the ram when they consider a charge.
- **Transports:** both styles start a match with a squad inside. It gets out near an objective
  or an enemy, or when the transport is nearly destroyed or cannot move. They never get back
  into one.
- **Damage:** both styles count a weapon's Damage when they choose
  targets and charges, leaving out what would be lost on models with few wounds.
- **Factions:** both styles play every force, and count Rending when they choose
  targets and charges. They also count Speed Burst when judging a charge, pick between
  the ISO Frame's guns by expected damage, and walk Nilen out of combat when that
  gives a better position. They do not plan for the other faction rules: they neither
  guard nor hunt the commander, nor plan routes over difficult ground.
- **Abilities:** both styles use a Surgeon or a Catalyst as soon as they can, link the
  Frame that can expect to do the most this round, ask for the
  Strategist in the Shooting phase, count an Aura when judging a charge, and mark the enemy
  most of their squads are near before anyone else shoots. Squads that help others stay close
  to them. Neither style plans around enemy Wards or shields its own hero on purpose.
- **Weapon types:** both styles fire the weapon expected to hurt most. They fire double
  shots unless the charge they would give up is worth more, lean towards shooting the
  squad they mean to charge with Assault weapons, count Pistols when judging a charge,
  and weigh standing still when a squad has Heavy weapons and a target.
- **Tactics cards:** both styles pick three cards that suit both armies, with some chance in it,
  and can play every card. They keep a card when it would do little, and grow less choosy in the
  last two rounds. They never look at what the other player holds (`TacticsJudge`).
- **Leave match:** in every match, the Menu button at the top right of the battlefield returns to
  the scenario-selection screen after a confirmation. Once the game is over,
  Choose scenario takes its place.

## 14. Technical Architecture and Testing

**Status: Implemented.**

The architecture separates authoritative game state and rules from visual
presentation. Core responsibilities include:

- Battle and squad state.
- Deterministic rules and resolution.
- Turn and activation management.
- Phase-specific controllers.
- Terrain and objective setup and validation.
- Visual layers and UI feedback.

Rules are testable independently wherever practical. Controllers coordinate
rules rather than duplicating them.

The project uses a native headless Godot GDScript test runner
(`tests/run_tests.gd`), not an external test framework. The runner detects
script errors and has an explicit list of expected errors.

*Implementation notes:*

- **Main scene:** `scenes/core/Main.tscn`, driven by `scripts/core/Main.gd`.
  - `Main` builds a match from one `ScenarioData` resource: board size, round
    limit, terrain, objectives, squads already placed, the forces to deploy and
    their zones.
  - It validates the scenario, wires the controllers and UI, and runs deployment
    (`DeploymentController`, rules in `DeploymentRules`) before starting round 1.
  - A force entry (`ForceEntry`) gives a shared squad template its own ID and
    player, so both players field identical squads.
  - **Rematch:** `Main.start_new_match()` replaces the whole scene with a fresh
    instance built from the same scenario, so no state can carry over.
  - **Scenario selection:** `ScenarioSelect` hands the chosen `ScenarioData`
    resource to the one shared match scene, `Main.tscn`. It keeps no copy of the
    scenario and builds nothing itself. `Main.return_to_scenario_selection()`
    swaps the match for the selection screen. Every swap goes through
    `Main.replace_scene()`.
  - **Computer opponent:** `SeatSettings` (the match size, who plays each seat and
    with which army, and the speed) is handed from the selection screen to the match and on to each
    rematch. `ComputerController` gives the computer's orders. `MatchDecisions`
    finds the legal options and gives orders through the game's controllers; the
    styles score those options. All are in `scripts/computer/`, and the playtest
    bot uses the same code. Thinking is spread over frames, the check of a move
    included (`MovementController.begin_check`), and a move is always planned
    before it is ordered. The order that follows a check or a preview takes the
    plan already made. A choice that takes long gets more of each frame
    (`ComputerController.LONG_THINKING_BUDGET_MSEC`).
  - **Web build:** single-threaded, so it needs no special server headers. Sound
    is mixed on the same thread as the game, so the browser prepares 200 ms ahead
    (`audio/driver/output_latency.web`); with Godot's 50 ms the music broke up.
  - **Development wrapper:** `scenes/core/OffsetFront.tscn` inherits `Main.tscn`
    and only sets `scenario`. It is kept for opening Offset Front directly; its
    Rematch reloads it, and Choose scenario works from it as from any match.
- **Test fixture:** the existing tests run on the earlier placeholder setup, now
  `tests/fixtures/legacy_scenario.tres` (two squads already placed, no
  deployment).
- **Code layout:** authoritative state lives in `BattleState`, `SquadState` and
  `ModelState`. Rules are pure functions in `*Rules` scripts. Controllers apply
  them, and visual layers under `GameBoard` only draw.
- **What fails a test:** a failed check, scripted dice running out, any GDScript
  runtime error, or a logged error count that differs from the test's entry in
  `EXPECTED_ERRORS`. Deliberate negative tests print "(the next error is
  expected)" before their errors.
- **Dice:** rules take an injected dice roller. Tests use scripted dice for
  deterministic results.

## 15. Implementation Status

Milestones in the order they were delivered, all merged into `main` (PR #95, `30613d3`) except the last:

| Milestone | Scope |
|---|---|
| Tasks 1.1–1.6 | Core state, scene foundations, squad profiles, movement, activation, and phase progression |
| Task 1.7 | Shooting foundations |
| Task 1.8 | Wound, save, and casualty resolution |
| Task 1.9 | Assault foundations |
| Task 2.0 | Morale resolution |
| Task 2.1 | Terrain foundations |
| Task 2.2 | Individual model positioning |
| Task 2.3 | Charge and assault system |
| Task 2.3.1 | Engagement restrictions and integration cleanup |
| Task 2.4 | Engagement shooting restrictions |
| Task 2.4.1 | Required engagement context |
| Task 2.4.2 | Charge test stability |
| Task 2.4.3 | Test runner error detection |
| Task 2.5.1 | Fixed objective foundations |
| Task 2.5.2 | Objective scoring and victory conditions |
| GDD v0.3 reconciliation | The rules decisions in version 0.3 (see the revision history) |
| Task 3.1 | Fixed forces, scenario setup, deployment and new match |
| Refinement 1 | Sequential wound allocation |
| Refinement 2 | Shooting target feedback |
| Refinement 3 | Double-click activation and display adaptation |
| Refinement 4.1 | Squad selection and availability feedback |
| Refinement 4.2 | Battlefield grid and movement feedback |
| Refinement 4.3 | Automatic allocation of forced wounds |
| Refinement 4.4 | Automatic Morale phase |
| Refinement 4.5 | Shooting: implicit activation and automatic passes |
| Refinement 4.6 | Charge: implicit activation and maximum-reach preview |
| Refinement 4.7 | Drag-based movement |
| Refinement 4.8 | Assault declaration feedback |
| Refinement 4.9 | On-board action prompt |
| Scenario 2 | Offset Front, the second playable scenario |
| Force-profile reconciliation | Line Squad of ten models; Assault Squad Leadership 5 |
| Movement cohesion and 5×N formation | Voluntary moves keep cohesion; small-base squads deploy in ranks of five |
| Movement congestion | Slot matching, bounded detours and waiting on moving squad-mates in voluntary moves (PRs #40 and #41) |
| Shooting and allocation feedback | Short reports for shots that hit nothing; the hovered model ringed during allocation (PRs #43 and #44) |
| Scenario selection | A selection screen, Rematch and Choose scenario (PR #45) |
| Ranged dice | Hit, wound and save dice shown for each ranged attack (PR #47) |
| Formation rotation | Rotation at deployment, kept when the squad moves (PRs #48 and #49) |
| Playtest bot | Scripted players that run full matches and report faults (PR #50) |
| Charge phase fix | The phase ends when a charge destroys the last enemy squad (PR #51) |
| Computer opponent | Either seat or both, two styles, speed setting, Leave match (PR #52) |
| Freed squads | A squad freed from combat during Movement gets its own activation (PR #53) |
| Friendly pass-through | Models may move through their player's other squads (PR #54) |
| Armored walker | The first vehicle: facing, armor zones, system damage and repair, as an optional fourth unit (PR #56) |
| Weapon Damage | A Damage value for each weapon, fixed or rolled; the power fist has 2 (PR #58) |
| Keeping clear of the enemy | Ordinary moves end more than 1.0 from every enemy model (PR #59) |
| Heavy weapons | An infantry squad that fires one cannot charge that round (PR #60) |
| Roll for who acts first | A D6 each at the start of every round; the higher acts first (PR #61) |
| First two factions | A choice of force for each player: Standard, Tribes of the Last Earth or Venusian Alchemists; Rending (PR #62) |
| Second two factions | HTO Remnant and True Sons of Aries; Agile vehicles, Command Net, Speed Burst, Breakaway, Dust-Born (PR #63) |
| Report and weapon panel fixes | Long reports stay on the screen, and the weapon panel stays off the battlefield (PR #64) |
| Match screen | Fixed boxes around a battlefield of the same size, one place for orders, results with dice for shooting and close combat and a history, and a strip of both armies (PR #65) |
| Scenario screen | A map of each scenario, and a box for each player with the squads the chosen force brings (PR #66) |
| Terrain overhaul | Cover that depends on the shot, six terrain pieces, Ruin Walker, new layouts for both maps and a new look (PR #67) |
| Army builder, first step | Points, slots and unit sizes with today's units, saved and ready-made armies, the army screen, faster computer moves, and room for every squad in deployment (PR #68) |
| Army builder, second step | HQ units, special weapons, leader upgrades and abilities for the Tribes and the Alchemists (PR #69) |
| Army builder, third step | The same for HTO and the True Sons, with an Elite Frame each and two Support Frames for the True Sons (PR #70) |
| Army builder, fourth step | The computer picks one of its ready-made armies at random, 24 ready-made armies, and a first round of cost tuning (PR #71) |
| Display fixes | Long model names fit the wound buttons; the army builder is centred in the window (PR #72) |
| Background music | Music for the menus and for matches, with a Music button (PR #73) |
| Hover and friendly movement | Speeders pass over models, vehicles and low terrain; own vehicles block movement and sight; squads find room among friends (PR #93) |
| Tank and speeder | The test army on the scenario screen, with a tank and a speeder: ramming, reversing, skimming and a tank's two guns (PR #75) |
| Transport | A transport in the test army: a squad gets in and out, starts the match inside, and may shoot from an Open Top (PR #76) |
| The factions' transports | One transport for each faction, bought with a squad in the army builder (PR #77) |
| HTO's tank and the True Sons' speeder | Both in the army builder, eight ready-made armies with vehicles, and adjusted vehicle costs (PR #78) |
| Browser version | Faster computer turns and unbroken music in a browser (PR #79) |
| Deployment facing | Every squad starts facing the opponent's zone (PR #80) |
| Vehicle hulls | Box-shaped hulls for the tanks, transports and speeders (PR #81) |
| Vehicle hints | Clearer instructions for the tank's guns and for a wrecked drive (PR #82) |
| Weapon types | Pistol, Assault, Rifle and Heavy, one rule each, for squads and vehicles (PR #83) |
| Long Front and Opposite Corners | Two more scenarios that differ in where armies deploy and where objectives lie (PR #85) |
| Dead Signal | A scenario where two of five relays score each round, known one round ahead (PR #86) |
| Tactics cards, first step | Secret picks before deployment, ten base cards of five types, and a computer that picks and plays them (PR #87) |
| Tactics cards, second step | A card for each of the five scenarios and two for each faction (PR #88) |
| Sound effects, first step | Sounds for weapons, fighting, match events and buttons, with a Sound button (PR #89) |
| Sound effects, second step | Sounds for squads on the move (PR #90) |
| Unit art, first step | Every unit drawn from above or as a symbol, with a View button (PR #91) |
| Unit art, second step | Special weapons on the models that carry them, and unit pictures in the squad box and the army builder (PR #92) |
| Attack animations | Shots, strikes, saves and losses on the battlefield, with the result in words (PR #94) |
| Bike engines | The Dust Riders sound like bikes (PR #95) |
| Campaign, first step | Five linked matches, a company that carries its losses, salvage, refits and saving (PR #96) |
| HTO's second Troop | Recon Teams that deploy ahead, and Troopers that count double for objectives (PR #97) |
| The Tribes' second Troop | Ambushers, who arrive along an edge as round 2 opens (PR #98) |
| The Alchemists' second Troop | Hydroids, who grow a lost model back each round (PR #99) |
| The True Sons' second Troop | Gangsters, who shoot at whoever charges them (PR #100) |
| Campaign, second step | Traits the player awards, and scars for heroes and vehicles that fall (PR #101) |
| Campaign, third step | Four named commanders who lead the rival, learn and are scarred (PR #102) |
| Campaign, fourth step, first part | The powers of Probe pieces and their growing price (PR #103) |
| Campaign, fourth step, last part | Briefings, passage papers, endings and the last scene (in review) |

Sections 2–14 are implemented as described.

**Test suite:** 896 tests, 0 failed, with the campaign's story.

## 16. Remaining Design and Development Work

**Status: Undecided.** Nothing in this section is approved for building. The order in which
the larger areas are taken up is in [section 17](#17-roadmap).

### Areas not designed yet

- **More scenarios.** Salvage Run is designed but set aside ([section 12](#salvage-run)). A scenario's board size, round limit, objectives, terrain, rectangular zones
  and first deployer, and scoring in pairs, are already data. Any other way to score needs new rules.
- **Art:** units are simple shapes drawn by the game.
- **The campaign's other steps:** designed and approved, each to be built on its own
  ([section 12](#the-campaign)).
- **Further factions.**
- **Saving a match.** Armies and settings are saved; a match in progress is not.
- **Online play.** A match needs two people at one computer, or the computer opponent.
- **Accessibility.**
- **Releasing the game,** beyond the packages made for testers.

### Balance, waiting for people's matches

- Point costs were tuned with computer matches only.
- HTO's ready-made armies won about 38% of computer matches on Long Front and Opposite Corners.
- Tanks were almost never destroyed in computer matches, and few transports were. HTO's
  ready-made 500-point tank army was weak before the latest costs. The project lead left
  this for later, and infantry get no stronger anti-tank weapons.
- No person has yet reported seeing a vehicle explode.
- Tactics cards, in computer matches on all five maps, 160 in each set from the same seeds (draws
  count half). Nothing has been tuned:

  | | No cards | Free picks | Both take their scenario and faction cards |
  |---|---|---|---|
  | Tribes | 52% | 56% | 56% |
  | Alchemists | 51% | 53% | 52% |
  | HTO Remnant | 42% | 51% | 44% |
  | True Sons | 54% | 41% | 48% |
  | Player 1 | 48% | 56% | 45% |

  The True Sons lose the most with free picks. Player 1's share moves both ways, which looks like
  chance. The computer seldom finds a use for Field Repairs, Through the Gaps or Ancestors' Fury.

### Open design questions

- **Leaving combat:** whether a Broken squad should find it harder to escape
  melee, or be unable to. The project lead raised this without deciding it, and
  the rules in [section 7](#7-morale) stand meanwhile.
- **Cohesion after forced moves:** charges and fall-backs can leave a squad
  scattered ([section 5](#5-movement)). Whether to change that waits for playtests.

### Ideas kept for later

- **Special weapons or abilities that change system damage:** a severity roll
  without the bonus for wounds, or a bonus for hits on the rear, as the Weak Spot card gives.
- **Free strikes** at a clumsy vehicle that leaves close combat.
- **A beast for the Tribes,** in place of a fighting vehicle.
- **Split fire:** a squad's special or heavy weapons firing at a target of their own. Set
  aside on December 31, 2026.
- **The Frame Crew,** built but not offered ([section 3](#set-aside-the-frame-crew)).

### Decided against

- Mirroring Player 2's formation at deployment.
- Difficulty levels for the computer: it has styles instead. It also has no pause or step.
- Moving a squad on one shared base: models keep their own positions.
- Stronger anti-tank weapons for infantry.

### Known limits

- **Rematch timing:** the Rematch button appears only after a game ends. Leave
  match returns to scenario selection at any time during a match.
- **Deployment:** a person can leave no room for their last large squad, and a placed squad
  cannot be taken back.
- **Browser:** closing the page within a moment of saving an army can lose it.

## 17. Roadmap

**Status: Phases and order approved on January 1, 2027. Phases 1, 4 and 5 are designed.**

Every phase the project lead chose before this is built and merged
([section 15](#15-implementation-status)). After the first matches the project lead found
the infantry rules sound (December 28, 2026). Testers have a Windows and a browser version
from before the weapon types.

| Phase | What it adds | What it needs first |
|---|---|---|
| 1. Scenarios | New ways to score, deploy and win | Nothing; five are built |
| 2. Rules and balance | Answers to what playtests show | Matches played by people |
| 3. Sound and unit art | Sounds for combat and events, and recognizable units | The look of each faction |
| 4. Tactics | A few one-use tricks for each side | Best after scenarios |
| 5. Campaign | Linked matches, veterans and salvage | Scenarios, and saving between matches |
| 6. New factions | Four more, each with one new system | The lore master; one needs tactics |
| 7. Saving, replays and online play | Resume, watch again, play apart | Nothing for saving |

**How the phases run.** One phase is built while the next has approved requirements and the
one after is being designed. Phase 2 starts whenever playtest reports arrive. Each phase gets
its own design, requirements and approval before it is built.

**The ideas in phases not yet designed are starting points, not decisions.**

### Phase 1: Scenarios

Requirements approved on January 1, 2027, in three steps. Each scenario is a fixed map with its
own mission, and lasts five rounds ([section 12](#12-objectives-and-victory-conditions)).

| Step | Scenarios | State |
|---|---|---|
| 1 | Long Front and Opposite Corners | Built (PR #85) |
| 2 | Dead Signal, with the computer playing it | Built (PR #86) |
| 3 | Salvage Run, with the computer playing it | Designed, set aside on January 1, 2027 |

Breakthrough, in which one side tries to leave by the far edge and the other to stop it, is
left for later. Its sides are unequal, so it is the hardest to balance.

### Phase 2: Rules and balance

First answers to try, each only if people's matches show the problem:

| If playtests show | First answer to try |
|---|---|
| Tanks are too safe | Raise the cost, then lower wounds or the front save |
| Hits on a vehicle's rear feel pointless | Add 1 to the system damage roll for them |
| Broken squads leave close combat too easily | Each enemy model touching them strikes once as they go |
| Squads stay scattered after a charge | They must close up in their next move first |
| One faction wins too often | Change costs first, rules last |
| Explosions are too common | Drop the bonus for extra wounds, a flat 31% |

### Phase 3: Sound and unit art

Requirements for the sound effects approved on January 1, 2027, in two steps.

| Step | Sounds | State |
|---|---|---|
| 1 | Weapons, fighting, match events and buttons | Built (PR #89) |
| 2 | Movement: marching boots and other ways to move, walkers and engines | Built (PR #90) |

Requirements for the unit art approved on January 1, 2027, in two steps
([section 13](#13-user-interface) describes the two views).

| Step | Unit art | State |
|---|---|---|
| 1 | Every unit on the battlefield in both views, the View button, figures that turn | Built (PR #91) |
| 2 | Special weapons on the models that carry them; unit pictures in the squad panel and the army builder | Built (PR #92) |

The attack animations ([section 13](#13-user-interface)) followed on the same day, asked for
by Garrett to make attacks clearer: built (PR #94).

### Phase 4: Tactics

Taken up before phase 2, which waits for playtests. Requirements approved on January 1, 2027,
in two steps ([section 4](#tactics-cards)).

| Step | Cards | State |
|---|---|---|
| 1 | Picking, playing, the computer and the ten base cards | Built (PR #87) |
| 2 | One card for each of the five scenarios and two for each faction | Built (PR #88) |

### Phase 5: Campaign

Five linked matches against the computer on a branching road, hunting for pieces of the Probe
([section 12](#the-campaign)). Approved on January 1, 2027, to be built in four steps.

| Step | What it adds | Status |
|---|---|---|
| 1 | The road, the company, losses, salvage, refits and saving | Built (PR #96) |
| 2 | Scars for heroes and vehicles that fall, and traits the player awards | Built (PR #101) |
| 3 | The enemy's four named commanders | Built (PR #102) |
| 4 | The powers and growing price of Probe pieces, briefings and endings | Powers built (PR #103); the story in review |

### Phase 6: New factions

The lore master's handoff names four more, each needing one system the game lacks:

| Order | Faction | New system |
|---|---|---|
| 1 | RHI, holders of Earth's orbital platforms | Strikes booked a round ahead |
| 2 | The Turning Wheel, the returning dead | Models that come back |
| 3 | Jovian Wreck-Kin, a mind in the wreckage | Terrain that moves |
| 4 | Lunar Vaultholders, archivists with stolen tricks | Hidden choices, built on tactics |

This order follows building effort and may change. The setting rules out, for this era: Ego
Lenses, living metal, servitors, Ancillian weapons and nanites, and Siris as a named power.

### Phase 7: Saving, replays and online play

Recording every order and the dice seed could serve all three. Steps: save and resume, then
replays, then sharing an army as text, then online play. Online play needs a server and upkeep,
so whether to build it is asked again after the first three.

---

## Revision history

| Version | Date | Changes |
|---|---|---|
| 0.2 | November 5, 2026 | Consolidated design baseline. |
| 0.3 | November 6, 2026 | Rules decisions: Shaken squads cannot charge; a Broken squad that is charged tests at once (pass rallies to Steady with no special restriction, fail destroys it); an engaged Broken squad may attempt its ordinary rally; every Broken engagement participant falls back at Consolidation, and a failed assault-loss test no longer causes immediate fallback; an already-Broken squad on the losing side takes no assault-loss test; the Consolidation contact snapshot is captured before any fallback; shooting range is measured base edge to base edge; invalid terrain prevents the game starting. Distance conventions table added. |
| 0.4 | December 1, 2026 | Fixed forces (Line, Assault and Support Squads for both players); sergeant +1 Leadership, lost when the sergeant is removed; models may carry several ranged weapons, one fired per shot by player choice; the fixed scenario (terrain, zones, objectives, five rounds), with scrubland as light cover and difficult terrain; deployment before round 1; New match. |
| 0.5 | December 1, 2026 | Sequential wound allocation: within one damage resolution, a model that has received an unsaved wound takes the following wounds until destroyed; the defender chooses the first model and the next after each one is destroyed; nothing carries over between resolutions. |
| 0.6 | December 1, 2026 | Shooting target feedback (display only): a full ring where at least one firing model can reach the target, a faint dashed ring where it is visible but out of range, no ring otherwise. Order acceptance is unchanged. |
| 0.7 | December 2, 2026 | Double-click activation through the existing activation path; the display scales with the window (expand aspect, centred battlefield, opens maximized). No rules change. |
| 0.8 | December 2, 2026 | Selection and availability feedback (display only): the selected squad rings every living model; squads unable to act this phase are dimmed. No rules change. |
| 0.9 | December 2, 2026 | Display only: a coarser battlefield grid (faint lines every 3 units instead of every 1; strong lines still every 6), and the movement range is shown only while the selected squad can be ordered to move. No rules change. |
| 0.10 | December 2, 2026 | Interface only: an unsaved wound with exactly one legal recipient is allocated automatically; the allocation panel appears only for a real choice. Allocation rules are unchanged. |
| 0.11 | December 2, 2026 | Morale becomes an automatic procedure phase: ordinary tests are taken without activations, alternating from the priority player, and reported together; then Charge follows. The tests, modifiers and the timing of rally, charged-while-Broken and assault-loss tests are unchanged. |
| 0.12 | December 2, 2026 | Interface only, Shooting: a right-click on a target activates the selected squad and fires; a target out of reach needs a confirming second click; squads with no useful target pass automatically when their player has nothing else useful. Shooting rules, activation order and counts are unchanged. |
| 0.13 | December 2, 2026 | Interface only, Charge: a right-click on a target shows a maximum-reach (M + 6) preview of each model's path and projected base, computed by the same function as the real charge; a second right-click activates the squad if needed and declares the charge, rolling the D6 only then. Charge rules are unchanged. |
| 0.14 | December 3, 2026 | Interface only, Movement: dragging from a model of the selected squad previews every model's path and projected base (the same plan as the order) and, on release, orders the move, activating the squad if needed; a drag that exhausts movement ends the activation. Click orders, movement rules and activation eligibility are unchanged. |
| 0.15 | December 16, 2026 | Interface only, Assault: the squad that must declare its target is ringed in violet and its valid targets (the EngagementController's options) in dashed mint; the highlights follow each declaration and clear when strikes begin; a right-click on an invalid target explains why and keeps the declaration pending. Refinements 4.1–4.7 recorded as merged. No rules change. |
| 0.16 | December 17, 2026 | Interface only: a one-line action prompt under the battlefield says what the player can do now and with which input, in every phase, read from the controllers; Refinement 4.8 recorded as merged. No rules change. |
| 0.17 | December 17, 2026 | Offset Front, a second playable scenario: the same board, forces, zones and rules, with objectives on an offset diagonal and a non-mirrored terrain layout, launched from its own scene. Refinement 4.9 recorded as merged. Sections 1, 15, 16 and 17 brought up to date; an open reconciliation item records a possible conflict between the fixed forces (Line Squad size, Assault Squad Leadership) and an earlier approved baseline, without changing either. No rules change. |
| 0.18 | December 17, 2026 | Force-profile reconciliation with the approved unit decisions, not a balance pass: the Line Squad has ten models (one file, 1.2 apart, the existing pattern extended), and the Assault Squad's base Leadership is 5 (6 with its sergeant), as the Line and Support Squads'. Nothing else about the forces changes. The open reconciliation item is closed; Scenario 2 recorded as merged. |
| 0.19 | December 17, 2026 | Status brought up to date: every milestone through PR #35, the force-profile reconciliation, is merged, and `main` reports 425 tests, 0 failed. Links the first playtest plan (`docs/PLAYTEST_PLAN.md`). No rules or data change. |
| 0.20 | December 18, 2026 | Cohesion is enforced on voluntary moves: a squad in cohesion stays in cohesion, and a squad out of it may close up but not spread further; models wait or stop short rather than break it. The 1.0 distance is unchanged, and charges, fall-back, consolidation and casualties are unchanged. Small-base squads deploy in ranks of five (5×N); the Line Squad becomes two ranks of five. Formation (the preferred arrangement) is distinguished from cohesion (the enforced rule). |
| 0.21 | December 18, 2026 | Status brought up to date: PR #37 (movement cohesion and the 5×N formation, including its follow-up that keeps cohesion along the whole of every step) is merged, and `main` reports 439 tests, 0 failed. Limitations recorded: Player 2's formations are not mirrored, followers have limited obstruction handling, and the cohesion check is conservative. The playtest plan now covers formation and cohesion. No rules or data change. |
| 0.22 | December 18, 2026 | Movement congestion (voluntary moves only): followers are matched to the formation's slots by least total squared distance (a squad in formation keeps its own slots); a blocked model may take a few fixed detour steps that bring it closer to its slot, the leader only round its own squad-mates; a model blocked only by moving squad-mates waits instead of stopping; slides and detour steps no longer snap onto the target. Cohesion, allowances, terrain costs, Shaken limits, formation dimensions and charge, fall-back and consolidation movement are unchanged. Causes and remaining limitations recorded in section 5. |
| 0.23 | December 18, 2026 | Slides never snap onto the target in any movement procedure: a fall-back follower whose target lay just inside contact with a base could be snapped into it (overlap up to about 0.002) and now stops in contact. Charge and consolidation movement are unchanged (the snap could not occur there). |
| 0.24 | December 19, 2026 | Shot report: a shot that hits nothing is summarised instead of listed model by model. It reads "No shots fired" with the reasons counted, or "No hits" with the number of shots that missed. A shot with any hit is reported as before. No rules or data change. |
| 0.25 | December 19, 2026 | Interface only: hovering a model's button in the wound-allocation panel rings that model on the battlefield in cyan. The ring clears when the pointer leaves, the options change or the allocation ends. It sits apart from the selection, activation and morale markers and changes none of them. Allocation is unchanged. |
| 0.26 | December 19, 2026 | Interface only: the application opens on a scenario-selection screen. It offers the Fixed Scenario and Offset Front, each with its name, a short description and a summary read from its data, and Start Match begins the selected one in the shared match scene. After a game, New match is relabelled Rematch (same scenario), and Choose scenario returns to the selection screen. `OffsetFront.tscn` is kept for development. No rules, scenario or data change beyond each scenario's description. |
| 0.27 | December 19, 2026 | Interface only: a ranged dice sidebar in the right-hand column shows the last ranged attack's hit, wound and save dice, as resolution recorded them, stage by stage with a brief roll. It stays until the next ranged attack. Resolution now records whether each roll succeeded, for display. The text report of a shot that hits no longer lists each model (the sidebar shows the dice and the numbers they needed), so it fits below the sidebar; Assault reports are unchanged. No rules change; Assault dice are not shown. |
| 0.28 | December 22, 2026 | Bug fix: when a charge destroyed the last enemy squad while the charging player had squads still waiting, the Charge phase never ended. Those squads now lose their activations and the phase ends. Found by the playtest bot (`tools/playtest_bot/`). No other rules change. |
| 0.29 | December 22, 2026 | Computer opponent (in review): each seat can be a person or the computer, in an Objective or an Aggressive style, with a speed setting. A Leave match button returns to scenario selection during a match. The playtest bot now shares the opponent's code. Planning a charge can be done in steps, with the same result. No rules, force or scenario change. |
| 0.30 | December 22, 2026 | Models may move through models of their player's other squads in every kind of move, but may never end a move overlapping one. A model that cannot get clear stops at the friendly model or slides round it. Before, friendly squads blocked like enemies. Enemies, squad-mates, terrain, cohesion and movement costs are unchanged. |
| 0.31 | December 24, 2026 | Status brought up to date: every milestone through PR #54 is merged, and `main` reports 510 tests, 0 failed. Records changes that had no row: rotation of a squad's formation at deployment (PR #48), kept when it moves (PR #49), and a squad freed from combat during the Movement phase receiving its own activation in that phase (PR #53). Mirroring is recorded as decided against, facing as reserved for vehicles and large units, and leaving combat and cohesion after forced moves as open questions. No rules or data change in this version. |
| 0.32 | December 24, 2026 | The armored walker (in review), the first vehicle: turning costs movement, a weaker rear, system damage and repair, no morale, and walking out of close combat. A destroyed walker may explode, wounding every model within 3 of it (its blast radius is vehicle data), and a walker without its power fist strikes with a Stomp. Vehicles deploy facing the opponent's zone. The assault and objective rules now say how a walker counts (its wounds left), minor damage recovers at the end of the round after it was received, and wounds from shooting a vehicle may go to any model of the target squad. A note records transports for later. A setting adds one walker to each side; it is off by default, and matches without it are unchanged, except that a battlefield emptied of both sides now plays on to the round limit instead of stopping. Long reports stay wholly on the screen: smaller letters, then a compact squad panel, then the dice sidebar's space. |
| 0.33 | December 24, 2026 | Weapon Damage (in review): each unsaved hit takes the weapon's Damage from one model, and the excess is lost. A few weapons may roll it, 1 to 3; none does yet. The armored walker's power fist has Damage 2; every other weapon has 1. System damage, a destroyed walker's explosion roll and the assault score count the wounds a vehicle actually lost. Matches without walkers are unchanged. |
| 0.34 | December 28, 2026 | Keeping clear of the enemy (in review): a move in the Movement phase may not end with any model within 1.0 of an enemy model, edge to edge. Models may pass closer on the way. A squad already that close may stay, but any move must end clear. Only charges and consolidation bring models into close combat; fall-back and deployment are unchanged. The computer opponent offers only such moves, and the playtest bot checks them. |
| 0.35 | December 29, 2026 | Heavy weapons (in review): if any model of an infantry squad fires a Heavy weapon, the squad cannot charge for the rest of that round. Vehicles are exempt, and a squad that is charged fights as usual. Only the Support Squad's Heavy weapon is one. No weapon or unit numbers change. |
| 0.36 | December 29, 2026 | Who acts first (in review): each player rolls a D6 at the start of every round, and the higher roll acts first for that round. Ties are rolled again and nothing modifies the roll. It replaces priority for the player with more squads able to act, and Player 1's opening priority. The banner names who acts first, and the order feedback reports the roll. Player 2 still deploys first. The Heavy weapons rule is recorded as merged (PR #60). |
| 0.37 | December 29, 2026 | The first two factions (in review): each player chooses the Standard force, the Tribes of the Last Earth or the Venusian Alchemists. New rules: Rending (a natural 6 to wound has AP -4), Last Tribe Standing (+1 Leadership below half strength) and Bioadaptation (+1 armor save after the first loss). The squad panel shows every squad's current armor save and Leadership. Matches between Standard forces are unchanged. The roll for who acts first is recorded as merged (PR #61). |
| 0.38 | December 29, 2026 | The HTO Remnant and the True Sons of Aries (in review). New rules: Agile vehicles (free turning, any direction), Command Net (the ISO Frame as commander), Speed Burst (one reroll of a short charge), Breakaway and Dust-Born. The Alter cannon is the first weapon that rolls its Damage. Long vehicle reports no longer hide the dice sidebar. Matches without these factions are unchanged. |
| 0.39 | December 29, 2026 | Display fixes only: a long report no longer runs off the bottom of the screen when no squad is selected, and the Weapon button wraps its text, so the activation panel no longer covers the edge of the battlefield. No rules change. |
| 0.40 | December 30, 2026 | Interface only: the match screen is rebuilt (in review). Every box has a fixed place around the battlefield: a top strip, "Your move", the squad, "What just happened" and a strip of both armies. Results show their outcome and dice first, close combat included, with the full report a click away and every earlier result kept. Refused orders and previews no longer replace the last result. The design size is 1600 x 900 instead of 1280 x 720. It replaces the ranged dice sidebar, the order feedback text, the action prompt line and the separate panels. No rules, numbers or computer decisions change. |
| 0.41 | December 30, 2026 | Interface only: the scenario-selection screen is rebuilt in the same look (in review). Each scenario has a small map drawn from its data, and each player has a box with who plays, the force and the squads it brings. The armored walker choice shows only while a player has the Standard force. No rules or numbers change. |
| 0.42 | December 30, 2026 | The terrain overhaul. Cover counts only against shooting and depends on the shot: a model has it in a piece or behind one, unless the piece is right beside the shooter. Vehicles have light cover at most. Six pieces (barricade, ruins, solid block, crater, scrubland, rough ground) replace the old ones; walls and mud flats are gone. Vehicles need the new Ruin Walker trait to enter ruins; both Frames have it. Both scenarios have new layouts, and terrain may stand in deployment zones. Terrain is drawn in muted colors on brown dust or gray ash, pointing at it says what it does, and a target's cover shows before the shot. The computer judges its shots by the new cover. PRs #65 and #66 are recorded as merged. |
| 0.43 | December 30, 2026 | The army builder, first step (PR #68). Players field armies built from points and slots instead of fixed forces: three match sizes, unit types, growing units, one ready-made army for each faction and size, and saved armies. A new army screen builds them. The Standard force and the walker setting remain for tests only. The computer judges moves by one point for each squad and works out the models only for the move it picks, with the same orders as before, and places its largest squads first, so that none is left without room. The army strip keeps the number of a squad whose name is cut, and the wound choices fit a squad of 16. No combat rule changes. PR #67 is recorded as merged. |
| 0.44 | December 30, 2026 | The army builder, second step (PR #69). The Tribes get the Lone Hero and the Council of Elders, the Alchemists the Command Squad and the Perfected Body, and both now need 1 to 2 HQ units, so earlier saved armies of theirs need one added. Their other units can take special weapons and leader upgrades. New rules: abilities, shielding a lone hero, marks and Wards. New ready-made armies for both. The computer uses all of it. The fixed forces and the armies of HTO and the True Sons are unchanged. |
| 0.45 | December 30, 2026 | The army builder, third step (PR #70). HTO gets the Kill-Team Officer, a second commander on foot, and the True Sons the Linked Cyborg, a lone hero who lets one Frame a round reroll its hit rolls of 1. Each gets an Elite Frame, weaker than its hero's, and the True Sons two Support Frames, for close combat and for long range. The Frame Crew, who repair Frames, is built but set aside. Their other units can take special weapons and leader upgrades: the targeting link and momentum. HTO's test for losing its commander now comes when its last commander falls. New ready-made armies for both. The fixed forces, the Tribes and the Alchemists are unchanged. |
| 0.46 | December 30, 2026 | The army builder, fourth and last step (PR #71). A computer player gets one of its ready-made armies at random, named on the scenario-selection screen, unless a person chooses one for it. Each faction has two ready-made armies for each match size, 24 in all. A first round of cost tuning from computer matches makes the HTO Remnant cheaper, and the Killer, the Ward, the Perfected Body, the Blade Frame and the Elite Alter Frame dearer. Saved armies keep their units but may now cost more or less. No combat rule changes. PR #70 is recorded as merged. |
| 0.47 | December 31, 2026 | Two display fixes (PR #72), with no rule changes: long model names are no longer cut off on the wound buttons, and the army builder stands in the middle of the window. |
| 0.48 | December 31, 2026 | Background music (PR #73, in review): one track on the scenario-selection screen and in the army builder, three in turn during a match, and a Music button with four volume steps that the game remembers. No rules change. PR #72 is recorded as merged. |
| 0.49 | December 31, 2026 | Documentation only: section 17 names weapon types as the next design phase, chosen by the project lead, with a Web version alongside, and drops the finished vehicle phase. Section 15 records PRs #71 to #73 as merged. No rules change. |
| 0.50 | December 31, 2026 | The tank and the speeder (PR #75), the first vehicles without legs. Both ram when they charge and can reverse at double cost; the speeder skims over rough ground and has one of two guns, chosen before the match; the tank fires a turret gun and a hull gun in the same round, each at its own target. The Standard force becomes a test army that players can pick on the scenario-selection screen, with these vehicles and the armored walker as extras. No faction gets them yet, and nothing changes for existing units. |
| 0.51 | December 31, 2026 | The transport (PR #76), the third vehicle of the test army. It carries one squad of up to 10 models: getting in and out, starting the match inside, what happens to the squad when the transport is destroyed, and the Open Top trait, which lets a squad shoot from inside and which no unit has yet. No faction gets it yet, and nothing changes for existing units. The computer now places squads of equal size in a fixed order, so a match with the same seed always repeats. |
| 0.52 | December 31, 2026 | The factions' transports (PR #77): the Tribes' War Wagon, the Alchemists' Grown Hull, HTO's Armored Carrier and the True Sons' Raider Truck, each with Toughness 5, 4 wounds and one strength of its own. A squad that fits may be bought with one in the army builder, for points but no slot, two in an army at most. Command Net does not reach into or out of a transport. Armies without one play as before. |
| 0.53 | December 31, 2026 | HTO's Tank and the True Sons' Speeder (in review), as Support units. Eight new ready-made armies bring vehicles, so the computer fields them too. Costs after computer matches: the Tank 175 (planned 190), the Speeder 80 (90) and the Raider Truck 65 (75). |
| 0.54 | December 31, 2026 | The Web build runs well enough for testers (PR #79, in review), with no rule changes: the computer's hard choices come several times sooner, large squads' moves no longer hold the game up, and the music no longer breaks up in a browser. |
| 0.55 | December 31, 2026 | Every squad starts deployment facing the opponent's zone, as vehicles already did, so Player 2 no longer has to turn theirs by 180° (in review). Formations are turned, not mirrored, and may still be rotated. |
| 0.56 | December 31, 2026 | Boxier vehicles (in review): the tanks, transports and speeders stand on a box with rounded corners, drawn at its true size, instead of a round base. Distances run from the hull's nearest edge, and a turn stops at whatever the hull touches. Walkers, Frames and infantry are unchanged, and matches without driven vehicles play exactly as before. |
| 0.57 | January 1, 2027 | Two hints in "Your move" (in review), with no rule changes: a tank says to choose its first gun before a target is clicked, and a vehicle whose drive is beyond repair is no longer told to drag it. |
| 0.58 | January 1, 2027 | Weapon types (in review): every gun of the factions is a Pistol, Assault weapon, Rifle or Heavy weapon, and each type has one rule. Pistols add a close combat attack in a round when squads clash, Assault weapons add 1 to the charge at the squad they shot, Rifles may fire double shots within half range and give up the charge, and Heavy weapons hit better standing still. Vehicles follow the same rules without the charge bans. No other number of a weapon changes. The screens name the types and what they added, the computer uses them, and several costs of the Alchemists, HTO and the True Sons fall. Ten ready-made armies spend the points that frees. Also fixed: a vehicle turning beside a friendly one could end a hair inside it. |
| 0.59 | January 1, 2027 | Documentation only: the document is checked against the game through PR #83. Every unit, weapon, cost, option and slot in the tables matches the game's data. Corrected: the list of weapons above Damage 1, the places that said "walker" where the rule covers every vehicle, and what the computer does with vehicles and transports. Adds the setting to section 1, records PRs #62 to #64 and #78 to #83 as merged, and sorts section 16 into undesigned areas, balance, open questions, kept ideas, ideas decided against and known limits. Section 17 becomes the roadmap: seven phases in an order the project lead approved. No rules change. |
| 0.60 | January 1, 2027 | Two more scenarios (PR #85), Long Front and Opposite Corners, with the same rules as the first two: armies deploy along the long edges around four objectives, or in two corners. The scenario screen shows four cards, each saying how the scenario scores, and deployment names the whole zone. On the new maps the computer packs an army that nearly fills its zone from the back on either side. Records the approved design of Dead Signal and Salvage Run, not built yet. No rules change. |
| 0.61 | January 1, 2027 | Dead Signal (in review), a fifth scenario with its own way to score: two of its five relays are live each round, rolled one round ahead and marked on the battlefield and in the reports. Both styles of the computer play for the live and the next pair. The scenario screen shows three smaller cards in a row. The other scenarios score and play as before. |
| 0.62 | January 1, 2027 | Tactics cards (in review), first step: each player secretly picks up to three cards before deployment, at most one of each of five types, and plays each once at its own moment. Ten base cards, a setting that turns tactics off for both players, and a computer that picks and plays them. Records the scenario and faction cards as designed, Salvage Run as set aside, and PR #86 as merged. With tactics off, matches play as before. |
| 0.63 | January 1, 2027 | Tactics cards (in review), second step: a card for each of the five scenarios and two for each faction, so that each player picks from 13. The computer picks and plays all of them, and the page for picking has room for four cards of a type. Records PR #87 as merged. With tactics off, matches play as before. |
| 0.64 | January 1, 2027 | Sound effects (in review), first step: 14 kinds of weapon sound, dice, armor, losses, destroyed vehicles, match events and buttons, and a Sound button with four volume steps. Attacks are heard as their dice settle. Records PR #88 as merged. No rules change, and matches play as before. |
| 0.65 | January 1, 2027 | Sound effects (in review), second step: squads are heard as they move, with seven sounds: marching, charging, galloping, many legs, heavy steps, engines and speeders. No rules change. |
| 0.66 | January 1, 2027 | Unit art, first step: every unit is drawn as a figure seen from above or as a white symbol, and a View button and the V key switch between the two. Figures on foot turn to what they do, for looks only. Records PRs #89 and #90 as merged. No rules change, and matches play as before. |
| 0.67 | January 1, 2027 | Unit art (in review), second step: models show the special weapons they carry, with a white dot in the tactical view, and the squad box and the army builder show pictures of units. Records PR #91 as merged. No rules change. |
| 0.68 | January 1, 2027 | Hover and friendly movement (in review), from Garrett's playtest notes. The speeders' skimming becomes Hover: they pass over models and vehicles of either side and over low terrain, barricades now included. Among a player's own units only vehicles block, and they now block both movement and line of sight; before, they could be moved and shot through. A squad whose rear would land on friends finds room beside them instead of stopping on the near side. Records PR #92 as merged. |
| 0.69 | January 1, 2027 | Attack animations (in review): a shot for each attack die, figures that step in to strike, marks for saves, wounds and fallen models, explosions at their real size, and the result in words over the target. They keep time with the dice and the sounds. Records PR #93 as merged. No rules change, and matches play as before. |
| 0.70 | January 1, 2027 | The Dust Riders ride bikes, so bike engines replace their gallop (in review). Records PR #94 as merged. No rules change. |
| 0.71 | January 1, 2027 | The campaign (in review), first of four steps: five linked matches on a branching road, a company that starts small, gains one of two squads after each match and carries its losses, salvage for replacements and upgrades, and saving between matches. Records PR #95 as merged. Ordinary matches play as before. |
| 0.72 | January 1, 2027 | HTO (in review): a second Troop unit, the Recon Team, which may deploy up to 8 ahead of its zone, and Compliance Troopers count as two models each for objectives. HTO starts a campaign with a Recon Team in place of its third Trooper squad, and three of its ready-made armies field one. |
| 0.73 | January 1, 2027 | HTO (in review): a Recon Team may take a Marksman rifle instead of the plasma carbine, and never rides in a transport. |
| 0.74 | January 1, 2027 | The Tribes (in review): a second Troop unit, the Ambushers, who miss round 1 and arrive along an edge as round 2 opens. They are on offer in the campaign after match 2 in place of a Tribal Levy, and the ready-made army Hunting pack fields them. Records PR #97 as merged. |
| 0.75 | January 1, 2027 | The Alchemists (in review): a second Troop unit, the Hydroids, who get one lost model back as each round after the first opens. They are on offer in the campaign after match 2 in place of Pressure-Born, and the ready-made army The long change fields them. |
| 0.76 | January 1, 2027 | The True Sons (in review): a second Troop unit, the Gangsters, with three weapon sets and return fire at whoever charges them. They are on offer in the campaign after match 2 in place of an Enclave Warband, and ride the truck of the ready-made army Fast and loud. |
| 0.77 | January 2, 2027 | The campaign, second of four steps (in review): after each of the first four matches the player awards one of seven traits to a squad that fought, and heroes and vehicles that are destroyed return with one of four scars. Salvage repairs a vehicle's. Ordinary matches are unchanged. Records PRs #98 to #100 as merged. |
| 0.78 | January 2, 2027 | The campaign, third of four steps (in review): Dunmore Hask, Sister Calyx, Amity Voss or Jorah Kell leads the rival's force, gains traits, returns with scars and can die in the last match. Kell and Calyx are new units that only the campaign's enemy fields. Records PR #101 as merged. |
| 0.79 | January 2, 2027 | The campaign, fourth step, first part (in review): a Probe piece mends a vehicle or rolls a squad's misses again, and with age may keep the unit from acting; the Tribes turn it on their enemies. Pieces are brought one at a time, and given up as the faction wishes. Records PR #102 as merged. |
| 0.80 | January 2, 2027 | The campaign, fourth step, last part (in review): the lore keeper's story, with a briefing for each site and faction, RHI's passage papers, three endings for each faction and a last scene. A Probe piece given up promises a better victory, since a wish counts only if the last match is won. Records PR #103 as merged. |
