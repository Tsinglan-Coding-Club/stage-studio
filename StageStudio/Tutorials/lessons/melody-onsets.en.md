# Split a melody note and turn onsets into claps

In this lesson, you will split a sustained melody note in half, hear and compare how a tie keeps it as a single clap versus two separate attacks, and transfer those melody onsets into a player’s clap part.

## Split a note and test the tie

1. Open **Rhythm & Score → Melody** on a game slide, choose **Write** to place a quarter note on an empty beat, and switch to **Select** to click that note.
2. Click **Split** to divide the quarter note evenly into two eighth notes; Stage Studio automatically joins them with a tie so they sustain as one continuous sound, meaning a player still claps only once on the initial attack while the tie holds through the second eighth note.
3. Click just the first eighth note and uncheck **Tie to Next**, play back to hear two distinct attacks (which would become two claps), and then check **Tie to Next** again to restore the single tied sound (if **Tie to Next** is disabled, make sure the second note begins right where the first ends and shares the exact same pitch).

## Select the notes to extract

In the piano roll, hold `Shift` while clicking to add notes to your selection, or drag a selection rectangle across a phrase:

- Selecting only the second half of a tied pair yields no onset of its own, so always include the first half where the sound actually begins.
- A chord whose notes start at the same instant counts as one single clap target.
- If no notes are selected at all, Stage Studio extracts onsets from the currently visible bars—check which bars are in view before proceeding.

## Replace a player’s main phrase

1. Pick the destination player under **Target** and click **Replace Part with Onsets…**.
2. Review the confirmation sheet carefully: it lists the source bars, total onset count, and every affected player (any players sharing that main phrase will receive the update together).
3. Because this action replaces the entire main phrase, click **Cancel** if you were only experimenting with melody playback; otherwise click **Replace Part**, then switch to Clap Parts to verify the new attacks and rests.

> Press `⌘Z` immediately if you need to undo an onset replacement, and click **Apply to Game Slide** (`⌘↩`) once your clap part looks right.
