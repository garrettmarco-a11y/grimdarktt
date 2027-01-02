extends RefCounted
class_name ReturnFire
## Squads that shoot at whoever charges them (SquadData.returns_fire). When an
## enemy declares a charge at such a squad, and before the charge is rolled:
##   - Every model with a gun that sees a charging model fires it once, at any
##     distance: the chargers are running into the guns.
##   - Otherwise it is an ordinary shooting attack: the charger's owner places the
##     wounds, and its losses count for its Morale test. It uses up nothing, so the
##     squad may have shot this round and may do so again at the next charge.
##   - Not while the squad is Broken, or already fighting this round or in contact
##     with an enemy.


## Whether `target` would shoot at a squad that charges it now, if any gun can.
static func may_fire(target: SquadState, squads: Array, tracker: EngagementTracker) -> bool:
    return target.data.returns_fire and target.morale_status != SquadState.MoraleStatus.BROKEN \
        and not (tracker and tracker.is_committed(target.squad_id)) and not ChargeRules.in_enemy_contact(target, squads) \
        and target.get_living_models().any(func(model: ModelState) -> bool: return ShootingRules.is_ranged_weapon(model.get_weapon()))


## The shots of `target` at `charger`, up to its saves; null if no gun can fire.
static func resolve(target: SquadState, charger: SquadState, los: LineOfSight, dice: DiceRoller,
        terrain: TerrainMap) -> CombatResult:
    var result := ShootingRules.resolve(target, charger, los, dice, terrain, null, false, true)
    if result.get_eligible_count() == 0:
        return null
    result.is_return_fire = true
    DamageRules.resolve_wounds_and_saves(result, dice)
    return result
