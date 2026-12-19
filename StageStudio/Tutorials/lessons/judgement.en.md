# Set clap judgement rules

Configure the timing hit window, per-player mistake limit, and passing accuracy threshold, then run a short four-bar keyboard drill to see exactly how Stage Studio scores hits, misses, extra presses, and timing offsets.

## Set up a four-bar judgement drill

1. Enter the game workspace, open **Game → Parts…**, and locate **Players & Rules** in the rules inspector.
2. Set **Round Length (bars)** to `4` and **Hit Window (±ms)** to `100` so claps landing within 100 milliseconds before or after a beat count as hits during this quick test.
3. Review **Mistake Limit**: `0` allows unlimited mistakes, whereas a nonzero limit enables single-player elimination—if one player reaches that mistake count, only their own judgement ends for the round while the music and all other players keep going.
4. Check **Min. Accuracy (0–1)** and **Win Rule**, apply your draft changes to the game slide, and launch a slide playtest.

## Understand how each press is matched and scored

Every clap press matches at most one nearest target attack inside the hit window, breaking exact ties in favor of the earlier note—and pressing a second time near an already-hit note never steals credit for a later note. Two consecutive eighth-note attacks require two distinct presses, while tied continuations and rests require no extra clap. Overall accuracy equals hits divided by `(hits + quarter-note beats containing errors)`: even several stray claps within the same quarter-note beat add at most one error beat to the accuracy denominator, while per-note results remain recorded individually.

## Fix consistent early or late timing offsets

Widening the hit window only increases forgiveness—it does not fix a consistent directional lag. Whenever claps register systematically late or early, verify the backing track’s first beat and tempo first, then inspect Input Offset (which shifts incoming input timestamps) alongside the additional local device offset shown in the editor; reserve Beat Offset for deliberately shifting the chart’s target beats themselves.

> Press `⌘Z` anytime to undo a rule or offset adjustment. Remember that desktop keyboard practice only verifies rule logic—always calibrate with your actual physical stage sensors and sound system on site.
