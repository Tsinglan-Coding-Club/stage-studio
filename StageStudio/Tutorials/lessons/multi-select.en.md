# Select and Align Objects

Place three shapes on an ordinary slide, select them together, align their bottom edges and distribute the gaps before centering the complete selection on the stage.

## Select three shapes

1. Insert three rectangles and move them to the left, middle and right, leaving visible gaps.
2. Click the first. Hold `⇧` or `⌘` while clicking the other two. Click again with a modifier to remove an object from the selection.
3. You can also drag a selection rectangle from empty canvas space. Finish text editing first so dragging selects objects.
4. Check that the inspector reports three selected objects. Use the **Primary** menu to change the primary object while retaining the selection.

## Align and distribute

1. Under **Align & Distribute**, choose **Selection** and click **Align Bottom**. Check that all bottom edges line up.
2. Choose **Equal Gaps** under **Distribute By**, then click **Horizontal**. Check that adjacent edges have equal spacing.
3. Choose **Centers** to space the centers equally. The results differ when the shapes have different widths.
4. Change the alignment reference to **Stage**, then click **Center Horizontally**. The complete selection moves together to the stage center.

## Adjust and recover

Enter group position and dimensions under **Selection Position & Size**. Enable **Constrain proportions** if needed. Transforms update keyframes and motion paths too. Distribution needs at least three objects. Hidden, locked and audio layers cannot join these multi-object transforms. A game layer moves and resizes with the selection, while Duplicate and Delete leave the original game in place. Use `⌘Z` if the result is unexpected.
