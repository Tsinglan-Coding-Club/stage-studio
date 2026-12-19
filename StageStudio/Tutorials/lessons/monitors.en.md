# Watch both output views

Keep both the current slide and the live audience picture in view during blackouts, backup screens, and transitions so you always verify what the house will see before revealing the stage screen.

## Display and pin both monitors

1. Open `Sparks in Concert.stageshow`, select slide 01, and press `⌥⌘R` to start a local rehearsal.
2. Press `N` to trigger a build animation, then press `B` to enter blackout; the center monitor continues showing the active slide while **Output Preview** on the right turns black.
3. Press `B` again to lift blackout and watch the right monitor return to the live slide; when both pictures match, Stage Studio can merge them automatically.
4. Click the pin button labeled **Pin audience monitor** to keep both monitors side by side even when their pictures match, and click it again whenever you want automatic combining back.

## Understand why the two views can differ

The center monitor always shows the **current slide** so the operator can follow build animations, subtitles, and game progress behind the scenes. The right-hand monitor is labeled **Audience Output** when presenting to an external display and **Output Preview** during local rehearsal, showing the feed actually sent toward the audience.

Slide transitions, blackouts, backup images, held game outcomes, and disconnected-display protection can all cause the audience feed to differ from the center slide. Always check both views before lifting blackout or restoring output so you never reveal an unexpected state to the house.

## Read output status warnings

- **Updating** means a new frame is on the way; watch briefly to confirm it clears on its own.
- **Frame submission failed** keeps the last successfully delivered image on screen as a reference, meaning the monitor is no longer showing fresh live frames.
- **No output signal** means the output feed cannot be confirmed; check your cables and display connections, then follow the Reconnect and Restore workflow.

> Console monitors only report what Stage Studio submits in software. Always have someone verify the physical stage screen in the venue for actual signal and aspect ratio, and never rely on a frozen pre-disconnection preview to confirm that a live projector has recovered.
