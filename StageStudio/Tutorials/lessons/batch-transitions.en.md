# Apply transitions in a batch

Copy a polished transition from one slide across an entire scene, act, or custom selection of slides while optionally preserving custom transitions you have already crafted elsewhere.

## Configure the source slide and target scope

1. Select a slide in your show to act as the template, press `⌥⌘T`, and set **Dissolve** with a duration of 0.8 seconds.
2. Click **Apply to…** and check the header first to confirm the source slide number along with its effect name and duration.
3. Pick your target range: choose **Scene** for the current scene, choose **Selection** to tick individual target slides by hand, or choose **Act** or **Entire Show** for broader coverage.
4. Turn on **Keep existing effects** whenever you only want to fill in plain cuts without overwriting custom transitions—with this option enabled, only targets currently set to **Cut** will change.
5. Scan the row-by-row preview arrows and check the **Preserved** and **Unchanged** badges before clicking the apply button at the bottom.

## Verify target slides and preserved settings

Open **Transitions** on a few target slides to confirm they now carry your copied 0.8-second dissolve. Batch application copies only active transition properties: every slide keeps its own backing music, stage notes, and slide-advance settings untouched, and the source slide itself is excluded from the updated count.

## Watch out for browser selections and undo cleanly

- Before applying, you can switch scopes and adjust checkboxes freely or click **Cancel**; after applying, pressing `⌘Z` once undoes the entire batch in a single step.
- When you multi-select slides inside the slide browser before opening batch apply, remember that the source transition still comes from the active editing slide you had open prior to entering the browser—always verify the source slide number at the top first.

> If the batch dialog reports that slides have changed since it opened, close and reopen the panel so you are reviewing an up-to-date slide list.
