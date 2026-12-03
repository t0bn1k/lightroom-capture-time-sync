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
| **Automatic** | planned | Applies the offset directly (via ExifTool, because the Lightroom SDK cannot write capture times). |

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
  SyncDialog.lua            the window (manual mode)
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
