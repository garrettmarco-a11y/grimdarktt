extends Node2D
class_name AttackEffects
## Shows attacks on the battlefield: each shot flies from the model that fires
## it, figures step forward to strike, and every hit, save and loss is marked on
## the squad it happens to, with the result in words over it. It changes nothing,
## and nothing waits for it. Everything keeps time with the attack's dice as
## DiceView shows them: shots land as the Hits dice settle, saves and losses show
## once the Saves dice have.
##
## Must be a direct child of the GameBoard, above its SquadLayer. Its dice for
## where a shot goes are its own, never the game's.

## How a weapon's shots look, by WeaponProfile.sound: [shape, color, width in
## pixels, seconds in the air].
enum Shape { STREAK, BEAM, BALL, SPRAY }
const SHOTS := {
    "rifle": [Shape.STREAK, Color(1.0, 0.88, 0.55), 2.0, 0.16],
    "carbine": [Shape.STREAK, Color(1.0, 0.88, 0.55), 1.6, 0.16],
    "auto": [Shape.STREAK, Color(1.0, 0.72, 0.35), 2.2, 0.14],
    "scatter": [Shape.STREAK, Color(1.0, 0.72, 0.35), 1.4, 0.14],
    "dart": [Shape.STREAK, Color(0.7, 1.0, 0.75), 1.6, 0.2],
    "rail": [Shape.BEAM, Color(0.65, 0.88, 1.0), 2.6, 0.02],
    "cannon": [Shape.BALL, Color(1.0, 0.62, 0.25), 3.5, 0.2],
    "blast": [Shape.BALL, Color(1.0, 0.5, 0.2), 4.0, 0.25],
    "plasma": [Shape.BALL, Color(0.5, 0.8, 1.0), 4.5, 0.25],
    "acid": [Shape.SPRAY, Color(0.65, 0.95, 0.3), 2.5, 0.25],
}
## Weapons whose hits burst wider than a spark.
const BURSTING: Array[String] = ["cannon", "blast", "plasma"]
const STRIKE_COLOR := Color(1.0, 0.95, 0.85)
const SAVE_COLOR := Color(0.72, 0.86, 1.0)
const LOSS_COLOR := Color(1.0, 0.3, 0.2)
const MISS_COLOR := Color(0.75, 0.7, 0.62)
const GROWTH_COLOR := Color(0.65, 0.95, 0.55)
const FIRE_COLOR := Color(1.0, 0.6, 0.2)

## Seconds over which a squad's first and last shots leave.
const VOLLEY := 0.3
## When a hit's mark fades, and a save's.
const SPARK_TIME := 0.3
const SAVE_TIME := 0.45
const FALL_TIME := 0.7
const BLAST_TIME := 0.8
const TAG_TIME := 1.6
## A strike: forward and back.
const STRIKE_TIME := 0.3
## How far figures step to strike, and are pushed back by a shot, in board units.
const STEP := 0.45
const RECOIL := 0.12
## How far past its target a miss flies, in board units.
const OVERSHOOT := Vector2(1.2, 2.4)
const TAG_SIZE := 20
## Two results closer than this, in board units, would cover each other.
const TAG_ROOM := Vector2(4.5, 1.4)

## Everything being shown: {kind, start, time, ...}, `start` and `time` in
## seconds of `_clock`; positions in board units.
var shown: Array[Dictionary] = []

var _clock := 0.0
## When the latest attack's Saves dice have settled.
var _settled_at := 0.0
var _layer: SquadLayer
var _board: GameBoard
var _los: Callable
## Each squad's wounds left by model_id, to tell who has just lost one.
var _wounds := {}
## What each squad has lost to the latest attack or fight: [models, wounds].
var _losses := {}
var _rng := RandomNumberGenerator.new()


