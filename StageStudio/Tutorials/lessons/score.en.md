# Start a clap score

In this lesson, you will open a player’s clap part, overwrite rhythms in place at the blue input cursor, verify that every bar matches the time signature, and apply your score draft back to the game slide.

## Open a player part

1. Select a clap game slide in the slide navigator, open the **Rhythm & Score** tab, and choose **Clap Parts**.
2. Select Player A. The whole phrase appears as a continuous score that wraps with window width and zoom level. A clap-only part uses one line. Adding pitch switches to a five-line staff, with X noteheads for unpitched claps. Use the zoom controls at bottom right. Click a note in bar 1 to select it.
3. Keep in mind that switching to another editor tab automatically stops audio preview; simply press play again whenever you return.

## Overwrite notes at the blue cursor

By default, the score editor uses overwrite entry: new notes replace the beats directly under the blue cursor without pushing later notes out of alignment with the music.

1. Click a quarter note in the score and press `N` (or turn on **Input**); the blue cursor appears right at that note’s onset, or at the beginning of the current bar if nothing is selected.
2. Select `1/8` in the top duration palette, then press `C` followed by `G` to write two eighth notes; each note advances the blue cursor by its duration while later targets stay locked to their original beats.
3. Hover over the continuous score to preview your next note, then click a beat in any measure to overwrite that spot directly, or click **Write at Cursor**. Once the cursor reaches a barline, the next entry continues into the following bar. The piano roll and rhythm grid provide detailed editing of the current measure.

## Edit with shortcuts and selection

When the score has keyboard focus in **Input** mode, number keys `1–7` select durations from 64th notes up to whole notes, `A–G` write pitches at the blue cursor, `0` writes a rest, and `.` toggles a single augmentation dot.

Press `Esc` or `N` again to leave **Input** mode and return to selection mode. Use the Left and Right Arrow keys to step between notes across barlines, and the Up and Down Arrow keys to shift pitch by a semitone. Changing a selected note’s duration or dot also overwrites the affected beats in place without shifting subsequent notes, and pressing `Delete` turns the selected note into an equal-length rest so the rest of the bar stays aligned.

## Check bar lengths and apply

In the **…** menu, **Append** adds notes onto the very end of a measure, which can easily overfill the bar beyond its meter.

- If a bar becomes overfull, press `⌘Z` to undo the append, or select the extra note and either shorten its duration or press `Delete` (in a balanced bar, `Delete` replaces a note with an equal-length rest, whereas in an overfull bar it trims the excess).
- If a bar comes up short, click **Fill with Rests** to pad the remaining beats automatically.
- Everything you edit in the score editor starts as a draft—once every bar shows a valid length, click **Apply to Game Slide** or press `⌘↩` to commit your changes to the slide.

Turn on **Ensemble** to compare parts and unison guides in the same continuous score. Click another part to edit it. Drag from a bar number or hold `Shift` and click another measure to select a range. Shift with Left or Right Arrow also extends the selection. Right-click to copy, paste, clear or delete bars. Press `Delete` to replace a selection with rests and keep its bar count. Open Tap Record and set grid, count-in, bars and target. In All mode, J/K/L record A/B/C, assigned controllers record their player, and Space records the selected part. Recording updates the draft; parts without valid input retain their score. In All mode, recorded parts are unlinked from shared phrases to keep each player’s onsets separate. Undo to retry, then apply to the game slide. Tied continuations create no new onset; check quantization against the tempo map in changing-tempo passages.

> Press `⌘Z` anytime if you overwrite the wrong beat, and always remember to click **Apply to Game Slide** (`⌘↩`) before moving on so your draft is saved to the show.
