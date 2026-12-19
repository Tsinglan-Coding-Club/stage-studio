# Analyze beats and correct the downbeat

Run local beat analysis to estimate a steady tempo, audition both the opening bars and later sections against a metronome click, and apply a clean beat grid to your music track.

## Pick a tempo candidate and mark beat one

1. On a regular slide, select an unlocked music layer and choose **Production → Beat Analysis…**—on a game slide, open analysis from its backing track analysis entry instead.
2. Wait a moment while Stage Studio analyzes up to the first three minutes of the file locally on your Mac.
3. Choose the best match among the tempo candidates (automatic detection covers 45–220 BPM), and halve or double the value if the detector locked onto double-time or half-time.
4. Click directly on the waveform at the first bar’s downbeat or type seconds into **First beat**, comparing nearby note attacks carefully so you do not mistake a pickup note for beat one.

## Audition with the metronome before applying

1. Turn on **Include metronome** and click **Play Section**—listen closely to the opening bars first, then jump to a later part of the track to verify the click does not drift over time.
2. Whenever an estimate shows low confidence, finish checking by ear and tick the confirmation box to unlock **Use Beats** (manual adjustments do not recalculate the confidence rating).

Keep in mind that beat analysis estimates a single steady tempo as a starting grid: it does not generate a finished clap score on its own, and music that speeds up or slows down still requires a tempo map review even when the opening measures line up perfectly.

## Handle tracks that resist automatic detection

Silent passages, clips shorter than four seconds, sparse ambient pads, or rubato performances without a steady pulse can prevent a reliable estimate. Verify that you picked the right audio file and click **Retry**, or cancel the dialog and enter your BPM and first beat manually.

> Cancelling the analysis window leaves your audio untouched; after clicking **Use Beats**, rehearse the slide once more and press `⌘S` to save your document.
