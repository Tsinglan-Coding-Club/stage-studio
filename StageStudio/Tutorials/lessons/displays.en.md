# Configure the audience display

In this lesson, you will route live stage visuals to an external audience screen while keeping the operator console on your Mac, match scaling to a wide 32:10 venue LED processor, and verify true proportions with circles and text onstage.

## Route output to a dedicated external screen

1. Set macOS Displays to an extended desktop with screen mirroring turned off, keeping the Stage Studio console window on your primary control screen.
2. Press `⌘,` to open **Devices & Output**, then under **Display** choose **Auto-select a single external display** or pick the exact destination screen directly.
3. When multiple external displays are connected, select the intended audience display manually and verify its name and pixel dimensions (your control screen cannot double as the external audience target here).
4. Pick a clearly recognizable **Backup Image** in the same panel so you can confirm clean routing on the physical screen as soon as output begins.

## Choose Native 32:10 vs. Stretch Correction

Match your scaling mode to how the venue’s video processor handles incoming HDMI or DisplayPort signals on a wide `32:10` LED wall:

- Choose **Native 32:10** whenever the processor preserves proportional scaling (on standard `16:9` monitors or projectors, letterbox black bars preserve the true `32:10` stage frame without distortion).
- Choose **Stretch Correction** only when a venue LED processor takes a standard `16:9` feed and stretches the entire frame horizontally across a `32:10` wall: Stage Studio pre-squeezes outgoing width by a `5/9` factor, so the outgoing computer feed intentionally looks narrow and skinny until the processor stretches it back to natural proportions on the wall.

Display a **Backup Image** that includes both a true circle and bold lettering, then stand in the venue to verify that circles look round rather than oval on the physical LED wall—never rely on a console thumbnail alone to judge venue processor scaling.

## Recover cleanly from a locked output route

If macOS switches into mirroring, a display cable disconnects, or a screen’s hardware identity changes mid-session, Stage Studio locks audience output until you confirm the route is safe. Restore extended desktop mode, verify the target screen, click **Reconnect** in the console, check the backup image on the physical screen, and click **Restore** to bring live stage visuals back up.

> Load a backup graphic with a clear circle test pattern during venue setup to confirm **Native 32:10** versus **Stretch Correction** right away, and strain-relief display adapters so bumps never trigger an output lock mid-show.
