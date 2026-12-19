# Align first beat and tempo

In this lesson, you will lock your score’s first beat to the backing track’s opening downbeat, plot sudden or gradual tempo changes on the tempo map, and audition before and after each change to confirm tight alignment.

## Set the recording’s first downbeat

Open the game slide’s **Rhythm & Score** tab and expand **Track & Range**. Play or scrub the waveform to find the exact downbeat of bar 1, then click **Set First Beat Here**—this anchors bar 1 to the playhead and clears any fine beat offset at the same time. If you already know the exact timestamp, you can also type it straight into **First Beat (s)** in the **Tempo** inspector (measured in seconds from the very start of the audio file).

## Add abrupt or gradual tempo points

1. Set the song’s base BPM and meter under **Tempo & Start**.
2. Under **Tempo Map**, click **Add Tempo Point** and set Beat to `0` and BPM to `90`.
3. Add a second point with Beat set to `16` and BPM set to `120` (in 4/4 time, beat `16` lands right on the downbeat of bar 5).
4. Leave **Ramp to Next Point** unchecked on the first point if the track jumps abruptly to the new tempo at bar 5, or check **Ramp to Next Point** on that first point to accelerate smoothly from 90 BPM up to 120 BPM.

## Audition both sides of the change

Seek a few bars before the tempo point and again after it, listening closely to verify that the metronome clicks and player cues stay locked to the recording. Keep in mind that the tempo map adjusts how score beats map onto audio seconds without speeding up or slowing down the audio file itself; when you want slower playback for careful checking, adjust **Playback Speed** instead.

You can also double-click empty space on the graph to drop a new point, drag any solid point to move its beat or BPM visually, or type exact numbers into the fields; note that diamond markers on the waveform are visual references only and dragging them does not recalculate the tempo map.

> Delete an unwanted point or press `⌘Z` to undo tempo map edits, and click **Apply to Game Slide** (`⌘↩`) once the whole song stays locked to the beat.
