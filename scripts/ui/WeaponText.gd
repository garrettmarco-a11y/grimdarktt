extends RefCounted
class_name WeaponText
## The words the interface uses for weapon types (WeaponProfile.Type). Pure; it
## decides nothing.


## What a weapon of `type` does, for the army builder and hints; "" without a type.
static func rule(type: WeaponProfile.Type) -> String:
    match type:
        WeaponProfile.Type.PISTOL:
            return "Pistol: one more close combat attack in a round when its squad charges or is charged"
        WeaponProfile.Type.ASSAULT:
            return "Assault: +1 to the charge roll against a squad it shot this round"
        WeaponProfile.Type.RIFLE:
            return "Rifle: may fire double shots within half range; its squad then can't charge this round"
        WeaponProfile.Type.HEAVY:
            return "Heavy: +1 to hit if its squad stood still; its squad then can't charge this round"
    return ""


## The rule of each type among `weapons`, a line each. A vehicle may always charge.
static func rules(weapons: Array[WeaponProfile], is_vehicle: bool) -> PackedStringArray:
    var lines := PackedStringArray()
    for type in WeaponProfile.Type.values():
        if type != WeaponProfile.Type.NONE and weapons.any(func(w: WeaponProfile) -> bool: return w.type == type):
            lines.append(rule(type).split(";")[0] if is_vehicle else rule(type))
    return lines


## What the types of the weapons used added to `result`, a line each.
static func bonus_lines(result: CombatResult) -> PackedStringArray:
    var lines := PackedStringArray()
    if result.get_double_count() > 0:
        lines.append("Double shots: %s within half range" % _models(result.get_double_count()))
    if result.get_steady_count() > 0:
        lines.append("Stood still with a Heavy weapon: +1 to hit")
    if result.get_pistol_attacks() > 0:
        lines.append("Pistols: %d extra attack%s" % [result.get_pistol_attacks(), "" if result.get_pistol_attacks() == 1 else "s"])
    return lines


static func _models(count: int) -> String:
    return "%d model%s" % [count, "" if count == 1 else "s"]
