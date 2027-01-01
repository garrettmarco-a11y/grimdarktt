# Grimdark TT — First Playtest Plan

| | |
|---|---|
| **Cycle** | 1 (first structured playtest and balance pass) |
| **Scenarios** | Fixed Scenario, Offset Front |
| **Build** | `main` through PR #54 (friendly squads can be moved through), merge commit `05bf033` |
| **Status** | Closed. The project lead found the infantry rules sound on 28 December 2026. The plan describes the build above, before factions and army building; it is kept for its method and record template |

This plan sets up a first, practical cycle of manual playtests. It changes no
rules, profiles, scenarios or code. The rules are in the
[Game Design Document](GAME_DESIGN.md).

## 1. Purpose

The automated test suite (510 tests, 0 failed, on this build) already checks that the
software does what the rules say. Playtesting asks different questions:

- Are matches competitive, and do both players have real decisions to make?
- Do the scenarios encourage movement, engagement and contested objectives?
- Do any squads, actions or areas of the board dominate, or barely matter?
- Is the five-round limit about right?
- Where do players misunderstand a rule or fight the interface?

The goal is to find **balance and gameplay problems**. Report software bugs
separately, as ordinary issues, and keep them out of the balance analysis
unless they distorted a match.

## 2. Ground rules for the cycle

- **Same forces and rules in every match.** Each player has the fixed force
  (Line Squad of 10, Assault Squad of 5, Support Squad of 3). The rules are
  as in the GDD.
- **Nothing changes during the cycle.** No rule, profile, scenario or code
  changes until the cycle is complete and reviewed. Note the commit you play
  on, and use the same one throughout.
- **Play naturally.** Players choose their own deployments, plans and
  tactics. This plan does not prescribe strategies or require players to
  repeat each other's choices. Varied play is part of what is being tested.
