# Set outcomes and destinations

Tailor what the audience sees, hears, and moves on to after a win, loss, no start, or manual abort—and understand why simulating an outcome inside the game editor differs from rehearsing real slide-to-slide jumps in your show.

## Confirm your passing rule first

Inside the game workspace, open **Game → Parts…** and review **Players & Rules**. Verify your mistake limit, minimum accuracy, and whether every active player must pass or any single passing player earns a team win, then apply your draft before wiring up post-game destinations.

## Configure the victory screen and automatic advance

1. Open the **Outcomes** inspector and select the success outcome.
2. Set the audience display to **Score and Outcome** and set audio behavior to **Keep Playing** so the celebration rides smoothly over the music.
3. Choose **After a Delay** for timing and enter `3` seconds so the audience has time to read the final result.
4. Set the destination action to **Next Slide**, then click **Simulate Outcome** to preview the victory overlay right on the canvas.

Keep in mind that **Simulate Outcome**—like a standalone single-slide playtest—always stays on the current slide so you can inspect visuals and sound without leaving the workspace. To verify the actual jump into the following scene and its audio transition, start a show rehearsal from the preceding slide; if your game sits on the final slide of the show, change its destination to End Show or another target slide.

## Complete failure, no start, and manual abort flows

Configure failure, no start, and manual abort individually so every live scenario has a clean exit: enabling automatic retries requires a finite retry count plus a fallback destination once attempts run out, and stopping audio immediately cannot be paired with waiting for the track’s natural end—resolve any flow conflict warnings in the panel before rehearsal.

> Edits in **Outcomes** apply automatically to the current slide; press `⌘Z` (Undo) or click **Reset to Preset** whenever you want to restore an outcome’s default behavior.
