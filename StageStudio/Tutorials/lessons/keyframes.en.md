# Animate a title with keyframes

Record a layer’s starting pose and ending pose at two moments on the same slide’s timeline so Stage Studio smoothly animates its position, size, and rotation in between.

## Record a starting pose and an ending pose

1. Select an unlocked text layer on the canvas, open the **Animation** inspector, and move the timeline playhead to the start of that layer.
2. Click **Add** beside the keyframe count—if the button currently reads **Go to Start** because the playhead is elsewhere, click **Go to Start** first and then click **Add** to drop your first keyframe.
3. Move the playhead to 2 seconds after the layer starts and click **Add** again to create the second keyframe.
4. Keep the playhead parked right on that second keyframe and drag the title toward the right on the canvas; you can resize or rotate it at the same moment too.
5. Scrub the playhead back to the start and slowly slide forward to the two-second mark to watch the title travel smoothly into its new pose.

## Refine arrival timing or edit an existing pose

- Drag a keyframe diamond left or right directly on the timeline clip to make the movement finish earlier or later.
- Click a keyframe’s timestamp in the **Animation** inspector to snap the playhead squarely onto that diamond before adjusting the canvas pose—once keyframes exist on a layer, dragging the object while parked between diamonds can create an unintended extra keyframe.

Keyframe timestamps are stored relative to the layer’s own start, so sliding the entire layer clip earlier or later on the timeline carries all of its keyframes along automatically.

## Troubleshoot missing motion or accidental deletion

If the second half of your animation never plays, check that the layer’s clip duration extends past the final keyframe—any keyframe sitting beyond the layer’s duration stays invisible during playback.

> Whenever the playhead sits on or right next to an existing keyframe, the button changes from **Add** to **Delete**; if you remove a keyframe by accident, press `⌘Z` right away to restore it.
