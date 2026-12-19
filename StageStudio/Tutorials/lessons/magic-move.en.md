# Make a Magic Move

Duplicate a slide, reposition and resize an object on the copy, and let Magic Move pair the two versions across the cut so the element glides smoothly into its new stage pose.

## Move and scale a title between two slides

1. Place a text title on an ordinary slide, then duplicate the slide so the original holds the starting pose and the copy holds the ending pose.
2. On the duplicate slide, drag the title toward the right side of the stage and enlarge it, then keep the copy selected, press `⌥⌘T`, and choose **Magic Move**.
3. Set the duration to 1 second and expand the matching details list to see how Stage Studio paired the source and destination layers automatically.
4. Whenever you want rock-solid manual pairing—such as on busy slides where several elements look alike—select the corresponding title on each of the two slides and enter the exact same identifier `title-main` into **Match Key** in the object inspector, making sure each slide uses that key on only one object.
5. Select the first slide, press `⌥⌘R` to rehearse, and advance into the duplicate slide.

## Check how matched and unmatched content behaves

During the transition, the paired title travels and grows smoothly into its new pose while any unmatched layers cross-dissolve gently in the background. If you changed the wording on a matched text layer between the two slides, the old text fades out as the new wording fades in, so check readability at full stage size during rehearsal. Because the panel preview uses still frames, slides containing video or games always require live rehearsal as well.

## Fix pairing warnings quickly

- **Duplicate match names** means two objects on the same slide share one key—give separate objects distinct keys.
- **Match names on one slide only** means the neighboring slide has no partner with that key—add the matching key on the other slide, or clear the field to return to automatic matching.
- When two adjacent slides share no paired objects at all, Magic Move gracefully falls back to a cross-dissolve.

> Starting rehearsal directly on the duplicate slide skips its entrance transition, so always step back to the preceding slide and press `⌥⌘R` to verify your Magic Move.
