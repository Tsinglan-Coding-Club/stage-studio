# Monitor playback performance

Inspect recent clock and output statistics, note the slide and action behind an anomaly and compare the exported run log with observations at the venue.

## Open and read statistics

1. Open a show, select a slide with animation or video and press `⌥⌘R` to rehearse.
2. Click the waveform and Hz button at the console bottom for **Performance Monitor**.
3. Read playback updates, interval P95 and peak, and the count above 50 ms for the last five seconds.
4. Check output state, render size, render and submission times, failures and input statistics. Note the slide and action when something looks unusual.

The graph retains at most 240 intervals. Compare a static slide with an animated one to see how activity affects the readings. Inspect more than one instant.

## Interpret output activity

Still pictures submit on demand, so a low submission rate can reflect static content. Check both monitors and connections when output is Updating or submission fails. Software statistics do not measure physical projection frame loss. Device latency reports do not measure sound arrival at a performer’s ear.

Export the run log after ending, then inspect the relevant media and devices. Save separate logs when comparing two runs.

## Check the timer mode separately

The timer at the top serves a separate purpose. **Show time** pauses with playback, while **Until curtain** continues during a pause. Zero does not start playback or advance slides. Follow the stage cue manually.
