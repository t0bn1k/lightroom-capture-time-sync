# Capture Time Sync – Hinweise für Agenten

Lightroom-Classic-Plugin (Lua 5.1). Projektwissen und Fallstricke stehen in `docs/ERKENNTNISSE.md` – nur lokal, nicht im Repository (siehe `.gitignore`).

## Tests

```
for f in CaptureTimeSync.lrplugin/*.lua; do luac -p "$f"; done
for t in test/*_test.lua; do lua "$t"; done
```

Die Oberfläche selbst lässt sich nur in Lightroom prüfen. Nach Änderungen an
`TranslatedStrings_*.txt` oder neuen `.lua`-Dateien Lightroom neu starten.

## Prüfung

- Jeder neue `LOC`-Text braucht eine deutsche Übersetzung mit denselben
  Platzhaltern (`test/strings_test.lua` prüft das).
- Katalogaufrufe in `LrTasks.pcall`, nie in `pcall`.
- Keine Funktion, die Dateien ändert, ohne Rückfrage und Prüfung des Ergebnisses.

## Release

1. Tests laufen lassen (siehe oben).
2. Version festlegen (SemVer) und eintragen:
   - `CaptureTimeSync.lrplugin/Info.lua`: `VERSION = { major, minor, revision }`
   - `CHANGELOG.md`: Abschnitt `## [Unreleased]` in `## [X.Y.Z] - JJJJ-MM-TT`
     umbenennen, darüber einen leeren `## [Unreleased]` anlegen.
   - `docs/ERKENNTNISSE.md` (lokal, falls vorhanden): Stand oben und Zeile in der Tabelle „Projektstand“.
3. Zweig `release/X.Y.Z`, Commit `X.Y.Z: <Kurzbeschreibung>`, Pull Request
   nach `main`. Gemergt wird vom Nutzer.
4. Nach dem Merge auf `main`: `git tag vX.Y.Z && git push origin vX.Y.Z`.
5. Der Workflow `.github/workflows/release.yml` prüft, dass der Tag zur
   Version in `Info.lua` passt, baut `CaptureTimeSync-X.Y.Z.zip` und
   veröffentlicht den Release mit den Notizen aus `CHANGELOG.md`.
   Beobachten: `gh run watch`.
6. Ergebnis melden: Link zum Release. Installierte Plugins finden das Update
   im Zusatzmodul-Manager (nur wenn das Repository öffentlich ist – die
   Update-Prüfung fragt GitHub ohne Anmeldung).
