# Animate a layer to music

Add a beat-driven pulse to a title or graphic, verify the main track’s tempo and downbeat, and fine-tune the strength in rehearsal so the stage visuals breathe right in time with the music.

## Make a title pulse on every beat

1. Place a music track and an unlocked title layer onto an ordinary slide, making sure the main music track is not hidden.
2. Open **Production → Triggers & Beat Motion…**, select the title layer, and turn on **Animate to the Main Track**.
3. Choose **Pulse** under **Effect**, choose **Every Beat** under **Timing**, and start with **Strength** at 25% for a lively bounce that stays easy to read.
4. Turn on **Use Track Tempo and First Beat** if the music track already has saved timing; otherwise enter BPM, **First Beat** (measured in source audio file seconds), and beats per bar directly for this layer.
5. Optionally enable **Emphasize Downbeats** to give the start of each bar extra weight, click **Done**, and rehearse the slide with sound.

## Check visual size first, then verify beat lock by ear

Use the panel’s muted preview first to judge whether the visual scale feels balanced on stage, then listen during live rehearsal to confirm every pulse lands squarely on the beat—with a stronger accent at the top of each bar when downbeat emphasis is active. Game slides automatically follow the game’s tempo map, while ordinary slides can either share the main track’s saved grid or run on independent layer values.

## Tell a constant offset apart from tempo drift

If the pulse feels out of sync during rehearsal, listen to how the mismatch behaves over time:

- If the bounce is early or late by the exact same gap from start to finish, adjust **First Beat**.
- If it starts right on beat and gradually drifts further off as the song plays, adjust **BPM**.

Keep in mind that beat values or analysis results applied to one layer do not automatically update sibling layers on the slide, and lowering **Strength** tames overly dramatic motion right away.

For continuous music visualization, choose Insert → Visualizer, select an audio source, style and smoothing, and arrange layers to keep subtitles and scores readable. External feeds also require checking the connection path, status and signal-loss fallback; verify reconnection when moving from editor preview to playback. Check clarity and latency on the real venue display.

> Turn off **Animate to the Main Track** whenever you want to remove beat motion without disturbing a layer’s trigger—clicking **Reset to Timeline & Remove Beat Motion** clears both beat motion and the layer’s trigger together.
