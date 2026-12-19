# Calibrate taps and input offset

Estimate tempo and first-beat phase from steady quarter-note taps, then distinguish score offsets from local device compensation without treating personal timing as measured hardware latency.

## Record steady taps

Select a game slide and open **Rhythm & Score**. Select a passage with a steady beat and enough time for repeated taps, then open **Calibrate** in the inspector.

1. Under **Tap Calibration**, choose **Tempo** and click **Play Range & Record Taps**.
2. Tap Space or the configured Joy-Con button on quarter notes. Record at least eight consecutive taps and aim for sixteen steady ones. Sampling uses the original playback speed.
3. Review the used and excluded tap counts. Listen for a half- or double-tempo estimate before clicking **Use Result**.
4. Choose **First Beat** and sample again. Phase correction covers only half a beat in either direction. Move the first beat manually for whole-beat errors.

## Set offsets separately

In **Rules**, **Input Offset (ms)** belongs to the score. The nearby readout shows the additional device offset and total. The device panel’s **Audio** section has a separate **Input Offset**, saved locally per audio device. Enter a measured value there. Positive values subtract from clap times, moving scored inputs earlier.

## Review and recover

Tap estimates include personal timing and cannot isolate hardware latency. Avoid copying a first-beat suggestion into the device offset. Undo score tempo or first-beat changes with `⌘Z`. Use **Reset** to clear the local offset. Recheck the relevant setting after changing output devices. If sampling is insufficient or unstable, select a steadier passage and record again. Click **Apply to Game Slide** for score settings. Device compensation is stored separately on this Mac.
