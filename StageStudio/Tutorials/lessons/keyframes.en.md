# Animate a title with keyframes

Record a title’s starting and ending poses on the timeline, adjust its position and size, and scrub between them to inspect the movement.

## Record two poses

1. Select an unlocked text layer, open the **Animation** inspector and move the timeline playhead to the layer’s start.
2. Click **Add** beside the keyframe count. If it says **Go to Start**, click that first, then add the starting keyframe.
3. Move the playhead two seconds after the layer starts and click **Add** again.
4. Keep the playhead on this second keyframe and drag the title right on the canvas. You can also resize or rotate it.
5. Scrub back to the start and slowly forward to the second keyframe. The title should gradually reach its new pose.

## Adjust the timing

Drag a keyframe diamond on the timeline to change its arrival time. Click a keyframe time in the inspector to locate it before editing the canvas pose. Keyframes are stored relative to the layer’s start and move with the layer clip.

## Recover a missing movement

Make sure the layer duration includes the second keyframe. Frames beyond that duration do not appear during playback. Near an existing frame, the button becomes **Delete**. Clicking it removes the frame, and `⌘Z` restores an accidental deletion. Once keyframes exist, changing the pose at another time can add a frame, so locate the intended diamond first.
