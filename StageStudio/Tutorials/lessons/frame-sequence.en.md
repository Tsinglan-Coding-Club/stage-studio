# Play Frames in a Game

Import three changing images into a game layer, set their frame rate and inspect the event action, then preview the sequence before checking its trigger in playtesting.

## Import three frames

1. Prepare equally sized images named `spark-01.png`, `spark-02.png` and `spark-03.png`, with visibly different content.
2. Select a Hot Pot Rhythm game slide in a show and click **Edit Game**. Frame sequences are available on layers inside game editing.
3. Open **Assets**, choose **Add Image from File…** and add the first image. Keep the new layer selected.
4. Switch to **Appearance**. Under **States & Frames**, click **Import Frames…** and select all three files. Import sorts them by filename. A sequence can contain up to 512 frames.

## Set speed and inspect the event

1. Set **FPS** to 3, then switch to **Events**.
2. Find the **Play Frames** action created for this object during import. Check its **Trigger** and **Target**.
3. Set **Delay** to 0 seconds and **Duration** to 1 second. Check the **Player** condition.
4. Click the event’s **Preview** button. Confirm that the three images appear in order. The last frame remains until the action ends. After changing FPS, check the action duration again.

## Check and correct

Event preview checks appearance. Playtest the slide afterward to verify the actual trigger. If nothing appears, check locking, state visibility and the action target. To correct ordering, rename the source files and use **Replace Frames (3)…**. Use **Clear Frames** to remove the sequence, then inspect whether the associated action is still needed. Press `⌘Z` after an unwanted change and save the show when complete.
