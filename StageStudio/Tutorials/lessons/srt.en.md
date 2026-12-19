# Exchange subtitles with SRT

Import external subtitle text into one slide, choose whether to merge or replace it, then export timings for review while keeping appearance in the show.

## Prepare a slide transcript

Use UTF-8 or UTF-16 with a byte order mark. For practice, prepare two entries covering 1–4 seconds and 5–8 seconds. SRT timings are relative to this slide. Split a whole-show transcript into slides and adjust its offsets before importing.

## Import and review

1. Select a slide and open **Production → Captions & Stage Cues…**.
2. Click **Import SRT…** and choose the file.
3. Choose **Merge** to keep existing subtitles and sort the combined entries, or **Replace Subtitles** to replace the subtitle track.
4. Review text, start and end values in the draft. Seek into each entry to inspect the audience preview.
5. Click **Done**, then save the document with `⌘S`.

## Export and correct

**Export SRT…** writes the draft subtitle text and times. Appearance and stage cues stay in the document. Exporting does not apply the panel draft. Clicking **Cancel** afterwards still discards document edits while leaving the exported file in place.

Merging the same file repeatedly can duplicate lines. Cancel before applying, or use `⌘Z` after applying, then import again with the intended choice. For a read error, check the encoding and SRT time syntax. Rehearse after import to verify the actual timing.
