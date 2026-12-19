# Troubleshoot common problems

Start from the exact symptom in front of you during rehearsal or load-in, check player inputs, unapplied tool tabs, and audience output states in order, and always keep your original project safe while testing fixes in a copy.

## Edits made in a tool tab do not appear on stage

Glance at the top tab bar for a blue unsaved-changes dot: after editing a rhythm score, you must click **Apply to Game Slide**—and likewise finish applying changes inside the subtitle, mixer, or motion-path tabs—because simply clicking back to the main slide canvas leaves your work sitting as an unapplied draft inside that tool. If Stage Studio warns that the source slide changed underneath your draft, save the tool draft as a separate copy first so you can compare it calmly against the main project before merging.

## An image looks stretched or leaves unwanted blank margins

Press `⌘Z` right away to restore the image’s previous proportions, then hold `⇧` while dragging a corner handle to scale uniformly, releasing `⇧` only when you intentionally want to stretch width or height independently. Older projects preserve their legacy fit behavior until resized; if an image still appears surrounded by empty gaps, check whether the source PNG contains transparent outer margins and crop away that empty border before sizing the frame.

## Player hits register visually on screen without earning points

Seeing input flashes without score changes means the controller signal is reaching Stage Studio, so check game timing next: confirm that the round has actually been triggered, the count-in beats have finished, and that player slot has joined—no scorable targets exist before those three steps complete. Verify the active part, difficulty tier, and downbeat by tapping through one measure on your Mac keyboard first, then switch back to the physical stage controllers to check slot assignments and input offset compensation.

## The audience screen does not match the operator console

Inspect the right-hand audience monitor in the console first to see whether blackout, a backup image, or disconnected-display protection is currently covering the live feed. Confirm you are targeting the right physical display before lifting blackout or restoring output on cue; if a video cable dropped mid-session, ask the venue switcher operator to cut to a hardware standby source before reconnecting in Stage Studio, and always verify real picture and sound directly from the house seats.

## A project opens with missing media warnings

Leave the original `.stageshow` package untouched as your safety copy, run **Preflight** to pinpoint every missing item, and review its slide references in the Asset Library. Relink using your original media files, save the repaired result to a new copy, close and reopen that copy, and run a rehearsal check; if the issue followed an unexpected quit, look under **File → Recover Unsaved Copies…** for both main document snapshots and tool-specific “Draft” backups.

> Whenever something behaves unexpectedly under rehearsal pressure, press `⇧⌘S` to spin off a troubleshooting copy before experimenting so your known-good show package stays pristine.
