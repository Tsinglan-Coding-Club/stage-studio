# Share and continue phrases

In this lesson, you will link two players to the same main phrase so rhythm updates stay in sync, then configure each player’s own repeat loop and ending phrase independently.

## Link or unlink a main phrase

1. Open **Clap Parts** in the game slide’s **Rhythm & Score** tab, make sure at least two players are enabled, and start with a main phrase that has at least two full bars.
2. Select Player B, open **Share Phrase**, and choose **Share Player A’s Main Phrase**; notice the linked-player banner, edit a single note in Player A’s score, and switch back to Player B to see the exact same change reflected automatically.
3. When you only want to copy a rhythm once as a starting point, choose an independent copy instead; to break an existing link later, click **Unlink and Keep Copy** so that player becomes independent while any other linked players stay synchronized.

## Loop bars and add a following phrase

1. Open the **Rules** inspector and turn on **Loop This Player’s Phrase**.
2. Set First Part Bar to `1`, Last Part Bar to `2`, and Passes to `2`.
3. Expand **Next Phrase**, type `r4 r4 r4 r4` for a full bar of rest, and click **Update**.
4. Play back the part to hear the exact sequence: bars 1–2 play twice, followed by any remaining bars of the main phrase, and finally the silent ending bar from **Next Phrase** (make sure the game round itself is long enough to reach that ending).

## Know what syncs and what stays per-player

Phrase sharing synchronizes only the notes of the main phrase—each player still maintains their own entry bar, repeat range, pass count, and **Next Phrase**. Keep two special `0` values in mind: setting Last Part Bar to `0` loops all the way to the end of the main phrase, while setting Passes to `0` repeats continuously until the game round finishes (which means playback will never move on to **Next Phrase** during that round).

> Press `⌘Z` to undo mistakes at any point, and double-check the linked-player banner and preview playback before clicking **Apply to Game Slide** (`⌘↩`).
