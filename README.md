# osu!droid relax for iOS - stage 1

A Swift/SpriteKit rewrite of parts of odrx-client 1.16.3, based on osu!droid (Apache 2.0, see LICENSE.md).
All Swift files are new or ported (modified) versions; images and sounds come from the original assets
(sounds converted to WAV).

**Status: never compiled or run.** Expect to fix build errors on first use.

## Build
1. Open `OsuRelax.xcodeproj` in Xcode 16 or later.
2. Target OsuRelax > Signing & Capabilities: pick your team and change the bundle identifier.
3. Run on a real iPhone or iPad (iOS 17+).

## Play
Tap the logo > Play > Solo > Import, then pick a `.osz` file.
Relax is always on: aim only. Sliders and spinners need the Pencil or a finger held down.
After the first Pencil touch, fingers no longer move the cursor (palm rejection), until you leave the song.

## Ported
- Main menu layout and art
- `.osz` import, osu!standard `.osu` parsing
- Playfield size, circle size, Droid hit windows, relax hit rule
- Circles, sliders (head, ticks, repeats), basic spinners, score v1, accuracy, combo
- Apple Pencil and multi-touch input, pause menu

## Not ported or simplified
- Online: login, score submission, leaderboards, multiplayer, downloader
- Original song menu (a plain list for now), settings, results screen, HUD fonts and health bar
- Mods other than relax, pp, replays, skins, storyboards, video
- Note stacking, follow points, hit lock, custom/looping hitsounds, reverse arrows
- Spinner requirement and slider judgement are approximations
- Vorbis `.ogg` song audio is likely to fail (the Android app uses BASS; its iOS version is the planned fix)

## Build from Windows
1. Create a GitHub repository and upload the contents of this folder, including the hidden `.github` folder.
2. Open the Actions tab and wait for "Build unsigned IPA" (or start it with Run workflow).
3. Download the `OsuRelax-unsigned` artifact and unzip it to get the `.ipa`.
4. Sign and install it with your own tool, for example Sideloadly or AltStore.
If the build fails, download the `build-log` artifact.
