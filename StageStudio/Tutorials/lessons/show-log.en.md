# Export a show log

Save a timestamped CSV log right after a rehearsal or live performance so you can trace exact cue timings, review operator actions, and compare separate runs side by side.

## Run a recognizable test and export the CSV

1. Open `Sparks in Concert.stageshow` and press `⌥⌘R` on slide 01 to start rehearsing.
2. Trigger a distinct sequence of actions: press `N` for a build, press `B` twice to enter and lift blackout, and press `→` to advance to the next slide.
3. Press `Esc` or `⌘.` to end playback, confirming if prompted.
4. Back in the editor, choose **Show → Export Last Show Log…**, give the CSV file a clear date-and-run name, and click Save.

## Read the log and preserve before-and-after runs

Open the CSV to view the header summary—show title, start timestamp, audio mode, and Mac system details—followed by chronological rows listing total elapsed seconds, slide number, slide-relative seconds, event category, and event details. Spot your blackout and slide-advance rows to verify you are looking at the right run.

Detailed log rows live only in local memory for the **single most recent** rehearsal or performance, meaning the moment you start a new run, the previous log is replaced. Whenever you are comparing two passes, export the CSV immediately after each run finishes using distinct filenames.

## Know what software logs can and cannot prove

Each exported log stores up to 60,000 detail rows; if a marathon session exceeds that cap, the file reports how many rows were omitted while summary totals still reflect the entire run. Pair your CSV with written notes on hardware models, signal routing, and what the crew actually saw or heard in the room.

> Software clock intervals and input-queue counts reflect internal app processing—they cannot by themselves prove physical projector frame drops, dropped wireless controller packets, or acoustic delay at a performer’s ear, which must be measured on site with documented methods.
