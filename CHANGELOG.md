# Changelog

## Fork: your own screen behind the glass

- **Time of day.** The light behind the glass follows the real clock: an overcast day, a warm dusk and dawn, night as before. The built-in scenes fade their lamps under a daylight sky; Last Screen and Custom Image darken and cool at night. **Time of day** in Options switches between Auto, Day and Night. The sun's height is worked out from the clock and date for a mid latitude, since a screen saver cannot ask for the location.
- **Rainscreen Wallpaper**, a menu bar app that runs the same rain as a live wallpaper, behind the desktop icons, on every display. Last Screen there is the desktop picture itself, read from its file, so no Screen Recording permission is needed. The menu (a raindrop) hides and shows the rain, opens Options, starts the screen saver and opens its settings. With **Use These Options for the Screen Saver** (on by default) the app's options are handed to the screen saver too, which avoids the Options sheet in System Settings altogether.
- **Your real screen in the screen saver.** macOS never lets the screen saver host record the screen (its request does not even reach the permission system), so on its own Last Screen can only show the desktop picture. Rainscreen Wallpaper can be allowed to: with **Show My Screen in the Screen Saver** it keeps a recent snapshot of every display while the Mac sits idle, and the screen saver uses that. The Allow… button is gone; Options explains this instead.
- **Options when System Settings cannot show them.** After the Screen Saver panel is closed and opened again, System Settings gives the screen saver a window that never reaches the screen: the preview stays black and the Options sheet opened invisibly, leaving System Settings stuck. The screen saver now notices, ends the sheet and asks Rainscreen Wallpaper (`rainscreen://options`) to show the options. The black preview in that state cannot be fixed from a screen saver.
- Options changed in the app are handed to the screen saver one by one, each with the time it changed, so options the app never touched keep their System Settings values.
- `build.sh install` notes: never copy a new build over an installed one. Overwriting the binary in place invalidates its code signature and macOS kills whatever loads it (a black preview, "Extension process Wallpaper exited"). Remove the old bundle first, as `install` does.

- The fork is now **Rainscreen 1.0** (`Rainscreen.saver`, `com.chadlipscomb.Rainscreen.screensaver`). It used to share the name, bundle ID and Objective-C class name of the original, so an installed Rain (for example in `/Library/Screen Savers`) shadowed it: System Settings kept showing the original and its options.

- New default scene, **Last Screen**: a snapshot of what each display showed when the screen saver took over.
- New scene, **Custom Image**, with a picture chooser in Options.
- **Dim background** slider (0–90 %, 25 % by default) for both picture scenes.
- A live preview of the screen saver at the top of the Options sheet.
- Options offers to ask for the Screen Recording permission, which macOS requires before the snapshot can include other apps' windows.

## 2.0

### New scene: Christmas Tree
- An old town market square on a snowy night, seen from a first-floor window across the square.
- A tall Christmas tree with about 400 coloured bulbs and a star on top.
- Tenements all round the square, with snow on the roofs and sills, warm windows that switch on and off through the evening, and lit shop fronts.
- Old lanterns on posts, with garlands of bulbs strung between them and pools of light on the snow.
- Now and then, single bulbs on the tree and the garlands glint, flash or flicker like a loose contact.
- Snow falls outside the window in five layers of depth, from tiny, slow flakes far away to big, soft flakes drifting right past the glass, lit by the lights behind them. The flakes fall at different speeds, each sways in its own way, and slow gusts of wind push the snowfall sideways.
- Wet snow melts on the pane and runs down as drops.
- With "Heavy rain" turned on, the snow falls more heavily.
- The scene name is translated into every language macOS supports.

### Under the hood
- Scenes can now draw up to 1,024 out-of-focus lights.
- The Traffic scene's car interior and rear-view mirror effects are now limited to Traffic.
