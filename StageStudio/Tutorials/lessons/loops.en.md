# Loop music and release the outro

Hold a musical vamp on a regular slide while performers finish their stage business, release it smoothly into the outro on cue, and verify how music continues across adjacent slides.

## Set up a holding loop for live release

1. Export a copy of the original audio from the asset library first, then select the slide’s music layer, open music replacement, click **Choose File…** to pick that exported file, and open **Loop Range**.
2. Turn on **Loop selected range** and enter **Loop start** and **Loop end**, keeping the start at or after the media in-point and the end before the end of the file.
3. Set **Play count**: entering 0 tells Stage Studio to keep repeating the loop until the operator releases it live; check **Entry & End**, then click **Replace**.
4. Press `⌥⌘R` to rehearse from this slide and listen to confirm that the introduction plays once before settling into the repeating loop.

## Release the loop into the outro on cue

When actors reach their mark during rehearsal or performance, open **Exit Loop** in the live console:

- Choose **Exit After This Pass** so the current loop pass finishes cleanly on beat before flowing into the outro.
- Choose **Exit Loop Now** when you need to jump straight into the outro immediately.

Check the music layer’s clip duration in the editor as well—a shorter layer duration can still cut playback off early before you release the loop.

## Compare cross-slide continuation with mid-show starts

1. Open `The Return of the Tonic.stageshow`, start rehearsing on slide 01 with `⌥⌘R`, and advance to slide 02—the overture continues seamlessly across the slide change.
2. Stop rehearsal, select slide 02 directly, and start rehearsing there: instead of starting from zero, playback begins at slide 02’s saved eight-second in-point so you can rehearse that scene right away.

Seamless continuation relies on adjacent regular slides sharing the exact same library asset along with saved continuation settings; importing a separate copy of the audio file will not guarantee continuity. Note also that player phrase loops and A/B rehearsal ranges in the score editor are stored separately for authoring practice and never override a slide’s live show loop.

> Press `⌘Z` to undo an unwanted loop edit in the editor, and restart the slide in rehearsal whenever you want to retest a loop after releasing it.
