# Changelog

All notable changes. Versions follow [semantic versioning](https://semver.org).

## [Unreleased]

## [0.7.0] - 2026-12-03

### Added
- The window shows the plug-in's version at the bottom right.

### Changed
- Confidence "high" is stricter: it now also needs the camera to change at
  least 40 times, and no other offset may fit nearly as well. In small shoots,
  searched over ±14 hours, a wrong offset could be rated "high" before; with
  fewer than 20 changes the confidence is now "low".
- The ⓘ button next to the confidence is gone; the explanation remains in the
  tooltip. For "medium" and "low" the reason is shown right below, as before.
- `tools/demo_shoot.py` takes the clock error of CAM2 as an optional second
  argument, e.g. `3673` for a wrong time zone.

## [0.6.0] - 2026-12-03

### Added
- The offset is searched within ±14 hours instead of ±15 minutes, so a camera
  set to the wrong time zone or daylight saving time is found as well. If the
  offset is almost exactly whole or half hours, the window says so.

### Changed
- Faster search: the conflict-free offsets are read from the time differences
  between the photos instead of trying every offset in half-second steps.
  A conflict-free range must be at least 0.5 s wide.
- If no conflict-free offset is found, the best guess is still searched
  within ±15 minutes only.

### Fixed
- The offset is rounded to whole seconds, as it is applied. It could land just
  outside the conflict-free range, for example with cameras that record whole
  seconds only; now it is a whole second within the range.
- The German README is now the main page (`README.md`), the English one is `README.en.md`.

## [0.5.2] - 2026-12-03

### Fixed
- Plug-in Manager: **What's New** works also when the plug-in is up to date (opens the notes of the latest release, offline the list of releases).
- The window was much wider than needed since 0.5.1; paragraphs are measured by letters instead of bytes.

## [0.5.1] - 2026-12-03

### Fixed
- Plug-in Manager: the update status stayed empty, and "Install Update" was
  cut off. The status now has its own line, the buttons are below.
- No empty line before the last point under "Correct".

### Added
- `tools/demo_shoot.py`: a generated demo shoot (two made-up cameras, one
  clock 1 min behind) to try the plug-in without your own photos.

### Changed
- README: screenshot, installation and usage first.

## [0.5.0] - 2026-12-03

First public release. The repository is now github.com/t0bn1k/lightroom-capture-time-sync.

### Changed
- Clearer window: the verdict in large type at the top, step headings, the
  finding with a coloured status icon, camera/serial number and photos/confidence
  as icon chips. The confidence is explained on hover and via an ⓘ button.
- New check: a photo of the corrected camera between the two photos of the
  reference camera it lands between, with its old and new time.
- "Correct" shows the first and last photo before → after and what happens to
  the files. Correcting is the window's main button; Close is always there.
- Missing original files (smart previews only) are shown prominently.
- Offsets read "1 min 15 s" instead of "+75 s (+0:01:15)".
- Cameras that share a file name prefix (e.g. two bodies writing `DSC_`) are
  named by model and serial number.

### Added
- "Include subfolders" checkbox (remembered).
- Own section in the Plug-in Manager with an update check and, on macOS,
  installing the update with one click.
- Release workflow: a tag `vX.Y.Z` builds the zip and publishes the release.
- Tests for the update check and for code and translations fitting together.

### Removed
- Manual mode. The plug-in corrects the capture time itself.

## [0.4.0] - 2026-12-03

### Added
- Automatic mode: the bundled ExifTool shifts the capture time in the files,
  Lightroom reads it back; every phase is checked. Undo of the last correction.

## [0.3.1] - 2026-12-03

### Fixed
- The progress window closes before the result appears.

## [0.3.0] - 2026-12-03

### Added
- Window in three steps (photos, result, correct), current folder preselected,
  confidence in words, target time ready to copy.

## [0.2.0]

### Added
- Own window: choose the source, recalculate without restarting.

## [0.1.0]

### Added
- First version: offset per camera, check pairs, English and German.
