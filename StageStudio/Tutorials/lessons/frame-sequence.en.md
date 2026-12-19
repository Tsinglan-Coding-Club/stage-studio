# Play Frames in a Game

Turn three numbered images into a frame-by-frame animation on an internal game layer, match its frame rate to an event action’s duration, preview the sequence in the inspector, and verify the live trigger during playtesting.

## Prepare and import three frames

1. Prepare three equally sized images with clearly distinct stages of motion, named `spark-01.png`, `spark-02.png`, and `spark-03.png`.
2. Select a Hot Pot Rhythm game slide in your show and click **Edit Game** to enter the game workspace, where frame sequences are available on internal game layers.
3. Open **Assets**, choose **Add Image from File…**, and add `spark-01.png` to create a new layer; keep that new layer selected.
4. Switch to the **Appearance** inspector, click **Import Frames…** under **States & Frames**, and select all three files at once—Stage Studio sorts frames automatically by filename and supports up to 512 frames per sequence.

## Set playback speed and inspect the event action

1. Set **FPS** to 3 so the three images play across one second, then switch to the **Events** inspector.
2. Locate the **Play Frames** action that Stage Studio created automatically upon import, and verify both its **Trigger** event and **Target** layer.
3. Set **Delay** to 0 seconds and **Duration** to 1 second, and confirm that the **Player** condition matches the intended part.
4. Click the event’s **Preview** button on the inspector to watch all three frames appear in order on the canvas.

Once a sequence reaches its final image, that last frame remains visible on screen until the action’s duration finishes—so whenever you change **FPS**, remember to revisit **Events** and adjust **Duration** to match.

## Verify live triggers and fix ordering

Inspector preview checks visual appearance in isolation, so always run a full slide playtest afterward to confirm the gameplay event triggers your animation cleanly. If nothing shows up during play, check whether the layer is locked, whether its visible states include the active gameplay phase, and whether the action targets the right layer.

> If frames play in the wrong order, rename your source files in Finder and click **Replace Frames (3)…** to reload them; to remove the animation altogether, click **Clear Frames** and check **Events** to remove any leftover action. Press `⌘Z` to undo unwanted edits and save your show when finished.
