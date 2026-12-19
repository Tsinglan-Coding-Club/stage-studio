# Select and Align Objects

Select three shapes together on a slide, line up their bottom edges, space them evenly across a row, and center the entire arrangement on the stage in seconds without calculating coordinates by hand.

## Build a multi-object selection

1. Insert three rectangles on an ordinary slide—try giving one a slightly different width—and place them across the left, middle, and right with visible gaps between them.
2. Click the first rectangle, then hold `⇧` or `⌘` while clicking the other two to add them (clicking an already-selected object again with the modifier removes just that item).
3. Alternatively, make sure you are out of text-editing mode and drag a selection marquee starting from empty canvas space to gather all three objects at once.
4. Confirm that the right inspector reports three selected objects, and use the **Primary** menu anytime you want to designate a different anchor object without losing your selection.

## Align, distribute, and center on the stage

1. Under **Align & Distribute** in the inspector, set the reference to **Selection** and click **Align Bottom** so all three bottom edges snap onto one clean baseline.
2. Set **Distribute By** to **Equal Gaps** and click **Horizontal** to make the breathing room between adjacent edges identical.
3. Compare **Centers** right next to it: when shapes have different widths, **Equal Gaps** evens out the empty spaces between neighbors, whereas **Centers** spaces each shape’s midpoint evenly.
4. Switch the alignment reference from Selection to **Stage** and click **Center Horizontally**—all three shapes glide together as a unit to the horizontal middle of the stage.

## Resize groups and check layer rules

You can type exact group coordinates and overall dimensions under **Selection Position & Size** (turning on **Constrain proportions** when needed), and any keyframes or motion paths on animated layers update automatically to match. Keep in mind that distribution requires at least three selected objects, hidden, locked, and audio layers are excluded from multi-object transforms, and while a game layer moves and scales right along with a multi-selection, **Duplicate** and **Delete** leave the original game safely untouched.

> If an alignment or distribution step shifts objects the wrong way, press `⌘Z` right away to undo the move cleanly.
