# Copy animation between slides

Copy a finished animation from one layer and paste it onto one or several visual objects on other slides while leaving each destination object’s text, artwork, and start time intact.

## Copy and paste a title animation across slides

1. On the source slide, select a single unlocked animated text, image, or video layer and press `⌥⌘C`—or choose **Production → Copy Animation**.
2. Switch to the target slide and hold `⇧` or `⌘` while clicking to select one or more unlocked visual objects.
3. Press `⌥⌘V`—or choose **Production → Paste Animation**—and check the notice reporting the updated layer count along with any warnings.
4. Preview the target slide to confirm the motion arrived cleanly and verify that each layer’s clip duration covers all copied keyframes.
5. Choose **Production → Clear Animation Brush** when you finish so the active brush source is cleared.

## Paste only selected animation properties

Whenever you want finer control—for example, copying keyframes without overwriting a destination layer’s trigger—open **Production → Presets & Animation Brush…**, select the brush source, and untick unwanted items under **Properties to Replace**. From there, you can apply directly to checked targets inside the window or click **Load Brush** to close the dialog and continue pasting selectively on the canvas. Copying animation always preserves each target object’s own wording, media file, and timeline start time.

## Troubleshoot locked targets or skipped triggers

- Make sure your brush source is a single editable visual layer, and unlock any protected destination layers before pasting.
- If the copied trigger relies on music, stage cues, or game events that do not exist yet on the destination slide, add those sources first—and whenever a notice reports skipped unsupported trigger or beat properties, review those settings on the target slide.

> Pressing `⌘Z` once undoes an entire paste operation so you can adjust your target selection or property checkboxes and paste again.
