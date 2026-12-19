# Align first beat and tempo

Align the score with the recording’s first downbeat, then add abrupt or gradual tempo changes and audition both sides of each change against the track.

## Locate the first beat

Open the game slide’s **Rhythm & Score** tab and expand **Track & Range**. Seek to the first bar’s downbeat on the waveform and click **Set First Beat Here**. This also resets the beat offset. Alternatively, enter **First Beat (s)** in the **Tempo** inspector. Seconds are measured from the start of the audio file.

## Add a tempo change

1. Set the base BPM and meter in **Tempo & Start**.
2. Under **Tempo Map**, click **Add Tempo Point** and set Beat to 0 and BPM to 90.
3. Add another point at beat 16 with BPM 120. In 4/4, beat 16 is the start of bar 5.
4. Leave **Ramp to Next Point** off on the earlier point for an abrupt change. Enable it there to accelerate gradually toward the next point.

## Check both sides

Seek before and after the change and listen for alignment between the recording, metronome and player cues. The tempo map changes the conversion between beats and seconds. The recording retains its own speed. Use **Playback Speed** for slower auditioning.

Double-click empty graph space to add a point, or drag a solid point to adjust beat and BPM. Enter exact values in the fields. Delete an incorrect point or press `⌘Z`. Waveform diamonds are reference markers. Moving them does not automatically rebuild the map. Click **Apply to Game Slide** after checking.
