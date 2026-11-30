# Grimdark Tactical Tactics (Grimdark TT)

Grimdark TT is a 2D, top-down tactical miniatures wargame built in Godot. Two
players alternate squad activations on a continuous battlefield, where every
model keeps its own position for movement, shooting and close assault. They
compete to control fixed objectives over a set number of rounds.

## Development status

The game is under active development. The core rules foundation is
implemented and playable on a single fixed scenario. It covers movement,
shooting, morale, terrain, charges and assault, consolidation, and objective
scoring. Squad profiles are placeholders. Army construction, deployment and
other player-facing systems are not built yet.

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
2. Run the project (**Run Project**, F5). The main scene is
   `scenes/core/Main.tscn`.

In play:

- left-click selects a squad, and the panel on the left activates it or ends its
  activation;
- right-click on the battlefield moves the activated squad;
- right-click on an enemy squad shoots it, charges it or names it as an Assault
  target, depending on the phase.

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

## Repository structure

- `project.godot`: Godot project definition.
- `scenes/`: scenes (`core/Main.tscn` is the main scene; `ui/`, `units/`).
- `scripts/`: game logic, grouped by system (`core/`, `movement/`, `shooting/`,
  `morale/`, `terrain/`, `assault/`, `objectives/`, `combat/`, `resources/`,
  `ui/`, `units/`).
- `data/`: placeholder squad, weapon and terrain resources (`.tres`).
- `assets/`: art, audio and font files, not yet used by the game (everything on
  screen is currently drawn procedurally).
- `tests/`: the test runner and every test.
- `docs/`: design documentation.
