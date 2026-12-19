# Set slide timing and destinations

Set an ordinary slide to advance automatically after a fixed delay or at an exact musical timestamp, and configure post-game branches so wins and losses flow to the right follow-up scenes.

## Auto-advance an ordinary slide by delay or music

1. Select an ordinary slide that has at least one slide after it and open the **Slide** inspector.
2. Under **Advance**, set **Trigger** to **After Delay** and enter `5` seconds for **Delay**.
3. Press `⌥⌘R` to rehearse from this slide and confirm that it advances automatically to the next slide after five seconds.
4. To advance on a musical cue instead, change **Trigger** to **At Track Time** and enter **Track Time**, or choose **End of Track**—check the readout below the controls to verify the first playable music track acting as the timing reference.

## Route different game outcomes to their own destinations

1. On a game slide, open the game inspector, click **After the Game…**, and select an outcome to configure.
2. For practice, set success to **After a Delay** of 3 seconds paired with **Next Slide**, and set failure to **On Operator Cue** paired with **Jump to Slide**, then pick the destination slide.
3. Click **Simulate Outcome** to read through and verify the branching policy—keep in mind that simulation checks the rule summary without switching the active show slide, so always run a live rehearsal afterward to test the real handoff.

## Separate slide delay from track time and avoid deadlocks

- **Delay** counts elapsed seconds since the slide opened, whereas **Track Time** uses timestamps inside the source audio file itself—so if a track begins playing from an eight-second in-point and you want to advance ten seconds later, enter `18` seconds for **Track Time**.
- If a music-based advance never triggers, verify that the music track exists, that its in-point has not already skipped past your timestamp, and that a loop is not holding playback earlier in the song; choose **Manual** whenever you want full operator control.
- Avoid contradictory game outcome rules: an outcome set to stop the music immediately cannot also wait for that very same track’s end or later marker.

> Changes inside the game outcome panel save to the slide automatically; remember to reselect a valid target if you ever delete a jump destination, and press `⌘Z` anytime to undo an unwanted timing change.
