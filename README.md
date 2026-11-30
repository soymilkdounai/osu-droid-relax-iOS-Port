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
- Beatmap downloader (osu.direct): search, filters, preview, download and import

## Not ported or simplified
- Online: login, score submission, leaderboards, multiplayer, catboy.best mirror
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

## Stage 2 (offline port)

- Main menu: welcome intro, library music and background, music controls, settings, osu!direct/catboy downloader.
- Song select: search, sort, favourites, difficulties, per-beatmap options (offset, favourite, delete), mods, local scores.
- Gameplay: animated sliders, health and fail (NF/SD/PF), breaks, skip, pause, manual tapping when Relax is off, results screen.
- Skins: import `.osk` in Settings; they apply to gameplay and results.
- The workflow downloads `stb_vorbis.c` at build time so `.ogg` audio can be played.
- Online (login, multiplayer) is still not implemented.
