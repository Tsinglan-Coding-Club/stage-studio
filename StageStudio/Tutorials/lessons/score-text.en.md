# Enter a part as text

Replace a complete clap part with duration tokens, practice bar separators, dots and rests, then verify every target in the graphical score before applying.

## Open text entry

Select a game slide and open **Clap Parts** in **Rhythm & Score**. Choose the destination player and expand **Advanced Text Entry**. The field represents that player’s entire main phrase. Check the player and any shared-phrase message before replacing its contents.

## Enter two practice bars

1. With meter set to 4/4, enter `4 8 8 r4 4 | 8. 16 4 r4 4`.
2. Click **Update Part**, then select bars 1 and 2. Each should total four beats.
3. In bar 1, clap on beat one, beat two, its second half and beat four. Bar 2 begins with a dotted eighth and a sixteenth, together lasting one beat.
4. Switch to the rhythm staff or grid to check the rests, then preview the result.

## Read tokens and correct errors

`4` means a quarter note. `8.` means a dotted eighth. Up to three dots are supported. `r8` is an eighth rest, and `0` is shorthand for a quarter rest. `4@64` gives a quarter note at MIDI pitch 64. `4~` ties into the next adjacent note of the same pitch. Separate bars with `|`.

Invalid syntax displays a reason. Correct and update the text first. Pending part or next-phrase text blocks undo, redo and related operations. Update it before using `⌘Z`. Check every bar length after updating. Short or overfull bars prevent application. Click **Apply to Game Slide** after checking.

If you recover a backup after an unexpected exit, unparseable pending text is preserved in the recovered slide’s notes, labelled with its player and main or next phrase. Open the slide notes to retrieve the original text, correct it and enter it again.
