# Drive appearance with scores

Bind a game object’s appearance to a score value, then make a custom shape become more opaque as player A builds a combo.

## Add a combo binding

1. Double-click the game area, add a custom shape, and select it. Unlock the layer if necessary.
2. Open **Events**, find **Value Bindings**, and click the plus control.
3. Set **Source** to **A · Combo** and **Property** to **Opacity**.
4. Set **Input** from 0 to 10 and **Output** from 0.2 to 1. Leave **Enabled** selected.

The shape is faint at zero combo and fully opaque at ten. Values beyond the input range use the nearest endpoint. For Team Accuracy, use an input range from 0 to 1.

## Check live score changes

Choose **Playtest Slide**. After the first beat, press and release `J` to start. Follow A’s part after the count-in and watch the shape brighten with consecutive hits. Miss an attack to inspect the appearance after the combo resets. Previewing one event does not check a sequence of score changes.

## Correct a binding

Check the selected object, player, enabled state, and input range if nothing changes. The upper input value must exceed the lower value. Avoid multiple bindings controlling the same property. Clear **Enabled** to suspend a binding, use its minus control to delete it, or press `⌘Z` to undo. Save with `⌘S`.
