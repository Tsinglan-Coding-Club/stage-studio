# Adjust animation easing

Change how an existing movement accelerates and slows, compare positions along the same path, and keep timing that fits the stage cue.

## Slow down at the end

1. Select an unlocked layer with an existing keyframe movement. Open **Production → Motion Path & Easing…**.
2. Under **Destination Keyframe**, select the end of the segment you want to adjust. Click **Play Segment** to observe it first.
3. Under **Easing**, choose **Ease Out** and play again. The layer should leave quickly and gradually slow as it reaches the endpoint.
4. Compare **Linear** and **Ease In & Out**, then keep the option that suits the dialogue.
5. For a custom curve, drag its two controls or enter X and Y values. Click **Done** to apply.

## Read the graph

The horizontal axis is elapsed time and the vertical axis is animation progress. Easing changes speed along the route. Edit **Motion Path** to change the route’s shape. Scrub to compare the position at a particular time, then play the whole segment to check its start and finish.

## Restore the timing

If the curve becomes too steep, select **Linear** and start again from a preset. Check the destination keyframe and segment times if you edited the wrong movement. **Revert** discards all panel edits, while **Cancel** closes without saving. After Done, use `⌘Z` to undo. Layer easing here and slide transition easing are separate settings.
