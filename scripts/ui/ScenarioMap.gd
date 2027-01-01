extends Control
class_name ScenarioMap
## A small picture of a scenario's battlefield, drawn from its data by the
## layers that draw the battlefield itself: its terrain, its objectives and both
## deployment zones. Display only.

## Pixels to a board unit: a 48 x 32 battlefield is 180 x 120.
const PIXELS_PER_UNIT := 3.75
const ZONE_ALPHA := 0.16

var board := GameBoard.new()

var _scenario: ScenarioData
var _battle := BattleState.new()


func _init(scenario: ScenarioData = null) -> void:
    _scenario = scenario
    mouse_filter = Control.MOUSE_FILTER_IGNORE
    if scenario == null:
        return
    board.board_size = scenario.board_size
    board.ground = scenario.ground
    board.pixels_per_unit = PIXELS_PER_UNIT
    board.border_width = 1.0
    custom_minimum_size = board.get_board_rect().size
    add_child(board)
    var terrain := TerrainLayer.new()
    board.add_child(terrain)
    terrain.bind(TerrainMap.new(scenario.terrain_setups))
    var zones := Node2D.new()
    board.add_child(zones)
    zones.draw.connect(_draw_zones.bind(zones))
    var objectives := ObjectiveLayer.new()
    board.add_child(objectives)
    objectives.bind(scenario.objective_setups, _battle)


func _draw_zones(on: Node2D) -> void:
    for player in [TurnManager.PLAYER_ONE, TurnManager.PLAYER_TWO]:
        var zone := _scenario.zone_for(player)
        if zone.has_area():
            var rect := Rect2(board.units_to_pixels(zone.position), zone.size * board.pixels_per_unit)
            on.draw_rect(rect, Color(SquadToken.PLAYER_COLORS[player], ZONE_ALPHA))
