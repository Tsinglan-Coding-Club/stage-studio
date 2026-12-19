# Drive appearance with scores

Connect a game layer’s visual properties directly to live gameplay metrics using value bindings, and build a custom stage graphic that brightens smoothly as player A racks up a combo streak.

## Create a combo-to-opacity binding

1. Double-click the game area to enter the game workspace, add a custom shape to the canvas, select it, and make sure the layer is unlocked.
2. Open the **Events** inspector, scroll to **Value Bindings**, and click the plus button to add a new binding.
3. Set **Source** to **A · Combo** and **Property** to **Opacity**.
4. Enter an **Input** range from `0` to `10` and an **Output** range from `0.2` to `1`, keeping **Enabled** checked.

With these numbers, the shape starts faintly visible (`0.2`) at zero combo, brightens progressively with each consecutive hit until reaching full opacity (`1`) at a 10-note streak, and stays clamped at `1` for any higher combo. If you want an element driven by overall group performance instead, bind to Team Accuracy using an **Input** range from `0` to `1`.

## Test live score changes in a playtest

1. Click **Playtest Slide**, wait for the backing track’s first beat, and press and release `J` once to start the round.
2. After the count-in bar finishes, tap `J` accurately along player A’s notes and watch the custom shape grow brighter hit by hit.
3. Deliberately skip a note so the combo resets to zero, confirming that the shape immediately dims back down to `0.2`.

Because previewing a single event in the inspector does not simulate changing scores over time, always verify value bindings inside a live slide playtest.

## Troubleshoot unresponsive bindings

If your graphic stays static during play, double-check that the binding sits on the intended layer, points to the active player, has **Enabled** checked, and uses an **Input** upper bound strictly greater than its lower bound—and avoid attaching two active bindings to the very same visual property.

> Uncheck **Enabled** whenever you want to temporarily suspend a binding and inspect the layer’s base appearance without losing your numbers; click the minus button to remove a binding, press `⌘Z` to undo, and press `⌘S` to save.
