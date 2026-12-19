# Set clap feedback and sound

Assign input sound and hit effects separately, then compare an accurate clap with a deliberately mistimed press during a keyboard playtest.

## Assign sounds to events

1. Double-click the game area, select an unlocked object, and open **Events**.
2. Select **Clap Input** and inspect its sound setting. The default synthesized clap provides input feedback.
3. Use **Choose…** beside **Event Sound**, or drop a sound file, then preview it.
4. Select **Hit** to assign an effect that plays on a successful judgement.

Keep a clap sound on Clap Input if mistimed input should remain audible. Putting the same sound on both events may produce overlapping sound on a hit.

## Compare input and scoring

Start **Playtest Slide**. After the first beat, press and release `J` to begin. Once the count-in finishes, follow A’s attacks, then try a clearly mistimed press. Inspect lit noteheads and ticks, crosses for wrong input, and open circles for missed attacks. Count-In Hit is a separate event and does not add formal score.

## Correct unexpected feedback

A sound confirms input feedback, so also inspect the judgement. Check the event, player, and enabled action when a hit effect is missing. Edit the corresponding event to change its sound or use `⌘Z` to undo. Event simulation does not verify scoring or the venue’s equipment.
