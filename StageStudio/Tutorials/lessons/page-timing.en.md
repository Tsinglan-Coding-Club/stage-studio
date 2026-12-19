# Set slide timing and destinations

Arrange a timed or music based advance for an ordinary slide, then choose destinations for game outcomes and check each waiting condition.

## Hold a slide for five seconds

1. Select an ordinary slide that has another slide after it and open the **Slide** inspector.
2. Under **Advance**, set **Trigger** to **After Delay** and **Delay** to 5 seconds.
3. Press `⌥⌘R` to rehearse from this slide. Confirm that it advances after the delay.
4. To follow music, choose **At Track Time** and enter **Track Time**, or choose **End of Track**. Check the first available music track named below the controls.

## Branch after a game

In the game inspector, click **After the Game…** and select an outcome. As an exercise, set success to **After a Delay** of 3 seconds with **Next Slide**. Set failure to **On Operator Cue** with **Jump to Slide**, then choose a destination. Use **Simulate Outcome** to review the policy. Simulation keeps the show on its current slide, so also rehearse the real flow.

## Fix a wait or destination

Delay uses slide time, while track positions use source file seconds. Check the track, its in point and looping if a music advance never arrives. Choose **Manual** for operator control. A game outcome cannot stop music immediately and then wait for that same track’s end or marker. Reselect deleted destinations and undo mistaken edits. Outcome panel changes apply to the slide automatically.
