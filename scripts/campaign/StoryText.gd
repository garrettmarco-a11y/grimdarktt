extends RefCounted
class_name StoryText
## The campaign's story, word for word as the lore keeper wrote it on January 1, 2027: a
## briefing for each site and faction, RHI's passage papers, the endings and the last scene.
## Proofreading changed one spelling, to "traveling", as the rest of the game is American.
## The last two papers are odd on purpose, unsigned and then issued before anyone asked.
## Nothing in the game may remark on it.

enum Ending { FULFILLED, UNFULFILLED, NOT_TAKEN }

## By the site's name in CampaignRules.ROAD, then by the player's faction.
const BRIEFINGS := {
    "The RHI arcology": {
        &"hto": "This is Kitim. Something fell into the arcology, and dead machines there are working again. People will call that good news. Go in gently, feed whoever is hungry, and bring the object out before anyone is hurt by it.",
        &"true_sons": "Riders. The old RHI tower stands on our ground, and something has dropped out of the sky into it. Now its dead lifts run. Some of you say relic. Nilen says supplies. Get it first. Argue after.",
        &"alchemists": "Yol to the field party. A fragment has come down in the Martian ruins, and broken machines near it are mending. Nothing mends for free. Bring it home sealed, and never let an implant touch it.",
        &"tribes": "Listen. A stone like the ones that burned our cities has come down on Mars. Dead machines get up when it's near. We'll ride RHI's ship there, and hate it. Find the stone. Break it.",
    },
    "Lastlight": {
        &"hto": "Kitim here. Lastlight burned when the sky fell. Its people never trusted us, and they had reasons. Carry the water in first and the weapons second. The object is under the old square. Leave the graves as you find them.",
        &"true_sons": "Lastlight, Earth. Air like soup, and no dust worth the name. People lived here once, so mind where you ride. What fell is buried under the square, and it'll be heavier than it looks. Bring the good chains.",
        &"alchemists": "Yol to the field party. Lastlight refused every thinking machine, and the sky killed it anyway. Take no samples from the dead. The fragment is below the square. Stay close together, and tell me if anything there begins to work.",
        &"tribes": "You know this place. Some of you were born here. Lastlight kept no thinking machines, and it burned all the same. The stone that did it is still under the square. Get it out of our ground.",
    },
    "The Scoured Face": {
        &"hto": "Baelo. One whole side of Venus is bare rock, and the pressure there goes in and out like breath. Good. I want to know why. Hold the ridge, take the object, and don't trust your instruments.",
        &"true_sons": "Venus. Nothing to hide behind, and air that wants to fold you flat. Ride hard between the calm places. They say the relic's just lying there in the open. Nothing worth having ever lies in the open.",
        &"alchemists": "Yol to all kin. We had homes on this side, once. You'll find pockets where the air is calm and warm. They are not shelter. Bring back the fragment that made them, and come home whole.",
        &"tribes": "Now you'll see what the stones can do to a world. No grass, no walls, no bones. People still live on the far side and call it home. Don't stand and stare. Find the stone and break it.",
    },
    "The deep vaults": {
        &"hto": "This is Kitim. The Arkivists keep old vaults under Luna, and an object has lodged beside them. They're librarians, not soldiers. Knock before you open anything. If they're frightened, sit with them a while. Then bring the object up quietly.",
        &"true_sons": "Down a hole on the Moon, of all places. The Arkivists guard doors older than any clan, and a relic's wedged against one of them. Don't shoot the bookkeepers. They pay their debts, and they remember yours.",
        &"alchemists": "Yol to the field party. These vaults were sealed before I was made, and I don't know what was put in them. A fragment has been resting against one door for years. Take the fragment. Leave the door.",
        &"tribes": "Under the Moon there are rooms where the old people locked away their mistakes. A stone has fallen in among them. Carry your own lamps. Break the stone. If a door opens by itself, walk away from it.",
    },
    "The belt mines": {
        &"hto": "Baelo. The belt mines lost their crews, and output went up. Somebody explain that to me. Switch the machines off on your way down and bring me what's at the bottom. If they won't switch off, insist.",
        &"true_sons": "Belt mines. Ore, fuel, spare parts, all of it running with nobody at the wheel. Fill your packs. The relic's at the bottom. If a digger pulls over to let you pass, pass. Don't turn your back on it.",
        &"alchemists": "Yol to the field party. The mining machines took in a fragment with the ore and kept working. I asked them for a report. It was an excellent report. Bring nothing home from this place that has a wire in it.",
        &"tribes": "We always said the machines would work without us one day. This is the day. Smash what moves. The stone's at the bottom. One mine out there has been dark for years. Leave that one be. Dark is good.",
    },
    "Kaon's arks": {
        &"hto": "Kitim. Kaon built these arks so that Earth's animals would live. I'd give a great deal not to send soldiers there. No fires, and no cannon near the glass. The object is in the lower soil. Tell her I'm sorry.",
        &"true_sons": "There's a forest inside that rock. A real one. Keep your wheels off the green. Nilen says any rider who shoots a deer walks home. The relic's down under the roots. Dig like it's your mother's garden.",
        &"alchemists": "Yol to the field party. Kaon kept what she loved exactly as it was. We chose to change. Neither of us was wrong. The fragment is under her trees, and it won't ask them what they want. Lift it out gently.",
        &"tribes": "Some of you have never seen an elk. There are elk there. A woman called Kaon kept them alive when we couldn't. So walk softly, do your bleeding away from the water, and get that stone out from under the calves.",
    },
    "The Jovian wreck": {
        &"hto": "Baelo. Nimos lives in the wreck's wiring, and Kul guards him in an ISO Frame. Our side jailed them both, and they'll remember. Don't fight Kul. Take the object from the outer ring and leave them their ruin.",
        &"true_sons": "Biggest wreck there is. You could strip it for a hundred years. A man called Kul guards the middle of it in an ISO Frame, and he's earned his quiet. Work the edges. Find the relic. If he waves, wave back.",
        &"alchemists": "Yol to the field party. Nimos moved his mind into a ruin and lived. Moseao has many questions for him. I've asked Moseao to stay home. The fragment is in the outer ring. Nimos is not a specimen. Be polite.",
        &"tribes": "A dead man lives in the walls of that wreck, and his friend stands at the door in a machine. Let them be. The stone's out on the edge. And if the quiet healer asks you for a shard, say no.",
    },
    "The black site": {
        &"hto": "This is Kitim. RHI has an object on Titan and told nobody. I asked them why. They sent me a list of fares. Nobody should be alone with one of these. Go and bring it out, and then come back. Please.",
        &"true_sons": "Long ride, this one. RHI's got a relic locked in a black site on Titan, and the gall to charge us passage there. Pay them. Smile. Then go through that door like your mothers are watching.",
        &"alchemists": "Yol to all kin. RHI hid a fragment on Titan to use as a weapon. Against minds like mine, I think. I'm afraid of it, and I want you to know that. Go carefully. Look closely. Come home.",
        &"tribes": "RHI saw what the stones did to us, and they kept one. Kept it! To sell, or to frighten somebody with. It's in a locked room on Titan. Bring every hammer we own.",
    },
}

