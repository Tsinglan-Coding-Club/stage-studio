# Restore missing project media

Follow Stage Studio’s asset-repair checklist to locate missing or damaged media files, let content fingerprinting confirm you have the exact original file, and save a clean repaired copy of your show.

## Read the clues in the repair prompt

When a project opens with missing or unreadable media, Stage Studio lists every affected item along with its original file path, content fingerprint, and the slides where it appears. Use those slide references and original paths to identify which image, backing track, or video clip is needed, and connect the drive or folder holding your original media backups.

## Match single files or scan an entire backup folder

1. For one or two known items, click **Choose File…** and point directly to the original media file.
2. When several assets are missing, click **Search Folder…** and pick a top-level backup folder—Stage Studio automatically scans its subfolders as well, and you can click **Stop Searching** anytime if you picked the wrong drive.
3. Check the count of newly matched files against the remaining list, and repeat with additional backup folders until every required asset passes verification.

Verification relies on SHA-256 content fingerprints rather than filenames alone: an original file still matches cleanly even if it was renamed, whereas a re-edited export that happens to share the old filename will be rejected so an out-of-sync track never sneaks into your show.

## Check playback and save your repaired copy

As soon as every missing file is accounted for, Stage Studio opens the repaired show as a separate copy while leaving your untouched original file intact. Play through the affected slides to verify visuals and audio, then save the repaired project to a new location.

> If a folder scan finds no match, check an earlier raw-media archive; keep in mind that if the project’s internal manifest itself is corrupted, media repair alone cannot rebuild the document—restore from a complete `.stageshow` backup copy instead.
