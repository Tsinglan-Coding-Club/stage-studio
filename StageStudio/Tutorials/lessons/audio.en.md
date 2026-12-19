# Arrange music and sound effects

Layer background music and a punctual sound effect on the same slide, give each its own entry time and volume, and verify which track drives music-based slide timing.

## Add background music and a cue effect

1. Select a regular slide and press `⇧⌘L` to open the asset library.
2. Import a backing track and a short sound effect, then insert the backing track with **Add as Music** and the cue with **Add as Sound**.
3. Select each audio layer in turn and set **Start**, **Media In**, and **Duration** under **Timing**—for practice, set the sound effect’s **Start** to 3 seconds so it fires three seconds after the slide opens.
4. Under **Playback & Audio**, lower the backing music volume and add smooth fades so the sound effect cuts through clearly.

## Verify the main music track and rehearse

A regular slide normally treats its first visible music layer as the main track, unless you specifically designate a music advancement track. Sound effects play freely alongside music without ever taking over as the main music reference.

1. Open the **Slide** inspector and check the music advancement readout to confirm it names your intended backing track.
2. Press `⌥⌘R` to rehearse from this slide and listen for the sound effect entering cleanly at the three-second mark.
3. Open **Audio Mixer…** if you want to solo or balance the channels against one another in real time.

## Troubleshoot early cutoffs or silence

When looping is turned off, a **Duration** of 0 does not mean zero length—it tells Stage Studio to play through to the end of the audio file. If audio stops too early, inspect both **Duration** and **Media In**; if a track is silent, check layer visibility along with **Mute** and **Solo**. Note that a rhythm game’s main backing track always starts from the beginning with protected timing rather than free slide trimming.

> Press `⌘Z` to undo an accidental timing or volume tweak, then save your show with `⌘S`.
