# Trigger animations in steps

Arrange two layers to appear on successive operator actions, then check their order and choose other trigger sources when a cue needs them.

## Reveal two titles

1. Prepare two unlocked text layers on an ordinary slide and give each an entrance animation.
2. Choose **Production → Triggers & Beat Motion…** and select the first title in the layer list.
3. Set **Trigger** to **Operator Click**, **Action Number** to 1 and **Delay** to zero.
4. Select the second title, choose the same trigger and set its number to 2. Click **Done** to save the slide’s draft.
5. Rehearse the slide and press N twice in the console. The titles should appear in order. Matching numbers start together. Advance slides separately.

## Choose another source

For music triggers, enter **Track Position** in source file seconds. Game slides offer **Clap Input** and **Game Event**, with player filtering where available. A clap input can trigger animation without hitting a note. Choose a game event for a judged hit. A stage cue starts an animation at its scheduled time, independent of its advance warning.

## Recover a waiting layer

Layers stay hidden while waiting for a trigger and play their existing animation from the start afterward. Check visibility, source, delay and duration if nothing appears. **Repeat** also controls subsequent triggers. Choose **Timeline** to restore the original timeline start. In the muted preview, use **Next Action** to inspect the numbered order.
