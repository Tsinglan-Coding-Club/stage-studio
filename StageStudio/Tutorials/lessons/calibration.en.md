# Calibrate taps and input offset

In this lesson, you will tap steady quarter notes to estimate a track’s tempo and first-beat phase, and learn how score-level input offset differs from per-device hardware latency compensation on your Mac.

## Record steady quarter-note taps

Select a game slide, open the **Rhythm & Score** tab, drag a waveform selection across a passage with a clear, steady beat long enough for sixteen beats, and open **Calibrate** in the inspector.

1. Under **Tap Calibration**, select **Tempo** and click **Play Range & Record Taps** (sampling always plays at original `1×` speed).
2. Tap `Space` or your assigned Joy-Con button steadily on every quarter note for at least eight consecutive taps—aiming for sixteen steady taps gives the cleanest estimate.
3. Check the counts of used and excluded taps, audition the result to make sure it did not lock onto half-time or double-time, and click **Use Result**.
4. Switch to **First Beat** and sample again to fine-tune beat alignment; note that phase calibration nudges the downbeat within half a beat in either direction, so move the first beat manually if the score is off by a full beat.

## Keep score offset separate from venue hardware offset

Because human tap-along always includes personal anticipation and reaction habits, tapping to music cannot measure physical audio hardware latency on its own—never copy a first-beat tap suggestion into your hardware device offset. Stage Studio keeps the two offsets strictly separate:

- **Input Offset (ms)** in the **Rules** inspector is saved inside the show file with this specific game slide for song-specific feel adjustments, and displays a nearby readout of your Mac’s local device offset plus the combined total.
- **Input Offset** in the device panel’s **Audio** section is saved locally on this Mac for each individual audio output device (such as built-in speakers, an audio interface, or HDMI); enter actual measured hardware delay here, where positive millisecond values subtract hardware delay from press timestamps so player inputs are scored earlier.

## Recheck after changing gear

Whenever you switch audio interfaces or plug into a venue sound system, check the **Audio** section to verify the local **Input Offset** remembered for that output device, or click **Reset** to clear it back to zero. If a tap session reports too few or uneven taps, simply highlight a steadier section of the song and sample again.

Devices & Output → Latency Wizard… estimates local device compensation: enable audio and Play Click, tap 16 times at 100 BPM, then review before applying. It includes human timing, scheduling, input and monitoring bias, not isolated hardware latency. Venue Profiles save the local interface, offset, scaling, debounce, audience display, safe area and controller button. Missing fields in older profiles leave current settings intact; verify the restored setup on site.

> Press `⌘Z` to undo any unwanted tempo or first-beat changes in the score, and click **Apply to Game Slide** (`⌘↩`) to save slide settings—your local device **Input Offset** is stored automatically on this Mac.
