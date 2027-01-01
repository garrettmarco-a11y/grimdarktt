# Sound effects

Made for this game by `tools/sounds/make_sounds.py`, which layers synthesized sound with
files from `assets/audio/` (by Kenney, www.kenney.nl, Creative Commons Zero: free for any use,
credit not required). Change a sound there and run:

```bash
python3 tools/sounds/make_sounds.py . assets/sfx NAME
```

`NAME` is the start of a file's name; without one, every sound is made again. It needs Python 3
with numpy, and ffmpeg. The movement sounds (`move_...`) it can also make are not in the game yet.

A file is named for its sound and variation: `rifle_m2.ogg` is the second variation of a
medium volley of rifles. `scripts/core/SoundPlayer.gd` plays them and
`scripts/core/MatchSounds.gd` decides when.
