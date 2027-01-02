# Playtest bot

Plays complete matches between scripted players, without a screen, and reports
what happened. It finds crashes, stuck turns and broken rules, and gives rough
numbers on seats, scoring and scenarios.

It is a development tool. The game never loads it, and it changes nothing in
the game. The objective and aggressive players are the game's own computer
opponent (`scripts/computer/`), so a change there changes the bot's results. It gives orders straight to the game's controllers, so it does not
test the mouse, dragging or button layout, and it cannot judge whether a match
is fun. Its matches do not count towards the
[playtest plan](../../docs/PLAYTEST_PLAN.md)'s cycles.

## Running it

From the repository root, with `godot` standing for your Godot 4.7.2 executable
(after the one-time `--import` described in the main README):

```bash
godot --headless --path . -s res://tools/playtest_bot/run_bot.gd -- --scenario=both --p1=objective --p2=objective --matches=20 --seed=1
```

| Option | Meaning | Default |
|---|---|---|
| `--scenario` | `fixed`, `offset`, `long` (Long Front), `corners` (Opposite Corners), `signal` (Dead Signal), `both` (the first two) or `all` | `both` |
| `--p1`, `--p2` | The player in each seat: `random`, `objective` or `aggressive` | `objective` |
| `--matches` | Matches per scenario | `10` |
| `--seed` | The first match's seed; each further match adds 1 | `1` |
| `--out` | Output folder | a folder in `build/playtest_bot/` named after the batch |
| `--walkers` | Each player with the Standard force also brings an armored walker | off |
| `--vehicles` | Both players field the test army with these vehicles, separated by commas: `transport`, `tank`, `speeder_hunter` or `speeder_harasser`, `walker` | none |
| `--force1`, `--force2` | Each player's force: `standard`, `tribes`, `alchemists`, `hto` or `true_sons` | `standard` |
| `--size` | Each player fields one of its faction's ready-made armies of this match size, picked by the seed, `small`, `standard` or `large`, instead of its fixed force | none |
| `--tactics` | Both players pick and play tactics cards | off |
| `--trace` | Also print every order | off |

A match takes a few seconds on one processor core. To go faster, run several
batches at once with different seeds and `--out` folders, then combine them:

```bash
godot --headless --path . -s res://tools/playtest_bot/run_bot.gd -- --summarize=FOLDER,FOLDER --out=FOLDER
```

Each batch writes `matches.jsonl` (one line of data per match) and `summary.md`.
The exit code is 0 if every match finished, 1 if any was stuck or failed, and 2
for a bad option.

## Checking the computer opponent in the game

`run_bot.gd` asks the players directly. `run_game.gd` instead plays through the
game's `ComputerController`, with its waits, gliding models and rolling dice but
a sped-up clock, and reports any match that got stuck, logged an error, such as
a refused order, or ended a computer move within 1 of an enemy model:

```bash
godot --headless --path . -s res://tools/playtest_bot/run_game.gd -- --matches=10 --seed=1
```

It plays that many matches of every scenario with every mix of the two styles.
Add `--people` to include seats played by random orders in place of a person, and
`--walkers` to give each player with the Standard force an armored walker, or
`--vehicles` to give both the test army with a transport, a tank and a speeder.
`--tactics` turns tactics cards on, and
`--forces` plays that many matches of every pairing of forces.

## Playing campaigns

`run_campaign.gd` plays whole campaigns, with the objective player in both seats and random
choices of road, traits and squads, and prints win rates, company strength and salvage by match,
how many scars, repairs and traits there were, and how often the rival's commander fell:

```bash
godot --headless --path . -s res://tools/playtest_bot/run_campaign.gd -- --faction=hto --campaigns=12 --seed=1 --tactics --out=FILE
```

A campaign takes one to two minutes. `--faction` is `tribes`, `alchemists`, `hto` or
`true_sons`; `--summarize=FILE,FILE` combines finished batches. It keeps its own save file.

## The players

- **random** picks any legal order. It reaches odd positions, but rarely charges.
- **objective** moves to take and hold objectives, and charges only when it
  expects to come out ahead.
- **aggressive** closes with the enemy and charges when it would arrive on a
  roll of 4 or more.

The last two shoot whatever they expect to hurt most. They look one order
ahead and do not plan, so read balance numbers as hints. A pattern is worth
raising only if it appears with both of them.

## What is checked

After every order:

- the game accepted it (only legal orders are offered);
- no bases overlap, and every model is on the board and off impassable terrain;
- an ordinary move did not break a squad's cohesion, and did not end with a
  model within 1 of an enemy model;
- no destroyed squad is still on the battlefield;
- Godot logged no error.

Each round's score is recounted from the models' positions, and the final
result from the rounds. A match stops at its first problem. The summary gives
the command that replays it: the same seed, players, scenario, commit and Godot
version always give the same match. A match with nothing left to decide is
reported as stuck. An endless loop inside the game itself cannot be stopped
from here; the last seed printed is the match that caused it.

## Adding a player

A player is a script that extends `scripts/computer/BotPlayer.gd` and overrides
`choose(decision)`. It receives a `BotDecision` (who must choose, what about,
the legal options and the match to read) and returns the index of one option.
Add it to `PLAYERS` in `BotMatch.gd`. Movement and deployment offer a sample of
legal positions, because the board is continuous.
