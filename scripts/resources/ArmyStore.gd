extends RefCounted
class_name ArmyStore
## The armies players have saved, kept in one file in the game's own folder
## (user://, which a browser keeps too), so they survive closing the game.
## Names are unique. Every change is written at once, to a second file first,
## which then takes the place of the old one, so that a failure cannot
## cost the armies already saved.

## Where the armies are kept. Tests use a file of their own.
static var path := "user://armies.json"

const VERSION := 1

## In the order they were first saved.
var armies: Array[ArmyData] = []
## What went wrong at the last load, save or delete, in plain words; "" if
## nothing did.
var problem := ""

## Entries of the file that this version cannot read as armies, kept as they are.
var _unread := []


func _init() -> void:
    load_armies()


func load_armies() -> void:
    armies.clear()
    _unread.clear()
    problem = ""
    if not FileAccess.file_exists(path):
        return
    var json := JSON.new()
    var content = json.data if json.parse(FileAccess.get_file_as_string(path)) == OK else null
    if not content is Dictionary or not content.get("armies") is Array:
        # Set the file aside rather than write over it.
        DirAccess.copy_absolute(path, path + ".damaged")
        problem = "The saved armies could not be read. A copy of the file was kept as %s." % (path + ".damaged").get_file()
        return
    for data in content.armies:
        var army := ArmyData.from_dictionary(data)
        if army and find(army.army_name) == null:
            armies.append(army)
        else:
            _unread.append(data)


## The saved army called `army_name` (capitals make no difference), or null.
func find(army_name: String) -> ArmyData:
    for army in armies:
        if army.army_name.nocasecmp_to(army_name) == 0:
            return army
    return null


## `army_name`, or the first of "army_name 2", "army_name 3"... that is free.
func free_name(army_name: String) -> String:
    var number := 1
    var free := army_name
    while find(free):
        number += 1
        free = "%s %d" % [army_name, number]
    return free


## Saves a copy of `army` in place of the saved army called `replaces`, or as a
## new one. Returns false, changing nothing, if it has no name, another army has
## that name, or it could not be written (`problem` says which).
func save(army: ArmyData, replaces := "") -> bool:
    var kept := army.copy()
    kept.army_name = army.army_name.strip_edges()
    var old := find(replaces) if replaces else null
    if kept.army_name.is_empty():
        problem = "Give the army a name first."
        return false
    var same := find(kept.army_name)
    if same and same != old:
        problem = "Another army is already called %s." % same.army_name
        return false
    var changed := armies.duplicate()
    if old:
        changed[changed.find(old)] = kept
    else:
        changed.append(kept)
    return _write(changed)


## Deletes the army called `army_name`. Returns false if it could not.
func delete(army_name: String) -> bool:
    var army := find(army_name)
    if army == null:
        return false
    var changed := armies.duplicate()
    changed.erase(army)
    return _write(changed)


func _write(changed: Array[ArmyData]) -> bool:
    var content := {"version": VERSION, "armies": changed.map(func(army: ArmyData) -> Dictionary: return army.to_dictionary()) + _unread}
    var file := FileAccess.open(path + ".new", FileAccess.WRITE)
    var written := file != null and file.store_string(JSON.stringify(content, "  "))
    if file:
        file.close()
    if not written or DirAccess.rename_absolute(path + ".new", path) != OK:
        problem = "The army could not be saved: the game's folder cannot be written to."
        return false
    armies = changed
    problem = ""
    return true
