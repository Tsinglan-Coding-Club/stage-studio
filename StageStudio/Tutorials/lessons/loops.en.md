# Loop music and release the outro

Repeat a section of slide music while waiting for performers, then release it into the outro. Use the built-in show to check music across adjacent slides.

## Set a show loop

1. Export the original audio from the asset library. Select its music layer, open music replacement, use **Choose File…** to select that exported file, then open **Loop Range**.
2. Enable **Loop selected range** and set **Loop start** and **Loop end**. Keep the range after the in point and within the file.
3. Set **Play count**. A value of 0 waits for manual release. Review **Entry & End**, then click **Replace**.
4. Press `⌥⌘R` to rehearse. Check that the introduction plays before the repeating section.

## Release the music

In the console, open **Exit Loop** and choose **Exit After This Pass**. The current pass finishes before the outro. Choose **Exit Loop Now** to enter the outro immediately. A shorter layer duration can still stop playback early, so inspect it too.

## Check music across slides

Open `The Return of the Tonic.stageshow`, rehearse slide 01 and advance to slide 02. The overture should continue. Starting directly from slide 02 uses its saved eight-second in point. Continuation depends on adjacent regular slides sharing an asset and saved continuation settings.

Player phrase loops and A/B rehearsal ranges are saved separately from show loops. Undo an unwanted edit with `⌘Z`. Restart the slide to check a released loop again.
