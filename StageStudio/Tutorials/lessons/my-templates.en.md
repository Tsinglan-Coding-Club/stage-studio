# Manage My Templates

Save a named game in the local template folder, insert it again, and understand how imported files and previously inserted copies are kept separately.

## Save a named template

1. Select a finished game slide and choose **File** → **Save as My Template…**.
2. Enter a name such as “Four-bar Rehearsal”, review the inventory, and click **Save Template**.
3. Press `⇧⌘G` and open **My Templates** in the Slide Library.
4. Select the saved item and insert it. Check that it appears after the current slide.

Names contain 1 to 100 characters and cannot contain slashes, colons, or control characters. Existing files are not overwritten. Choose another name if a template already exists.

## Organize the local folder

Templates are complete `.stagegame` packages in `~/Library/Application Support/Stage Studio/模板`. Open this folder in Finder and back it up before renaming files or moving unwanted templates elsewhere. Keep each package’s internal structure intact. Return to the library and click **Refresh**. Copy the complete package when moving to another Mac, then check it there.

If only the earlier folder exists, Stage Studio keeps using it for both reading and saving. If both folders exist, Stage Studio uses the new one and leaves the earlier files untouched.

## Check copy boundaries

**Import File…** inserts a standalone game into the current show. It does not automatically add the file to My Templates. Select the inserted slide and save it as a template if you want a local catalog entry. Inserted copies are edited independently, so changing the source template does not update them. Undo an unwanted insertion with `⌘Z` and review story destinations in the receiving show.
