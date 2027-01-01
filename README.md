# Grimdark Tactical Tactics (Grimdark TT)

Grimdark TT is a 2D, top-down tactical miniatures wargame built in Godot. Two
players alternate squad activations on a continuous battlefield, where every
model keeps its own position for movement, shooting and close assault. They
compete to control fixed objectives over a set number of rounds.

## Development status

The game is under active development. Five scenarios are playable from
deployment to the final result: the baseline *fixed scenario* (symmetrical),
*Offset Front* (objectives on an offset diagonal, non-mirrored terrain), *Long
Front* (armies along the long edges, four objectives), *Opposite Corners*
(armies in two corners) and *Dead Signal* (two of five relays score each round).
All have:
- an army for each player from one of four factions: the Tribes of the Last Earth,
  the Venusian Alchemists, the HTO Remnant or the True Sons of Aries. Armies are
  ready-made, or built from points and slots in the army builder and saved;
- up to three one-use tactics cards for each player, picked in secret (can be turned off);
- deployment before round 1;
- movement, shooting, morale, terrain, charges and assault, and consolidation;
- objective scoring over five rounds, with Rematch and Choose scenario buttons
  once a game ends.

The game opens on a scenario-selection screen, where each seat can be a person or
the computer, in one of two playing styles. Every shot and close combat
shows its result with the dice behind it, and earlier results can be stepped
back through. The profiles are not yet
balance-tested. Network play is not built.

The full rules, design decisions and per-feature implementation status are in
the [Game Design Document](docs/GAME_DESIGN.md).

## Requirements

- [Godot](https://godotengine.org/) 4.7.2 (the standard build; no C#/.NET
  needed). The project uses the GL Compatibility renderer.
- No other dependencies or plugins. The tests use the project's own runner.

`project.godot` still lists the `4.4` feature tag, but the project is
developed and tested with Godot 4.7.2.

## Getting started

1. Open Godot 4.7.2 and choose **Import**, then select this repository's
   `project.godot`.
2. Run the project (**Run Project**, F5, or `godot --path .`). It opens the
   scenario-selection screen (`scenes/core/ScenarioSelect.tscn`).
3. Click a scenario, choose the match size, who plays
   each seat and with which army, and whether to use **Tactics cards**, then click **Start Match**. **Army builder**, at
   the bottom left, makes and saves armies of your own.

In a match with a computer, the speed button in the strip above the battlefield sets its
pace. **View**, or the V key, switches the units between figures seen from above and
white symbols. **Menu**, at the right end of that strip, leaves the match at any time.

After a game ends, **Rematch** starts a fresh match of the same scenario, and
**Choose scenario** returns to the selection screen. For development,
`scenes/core/Main.tscn` (fixed scenario) and `scenes/core/OffsetFront.tscn`
still open a match directly with **Run Current Scene** (F6).

With tactics on, each player first picks up to three cards, at most one of each type: ten are for
everyone, one comes with the scenario and two with the faction. A card
can be played once, and its button appears in "Your move" at its moment. With two people
at one screen, a cover page says who may look.

Then comes deployment:

- Player 2 places first, then the players alternate, one squad at a time.
- Right-click inside your highlighted zone to place the squad in hand. It starts
  facing the enemy; Q and E turn it. The preview turns red where a placement isn't
  allowed.
- "Your move", at the top right, says what to do and can switch which of your
  squads to place. So can a click on a squad in the strip under the battlefield.

Round 1 begins once every squad is placed. In play:

- left-click selects a squad (or click it in the strip under the battlefield), and
  the buttons in "Your move" activate it or end its activation; double-clicking one of your squads also activates it;
- in the Movement phase, drag from a model of your selected squad to move it:
  the battlefield previews every model's path and final position, releasing
  orders the move (activating the squad if needed), and a right-click during
  the drag cancels it. Right-click on the battlefield still moves the activated
  squad;
- right-click on an enemy squad shoots it, charges it or names it as an Assault
  target, depending on the phase. In Shooting it also activates your selected
  squad if needed; a target out of reach needs a second right-click to confirm,
  and a right-click elsewhere cancels. In Charge the first right-click shows a
  maximum-reach preview and the second charges (rolling the D6);
- the Weapon button of a squad with a choice of weapons chooses which weapon it fires.

"Your move" always says what you can do next and how.

## Running tests

From the repository root, with `godot` standing for your Godot 4.7.2
executable:

```bash
godot --headless --path . --import
```

```bash
godot --headless --path . -s res://tests/run_tests.gd
```

The first command builds the import cache; it is needed once per fresh
checkout. The second runs the native GDScript test suite in
`tests/run_tests.gd`:

- It prints `PASS` or `FAIL` for each test and a final `N tests, M failed` line.
  It exits with code 0 when every test passes and 1 otherwise.
- A test also fails on any GDScript runtime error, or if it logs errors other than
  those it declares in `EXPECTED_ERRORS`.
- Some negative tests deliberately log errors, preceded by "(the next error is
  expected)". Those `ERROR:` lines are normal.

## Documentation

- [Game Design Document](docs/GAME_DESIGN.md): the living design baseline,
  rules and implementation status.
- [Playtest Plan](docs/PLAYTEST_PLAN.md): the first structured playtest cycle
  for the first two scenarios, with a match record template.

## Repository structure

- `project.godot`: Godot project definition.
- `scenes/`: scenes (`core/Main.tscn` is the main scene and plays the fixed
  scenario; `core/OffsetFront.tscn` plays Offset Front; `ui/`, `units/`).
- `scripts/`: game logic, grouped by system (`core/`, `movement/`, `shooting/`,
  `morale/`, `terrain/`, `assault/`, `objectives/`, `deployment/`, `combat/`,
  `computer/`, `campaign/`, `tactics/`, `abilities/`, `transport/`, `vehicles/`, `resources/`, `ui/`, `units/`).
- `data/`: resources (`.tres`):
  - `scenarios/`, the playable scenarios;
  - `forces/`, the factions, their units and weapons;
  - `terrain/`, terrain presets;
  - `squads/` and `weapons/`, the earlier placeholders used by tests.
- `assets/`: the game's lettering (`fonts/barlow/`), background music (`music/`) and sound
  effects (`sfx/`, made from `audio/`), and art files not yet used by the game (everything else on screen is currently
  drawn procedurally).
- `tests/`: the test runner and every test, plus `fixtures/` (the placeholder
  setup the older tests use).
- `docs/`: design documentation.
- `tools/`: development tools, not part of the game.
  [`playtest_bot/`](tools/playtest_bot/README.md) plays matches between
  scripted players and reports faults and rough numbers. `sounds/` makes the sound effects.