- **One match is not evidence.** No balance change is proposed from a single
  match. See [section 7](#7-from-observation-to-change).

## 3. Setup

- **Software:** Godot 4.7.2, opened on this repository, on the agreed commit.
- **Choosing the scenario:** run the project (F5, or `godot --path .`). It opens
  the scenario-selection screen. Click **Fixed Scenario** or **Offset Front**,
  then **Start Match**. Leave both seats set to **Person** (the default).
  Matches against the computer are good practice but don't count for this cycle.
- **Players:** two players share one screen (hot-seat).
- **Recorder (recommended):** a third person takes notes so the players can
  concentrate. If there is no recorder, the players fill in the record
  together straight after the match.
- **After a match:** **Rematch** starts the same scenario again from
  deployment. **Choose scenario** returns to the selection screen, where
  either scenario can be chosen for the next match. Both appear only once the
  game is over. During a match, **Leave match** abandons it at any time,
  after asking.

### What the game shows, and what must be noted by hand

| Information | Where to find it |
|---|---|
| Final objective scores and winner | The top strip after the last round, and the "Game over" result |
| Each round's objective scoring | The "End of round N" result ("Round N scoring: …"). The arrows in "What just happened" step back to it later |
| Models remaining in a squad | The strip under the battlefield shows every squad's models left. This also works after the game ends |
| Destroyed squads | The squad is crossed out in the strip under the battlefield, and the result says it was destroyed |
| Shaken / Broken | The token's morale marker (arc / cross) and the squad's place in the strip. The Morale results can be stepped back to |
| Match duration | Wall-clock time from the start of deployment to "Game over" |

## 4. Who starts

- **Player 2 always deploys first.** This is fixed by the rules.
- **Who acts first is rolled each round.** Each player rolls a D6 at the start of
  every round, including round 1, and the higher roll acts first for that round.
  The game rolls by itself, reports the roll and names the player in the top strip.

This is newer than the build named at the top. On that build Player 1 acts first
in round 1, and later the player with more squads able to act does.

Swapping who plays Player 1 therefore alternates who deploys first, not who acts
first. Note who acted first in each round.

## 5. Suggested sequence

At least four matches, with unchanged forces and rules:

| Match | Scenario | Player 1 (deploys second) | Player 2 (deploys first) |
|---|---|---|---|
| 1 | Fixed Scenario | Player A | Player B |
| 2 | Fixed Scenario | Player B | Player A |
| 3 | Offset Front | Player A | Player B |
| 4 | Offset Front | Player B | Player A |

- **Seats:** swapping seats between each pair of matches separates
  "this seat is stronger" from "this player played better".
- **More players:** with more than two people, rotate pairings where
  practical; four different people across the cycle is fine.
- **Further matches:** add matches in the same pattern (both scenarios, both
  seats) if time allows. The cycle's conclusions are stronger with more.
- **Order:** playing the two Fixed Scenario matches first gives a baseline
  before the asymmetric Offset Front. Any order works if that isn't practical.

## 6. Match record

Copy this section once per match, for example into
`docs/playtests/cycle-1-match-N.md` or a shared document. Keep the four kinds
of note apart:

| Kind | Meaning | Example |
|---|---|---|
| **Fact** | What happened, as observed or read off the screen | "Player 2's Assault Squad was destroyed in round 3." |
| **Impression** | How it felt to a player | "Holding B felt hopeless for Player 1." |
| **Hypothesis** | A possible reason why | "The large ruin may block too many approaches to B." |
| **Proposed change** | Something that might address it | "Move the ruin 2 units west." |

The match record holds **facts** and **impressions**. Hypotheses and
proposed changes go in the cycle review ([section 7](#7-from-observation-to-change)),
where several matches can be compared. A player may still jot one down
during the match; label it as such.

---

### Match N — record

**Match information** (facts)

| Field | Value |
|---|---|
| Scenario | Fixed Scenario / Offset Front |
| Commit played | |
| Date | |
| Player 1 (deploys second) | |
| Player 2 (deploys first) | |
| Recorder | |
| Match duration (deployment start to game over) | |
| Final objective scores (Player 1 – Player 2) | |
| Winner or draw | |
| Did the match reach the end of round 5? If not, why | |

**Round-by-round scoring** (facts: copy each round's scoring line)

| Round | Acted first | Scoring line | Notes |
|---|---|---|---|
| 1 | | | |
| 2 | | | |
| 3 | | | |
| 4 | | | |
| 5 | | | |

**Squad performance** (facts)

| Squad | Models left at end (of 10 / 5 / 3) | Destroyed? In which round? | Rounds Shaken | Rounds Broken | Had little or no meaningful chance to contribute? (yes/no, and why in a word) |
|---|---|---|---|---|---|
| P1 Line Squad | / 10 | | | | |
| P1 Assault Squad | / 5 | | | | |
| P1 Support Squad | / 3 | | | | |
| P2 Line Squad | / 10 | | | | |
| P2 Assault Squad | / 5 | | | | |
| P2 Support Squad | / 3 | | | | |

**Objective play**

| Question | Facts | Impressions |
|---|---|---|
| Which objectives changed control, and in which rounds? | | |
| Which objectives stayed contested (both players present) for long periods? | | |
| Did the players have real choices about where to commit their forces? | | |
| Did one objective or area of the board dominate the match? | | |

**Formation and cohesion**

| Question | Facts (what happened) | Impressions (how it felt) |
|---|---|---|
| Moves where the squad stopped short, or models waited for squad-mates, and what the feedback said | | |
| Moves where cohesion restrictions surprised a player | | |
| Dispersed squads (after a charge, fall-back, consolidation or casualties) that were moved to close up, and how it went | | |
| Deployment of the two-rank Line Squad, for each seat | | |
| Formation rotation used in deployment (which squads, roughly what angles) | | |
| Rotated squads keeping their orientation when they moved | | |
| Models flagged out of zone or on terrain after rotating, and how easy they were to fix | | |

**Rules and interaction**

| Question | Facts (what happened) | Impressions (how it felt) |
|---|---|---|
| Rules that were unclear, or frequently forgotten | | |
| Actions that felt unusually powerful | | |
| Actions that felt unusually ineffective | | |
| Interface interactions that caused confusion or friction | | |
| Ranged dice sidebar: readable, well paced, clear which dice succeeded | | |
| Results that felt counterintuitive | | |

**Overall assessment** (impressions; each player answers)

| Question | Player 1 | Player 2 |
|---|---|---|
| Did the match feel competitive? Until which round? | | |
| Did the scenario encourage movement and engagement? | | |
| Did five rounds feel too short, about right, or too long? | | |
| What would you change, if anything? | | |

**Other notes**

- Software bugs seen (file separately as issues):
- Anything that distorted the match (bugs, misread rules, interruptions):
- Hypotheses or proposals jotted during the match (labelled):

---

## 7. From observation to change

### Cycle review

When the cycle's matches are done, review all the records together:

1. **Collect facts across matches.** Tabulate scores and winners by scenario
   and by seat. List destroyed squads, time spent Shaken or Broken, and
   objective control changes.
2. **Group impressions.** Note which ones recur and which appear only once.
3. **Write hypotheses** only for patterns that recur. Each hypothesis should
   name the observations it explains.
4. **Propose changes** only for hypotheses with enough support (see the
   threshold below). Each proposal should name the hypothesis it addresses and
   what would show it worked.

Record the review in a short document alongside the match records, using the
same four kinds of note.

### Evidence threshold

- **Recurrence:** an observation needs to recur before it leads to a proposed
  change. As a starting threshold, it should appear in at least two matches,
  ideally across both seats and, where it applies, both scenarios.
- **Scenario-specific problems:** a problem seen only in Offset Front may be a
  scenario problem rather than a rules or profile problem. Address it in the
  scenario first.
- **Seat effects:** an effect that follows the seat rather than the player,
  for example Player 1 winning every match, is evidence about
  deployment order or the battlefield, not about squads.
- **Confounding factors:** a misread rule, a bug or an interruption can
  explain a result. Note it and weigh that match accordingly.
- **No conclusions about the seat or the first player** from fewer than four
  matches.

### Unresolved observations

Keep a running register of observations that are interesting but not yet
supported enough to act on. Carry it from cycle to cycle. An entry leaves the
register when it reaches the threshold (and becomes a hypothesis), or when
several further matches show it was a one-off.

| ID | Observation (fact or impression) | Kind | Scenario | Seen in matches | Status |
|---|---|---|---|---|---|
| U1 | | | | | Needs recurrence |

### Proposed changes

Proposed changes are design decisions for the project lead. Each proposal
goes through the usual approval, then into the GDD and the code in a separate,
reviewed change, never during a cycle. Change one thing at a time where
possible, so the next cycle can tell what had an effect.

| ID | Proposed change | Addresses hypothesis | Supported by (matches) | Expected effect | Decision |
|---|---|---|---|---|---|
| P1 | | | | | Pending |

## 8. Areas worth watching

These are recent decisions and known features whose effect in play is
untested. They are **not** hypotheses or expected problems, only places where
a recorder may want to pay attention. Record what actually happens, even if
it is unremarkable.

- **The ten-model Line Squad** (reconciled in PR #35): its firepower and
  staying power.
- **Formation (PR #37):** small-base squads deploy in ranks of five, so the
  Line Squad stands in two ranks of five. Formations are not mirrored, but each
  player can now rotate them (below).
  - Does the two-rank Line Squad formation make deployment clearer and more
    practical?
- **Formation rotation in deployment (PRs #48, #49):** Q/E rotate the squad in
  hand by 15°, Shift+Q/E by 90°, and on-screen buttons do the same. Rotation
  carries over to the player's next squad. Facing has no combat effect.
  - Does Player 2 rotate to face the enemy, and is rotation easy to discover?
  - Are the pivot and the snapping intuitive?
  - Are out-of-zone or terrain-overlap flags after rotating clear and easy to
    fix?
  - **Check:** rotate a squad 90°, place it, then move it. It should keep its
    rotated shape rather than snapping back to the original orientation.
- **Ranged dice sidebar (PR #47):** shows hit, wound and save dice after each
  ranged attack. Presentation only; Assault dice are not shown.
  - Are the individual dice easy to read, including large pools such as the
    Line Squad's?
  - Is the brief roll animation well paced?
  - Is it immediately clear which dice succeeded (pale) and failed (dark)?
  - Do results stay visible long enough, and does the sidebar pull attention
    from the battlefield?
- **Cohesion during movement (PR #37):** voluntary moves never break
  cohesion. A model that would break it waits for its squad-mates or stops
  short, the leader may stop short of its destination, and the feedback says
  "held back to keep cohesion". A squad already out of cohesion may close up
  but not spread further.
  - Does cohesion enforcement cause unexpected movement restrictions?
  - Do models waiting for squad-mates behave intuitively?
  - Does the squad leader stopping short of the intended destination make
    sense to the player?
  - Do players understand the movement feedback explaining that cohesion
    held the squad back?
  - Does the ability to close up an already-dispersed squad work as expected?
- **Moving through friendly squads (PR #54):** in every kind of move, models may
  pass through the player's other squads but never end on them. Enemies still
  block.
  - Do squads still jam behind each other, or leave models behind in a charge?
  - Is it clear why an order that would end on a friendly model is refused?
  - Does dragging a squad to a spot right beside a friendly one stutter?
- **Squads scattered by charges and fall-backs:** these moves don't keep
  cohesion.
  - How often does it happen, and is closing up again easy?
- **Squads freed from combat (PR #53):** a squad that begins the Movement phase
  in combat and is freed during it can move in that same phase.
  - Do players notice that it can act?
- **The Assault Squad at Leadership 5** (6 with its sergeant): how often it
  becomes Shaken or Broken before or after charging.
- **The Support Squad's weapon choice:** whether the choice between the heavy
  weapon and the support rifle matters.
- **Offset Front's asymmetry:** whether the obstructed north and open south
  play differently for the two seats, and whether A and C are equally
  contestable.
- **Automatic Morale and automatic passes:** whether players notice and
  understand what happened.
- **Charges:** whether the maximum-reach preview sets the right expectations
  before the roll.
- **The five-round limit:** whether matches are decided early, or end before
  they resolve.
