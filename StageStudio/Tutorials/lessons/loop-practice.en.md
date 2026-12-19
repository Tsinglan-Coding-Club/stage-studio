# Practice a selected range

In this lesson, you will highlight a tricky passage on the audio waveform, loop it at `0.75×` speed with a four-beat count-in, and jump straight into a range playtest using your current score draft without replaying the entire song.

## Highlight an A/B range on the waveform

Open the game slide’s **Rhythm & Score** tab, expand **Track & Range**, and turn on **Select Range**. Drag across the passage you want to practice on the waveform, then drag either the A or B edge handle to fine-tune the boundaries; turn **Select Range** back off whenever you want normal waveform clicks to move the playhead again.

## Loop the passage with count-in and slow playback

1. Open **Tempo** in the inspector and find **A/B Rehearsal Range**.
2. Verify the Start and End times in seconds, set a `4`-beat count-in and `2` passes to start with, and add a brief pause gap between passes if helpful.
3. Turn on **Loop Range**, set **Playback Speed** to `0.75×`, and click **Update Range**.
4. Click **Play from Range Start** to audition: the backing track stays silent during the four-beat count-in and then enters cleanly at point A on every pass (changing playback speed mid-stream automatically restarts a fresh count-in).

## Playtest your draft right inside the range

Click **Playtest Range** to launch an interactive playtest of just the A/B passage using your active score draft. Each time the loop wraps back to point A, temporary scores reset cleanly so you can try again, and pressing `Esc` returns you directly to the exact same draft in the score editor.

If a range refuses to play, make sure End comes after Start and stays within the recording’s total length, then double-check your first beat and tempo map. Setting Passes to `0` loops continuously until you stop playback manually, so `2` passes is ideal for quick checks; remember that switching editor tabs stops audio preview until you return and click **Play from Range Start** again.

> Range playtesting never overwrites your document on its own—once the claps and rests feel right, click **Apply to Game Slide** (`⌘↩`) to commit your draft to the show.
