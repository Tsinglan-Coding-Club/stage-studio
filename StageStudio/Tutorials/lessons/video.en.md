# Play a movie with its soundtrack

Place a movie onto a regular slide, choose both when it enters on the slide and where playback starts inside the video file, and rehearse live to verify picture and soundtrack together.

## Insert, frame, and time the movie

1. Select a regular slide and drag a movie onto the stage, or select it in the asset library and click **Add to Slide**.
2. Keep the movie layer selected and find **Timing** in the inspector to view **Start**, **Media In**, and **Duration**.
3. Separate slide timing from video source position: for practice, set **Start** to 2 seconds, **Media In** to 5 seconds, and **Duration** to 8 seconds—two seconds after the slide opens, the movie appears and plays for eight seconds starting from the video file’s own five-second mark.
4. Double-click the movie on the canvas to crop unwanted edges, or click **Fit Stage** to cover the stage cleanly.

## Balance the soundtrack and rehearse

1. Under **Playback & Audio**, adjust the movie’s volume and add gentle fades so its audio enters and exits smoothly.
2. Choose **Production → Audio Mixer…** whenever you want to mute the movie channel temporarily and compare it against background music; keep in mind that hidden movie layers and silent video files contribute no audible soundtrack.
3. Press `⌥⌘R` to rehearse from this slide and check the starting frame, ending cut, and live sound together, since a static canvas preview or poster frame cannot confirm real playback.

## Troubleshoot missing sound or framing

If you hear no audio during rehearsal, first confirm that the video file itself contains an audio track, then check layer visibility along with **Mute**, **Solo**, and **Master** in the mixer. If a soundtrack cannot be decoded, re-export the movie with standard AAC or PCM audio and import it again.

> Click **Reset Crop** to undo a framing mistake or press `⌘Z` to revert a timing edit, then press `⌘S` to save once playback feels right.
