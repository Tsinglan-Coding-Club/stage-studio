# Enter a part as text

In this lesson, you will type a complete multi-bar clap part using compact text tokens for durations, dots, rests, and barlines, then verify every target visually on the staff and grid before saving.

## Open Advanced Text Entry

Select a game slide, open **Clap Parts** in the **Rhythm & Score** tab, pick your target player, and expand **Advanced Text Entry**. Because this text box represents that player’s entire main phrase, double-check both which player is active and which players are listed beside the link icon before you replace the text.

## Type and verify a two-bar phrase

1. With the time signature set to 4/4, enter `4 8 8 r4 4 | 8. 16 4 r4 4` in the text field.
2. Click **Update Part**, then inspect bar 1 and bar 2 in the score view to confirm that each measure totals four beats.
3. Follow how the tokens map to claps: bar 1 claps on beat one, both halves of beat two, and beat four (resting on beat three); bar 2 opens with a dotted eighth plus a sixteenth that share beat one, claps on beat two, rests on beat three, and claps on beat four.
4. Switch between the rhythm staff and the grid to verify the rest positions visually, then press play to audition the two bars.

## Token reference and error recovery

Separate tokens with spaces and place `|` between measures:

- Numbers set note denominators: `4` is a quarter note and `8.` is a dotted eighth note (up to three dots are supported).
- Prefix rests with `r`, such as `r8` for an eighth rest, or use `0` as quick shorthand for a quarter rest.
- Append `@` for pitch (`4@64` writes a quarter note at MIDI pitch 64) and `~` for ties (`4~` ties into the immediately following note of the same pitch).

If a token has invalid syntax, Stage Studio explains the error right under the box; while unapplied text sits pending in either the main part or next-phrase field, undo (`⌘Z`) and redo remain paused until you fix the syntax and click **Update Part**. Even after valid text parses, check that no bar is short or overfull before applying. If Stage Studio ever recovers an autosave backup after an unexpected quit, any unparseable pending text is safely tucked into that recovered slide’s notes—labeled with the player name and whether it belonged to the main or next phrase—so you can copy, fix, and re-enter it without losing your work.

> Clicking **Update Part** refreshes the score draft; once every bar length checks out, remember to click **Apply to Game Slide** (`⌘↩`) to save the part to your slide.
