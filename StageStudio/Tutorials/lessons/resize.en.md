# Stretch and Rotate Objects

Get a clear feel for freeform stretching versus proportional scaling on the stage canvas: see how side handles and corner handles behave on images and shapes, hold `⇧` (Shift) to lock aspect ratio or snap rotation in crisp `15°` steps, and handle transparent margins smoothly.

## Stretch width and height freely

1. On an ordinary slide, insert an image or a rectangle and click once to select it (text boxes enforce their own content-fitting rules, so practice freeform stretching with an image or shape first).
2. Drag the square handle in the middle of the right edge to stretch width alone, or drag the bottom-middle square handle to stretch height alone.
3. Drag any corner square handle without holding modifier keys to change width and height independently at the same time—notice that image and shape artwork stretches freely to fill the new box, so a circle can easily stretch into an oval.
4. Watch the live dimensions readout along the bottom of the canvas as you drag.

## Hold Shift to lock aspect ratio and snap rotation

1. Press `⌘Z` first to return your object to clean proportions, then hold `⇧` while dragging a square handle: width and height now scale together, locking the exact aspect ratio the object had at the start of your drag (remember `⇧` locks *current* proportions rather than un-stretching an already squashed picture).
2. Drag the round handle extending above the top edge to rotate the object freely while watching the live angle readout.
3. Hold `⇧` while rotating to snap cleanly in `15°` increments for level horizontals, verticals, or neat tilts.
4. Drag inside the object to move it across the stage, holding `⇧` to lock movement along a straight horizontal or vertical line or holding `⌥` to temporarily bypass alignment snapping.

## Handle older shows and transparent PNG margins

When you open an older project, images keep their original visual fit and stage placement, with both the selection frame and inspector matching the visible cropped dimensions (try pulling the right edge once and pressing `⌘Z` to see how it behaves; if an older animated image switches which axis constrains its fit mid-animation, Stage Studio inserts a helper keyframe automatically to preserve its path). Keep in mind that invisible transparent borders around a PNG still count toward its bounding box—double-click the image to crop away extra transparent padding, and click opaque pixels or pick the row in the Layers list whenever clicking clear space selects a background object instead.

> Press `Esc` before releasing the mouse button to abort a drag in progress, or press `⌘Z` after releasing to undo it; if resize handles do not appear at all, make sure the layer is unlocked and exit active text editing or crop mode first.
