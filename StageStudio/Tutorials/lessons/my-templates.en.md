# Manage My Templates

Save a polished game slide into your Mac’s local template catalog so you can drop fresh copies into future shows in seconds, organize template packages safely in Finder, and understand how imported files and inserted copies stay strictly independent.

## Save a named local template

1. Select a finished game slide in your show and choose **File → Save as My Template…**.
2. Enter a descriptive name such as “Four-bar Rehearsal”, check the asset inventory list, and click **Save Template**.
3. Press `⇧⌘G` to open the Slide Library and switch to the **My Templates** tab to find your newly saved entry.
4. Select the template and insert it, confirming that a fresh game slide appears right after your current slide.

Template names take 1 to 100 characters and cannot contain slashes (`/`), colons (`:`), or control characters. Stage Studio never overwrites an existing template file—if a name is already taken, simply pick a new name and save again.

## Organize the local template folder in Finder

Every item in **My Templates** is stored as a self-contained `.stagegame` package inside `~/Library/Application Support/Stage Studio/模板`. You can open that folder in Finder—backing it up first—to rename packages or move retired templates out of the list; always leave each `.stagegame` package’s internal contents intact, then click **Refresh** back in the Slide Library to reload your catalog. When moving templates to another Mac, copy the entire `.stagegame` package and playtest it on the receiving machine.

After an app upgrade, if only an earlier version’s template folder exists on your Mac, Stage Studio continues using it for both reading and saving; if both the earlier and current folders exist, Stage Studio uses the new folder while leaving your older files untouched in place.

## Keep imported files and inserted copies straight

Choosing **Import File…** in the Slide Library inserts a standalone `.stagegame` file directly into your active show without adding it to **My Templates**—if you also want it listed in your local catalog, select the newly inserted slide and choose **File → Save as My Template…**.

> Every game slide you insert from a template or import from disk is an independent copy: editing the source template later never alters copies already placed in your shows. Press `⌘Z` to undo an accidental insertion, and always recheck story jump destinations in the receiving show.
