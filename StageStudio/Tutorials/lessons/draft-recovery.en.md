# Recover a tool draft after an interruption

Rescue unapplied work from the score editor, subtitle editor, audio mixer, or motion-path tool after an unexpected quit by opening that specific tool’s own draft recovery snapshot.

## Pick the tool-specific draft copy

1. Reopen Stage Studio and choose **File → Recover Unsaved Copies…** to inspect candidate titles, timestamps, and original file paths.
2. Look specifically for entries ending with the tool’s name and “Draft”: because tool tabs hold edits separately until you apply them, a single project may leave behind both a main document copy and one or more tool draft copies—recovering only the main document copy will not include an unapplied score or subtitle pass.
3. Select the tool entry and click **Recover Copy** to open a standalone copy containing the project as it stood when you opened that tool, paired with the last backed-up state of your tool draft.

## Rescue unparsed rhythm text from speaker notes

If your interruption happened mid-score, open the source game slide and check its speaker notes first: whenever a main or follow-up phrase had unparsed text input at the time of backup, Stage Studio preserves your raw text there under the corresponding player label. Copy that text back into the matching part’s text editor, fix any notation issues, click **Update Part**, and verify bar counts before applying; any invalid A/B rehearsal range automatically falls back to the last valid range.

## Save separately and compare across drafts

Press `⌘S` to save the recovered draft to a new location first, then open your original project alongside it to check for edits made elsewhere. Separate recovery copies from multiple tools never merge automatically, so hold on to every relevant recovery entry until you have compared them and confirmed your consolidated project file is complete.

> Rapid keystrokes are grouped together into periodic backups, so the very last edits before a crash may not have reached disk; likewise, deliberately discarding a tool draft when closing its tab clears its recovery snapshot as requested.
