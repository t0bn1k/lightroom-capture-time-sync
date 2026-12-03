# Capture Time Sync

*[Deutsche Version](README.de.md)*

A Lightroom Classic plug-in that finds the **clock offset between two or more cameras** used in the same shoot - so the photos of all cameras sort correctly by capture time.

Typical case: you shoot a wedding with two bodies, one camera's clock is a minute off, and after import the photos of both cameras are interleaved in the wrong order.

## How it works

When **one photographer alternates between camera bodies**, the cameras never fire at the same instant. Capture Time Sync tries every offset within ±15 minutes and picks the one where

1. no photo of one camera lands within a few seconds of a photo of the other camera, and
2. the photos of both cameras still interleave closely.

The result is usually accurate to about a second. The plug-in then shows **check pairs** - the places where the camera changes after the correction - as thumbnails, so you can verify the result at a glance.

> **Limitation:** if two photographers shoot the same moments at the same time, there is no conflict-free offset. The plug-in detects this and says so instead of guessing.

## Modes

| Mode | Status | What it does |
|---|---|---|
| **Manual** | available | Calculates the offset and tells you exactly which value to enter in Lightroom's *Edit Capture Time* dialog. It can select all photos of the camera to correct. Changes nothing by itself. |
| **Automatic** | available (macOS) | Applies the offset itself, using the bundled ExifTool (the Lightroom SDK cannot write capture times). See below. |

### How the automatic mode changes your files

1. Lightroom saves the metadata of the photos to the files (*Save Metadata to File*). For raw files that is the XMP sidecar file; for JPEG, DNG, HEIC and TIFF the file itself.
2. ExifTool shifts the date tags there (`DateTimeOriginal`, `DateCreated`, `CreateDate`). Time zone and sub-seconds are kept. **Raw files themselves are never changed.**
3. Lightroom reads the metadata back (*Read Metadata from File*).

Every step is checked: a photo is only touched by step 3 once Lightroom has really written its file, and it only counts as corrected when the catalog shows the new time. Photos that fail are listed by name.

**Undo:** the plug-in remembers the last automatic correction. As long as it exists, the window offers **Undo Last Correction**, which shifts the same photos back the same way.

Lightroom asks *Read metadata from selected file?* for every photo - tick *Don't show again* once.

Side effect: every corrected raw photo gets an XMP sidecar file. Back up the catalog before the first run.

## Installation

1. Download the latest release and unzip it. You get a folder `CaptureTimeSync.lrplugin`.
2. In Lightroom Classic: **File > Plug-in Manager > Add**, choose the `CaptureTimeSync.lrplugin` folder.

Requires Lightroom Classic (SDK 6 or later).

## Usage

1. **Library > Plug-in Extras > Sync Camera Clocks...** - with or without a selection.
2. The window guides you through three steps:
   1. **Photos of the shoot** - the **current folder** (or collection) is preselected; alternatively **Selected photos** or **Choose Folder...**. After a change or **Recalculate** the window reopens with the new result.
   2. **Result** - per camera ✓ in sync, ⚠ offset or ✗ unclear, plus thumbnail check pairs.
   3. **Correct** (only when needed) - numbered steps with the target time ready to copy.
3. Click **Select Photos of ...** - all photos of the camera to correct are selected, with the example photo as the active photo.
4. **Metadata > Edit Capture Time > Adjust to a specified date and time**, enter the target time shown by the plug-in, **Change All**.
5. Open the plug-in again: the camera should now show ✓ in sync.

Tip: if you already experimented with capture times, use **Metadata > Revert Capture Time to Original** first. Edits of the capture time add up.

Cameras are grouped by serial number; if that is missing, by camera model, then by file name prefix (e.g. `TN4_`, `TN5_`). The camera with the most photos is the reference.

## Languages

The user interface follows Lightroom's language. Included: English, German.
To add a language, copy `TranslatedStrings_de.txt` to `TranslatedStrings_<code>.txt` (e.g. `fr`, `es`, `nl`) and translate the text after `=`. Keep the `^1`, `^2`, … placeholders. Pull requests are welcome.

## Development

```
CaptureTimeSync.lrplugin/
  Info.lua                  plug-in manifest
  SyncDialog.lua            the window
  AutoApply.lua             automatic mode: save, shift, read back
  ExifArgs.lua              ExifTool arguments (pure Lua)
  exiftool/                 bundled ExifTool (Phil Harvey, Perl)
  Analysis.lua              reads capture times, groups photos by camera
  OffsetCalc.lua            the algorithm (pure Lua, no Lightroom dependencies)
  TranslatedStrings_de.txt  German UI strings
test/
  offset_test.lua           tests with synthetic data
```

Run the tests with any Lua 5.1-5.4 interpreter from the repository root:

```
lua test/offset_test.lua
```

## License

[MIT](LICENSE)

Bundled: [ExifTool](https://exiftool.org) by Phil Harvey, free software under the same terms as Perl itself (Perl Artistic License or GPL), see `CaptureTimeSync.lrplugin/exiftool/README`.
