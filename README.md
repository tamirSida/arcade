# Arcade (macOS)

A native macOS arcade cabinet app written in Swift: a SwiftUI front end, a Metal "CRT" screen,
a synthesized sound chip and a plug-in architecture for games. It ships with one original game,
**Wisp Chase**, a maze chase: clear every dot, dodge four chasers with different personalities,
and grab an energizer to turn the tables.

**All graphics and sounds are original and generated in code.** There are no image, audio or font
files in this repository, and no third-party game assets: the sprites, the pixel font, the maze,
the music and every sound effect are produced procedurally at run time.

## Features
- **Instant start**: PLAY in the menu drops straight into a game; Start skips the opening jingle.
- **Cabinet flow**: INSERT COIN / PRESS START with credits (C or 5, gamepad Y), or Free Play.
- **Attract mode**: title and cast, a self-playing demo, a hall of fame and a how-to page that shows
  your own key bindings (Left/Right flips pages). The menu shows a live preview of it.
- **Pixel-perfect 60 fps**: fixed 60 Hz simulation, 224x288 canvas, integer scaling (or distortion-free
  sharp scaling at any size), full screen or windowed without stretching.
- **Cabinet look**: CRT scanlines (adjustable), phosphor glow and a bezel lit by the screen; each can be
  turned off.
- **Controls**: keyboard (fully remappable, two keys per action) and game controllers; turns can be
  pressed early and are buffered until the corner arrives.
- **Pause menu** in game: resume, restart, volume, CRT and flashing toggles, quit to menu.
- **High scores**: top 10 per game with initials (type them or use up/down).
- **Accessibility**: Reduce flashing (defaults on with macOS Reduce Motion) and a colour-blind-friendly
  palette with shape cues (defaults on with macOS Differentiate Without Colour).
- **Sound**: a 4-voice register synth (plus an interface voice) with separate Music, Effects and
  Siren/ambience volumes, a limiter and arcade-style siren, munch, power-up and death sounds.

## Requirements
- macOS 14 (Sonoma) or later, on Apple silicon or Intel (the build script makes a universal app).
- To build: Xcode 16 or later, or just the Xcode Command Line Tools with Swift 6 (`xcode-select --install`).

## Build and run from source
```sh
git clone https://github.com/tamirSida/arcade.git
cd arcade
scripts/build_app.sh                 # universal release build -> build/Arcade.app
open build/Arcade.app
```
Options: `ARCH=native scripts/build_app.sh` builds only for this Mac (faster);
`ZIP=1 scripts/build_app.sh` also writes `build/Arcade-macOS.zip`.
You can drag `build/Arcade.app` into `/Applications`.

Developer extras:
```sh
swift test                                                      # 104 unit tests
build/Arcade.app/Contents/MacOS/Arcade --snapshot /tmp/snaps    # headless PNG renders of key screens
```

## Install the prebuilt app
1. Download `Arcade-macOS.zip` from the [Releases](https://github.com/tamirSida/arcade/releases) page
   and double-click it to unzip.
2. Move `Arcade.app` to `/Applications` (optional).
3. The app is ad-hoc signed but **not notarized**, so macOS blocks the first launch. Either:
   - Right-click (or Control-click) `Arcade.app`, choose **Open**, then **Open** again. On macOS 15 or
     later, if there is no Open button, try to open the app once, then go to **System Settings >
     Privacy & Security** and click **Open Anyway**.
   - Or remove the download quarantine in Terminal:
     `xattr -dr com.apple.quarantine /Applications/Arcade.app`

## Controls (defaults; remap in Settings > Controls)
| Action | Keyboard | Gamepad |
|---|---|---|
| Move | Arrows / WASD | D-pad / left stick |
| Start / confirm | Return / Space | A |
| Insert coin | C / 5 | Y |
| Pause menu | P / Esc | Menu |
| Back | Q / Delete | B |
| High scores (menu) | Z / X | X |

Menu bar: Cmd+, settings, Shift+Cmd+M back to the menu, Ctrl+Cmd+F full screen.

## Architecture
- `ArcadeKit` (shared): the `ArcadeGame` protocol (60 Hz fixed-tick update, render into a software
  framebuffer, sound registers, attract/playing/game-over modes, pause, events, optional hooks for
  accessibility options, credits and the score table); `GameHost` (fixed timestep, credits, pause menu,
  initials entry, fades, hints); `Framebuffer`/`Sprite`/`PixelFont`; `InputManager` and `KeyBindings`
  (keyboard + GameController); `ArcadeAudio`/`SynthCore` (AVAudioEngine source node, band-limited
  pulse, 4-bit wavetable tones, noise, mixer buses, limiter); `HighScoreStore` and `ArcadeSettings`
  (UserDefaults).
- `WispChase`: `WispSim` (deterministic game logic), `WispSound` (frame-sequenced sound program),
  `WispRenderer` + `SpriteBank` (procedural pixel art), `AutoPilot` (attract demo), `WispChaseGame`.
- `ArcadeApp`: the SwiftUI shell (menu, high scores, settings) and the Metal screen (`MetalScreen.swift`).

## Adding a game
Create a target that implements `ArcadeGame`, then add `GameDescriptor(MyGame.self)` to
`GameCatalog.all` in `Sources/ArcadeApp/AppModel.swift`.

## Notarization (optional, later)
Distributing without the Gatekeeper warning needs a paid Apple Developer Program membership:
sign with a Developer ID Application certificate and the hardened runtime
(`codesign --options runtime --timestamp -s "Developer ID Application: …"`), submit with
`xcrun notarytool submit Arcade-macOS.zip --wait`, then `xcrun stapler staple Arcade.app` and re-zip.
