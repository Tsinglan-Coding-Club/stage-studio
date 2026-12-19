# Schedule operator stage cues

In this lesson, you will add an entrance reminder with a two-second early warning on the operator cue track, then run a console rehearsal to see how cues guide the operator privately without ever appearing on the audience screen.

## Add a stage cue with lead time

Unlike the **subtitle track**—which projects captions onto the stage display for the audience—the **cue track** appears exclusively inside the operator console:

1. Select the target slide in the navigator and choose **Production → Captions & Stage Cues…**.
2. Move the panel playhead to `8` seconds in slide time and click to add a stage cue at the playhead.
3. Type “Stand by for entrance”, confirm its scheduled time is `8` seconds, set **Lead time** to `2` seconds, and choose an appropriate **Type** label.
4. Check the current-cue and next-cue preview readout in the panel to confirm the wording, sequence order, and lead-time interval.
5. Click **Done** to apply both the cue track and subtitle track to the slide.

## Verify warnings and triggers in the console

Press `⌥⌘R` to rehearse from the current slide and watch the console’s cue display: an early warning appears around `6` seconds, followed by the active cue right at `8` seconds, while the audience view remains completely clean. Note that cue **Type** labels exist purely to help operators scan different kinds of reminders visually—they never send control signals to external lighting desks, sound mixers, or stage machinery.

If a layer build animation on the slide uses this stage cue as its trigger, that animation fires at the scheduled cue time (`8` seconds), never during the `2`-second early warning. Just like subtitles, stage cues run on slide time starting from `0` seconds when the slide begins, so remember to account for any audio trim in-point if you are working from raw music timestamps.

## Edit or safely remove a cue

Reopen the panel anytime to adjust cue wording or timestamps; click **Cancel** to discard unapplied panel edits, or press `⌘Z` right after clicking **Done** to undo. Before deleting a cue that triggers a layer animation, reassign that animation’s trigger first so the build is not stranded, then rehearse again and press `⌘S` to save (updated cue settings take effect on your next playback run).

> Always check whether any layer build references a cue before deleting it, and run a quick `⌥⌘R` rehearsal pass after saving (`⌘S`) to confirm both console warnings and animations fire right on beat.
