# Capture Time Sync

[![Release](https://img.shields.io/github/v/release/t0bn1k/lightroom-capture-time-sync)](https://github.com/t0bn1k/lightroom-capture-time-sync/releases/latest) [![Tests](https://github.com/t0bn1k/lightroom-capture-time-sync/actions/workflows/test.yml/badge.svg)](https://github.com/t0bn1k/lightroom-capture-time-sync/actions/workflows/test.yml) [![License: MIT](https://img.shields.io/github/license/t0bn1k/lightroom-capture-time-sync)](LICENSE) ![Lightroom Classic](https://img.shields.io/badge/Lightroom_Classic-Lua_5.1-31A8FF)

*[Deutsche Version](README.md)*

A Lightroom Classic plug-in for shoots with two or more camera bodies: it finds out how far the camera clocks are apart and corrects the capture times, so the photos of all cameras sort correctly.

Typical case: you shoot a wedding with two bodies, one camera's clock is a minute off, and after import the photos of both cameras are in the wrong order.

![The plug-in window: CAM1 is the reference, CAM2 is 1 min behind; check photos; what the correction will do](docs/images/window.png)

*The window with the generated demo shoot (German user interface).*

## Installation

1. Download `CaptureTimeSync-x.y.z.zip` from the [latest release](https://github.com/t0bn1k/lightroom-capture-time-sync/releases/latest) and unzip it.
2. In Lightroom Classic: **File > Plug-in Manager > Add**, choose the folder `CaptureTimeSync.lrplugin`.

Finding the offset works with any Lightroom Classic. **Correcting needs macOS** (it uses the system's Perl for the bundled ExifTool).

**Updates:** the plug-in's section in the Plug-in Manager shows whether a new version is out. On macOS, **Install Update** installs it with one click; restart Lightroom afterwards.

![The plug-in's section in the Plug-in Manager: up to date, buttons Check Again, What's New, Install Update](docs/images/plugin-manager.png)

## Usage

1. **Library > Plug-in Extras > Sync Camera Clocks...**
   The current folder is preselected; you can also use the selected photos or choose a folder.
2. Read the result: which camera is the reference, which one is off and by how much, and how certain that is.
3. Look at the **check photos**: a photo of the camera to correct between the two photos of the reference camera it lands between. If it shows a moment in between, the offset is right.
4. Click **Correct … Now**. The window then shows the camera in sync. **Undo …** shifts the last correction back.

Before the first correction:
- Back up the catalog.
- Lightroom asks *Read metadata from selected file?* for every photo - tick *Don't show again* once.
- If you already changed capture times by hand, use **Metadata > Revert Capture Time to Original** first.

## How it works

When **one photographer alternates between camera bodies**, the cameras never fire at the same instant. Capture Time Sync searches every offset within ±14 hours and picks the one where

1. no photo of one camera lands within a few seconds of a photo of the other camera, and
2. the photos of both cameras still interleave closely.

The result is usually accurate to a few seconds. If the offset is almost exactly whole or half hours, the window points out that the camera's time zone or daylight saving time is probably set wrong.

> **Limitation:** if two photographers shoot the same moments at the same time, there is no conflict-free offset. The plug-in detects this and says so instead of guessing.

Cameras are told apart by serial number, then by model, then by file name prefix (e.g. `TN4_`, `TN5_`). The camera with the most photos is the reference.

## What happens to your files

The Lightroom SDK cannot write capture times, so the correction goes through the files:

1. Lightroom saves the metadata of the photos to the files (*Save Metadata to File*): for raw photos the XMP sidecar file, for JPEG, DNG, HEIC and TIFF the file itself.
2. The bundled [ExifTool](https://exiftool.org) shifts the date tags there (`DateTimeOriginal`, `DateCreated`, `CreateDate`). Time zone and sub-seconds are kept. **Raw files themselves are never changed.**
3. Lightroom reads the metadata back (*Read Metadata from File*).

Every step is checked: a photo only counts as corrected when the catalog shows the new time. Photos that fail are listed by name. The original files must be reachable - smart previews are not enough.

Side effect: every corrected raw photo gets an XMP sidecar file.

## Languages

The user interface follows Lightroom's language. Included: English, German.
To add a language, copy `TranslatedStrings_de.txt` to `TranslatedStrings_<code>.txt` (e.g. `fr`, `es`, `nl`) and translate the text after `=`. Keep the `^1`, `^2`, … placeholders. Pull requests are welcome.

## Development

```
CaptureTimeSync.lrplugin/
  Info.lua                  plug-in manifest
  SyncDialog.lua            the window
  Analysis.lua              reads capture times, groups photos by camera
  OffsetCalc.lua            the algorithm (pure Lua)
  AutoApply.lua             correction: save, shift, read back
  ExifArgs.lua              ExifTool arguments (pure Lua)
  PluginInfo.lua            section in the Plug-in Manager, updates
  UpdateCheck.lua           version numbers, GitHub release answer (pure Lua)
  TranslatedStrings_de.txt  German texts
  exiftool/                 bundled ExifTool (Phil Harvey, Perl)
test/                       tests (algorithm, update check, translations)
tools/demo_shoot.py         generated demo shoot: two made-up cameras, one 1 min behind
```

Tests run with any Lua 5.1-5.4 from the repository root, and on every push:

```
for t in test/*_test.lua; do lua "$t"; done
```

To try the plug-in without your own photos: `python3 tools/demo_shoot.py <folder>` (needs Pillow), add the folder to a catalog and run the plug-in.

Changes: [CHANGELOG.md](CHANGELOG.md). Releasing: [AGENTS.md](AGENTS.md#release). Security issues: [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE)

Bundled: [ExifTool](https://exiftool.org) by Phil Harvey, free software under the same terms as Perl itself (Perl Artistic License or GPL), see `CaptureTimeSync.lrplugin/exiftool/README`.
