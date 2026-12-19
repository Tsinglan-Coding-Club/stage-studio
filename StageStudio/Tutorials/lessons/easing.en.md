# Adjust animation easing

While a motion path defines where an object travels across the stage, easing controls how it accelerates and decelerates along that route—turning stiff, mechanical motion into natural theatrical phrasing.

## Give a movement a gentle landing

1. Select an unlocked layer that already has keyframe movement and open **Production → Motion Path & Easing…**.
2. Under **Destination Keyframe**, pick the endpoint of the movement segment you want to shape, and click **Play Segment** once to see its current feel.
3. Under **Easing**, choose **Ease Out** and play the segment again: the layer leaves its starting mark briskly and gradually slows into a soft stop at its destination.
4. Compare **Linear** (steady mechanical speed) against **Ease In & Out** (smooth acceleration and smooth braking), keeping whichever option best matches the spoken dialogue or musical cue.
5. Whenever you want custom phrasing, drag the two handles directly on the curve graph—or type exact X and Y values—and click **Done** to apply.

## Understand how the graph maps to speed on stage

In the curve graph, the horizontal axis tracks elapsed time across the segment while the vertical axis tracks how far along the route the layer has traveled: steeper slopes mean faster motion, and flatter slopes mean slower motion.

- **Easing** changes only speed along the route without altering where the layer goes; switch to **Motion Path** whenever you want to reshape the spatial trajectory itself.
- Scrub the playhead to the midpoint of the segment while switching curves to see how **Ease Out** puts the layer much closer to its destination halfway through the duration than **Linear** does.

## Reset steep curves and keep layer easing distinct

If custom handles make the motion too abrupt, reselect **Linear** or another preset to start fresh; if you tuned the wrong leg of a multi-part move, check **Destination Keyframe** and its segment timestamps. Remember too that layer easing here is completely separate from whole-slide transition easing in the transition panel.

> Click **Revert** to discard every change made while the window was open or **Cancel** to close without saving; after clicking **Done**, press `⌘Z` to undo.
