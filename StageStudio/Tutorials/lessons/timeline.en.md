# Move and trim timeline clips

Use the bottom timeline to arrange when layers enter on a slide and trim unwanted intros or endings from media clips while seeing clearly how slide timing differs from media source position.

## Move a clip later on the slide

1. Select a regular slide that contains a movie or sound effect and expand the bottom timeline.
2. Click or drag across the top ruler to scrub the playhead and read the current slide time.
3. Drag the clip’s move handle so its left edge begins at slide time 2 seconds.
4. Look at **Timing** in the inspector: **Start** updates to 2 seconds while **Media In** stays unchanged—the clip still plays from the exact same spot inside the file, simply entering two seconds later on the slide.

## Trim the opening and ending

1. Drag the clip’s left trim arrow to the right to cut off an unwanted opening.
2. Check the inspector again: **Start** and **Media In** advance together so the remaining content stays anchored to the same slide beats and the clip’s original ending point stays put.
3. Drag the right trim arrow to the left to shorten the ending, then review the updated **Duration**.
4. Rehearse from the current slide to confirm both the trimmed entrance and the stopping point.

## Understand keyframes, locks, and duration zero

- Trimming the left edge discards any keyframes that sat inside the removed opening, while remaining keyframes keep their original timestamps on the slide.
- Locked clips can be clicked to inspect values but must be unlocked before moving or trimming; a game’s main backing track has protected timing and should be adjusted in the dedicated music and score tools.
- A media clip showing **Duration** 0 is not empty: it plays through the remaining length of the source file, or repeats until the slide advances when looping is enabled.

The bottom timeline can audition slide audio and seek with the playhead. Both track gain and page mixer master gain affect audition. Pause, seek and resume to check that audio follows slide time.

> Press `⌘Z` immediately after an over-eager trim to bring back both the full clip range and any removed keyframes.
