# Trigger animations in steps

Hold layers offstage until an operator keypress, a musical timestamp, a stage cue, or live player input fires them on cue so every visual entrance follows the live performance.

## Reveal two titles on consecutive operator cues

1. Place two unlocked text layers on an ordinary slide and give each one an entrance animation.
2. Choose **Production → Triggers & Beat Motion…** and select the first title in the layer list.
3. Set **Trigger** to **Operator Click**, enter `1` for **Action Number**, and set **Delay** to `0`.
4. Select the second title, set **Trigger** to **Operator Click** as well, enter `2` for its number, and click **Done** to save the slide’s setup.
5. Start rehearsing from this slide and press `N` twice in the console: the two titles appear one after the other on your cue—layers sharing the same action number fire together, while advancing to the next slide remains a separate step.

## Trigger from music timestamps, claps, or game events

Depending on the scene, you can drive layer entrances from other show signals instead:

- Music triggers: enter **Track Position** in seconds measured from the start of the audio file itself.
- Interactive game triggers: game slides offer **Clap Input** and **Game Event**, with optional player filtering. Note the difference: **Clap Input** fires whenever a valid clap arrives, even if no note was hit, whereas **Game Event** waits for a judged gameplay outcome such as a scored hit.
- Stage cue triggers: the animation launches when the stage cue reaches its scheduled timestamp—its advance warning notice will not fire the animation early.

## Troubleshoot waiting layers or return to the timeline

A triggered layer stays hidden while waiting for its cue and plays its animation from the beginning once triggered. If nothing appears during rehearsal, check layer visibility, the trigger source, **Delay**, and the layer’s duration, and check **Repeat** whenever an animation needs to fire more than once. Switching **Trigger** back to **Timeline** restores the layer’s normal timeline start time.

> Inside the panel’s muted preview, click **Next Action** repeatedly to step through your numbered cues in sequence and verify their order before running a live rehearsal.
