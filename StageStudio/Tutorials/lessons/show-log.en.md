# Export a show log

Save a timestamped CSV log right after a rehearsal or live performance so you can trace exact cue timings, review operator actions, and compare separate runs side by side.

## Run a recognizable test and export the CSV

1. Open `Sparks in Concert.stageshow` and press `⌥⌘R` on slide 01 to start rehearsing.
2. Trigger a distinct sequence of actions: press `N` for a build, press `B` twice to enter and lift blackout, and press `→` to advance to the next slide.
3. Press `Esc` or `⌘.` to end playback, confirming if prompted.
4. Back in the editor, choose **Show → Export Last Show Log…**, give the CSV file a clear date-and-run name, and click Save.

## Read the log and preserve before-and-after runs

Open the CSV to view the header summary—show title, start timestamp, audio mode, and Mac system details—followed by chronological rows listing total elapsed seconds, slide number, slide-relative seconds, event category, and event details. Spot your blackout and slide-advance rows to verify you are looking at the right run.

Stage Studio keeps the latest 30 logs on this Mac by default. Export Last Show Log uses the latest run. Save each CSV under its own name for longer comparisons. Jumping to a problem bar requires a log with slide IDs and a slide that still exists.

## Know what software logs can and cannot prove

Each exported log stores up to 60,000 detail rows; if a marathon session exceeds that cap, the file reports how many rows were omitted while summary totals still reflect the entire run. Pair your CSV with written notes on hardware models, signal routing, and what the crew actually saw or heard in the room.

Choose Show → Rehearsal Review & History… to inspect player results and problem bars. Review uses formal score bars, which may differ from track bars; click a problem bar to inspect its part. Unlock a locked console with `⌃⌘L` before exiting.

> Software clock intervals and input-queue counts reflect internal app processing—they cannot by themselves prove physical projector frame drops, dropped wireless controller packets, or acoustic delay at a performer’s ear, which must be measured on site with documented methods.
