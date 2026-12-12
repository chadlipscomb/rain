# Changelog

## Fork: your own screen behind the glass

- **Time of day.** The light behind the glass follows the real clock: an overcast day, a warm dusk and dawn, night as before. The built-in scenes fade their lamps under a daylight sky; Last Screen and Custom Image darken and cool at night. **Time of day** in Options switches between Auto, Day and Night. The sun's height is worked out from the clock and date for a mid latitude, since a screen saver cannot ask for the location.
- **Rainscreen Wallpaper**, a menu bar app that runs the same rain as a live wallpaper, behind the desktop icons, on every display. Last Screen there is the desktop picture itself, read from its file, so no Screen Recording permission is needed. The menu (a raindrop) hides and shows the rain, opens Options, starts the screen saver and opens its settings. With **Use These Options for the Screen Saver** (on by default) the app's options are handed to the screen saver too, which avoids the Options sheet in System Settings altogether.
- **Allow…** now opens the Screen Recording list in Privacy & Security on every click; the system's own prompt often never appears inside the screen saver host.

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
