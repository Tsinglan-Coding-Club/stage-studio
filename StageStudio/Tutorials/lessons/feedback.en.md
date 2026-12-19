# Set clap feedback and sound

Separate immediate input confirmation from scored hit rewards, then test both an on-beat clap and a mistimed press on your keyboard so players get crisp response sounds alongside unmistakable visual scoring cues.

## Assign separate sounds for input and scored hits

1. Double-click the game area to enter the game workspace, select an unlocked object, and open the **Events** inspector.
2. Select **Clap Input** first to inspect immediate input feedback—by default, it plays a synthesized clap whenever an accepted press arrives, confirming that the player’s input registered even if their timing missed the beat.
3. Click **Choose…** beside **Event Sound** (or drop an audio file onto it) to swap in a custom input sound, then preview how it sounds.
4. Select **Hit** next to assign celebratory sounds or visual animations that fire only when a clap lands inside a target note’s judgement window.

Keep a crisp clap sound on **Clap Input** if you want off-beat claps to remain audible on stage, and avoid assigning the exact same audio clip to both **Clap Input** and **Hit**, which can double up and sound muddy on every scored note.

## Compare hits, wrong presses, and misses in a playtest

Click **Playtest Slide**, wait for the backing track’s first beat, and press and release `J` to begin. Once the count-in bar finishes, clap along with player A’s attacks, then intentionally press off-beat and let one note pass untouched so you can spot all three score markers: lit noteheads with ticks for scored hits, crosses for mistimed presses, and open circles for missed notes. Claps during the count-in trigger a separate Count-In Hit event for warm-up and never affect the formal score.

## Troubleshoot feedback before stage rehearsal

Remember that hearing an input sound confirms signal arrival rather than a scored hit—always check the score markers and **Hit** animations when verifying rules. If a hit effect fails to fire on a scored note, verify the event type, assigned player, and whether the action is enabled in **Events**.

> Revisit the corresponding event whenever you want to replace or clear a custom sound, or press `⌘Z` to undo. Inspector previews never replace a full scoring playtest—and always rehearse through the venue’s live sound system and hardware before showtime.
