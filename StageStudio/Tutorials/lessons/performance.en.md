# Monitor playback performance

Inspect live timing and frame-submission statistics during rehearsal, note which slide or cue coincides with any spike, and pair exported show logs with real eyes-and-ears checks in the venue.

## Open and read the Performance Monitor

1. Open a show, select a slide that features animation or video, and press `⌥⌘R` to rehearse from that slide.
2. Click the waveform-and-Hz button at the bottom of the console to open **Performance Monitor**.
3. Check the last five seconds of playback clock updates, interval P95 and peak values, and the count of intervals exceeding 50 ms.
4. Review output status, render resolution, render and submission durations, failure counts, and input statistics, jotting down the slide number and recent operator action whenever an unusual spike appears.

The timeline chart holds up to 240 recent intervals. Compare a completely static slide against a continuously animated slide so you can see how readings respond naturally to content rather than judging performance from a single instant.

## Interpret frame submission accurately

Still slides submit frames only on demand, so a low submission rate on a static image is expected behavior, not stuttering. Whenever output lingers on **Updating** or reports submission failures, check both console monitors alongside your display cables and connections.

After ending the run, export the show log before inspecting heavy media or hardware settings, and save a separate log file after each pass whenever you want to compare before-and-after runs.

## Keep console timers separate from performance stats

The timer at the top of the console is purely an operator reference: **Show time** pauses whenever playback pauses, whereas **Until curtain** keeps counting down in real time while paused. Reaching zero never starts playback or advances slides automatically—you remain in full manual control on the stage cue.

> Software metrics reflect Stage Studio’s internal rendering and frame submission—they cannot detect physical frame drops in a projector or video processor, nor do device latency figures measure when sound physically reaches a performer’s ear on stage.