## Before matches 2, 3, 4 and 5.
const PAPERS: Array[String] = [
    "RHI PASSENGER DESK\nPassage for one armed party.\nRequested: Day 31. Issued: Day 33.\nPlease stow all weapons before departure.\nSigned: M. Ostrander",
    "RHI PASSENGER DESK\nPassage for one armed party.\nRequested: Day 74. Issued: Day 75.\nOther parties travel separately, for everyone's comfort. Fares are not refunded in the event of defeat.\nSigned: M. Ostrander",
    "RHI PASSENGER DESK\nPassage for one armed party.\nRequested: Day 118. Issued: Day 118.\nThank you for traveling with us again. Your berths have been prepared.\nSigned:",
    "RHI PASSENGER DESK\nPassage for one armed party, to Titan.\nRequested: Day 160. Issued: Day 12.\nYour berths have been prepared.\nSigned:",
]

const ENDINGS := {
    &"hto": {
        Ending.FULFILLED: "Titan is taken.\n\nA piece of what fell now lies behind nine locked doors. Baelo wanted to open it up and see what it does. Kitim talked with him for a long time, and the doors stayed shut.\n\nIt isn't the old order, and it won't be. It's a few warm halls, soldiers handing out blankets, and people who have begun to say thank you.\n\nThe guards outside the ninth door call it the easiest post they've ever had. In all their watches, the lights haven't flickered once.",
        Ending.UNFULFILLED: "Titan is taken, and the soldiers are proud of it.\n\nDeep below their halls, Kitim had a room made ready, with nine doors. It is still empty. No piece of what fell was ever locked inside.\n\nBaelo says that they could always keep the soup in it. He laughs, and then he stops.\n\nKitim has the room swept every week. Every week a young trooper asks what it's for, and every week Kitim says that it's for later.",
        Ending.NOT_TAKEN: "The order to withdraw came in Kitim's voice, so nobody ran.\n\nTitan was not taken. The wounded came home first, and then the rest. Baelo read the report twice and asked only who had done well.\n\nThere will be other sites, he says. But there are people in the lower halls who haven't eaten, so the troopers put down their carbines and pick up the pots. Kitim knows all their names.\n\nFor tonight, that is the whole plan.",
    },
    &"true_sons": {
        Ending.FULFILLED: "Titan's taken, and the riders sang all the way home.\n\nA relic went across the table. It bought water, seed and steel for eleven enclaves that had never shared a meal. They shared one. Some riders turned their backs on the sale, because you don't sell what's holy. Nilen let them be angry, and gave them seed too.\n\nBy spring there were roofs.\n\nNobody asked where the relic went next. It was somebody else's now.",
        Ending.UNFULFILLED: "Titan's taken. They'll tell it for years, and the bikes will get faster every time.\n\nBut a song won't fill a cistern. No relic was ever traded, and the seed merchants want something heavier than a story. The believers say that's how it should be.\n\nNilen sits up late with eleven clan chiefs and one map, sharing out what there is. It isn't enough.\n\nNobody leaves before morning.",
        Ending.NOT_TAKEN: "We didn't take Titan. Say it plain, Nilen says, so nobody has to whisper it.\n\nThe riders came home two to a bike, with orange frost still on their cloaks. At the first enclave, somebody had set lamps along the track. At the second, too. By the fifth there were people from clans that used to shoot at each other, standing in the cold, holding lamps.\n\nNobody had ordered it.",
    },
    &"alchemists": {
        Ending.FULFILLED: "Titan is taken.\n\nA fragment was laid open under glass, and Moseao says it's the loveliest thing he has ever been afraid of. From it the kin learned to grow a wall that mends itself. There are new homes on the surface now, and children in them.\n\nYol reads every page that Moseao writes, and asks him to stop at midnight. Mostly he does.\n\nThe walls are very good. They mend a little faster than the drawings say they should.",
        Ending.UNFULFILLED: "Titan is taken, and the long table in Moseao's workroom is bare. No fragment was ever studied there. The questions he wrote out beforehand are still in their envelope.\n\nYol tells him that it's sorry, which is partly true.\n\nOutside, the kin are building homes on the open ground the slow way, by hand and claw and graft. No two come out alike. Yol has started to have favorites.",
        Ending.NOT_TAKEN: "Titan was not taken.\n\nThe kin came home with burns, and frost, and one new limb that nobody had planned. Yol counted them through the lock out loud, by name. Then it counted them again, because it wanted to.\n\nMoseao shut his notebook and went to mend people. He has always been better at that than he believes.\n\nThere will be other questions. They can grow into them.",
    },
    &"tribes": {
        Ending.FULFILLED: "Titan's taken, and a stone is broken.\n\nIt took nine days and every hammer we had. At the end it cracked like ice. The children danced on the place, and some wept who hadn't wept since the sky fell.\n\nWe filled four sacks with the dust and carried them to the sea. Three got there. Nobody could say what became of the other. It's a long road, and people were tired.\n\nStill. There's one less in the world. Sing for that.",
        Ending.UNFULFILLED: "Titan's taken. We walked its halls with our hammers on our shoulders, and we won, and no stone was ever broken. Not there. Not anywhere.\n\nSo hang the hammers by the door, where you'll see them. The old ones wanted to hear that sound before they died. Some of them won't.\n\nTeach the children the swing. Teach them to listen, too, for a machine that moves when nobody asked it to.",
        Ending.NOT_TAKEN: "We didn't take Titan. We went farther from home than any of our people ever had, in a ship we hated, and we came back fewer.\n\nSay their names tonight. Don't say it was for nothing. Don't say what it was for, either. Not yet.\n\nThe fires are lit. The dogs knew us. In the morning there are fields to turn, and we'll turn them ourselves. That was always the point.",
    },
}

## It closes every ending.
const LAST_SCENE := "In the belt there is a mine that nobody has worked for years. The air is gone. The drills are cold. Somebody left a cup on the rail, and it's still there.\n\nNothing moves.\n\nFar down the gallery, past the end of the last cable, one light comes on."


static func briefing(site_name: String, faction: StringName) -> String:
    return BRIEFINGS[site_name][faction]


## The paper that comes before match `number`; "" before the first.
static func paper(number: int) -> String:
    return PAPERS[number - 2] if number > 1 else ""


## The ending of a campaign whose last match is fought. A draw does not take the site, and
## the faction's wish counts only in a victory.
static func ending(campaign: Campaign) -> String:
    var which := Ending.NOT_TAKEN if campaign.results[-1] <= 0 else Ending.FULFILLED if campaign.wishes > 0 else Ending.UNFULFILLED
    return ENDINGS[campaign.faction][which]
