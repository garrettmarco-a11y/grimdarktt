extends RefCounted
class_name CombatModifiers
## The one place attack modifiers combine, shared by shooting and assault.
##
##   hit target = Quality + Shaken (+1) + target in HEAVY cover (+1)
##                + a vehicle's weapon damage (+1) - target marked (1)
##                - a Heavy weapon fired by a squad that stood still (1)
##                + the target's Smoke, for shots (1)
##                - Crossfire Grid, for shots (1)
##                + a Probe piece's jam, for shots (1)
##                + Brace by the squad it charged, in close combat (1)
## A higher target is harder; 7+ cannot hit (no automatic hit on a 6).


## `weapon` is the gun fired; null in close combat.
static func hit_target(attacker: SquadState, target_cover: TerrainPiece.Cover, target: SquadState,
        weapon: WeaponProfile = null) -> int:
    return MoraleRules.hit_target(attacker) + TerrainRules.cover_hit_modifier(target_cover) \
        + VehicleRules.hit_modifier(attacker) - AbilityRules.mark_bonus(target) - steady_bonus(attacker, weapon) \
        + (smoke_penalty(target) + jam_penalty(attacker) - crossfire_bonus(attacker, target) if weapon and weapon.range > 0.0 else brace_penalty(attacker))


## What the target's Smoke adds to what a shot needs to hit.
static func smoke_penalty(target: SquadState) -> int:
    return Tactics.SMOKE_PENALTY if target.is_smoked else 0


## What an enemy's Probe piece adds to what a shot by `attacker` needs to hit.
static func jam_penalty(attacker: SquadState) -> int:
    return ProbePieces.JAM_PENALTY if attacker.is_jammed else 0


## What Crossfire Grid takes off what `attacker` needs to hit `target` with a shot: for
## another squad than the one that caught it.
static func crossfire_bonus(attacker: SquadState, target: SquadState) -> int:
    var from := target.crossfire_from
    return Tactics.CROSSFIRE_BONUS if from and from != attacker and from.get_player() == attacker.get_player() else 0


## What Brace adds to what `attacker` needs to hit in close combat.
static func brace_penalty(attacker: SquadState) -> int:
    return Tactics.BRACE_PENALTY if attacker.is_braced_against else 0


## What standing still adds to hit with `weapon`: 1 for a Heavy weapon.
static func steady_bonus(attacker: SquadState, weapon: WeaponProfile) -> int:
    return 1 if weapon and weapon.type == WeaponProfile.Type.HEAVY and attacker.stood_still() else 0


## The Strength of `weapon` in the hands of `attacker`. Momentum adds to it for a
## strike in a round when the squad charged (SquadData.charge_strength).
static func strength(attacker: SquadState, weapon: WeaponProfile, strikes_after_charge: bool) -> int:
    return weapon.strength + (attacker.data.charge_strength if attacker.data and strikes_after_charge else 0)
