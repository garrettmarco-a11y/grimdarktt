extends RefCounted
class_name CampaignStore
## The one campaign under way, kept in a file of its own in the game's folder
## (user://) and written after every step, so that closing the game between
## matches loses nothing. Written like the saved armies (ArmyStore): to a
## second file first, which then takes the old one's place. A file that cannot be read is
## copied aside before anything takes its place.

## Where the campaign is kept. Tests use a file of their own.
static var path := "user://campaign.json"

const VERSION := 1

## What went wrong at the last load or save, in plain words; "" if nothing did.
var problem := ""


## The saved campaign, or null if there is none that can be read.
func load_campaign() -> Campaign:
    problem = ""
    if not FileAccess.file_exists(path):
        return null
    var json := JSON.new()
    var content = json.data if json.parse(FileAccess.get_file_as_string(path)) == OK else null
    var found: Campaign = null
    if content is Dictionary and content.get("version") == VERSION:
        found = Campaign.from_dictionary(content.get("campaign"))
    if found == null:
        DirAccess.copy_absolute(path, path + ".damaged")
        problem = "The saved campaign could not be read. A copy of the file was kept as %s." % (path + ".damaged").get_file()
    return found


## Returns false, and says why in `problem`, if it could not be written.
func save(campaign: Campaign) -> bool:
    var file := FileAccess.open(path + ".new", FileAccess.WRITE)
    var written := file != null and file.store_string(JSON.stringify({"version": VERSION, "campaign": campaign.to_dictionary()}, "  "))
    if file:
        file.close()
    if not written or DirAccess.rename_absolute(path + ".new", path) != OK:
        problem = "The campaign could not be saved: the game's folder cannot be written to."
        return false
    problem = ""
    return true
