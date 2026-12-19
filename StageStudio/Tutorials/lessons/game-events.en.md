# Time game event actions

Link a game object to a specific event, player, and motion path, then fine-tune delays and durations on the action timeline so multi-part visual effects—like a chopping knife, flying slice, and broth splash—land right on cue.

## Reshape a hit flight path

1. Inside the Hot Pot Rhythm game workspace, select the mushroom slice layer and open the **Events** inspector.
2. Select the **Hit** event, verify that its target player is set to B, and confirm the action uses **Fly Along Path**.
3. Drag the blue curve handle directly on the canvas to reshape the arc the slice follows from the cutting board into the pot.
4. Click the action preview control to watch the motion and check both its starting point and landing spot.

## Coordinate multi-layer timing on the timeline

In the timeline below, drag the body of an action bar left or right to change its start delay, drag its right edge to adjust duration, or scrub the timeline ruler to inspect any frame silently. Several layers—such as the knife, slice, and splash—can respond to the same **Hit** event while remaining independently toggleable, and the splash’s start time automatically accounts for when the flying slice reaches the pot plus any extra delay you add.

## Verify with live keyboard input

Previewing in the inspector checks animation and sound in isolation, so click **Playtest Slide** and tap `K` along with player B’s part to confirm scoring and flight trigger together. Always double-check both the event type and player assignment before tweaking timing: picking the wrong player makes your object react to someone else’s part, while choosing **Clap Input** instead of **Hit** fires the animation on any accepted clap—even off-beat ones.

> If timeline bars or path handles won’t budge, unlock the layer in the Layers list first, and press `⌘Z` at any point to undo an unwanted change.