func bind(game: Main) -> void:
    _layer = game.squad_layer
    _board = game.game_board
    _los = func(from: Vector2, to: Vector2) -> bool: return game.shooting.line_of_sight.has_line_of_sight(from, to)
    game.battle.get_squads().map(_follow)
    game.battle.squad_added.connect(_follow)
    game.shooting.shot_rolled.connect(func(result: CombatResult) -> void: attack([result]))
    game.charge.return_fired.connect(func(result: CombatResult) -> void: attack([result]))
    game.shooting.target_marked.connect(_on_marked)
    game.engagement.strikes_rolled.connect(func(_engagement, results: Array[CombatResult]) -> void: attack(results))
    game.engagement.blood_spilled.connect(func(result: CombatResult) -> void: attack([result]))
    game.casualties.resolved.connect(_on_allocated)
    game.casualties.strike_allocated.connect(_on_allocated)
    game.casualties.vehicle_destroyed.connect(_on_vehicle_destroyed)


func _ready() -> void:
    set_process(not shown.is_empty())


func _process(delta: float) -> void:
    advance(delta)


## Moves everything on by `delta` seconds.
func advance(delta: float) -> void:
    _clock += delta
    shown = shown.filter(func(effect: Dictionary) -> bool: return _clock < effect.start + effect.time)
    _shift_figures()
    queue_redraw()
    if shown.is_empty():
        set_process(false)


## One attack, or every strike of a fight. Called before its losses are placed,
## while everyone it can hit still stands.
func attack(results: Array) -> void:
    _settled_at = _clock + MatchSounds.SAVES_SETTLE
    _losses.clear()
    for squad: SquadState in _targets_of(results):
        var text := nothing_lost_text(results.filter(func(r: CombatResult) -> bool: return r.target_squad == squad))
        if text:
            _tag(squad, text, MISS_COLOR if text == "Missed" else SAVE_COLOR)
    for result: CombatResult in results:
        var targets := result.target_squad.get_living_models()
        if targets.is_empty():
            continue
        if result.is_caustic_blood:
            _show_saves(result, targets)
            continue
        var models := result.attacker_squad.get_living_models()
        # A model's Pistol attack in close combat follows its own entry.
        var i := -1
        for entry in result.model_results:
            if not entry.is_pistol_attack:
                i += 1
            if not entry.is_eligible() or i >= models.size():
                continue
            if result.attack_type == CombatResult.AttackType.MELEE and not entry.is_pistol_attack:
                _strike(result.attacker_squad, models[i], entry, targets, i)
            else:
                _fire(result.attacker_squad, models[i], entry, targets, i)
        _show_saves(result, targets)


static func _targets_of(results: Array) -> Array:
    var squads := []
    for result: CombatResult in results:
        if result.target_squad not in squads:
            squads.append(result.target_squad)
    return squads


## What `results`, every attack on one squad, came to if none got through its
## armor; "" if one did, or if nobody attacked.
static func nothing_lost_text(results: Array) -> String:
    var counts := [0, 0, 0, 0]
    for result: CombatResult in results:
        var found := [result.get_total_attacks(), result.get_hits(), result.get_wounds(), result.get_unsaved_wounds()]
        for i in counts.size():
            counts[i] += found[i]
    if counts[3] > 0 or counts[0] == 0:
        return ""
    return "Missed" if counts[1] == 0 else "No wounds" if counts[2] == 0 else "Saved"


## What a squad that lost `models` and, all told, `wounds` has lost.
static func losses_text(is_destroyed: bool, models: int, wounds: int) -> String:
    if is_destroyed:
        return "Destroyed"
    if models:
        return "%d lost" % models
    return "" if wounds == 0 else "1 wound" if wounds == 1 else "%d wounds" % wounds


