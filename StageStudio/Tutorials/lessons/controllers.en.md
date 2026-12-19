# Assign controllers to players

In this lesson, you will claim each wireless controller for a specific player, practice taking over a single disconnected player on the Mac keyboard mid-show, and safely reclaim a controller after it reconnects.

## Claim each player’s controller

1. Pair your Joy-Cons in macOS Bluetooth settings first, then press `⌘,` in Stage Studio to open **Devices & Output**.
2. Verify the target **SDL Button** number, then click **Claim** on Player A’s row.
3. Make sure the controller button starts completely released, then press that designated button once to bind the controller—this claim press stays silent and never counts toward game scoring.
4. Repeat the claim step for Player B and Player C, then press each controller button one more time separately to verify that it lights up only its assigned player and that holding a button down never fires repeated inputs.

## Take over a single disconnected player mid-show

If one controller drops offline during a performance, click **Use J**, **Use K**, or **Use L** right on that player’s row in the operator console (Player A also responds to `A` or `Space`). Keyboard takeover temporarily disables only that disconnected player’s controller while every other player’s controller keeps working uninterrupted.

Once the controller reconnects, open **Assign Devices**, release all buttons first, claim the controller again for that player, and make a quick test press. Any controller that does not report a unique hardware serial number must be freshly claimed after reconnecting—never rely on device list order alone to assume which player holds which controller.

## Fix misassignments and rehearse recovery

If you accidentally click **Claim** on the wrong row, simply cancel the pending claim and start over on the intended player’s row. Remember that a Bluetooth-connected controller does nothing in a game until it is explicitly claimed for a player, and keyboard keys only drive a player slot when keyboard input is active on that row.

> Before curtain time, test the full recovery loop—disconnect, console keyboard takeover, reconnect, release, and fresh **Claim**—using the exact physical controllers going onstage.
