# Peekshot

<img src="Resources/AppIcon.png" width="128" alt="Peekshot icon">

Peekshot is a screenshot tool for macOS that lives in the menu bar. You capture part of the screen, mark it up, and copy or save it. It also reads text and QR codes, picks colors, measures distances, and stitches long scrolling pages into one image.

It is written in Swift with AppKit and uses only the system frameworks. Everything runs on your Mac and nothing is uploaded.

## Screenshots

The editor, with a few marks on a sample page:

![The Peekshot editor with an arrow, a box, a highlight, step numbers and a blurred token](docs/screenshots/editor.png)

The same picture exported with a backdrop:

![A marked-up screenshot framed by a blue gradient backdrop](docs/screenshots/backdrop.png)

The ruler, measuring one bar of the chart:

![The ruler showing 36 by 240 points across a chart bar](docs/screenshots/ruler.png)

These are made from a made-up report page drawn by `scripts/make-sample.swift`.

## What it does

### Capture

- An area you drag out, or a single window you click
- The whole screen, right away or after a 3 second countdown
- Every connected display at once. One paste gives you one image per screen.
- Every connected display joined into one picture, laid out the way your displays are arranged.
- The same area as last time, without dragging again
- A scrolling area, stitched into one tall image. Scroll by hand or let Peekshot scroll for you.

### Annotate

- Arrow, rectangle, ellipse, line, pen, highlighter, text, pixelate, step numbers
- Crop the picture before you copy it
- Select a mark to move it, resize it, nudge it with the arrow keys, or delete it
- Double-click a text to change it
- Add a gradient backdrop with padding, rounded corners and a shadow
- Undo and redo

### Read the screen

- Copy the text in an area (on-device recognition)
- Decode QR codes and barcodes
- Pick a color with a magnifier and copy its hex code
- Measure the gap between edges around the pointer

### Output

- Copy to the clipboard, save as PNG, or pin the image above other windows
- Optional auto-save to a folder you choose

## Default shortcuts

| Action | Shortcut |
|---|---|
| Capture area or window | `⌘⇧2` |
| Capture the screen the pointer is on | `⌘⇧1` |
| Capture all screens | `⌘⇧0` |
| Capture all screens as one image | `⌃⇧1` |
| Repeat last area | `⌥⇧1` |
| Capture scrolling area | `⌘⇧D` |
| Capture text | `⌥⇧2` |
| Pick color | `⌥⇧3` |
| Measure | `⌥⇧4` |

You can change all of these in Settings.

In the editor: `V` select, `C` crop, `A` arrow, `R` rectangle, `O` ellipse, `L` line, `P` pen, `H` highlight, `T` text, `B` blur, `N` step number. `⌘C` copies and closes, `⌘S` saves, `⌘P` pins, `⇧⌘C` copies the text in the image.

## Requirements

- macOS 14 or later
- Xcode command line tools, to build it

## Build and run

```bash
git clone https://github.com/gangmeipeter/peekshot.git
cd peekshot
./build.sh run
```

This builds `build/Peekshot.app` and opens it. Look for the camera icon in the menu bar.

To keep it, install it instead. This copies the app to `/Applications` and sets it to open when you log in:

```bash
./build.sh install
```

The script signs the app with your Apple Development certificate if you have one, and falls back to ad-hoc signing if you don't. With ad-hoc signing, macOS asks for the Screen Recording permission again after each rebuild.

## Permissions

Peekshot needs the Screen Recording permission. macOS asks the first time you capture. Turn Peekshot on in System Settings, Privacy & Security, Screen & System Audio Recording, then quit and reopen the app.

Auto-scroll in scrolling capture also needs the Accessibility permission. Scrolling by hand works without it.

## Known limits

- Scrolling capture loses track if the page moves more than about two thirds of the area between frames. Scroll back up a little and it picks up again.
- A sticky footer repeats down a scrolling capture. Sticky headers are fine.
- Text recognition can miss single isolated characters and struggles with text over photos.
- The ruler looks for sharp edges, so it can run past a very soft one.

## Project layout

| Path | What is in it |
|---|---|
| `Sources/Peekshot` | All the app code |
| `scripts/make-icon.swift` | Draws the app icon |
| `scripts/make-icns.sh` | Turns the icon into `Resources/AppIcon.icns` |
| `build.sh` | Builds and signs the app bundle |

The app has a few developer checks behind command line flags, such as `--stitchtest` and `--ocrtest`. See `Sources/Peekshot/main.swift`.

## License

MIT. See [LICENSE](LICENSE).
