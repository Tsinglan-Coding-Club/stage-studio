# Insert Geometric Shapes

Create a clean lower-third caption backing plate using the built-in Shape tool: choose your fill color and a visible stroke width up front, stretch the shape across the stage behind a text label, and see how Stage Studio stores generated shapes as crisp SVG assets.

## Configure fill and stroke and insert a shape

1. Select an ordinary slide and click **Shape** in the toolbar—or choose **Insert → Shape…** from the menu bar—to open the **Insert Shape** panel.
2. Pick your **Fill** color and **Stroke** outline color at the top of the panel.
3. Slide the stroke width above `0` (a width of `0` hides the border completely, so try `4 pt` to give your plate a crisp visible outline).
4. Click **Rounded Rectangle**; Stage Studio drops the shape onto your current slide and closes the panel automatically.

## Resize the backing plate and layer text on top

1. Drag inside the rounded rectangle to position it near the lower portion of the stage.
2. Pull the left or right side handles to widen the plate and the top or bottom handles to adjust its height—or hold `⇧` while dragging if you want to lock its current proportions.
3. Press `⇧⌘T` to add your caption text, finish typing, and drag the text box directly over the colored plate.
4. Make sure the lettering sits clearly in front; if the shape hides your words, drag the text row above the shape row in the right-hand layer list.

## Understand SVG shape assets and color updates

Press `⇧⌘L` to open the **Asset Library** and you will find a crisp SVG asset named after your shape: Stage Studio adds inserted shapes to your show as vector image layers. Because each inserted shape is baked into an SVG image layer, whenever you want a different fill color or stroke weight later, simply open **Insert Shape**, configure and insert the updated shape, and delete the old layer (likewise, circles can stretch freely into ellipses unless you hold `⇧` while resizing to keep them perfectly round).

> If you click the wrong shape card or stretch a plate too far, press `⌘Z` right away to undo it cleanly.
