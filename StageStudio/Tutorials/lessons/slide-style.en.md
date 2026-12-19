# Change the game slide style

Start from a neutral rhythm score, switch visual templates when a scene calls for themed animation, and protect your custom stage artwork by keeping added layers separate from built-in template components.

## Apply a visual template

1. Open a clap game slide and double-click the game area to enter the game workspace.
2. Open the **Game** inspector, locate **Slide Style**, and click **Apply Slide Template…**.
3. Select **Rhythm Only** to switch the canvas to a clean notation layout with no themed props.
4. If your scene fits a festive cooking theme, select **Hot Pot Rhythm** instead, then toggle through the top preview states to inspect how the pot and ingredients sit in each phase.

**Hot Pot Rhythm** is completely optional. When you apply a slide template, Stage Studio swaps out the built-in layers along with their preset actions and bindings, while preserving your musical parts, rules, backing music, and custom layers—including any images, event actions, and value bindings attached to those custom layers.

## Protect your custom artwork across style changes

Replacing the image directly on a built-in component still edits that built-in object, which means applying another slide template later will reset it to the template’s default graphic. Whenever you want bespoke props, logos, or character art to survive future template changes, add a fresh image or shape as a custom layer and set up its events and bindings there.

## Check layout overlap and undo if needed

After switching templates, review your custom layers, parts, player count, entry settings, and outcome screens, then playtest the full slide. Because new built-in components may appear behind or on top of your custom objects, drag any overlapping layers into clear positions; if a layer or action limit prevents the switch, delete unused objects first and try again.

> Before experimenting with another visual style, consider saving your game as a template or exporting a backup copy. If switching resets a built-in image you previously customized, press `⌘Z` immediately to undo, or recover your artwork from the saved backup.