func _fire(squad: SquadState, model: ModelState, entry: CombatResult.ModelResult, targets: Array[ModelState], order: int) -> void:
    var in_sight := targets.filter(func(target: ModelState) -> bool: return _los.call(model.position, target.position))
    if in_sight.is_empty():
        in_sight = targets
    in_sight.sort_custom(func(a: ModelState, b: ModelState) -> bool:
        return model.position.distance_squared_to(a.position) < model.position.distance_squared_to(b.position))
    var look: Array = SHOTS.get(entry.weapon.sound, SHOTS["rifle"])
    var shots := entry.hit_success.size()
    for shot in shots:
        var target: ModelState = in_sight[(order + shot) % in_sight.size()]
        var towards := model.position.direction_to(target.position)
        var is_hit: bool = entry.hit_success[shot]
        var to := target.position + Vector2.from_angle(_rng.randf() * TAU) * _rng.randf() * target.get_base_radius() * 0.5
        if not is_hit:
            var side := (1.0 if _rng.randf() < 0.5 else -1.0) * (target.get_base_radius() + _rng.randf_range(0.2, 0.6))
            to = target.position + towards.orthogonal() * side + towards * _rng.randf_range(OVERSHOOT.x, OVERSHOOT.y)
        to = to.clamp(Vector2.ZERO, _board.board_size)
        var start := _clock + VOLLEY * shot / shots + _rng.randf() * 0.08
        _show({"kind": "shot", "start": start, "time": look[3] + 0.12, "from": _edge(model, towards), "to": to, "look": look})
        _show({"kind": "shift", "start": start, "time": 0.14, "squad": squad, "model": model.model_id, "by": -towards * RECOIL})
        if is_hit:
            var is_bursting: bool = entry.weapon.sound in BURSTING
            _show({"kind": "burst", "start": start + look[3], "time": SPARK_TIME, "at": to, "color": look[1],
                "size": 0.9 if is_bursting else 0.4, "turn": _rng.randf() * TAU})
        else:
            _show({"kind": "dust", "start": start + look[3], "time": SPARK_TIME, "at": to})


func _strike(squad: SquadState, model: ModelState, entry: CombatResult.ModelResult, targets: Array[ModelState], order: int) -> void:
    var target := targets[0]
    for other in targets:
        if model.position.distance_squared_to(other.position) < model.position.distance_squared_to(target.position):
            target = other
    var towards := model.position.direction_to(target.position)
    var start := _clock + (order % 5) * 0.05
    _show({"kind": "shift", "start": start, "time": STRIKE_TIME, "squad": squad, "model": model.model_id, "by": towards * STEP})
    _show({"kind": "slash", "start": start + STRIKE_TIME * 0.4, "time": 0.2, "at": _edge(target, -towards),
        "angle": towards.angle(), "landed": entry.hits > 0})


## A flash for each wound the target's armor stops.
func _show_saves(result: CombatResult, targets: Array[ModelState]) -> void:
    var at := _nearest_first(targets, result.attacker_squad.board_position)
    for i in result.get_saves():
        var model: ModelState = at[i % at.size()]
        _show({"kind": "save", "start": _settled_at + (i / at.size()) * 0.1, "time": SAVE_TIME, "at": model.position,
            "size": _edge_radius(model), "angle": model.position.angle_to_point(result.attacker_squad.board_position)})


static func _nearest_first(models: Array[ModelState], point: Vector2) -> Array[ModelState]:
    var sorted := models.duplicate()
    sorted.sort_custom(func(a: ModelState, b: ModelState) -> bool:
        return a.position.distance_squared_to(point) < b.position.distance_squared_to(point))
    return sorted


func _on_marked(firing: SquadState, target: SquadState) -> void:
    _show({"kind": "shot", "start": _clock, "time": 0.6, "from": firing.board_position, "to": target.board_position,
        "look": [Shape.BEAM, SquadToken.MARK_COLOR, 2.0, 0.02]})
    _settled_at = _clock
    _tag(target, "Marked", SquadToken.MARK_COLOR)


func _on_allocated(result: CombatResult) -> void:
    _tag_losses(result.target_squad, result.get_casualties().size(), result.get_wounds_lost())
    if result.warded_by and not _losses[result.target_squad][1]:
        _tag(result.target_squad, "Warded", SAVE_COLOR)
    elif result.wound_ignored and not _losses[result.target_squad][1]:
        _tag(result.target_squad, "Hard to kill", SAVE_COLOR)


