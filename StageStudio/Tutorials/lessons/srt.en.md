# Exchange subtitles with SRT

In this lesson, you will import external `.srt` captions into an individual slide, choose cleanly between merging and replacing existing lines, and export a fresh `.srt` file for script proofreading while keeping all visual styling safely inside your show document.

## Prepare a slide-relative SRT file

Save your `.srt` file as UTF-8 (or UTF-16 with a byte order mark); for a quick practice file, include two entries timed at `1–4` seconds and `5–8` seconds. Because Stage Studio measures subtitle times from `0` seconds at the beginning of each individual slide, split any full-length show transcript into per-slide files and shift their timestamps to slide time before importing.

## Import captions and inspect the preview

1. Select the destination slide and choose **Production → Captions & Stage Cues…**.
2. Click **Import SRT…** and pick your `.srt` file.
3. Choose **Merge** if you want to keep existing lines on the slide and sort the new entries chronologically alongside them, or choose **Replace Subtitles** to wipe the old subtitle track and start clean from the file.
4. Check the imported wording, start times, and end times in the draft list, then scrub the playhead across both entries to inspect the audience preview.
5. Click **Done** to commit the draft to the slide, and press `⌘S` to save your show document.

## Export for review and avoid duplicate merges

Clicking **Export SRT…** writes out the panel draft’s current subtitle lines and timestamps while leaving font styling and operator stage cues untouched inside your `.stageshow` document. Keep in mind that exporting a file does not automatically commit the panel draft to your slide: if you click **Cancel** after exporting, the exported `.srt` file remains on disk while any unapplied edits inside the panel are discarded.

If you accidentally import the same file twice using **Merge**, you will see duplicate lines stacked on top of each other—click **Cancel** before applying (or press `⌘Z` right after clicking **Done**) and re-import with **Replace Subtitles**. Whenever an import fails to read, check that the file uses UTF-8 encoding and standard SRT timestamp formatting (`00:00:01,000 --> 00:00:04,000`).

> After importing an `.srt` file, press `⌥⌘R` to rehearse the slide in real time and confirm every line lands smoothly with the music and action.
