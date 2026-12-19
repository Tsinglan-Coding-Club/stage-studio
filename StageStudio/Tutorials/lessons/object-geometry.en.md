# Set Exact Object Geometry

Skip guesswork when lining up stage graphics: type exact center coordinates, pixel width and height, rotation angle, and opacity directly into the right inspector to place objects with pixel precision on the `2560 × 800` stage canvas.

## Enter exact center position and dimensions

1. Insert a rectangle on an ordinary slide, keep just that single object selected, and make sure you are not inside text-editing or crop mode.
2. Locate **Position & Size** in the object inspector on the right.
3. Type `1280` into `X` and `400` into `Y`: Stage Studio measures `X` and `Y` from each object’s **center point**, and because the stage design canvas measures `2560 × 800`, `(1280, 400)` places your rectangle dead center on stage.
4. Set **W** to `600` and **H** to `200` and watch the rectangle widen immediately—single objects let you enter width and height independently, stretching images and shapes to match the exact values you enter.

## Adjust rotation, opacity, centering, and Fit Stage

1. Enter `15°` in **Rotate** to verify the tilt on stage, then enter `0°` to level it back out.
2. Drag the **Opacity** slider to roughly `50%`, checking both the numeric percentage readout and how the slide background shows through.
3. Drag the rectangle off-center on the canvas, then click **Center horizontally** and **Center vertically** in the inspector and watch `X` and `Y` snap right back.
4. Use **Fit Stage** purposefully: clicking it expands the object to fill the entire `2560 × 800` stage while simultaneously resetting rotation to `0°` and opacity back to `100%`, so jot down any custom values you want to keep first.

## Watch out for multi-selection and animated keyframes

Audio layers have no visual geometry fields, locked layers must be unlocked first, and selecting two or more objects switches the sidebar to a group selection inspector—so select a single visual layer when setting individual numbers. If the selected layer already has animation keyframes on the timeline, numeric changes update its pose at the **current playhead time**, so always check where the playhead sits before typing new coordinates.

> Press `⌘Z` immediately to undo a mistyped number or an unintended **Fit Stage** click, and press `⌘S` once your layout is dialed in.