## Adds to what `squad` has lost to this attack or fight, and shows the total.
func _tag_losses(squad: SquadState, models: int, wounds: int) -> void:
    var total: Array = _losses.get_or_add(squad, [0, 0])
    total[0] += models
    total[1] += wounds
    var text := losses_text(squad.is_destroyed(), total[0], total[1])
    if text and wounds > 0:
        _tag(squad, text, LOSS_COLOR)


func _on_vehicle_destroyed(destruction: ExplosionRules.Destruction) -> void:
    _show({"kind": "blast", "start": maxf(_settled_at, _clock), "time": BLAST_TIME, "at": destruction.centre,
        "size": destruction.radius if destruction.exploded else 1.2})
    for hit in destruction.hits:
        _tag_losses(hit.squad, hit.removed, hit.wounds_lost)
        if hit.destruction:
            _on_vehicle_destroyed(hit.destruction)


func _follow(squad: SquadState) -> void:
    if _wounds.has(squad):
        return
    _wounds[squad] = {}
    _note_wounds(squad)
    squad.models_changed.connect(_on_models_changed)


func _note_wounds(squad: SquadState) -> void:
    for model in squad.get_models():
        _wounds[squad][model.model_id] = model.wounds_remaining


## Marks the models of `squad` that have just lost wounds, and lets the ones
## that fell be seen falling: their squad no longer shows them.
func _on_models_changed(squad: SquadState) -> void:
    var token := _layer.get_token(squad.squad_id)
    for model in squad.get_models():
        if token == null or model.wounds_remaining >= _wounds[squad][model.model_id]:
            continue
        var start := maxf(_settled_at, _clock)
        _show({"kind": "wound", "start": start, "time": SAVE_TIME, "at": model.position, "size": _edge_radius(model)})
        var look := UnitArt.look_of(squad, model, _layer.is_tactical)
        if model.removed and look:
            # It stands from now on, and fades once the dice have settled.
            _show({"kind": "fallen", "start": _clock, "time": start - _clock + FALL_TIME, "fades": start, "at": model.position,
                "look": _layer.atlas.keep(look), "degrees": token.degrees_shown(look), "squad": squad, "model": model.model_id})
    _note_wounds(squad)


## The result of an attack on `squad`, in words over it, in place of an earlier
## one. In a fight it goes above the words over a squad close by.
func _tag(squad: SquadState, text: String, color: Color) -> void:
    var at := Vector2(squad.board_position.x, INF)
    for model in squad.get_models():
        if not model.removed or _is_falling(squad, model.model_id):
            at.y = minf(at.y, model.position.y - _edge_radius(model))
    if at.y == INF:
        at.y = squad.board_position.y
    shown = shown.filter(func(effect: Dictionary) -> bool: return effect.kind != "tag" or effect.squad != squad)
    var place := Vector2(at.x, maxf(at.y - 0.5, 1.5))
    for other in shown.filter(func(effect: Dictionary) -> bool: return effect.kind == "tag"):
        if absf(other.at.x - place.x) < TAG_ROOM.x and absf(other.at.y - place.y) < TAG_ROOM.y:
            # Below it where the board's edge leaves no room above.
            place.y = other.at.y - TAG_ROOM.y if other.at.y - TAG_ROOM.y >= 1.5 else other.at.y + TAG_ROOM.y
    _show({"kind": "tag", "start": maxf(_settled_at, _clock), "time": TAG_TIME, "squad": squad, "text": text, "color": color,
        "at": place})


## Says over `squad` that it has grown a model back.
func show_regrowth(squad: SquadState) -> void:
    _tag(squad, "+1 model", GROWTH_COLOR)


func _is_falling(squad: SquadState, model_id: int) -> bool:
    return shown.any(func(effect: Dictionary) -> bool:
        return effect.kind == "fallen" and effect.squad == squad and effect.model == model_id)


func _show(effect: Dictionary) -> void:
    shown.append(effect)
    set_process(true)


static func _edge_radius(model: ModelState) -> float:
    return model.get_base_radius() if model.get_footprint().is_round() else model.get_footprint().inner_reach()


