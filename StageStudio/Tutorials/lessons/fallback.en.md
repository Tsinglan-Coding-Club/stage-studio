# Use backup and reconnect output

Configure a clean standby image ahead of time, swap it onto the audience screen whenever you need a visual cover while the slide keeps running, and follow Stage Studio’s protected reconnection steps if a display cable ever drops.

## Set up and test a backup image

1. Import a standby graphic into the Asset Library, press `⌘,` to open **Devices & Output**, and choose that graphic under **Backup Image**.
2. Start a local rehearsal and click **Backup** in the console.
3. Confirm that Output Preview switches to your standby graphic while the active slide continues running in the center monitor.
4. Click **Hide Backup** to return to the live slide; note that if blackout is also turned on, blackout takes priority until you lift it first.

If no backup image is chosen—or if the image cannot be read—activating **Backup** outputs solid black instead. Your chosen backup image travels inside the project package, though physical display routing and audio devices should always be rechecked on the performance Mac.

## Reconnect a dropped display safely

1. Ask the venue video operator to freeze, black out, or switch the hardware switcher to a backup feed first so display handshakes cannot flash on the house screen.
2. Check your cables and confirm macOS is using extended desktop mode rather than mirroring, then open **Displays…** in the console, verify the intended target screen, and click **Reconnect**.
3. Upon reconnecting, Stage Studio automatically puts up your **Backup** image first to protect the audience from sudden visual jumps.
4. Have someone visually confirm that the backup image appears cleanly on the physical stage screen before clicking **Restore** to reveal live playback.

## Keep live fallback boundaries in mind

Stage Studio never redirects audience output onto your operator screen automatically—if a display’s hardware identity changes or multiple external screens are attached, pick the target screen explicitly in **Displays…**. Remember that **Backup** and **Blackout** only cover the audience video feed while background audio and cues keep running, so press `P` separately whenever you want to pause playback.

> Software backup screens still rely on a working Mac and signal cable; for total power loss or severed video lines, always coordinate a separate hardware backup feed on the venue’s video processor.
