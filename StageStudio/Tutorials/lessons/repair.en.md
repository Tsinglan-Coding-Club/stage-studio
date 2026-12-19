# Restore missing project media

Use the repair list to find original assets, verify backups by content, and save the repaired copy after every required file is recovered.

## Read the repair prompt

When opening a project with missing or damaged media, review the remaining assets, original paths, fingerprints, and references. Use those clues to identify the picture, music, or video you need. Prepare a folder containing your original media backups.

## Locate files or search a folder

1. Click **Choose File…** and select an original asset.
2. For several assets, click **Search Folder…** and choose a backup directory. The search includes its subfolders.
3. Review the recovered count and remaining list. Repeat until all required assets pass verification.

Matching uses SHA-256 content fingerprints. A renamed original can match. A different edit with the same filename can fail, so inspect the backup’s origin when a file is rejected.

## Save the repaired result

Once all assets are restored, Stage Studio opens a separate copy. Check affected slides and media playback, then save it to a new location.

If nothing matches, try another backup folder. Use **Stop Searching** to interrupt a search. Asset repair cannot reconstruct a damaged project manifest. Restore a complete project backup if the manifest itself is unreadable.