## The edge of a model's base in the direction `towards`.
static func _edge(model: ModelState, towards: Vector2) -> Vector2:
    return model.position + towards * model.get_footprint().edge_towards(towards.angle())


## Where a figure that strikes or fires is drawn, from where it stands.
func _shift_of(squad: SquadState, model_id: int) -> Vector2:
    var shift := Vector2.ZERO
    for effect in shown:
        if effect.kind == "shift" and effect.squad == squad and effect.model == model_id and _clock >= effect.start:
            shift = effect.by * sin(PI * clampf((_clock - effect.start) / effect.time, 0.0, 1.0))
    return shift


func _shift_figures() -> void:
    var shifts := {}
    for effect in shown:
        if effect.kind == "shift":
            shifts.get_or_add(effect.squad, {})[effect.model] = \
                _shift_of(effect.squad, effect.model) * _board.pixels_per_unit
    for token in _layer.get_tokens():
        var wanted: Dictionary = shifts.get(token.state, {})
        if wanted or token.figure_shifts:
            token.figure_shifts = wanted


func _draw() -> void:
    for effect in shown:
        if _clock < effect.start:
            continue
        var done: float = clampf((_clock - effect.start) / effect.time, 0.0, 1.0)
        call("_draw_" + effect.kind, effect, done)


func _draw_shift(_effect: Dictionary, _done: float) -> void:
    pass


func _draw_shot(effect: Dictionary, done: float) -> void:
    var from: Vector2 = _board.units_to_pixels(effect.from)
    var to: Vector2 = _board.units_to_pixels(effect.to)
    var color: Color = effect.look[1]
    var width: float = effect.look[2]
    var flown: float = clampf(done * effect.time / effect.look[3], 0.0, 1.0)
    var at := from.lerp(to, flown)
    var back := from.direction_to(to)
    if done < 0.25 and effect.look[0] != Shape.SPRAY:
        draw_circle(from, 4.0 * (1.0 - done * 3.0) + width, Color(1.0, 0.95, 0.75, 0.9))
    match effect.look[0]:
        Shape.BEAM:
            _line(from, to, color, width, 1.0 - done)
        Shape.STREAK:
            # A faint trail stays a moment, so that the eye can follow who shot whom.
            draw_line(from, at, Color(color, 0.3 * (1.0 - done)), width * 0.7, true)
            if flown < 1.0:
                _line(at - back * minf(26.0, from.distance_to(at)), at, color, width, 1.0)
        Shape.BALL:
            draw_line(from, at, Color(color, 0.35 * (1.0 - done)), width, true)
            if flown < 1.0:
                draw_circle(at, width * 2.0, Color(color, 0.35))
                draw_circle(at, width, color.lightened(0.5))
        Shape.SPRAY:
            for i in 7:
                var part := clampf(flown * 1.3 - i * 0.05, 0.0, 1.0)
                var side := back.orthogonal() * sin(i * 2.4) * 12.0 * part
                draw_circle(from.lerp(to, part) + side, width * (0.6 + part), Color(color, 0.7 * (1.0 - done * done)))


func _line(from: Vector2, to: Vector2, color: Color, width: float, strength: float) -> void:
    draw_line(from, to, Color(color, 0.35 * strength), width * 3.0, true)
    draw_line(from, to, Color(color.lightened(0.5), strength), width, true)


func _draw_burst(effect: Dictionary, done: float) -> void:
    var at: Vector2 = _board.units_to_pixels(effect.at)
    var size: float = effect.size * _board.pixels_per_unit
    draw_circle(at, size * (0.4 + 0.6 * done), Color(effect.color, 0.45 * (1.0 - done)))
    for i in 5:
        var way := Vector2.from_angle(effect.turn + TAU * i / 5.0)
        draw_line(at + way * size * done, at + way * size * (0.5 + done), Color(effect.color.lightened(0.5), 1.0 - done), 2.0, true)


