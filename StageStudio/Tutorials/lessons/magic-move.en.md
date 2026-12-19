# Make a Magic Move

Duplicate a slide and change a title’s position and size, then pair the two objects to animate their movement between adjacent slides.

## Move a title across the stage

1. Place a text title on an ordinary slide and duplicate the slide. Keep the original as the starting pose.
2. Move the title right and enlarge it on the copy. Select the copy, press `⌥⌘T` and choose **Magic Move**.
3. Set a one second duration. Expand the matching details and check the source and destination layers.
4. For explicit pairing, select the corresponding title on each slide and enter `title-main` in **Match Key** in the object inspector. Use that key once per slide.
5. Select the previous slide, press `⌥⌘R` and advance to the copy.

## Inspect the result

The title should move and grow into its new pose. Unmatched content dissolves. If matched text has changed, the old wording fades before the new wording appears. Check readability in rehearsal. Video and games also require rehearsal because the transition preview uses still frames.

## Repair a match

For **Duplicate match names**, give different objects different keys. For **Match names on one slide only**, add the same key on the other slide or clear it to restore automatic matching. With no matches, the effect dissolves. Starting directly on the copy skips its transition.
