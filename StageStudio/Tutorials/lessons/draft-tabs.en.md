# Keep drafts in tool tabs

Open dedicated tools like subtitles and the audio mixer for the same slide at the same time, switch freely between tabs to check your work, and apply each draft back to the show independently whenever it is ready.

## Open two tool tabs for the same slide

1. Open slide 02 of **Sparks in Concert**, choose **Production → Captions & Stage Cues…**, edit a few words in the first subtitle, and leave the tab open without clicking Done yet.
2. Click the main document tab title to return to the slide canvas, choose **Production → Audio Mixer…**, turn down the first track, test playback, and switch back to the subtitle tab—audio preview stops automatically when you leave the mixer.
3. Look closely at the slide number and blue dot on each tool tab: unlike a blue dot on a document tab (which means unsaved file changes on disk), a blue dot on a tool tab means your draft has not yet been applied back to the slide, and hovering over the tab shows exactly which document and slide it belongs to.

**Rhythm & Score** and **Motion Path & Easing** open in their own tool tabs as well. Reopening a tool from the same slide brings you right back to your open draft, while motion paths keep separate tabs per individual layer.

## Apply one draft at a time and save smartly

1. Click **Done** in the Captions & Stage Cues tab to write your updated lines onto the slide (in Rhythm & Score, the commit button is labeled **Apply to Game Slide**); your audio mixer draft remains untouched in its own tab, and pressing `⌘Z` on the document canvas cleanly undoes the applied subtitle edit.
2. Pay attention to where you press `⌘S`: pressing `⌘S` inside a tool tab validates and applies that tool’s draft first and then saves the show file, whereas pressing `⌘S` on the main document tab saves only changes already applied to slides while leaving any other open tool drafts untouched with their blue dots.

## Resolve an editing conflict without losing work

If the target slide was deleted or the same content was modified elsewhere while your tool tab was open, Stage Studio keeps your draft open instead of overwriting anything blindly. Click **Back to Draft** if you want to return to the document tab, undo the conflicting change, and apply again, or click **Make Copy with Draft** to save a separate show file.

> **Make Copy with Draft** merges your draft into a snapshot of the show from the exact moment you first opened that tool tab, while any later edits made in the original document remain safely in the original tab; if you accidentally close a tool tab with a blue dot, choose **Keep Editing** at the prompt to stay in your draft.