func _draw_dust(effect: Dictionary, done: float) -> void:
    draw_circle(_board.units_to_pixels(effect.at), 3.0 + 5.0 * done, Color(MISS_COLOR, 0.4 * (1.0 - done)))


func _draw_slash(effect: Dictionary, done: float) -> void:
    var at: Vector2 = _board.units_to_pixels(effect.at)
    var color := STRIKE_COLOR if effect.landed else MISS_COLOR
    var open := 1.1 * minf(done * 2.0, 1.0)
    draw_arc(at - Vector2.from_angle(effect.angle) * 9.0, 13.0, effect.angle - 1.1, effect.angle - 1.1 + open * 2.0, 12,
        Color(color, (1.0 if effect.landed else 0.5) * (1.0 - done * done)), 3.0, true)


func _draw_save(effect: Dictionary, done: float) -> void:
    var radius: float = effect.size * _board.pixels_per_unit + 3.0 + 3.0 * done
    draw_arc(_board.units_to_pixels(effect.at), radius, effect.angle - 0.9, effect.angle + 0.9, 16,
        Color(SAVE_COLOR, 1.0 - done * done), 3.5, true)


func _draw_wound(effect: Dictionary, done: float) -> void:
    var at: Vector2 = _board.units_to_pixels(effect.at)
    var radius: float = effect.size * _board.pixels_per_unit
    draw_circle(at, radius, Color(LOSS_COLOR, 0.55 * (1.0 - done)))
    draw_circle(at, radius + 8.0 * done, Color(LOSS_COLOR, 1.0 - done), false, 2.5, true)


func _draw_fallen(effect: Dictionary, _done: float) -> void:
    var faded := clampf((_clock - effect.fades) / FALL_TIME, 0.0, 1.0)
    var at: Vector2 = effect.at + _shift_of(effect.squad, effect.model)
    _layer.atlas.draw(self, effect.look, _board.units_to_pixels(at), _board.pixels_per_unit, effect.degrees,
        Color(1.0, 1.0, 1.0, 1.0 - faded))


func _draw_blast(effect: Dictionary, done: float) -> void:
    var at: Vector2 = _board.units_to_pixels(effect.at)
    var size: float = effect.size * _board.pixels_per_unit
    var grown := size * (1.0 - pow(1.0 - done, 3.0))
    draw_circle(at, grown, Color(FIRE_COLOR, 0.5 * (1.0 - done)))
    draw_circle(at, grown * 0.6, Color(FIRE_COLOR.lightened(0.5), 0.6 * (1.0 - done)))
    draw_circle(at, grown, Color(FIRE_COLOR.lightened(0.4), 1.0 - done), false, 3.0, true)


func _draw_tag(effect: Dictionary, done: float) -> void:
    var shade := minf((1.0 - done) * 4.0, 1.0)
    var font := UiTheme.HEADING_FONT
    var width := 160.0
    var at: Vector2 = _board.units_to_pixels(effect.at) - Vector2(width / 2.0, 10.0 * minf(done * 4.0, 1.0))
    # A bar in its player's colour tells whose squad it is about.
    var half := font.get_string_size(effect.text, HORIZONTAL_ALIGNMENT_LEFT, -1, TAG_SIZE).x / 2.0
    var middle := at + Vector2(width / 2.0, 5.0)
    draw_line(middle - Vector2(half + 1.0, 0.0), middle + Vector2(half + 1.0, 0.0), Color(0.05, 0.05, 0.06, shade), 5.0)
    draw_line(middle - Vector2(half, 0.0), middle + Vector2(half, 0.0),
        Color(SquadToken.PLAYER_COLORS.get(effect.squad.get_player(), SquadToken.NEUTRAL_COLOR), shade), 3.0)
    draw_string_outline(font, at, effect.text, HORIZONTAL_ALIGNMENT_CENTER, width, TAG_SIZE, 7, Color(0.05, 0.05, 0.06, shade))
    draw_string(font, at, effect.text, HORIZONTAL_ALIGNMENT_CENTER, width, TAG_SIZE, Color(effect.color.lightened(0.25), shade))
