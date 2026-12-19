# Apply an outcome on cue

Hold a finished game’s result on screen until performers complete their dialogue or applause, verify the branching destination in the console, and trigger the configured outcome right on cue.

## Set up an operator-cued outcome

1. Open a practice copy of `The Return of the Tonic.stageshow` and select slide 04.
2. Open **After the Game…** in the Game Inspector and select the aborted-round outcome branch.
3. Set its timing to **On Operator Cue**, set the action to **Jump to Slide**, and pick slide 05 as the target.
4. Return to the slide, press `⌥⌘R` to rehearse, and click **Abort Round…** with confirmation; the console now displays the aborted result and waits for your cue.

## Tell Apply Outcome apart from Next

Check **Slide Advance** on the right side of the console to verify both the recorded result and its target action, then click **Apply Outcome** on the stage cue. In this exercise, playback jumps directly to slide 05; because other outcome rules might replay the slide, retry the round, or end the show, always read the displayed destination before clicking.

Never substitute **Next** or `→` for **Apply Outcome**: sequential advance simply steps to the next adjacent slide in the list and ignores your configured outcome branches. In certain automatic-retry states, the action button is labeled **Retry Now**—check its hint before triggering it.

## Understand why the button may be unavailable

**Apply Outcome** does not appear before a round produces a result, after an outcome has already been executed, or when the outcome rule is set to hold on the slide. If media playback was interrupted, recover media first; remember too that **Abort Round…** is disabled while paused, so resume playback first or advance off the slide on cue.

> Always practice outcome changes in a separate project copy—or undo test changes in the editor right away—so you never overwrite the branching rules prepared for your live show.
