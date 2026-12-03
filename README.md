# Capture Time Sync

[![Release](https://img.shields.io/github/v/release/t0bn1k/lightroom-capture-time-sync)](https://github.com/t0bn1k/lightroom-capture-time-sync/releases/latest) [![Tests](https://github.com/t0bn1k/lightroom-capture-time-sync/actions/workflows/test.yml/badge.svg)](https://github.com/t0bn1k/lightroom-capture-time-sync/actions/workflows/test.yml) [![Lizenz: MIT](https://img.shields.io/github/license/t0bn1k/lightroom-capture-time-sync)](LICENSE) ![Lightroom Classic](https://img.shields.io/badge/Lightroom_Classic-Lua_5.1-31A8FF)

*[English version](README.en.md)*

Ein Zusatzmodul für Lightroom Classic für Shootings mit zwei oder mehr Kameras: Es findet heraus, wie weit die Kamerauhren auseinanderliegen, und korrigiert die Aufnahmezeiten, damit die Bilder aller Kameras richtig sortiert sind.

Typischer Fall: Du fotografierst eine Hochzeit mit zwei Bodys, die Uhr einer Kamera geht eine Minute falsch, und nach dem Import liegen die Bilder beider Kameras durcheinander.

![Das Fenster des Zusatzmoduls: CAM1 ist der Bezug, CAM2 geht 1 min nach; Kontrollbilder; was die Korrektur bewirkt](docs/images/window.png)

*Das Fenster mit dem erzeugten Demo-Shooting.*

## Installation

1. `CaptureTimeSync-x.y.z.zip` aus der [neuesten Version](https://github.com/t0bn1k/lightroom-capture-time-sync/releases/latest) herunterladen und entpacken.
2. In Lightroom Classic: **Datei > Zusatzmodul-Manager > Hinzufügen**, den Ordner `CaptureTimeSync.lrplugin` wählen.

Den Versatz finden geht mit jedem Lightroom Classic. **Zum Korrigieren braucht es macOS** (das mitgelieferte ExifTool läuft mit dem Perl des Systems).

**Updates:** Der Bereich des Zusatzmoduls im Zusatzmodul-Manager zeigt an, ob es eine neue Version gibt. Unter macOS installiert **Update installieren** sie mit einem Klick, danach Lightroom neu starten.

![Der Bereich des Zusatzmoduls im Zusatzmodul-Manager: aktuell, Buttons Erneut prüfen, Was ist neu, Update installieren](docs/images/plugin-manager.png)

## Benutzung

1. **Bibliothek > Zusatzmoduloptionen > Kamerazeiten abgleichen …**
   Vorausgewählt ist der aktuelle Ordner; alternativ die markierten Bilder oder ein anderer Ordner.
2. Ergebnis lesen: welche Kamera der Bezug ist, welche falsch geht, um wie viel, und wie sicher das ist.
3. **Kontrollbilder** ansehen: ein Bild der zu korrigierenden Kamera zwischen den beiden Bildern der Bezugskamera, zwischen die es fällt. Zeigt es einen Moment dazwischen, stimmt der Versatz.
4. Auf **… jetzt korrigieren** klicken. Danach zeigt das Fenster die Kamera als synchron. **… rückgängig machen** schiebt die letzte Korrektur zurück.

Vor der ersten Korrektur:
- Den Katalog sichern.
- Lightroom fragt bei jedem Bild *Metadaten aus ausgewählter Datei lesen?* – einmal *Nicht erneut anzeigen* ankreuzen.
- Wer schon von Hand an den Aufnahmezeiten geändert hat: zuerst **Metadaten > Aufnahmezeit auf Original zurücksetzen**.

## So funktioniert es

Wenn **eine Person abwechselnd mit mehreren Kameras** fotografiert, lösen die Kameras nie im selben Augenblick aus. Capture Time Sync sucht jeden Versatz innerhalb von ±14 Stunden und wählt den, bei dem

1. kein Bild der einen Kamera innerhalb weniger Sekunden neben einem Bild der anderen liegt und
2. sich die Bilder beider Kameras trotzdem eng verzahnen.

Das Ergebnis stimmt meist auf wenige Sekunden genau. Liegt der Versatz fast genau bei ganzen oder halben Stunden, weist das Fenster darauf hin, dass vermutlich die Zeitzone oder die Sommerzeit der Kamera falsch eingestellt ist.

> **Grenze:** Fotografieren zwei Personen dieselben Momente gleichzeitig, gibt es keinen konfliktfreien Versatz. Das Zusatzmodul erkennt das und sagt es, statt zu raten.

Die Kameras werden nach Seriennummer unterschieden, dann nach Modell, dann nach Dateinamen-Präfix (z. B. `TN4_`, `TN5_`). Die Kamera mit den meisten Bildern ist der Bezug.

## Was mit deinen Dateien passiert

Die Lightroom-SDK kann keine Aufnahmezeiten schreiben, deshalb geht die Korrektur über die Dateien:

1. Lightroom speichert die Metadaten der Bilder in die Dateien (*Metadaten in Datei speichern*): bei RAW-Bildern in die XMP-Begleitdatei, bei JPEG, DNG, HEIC und TIFF in die Datei selbst.
2. Das mitgelieferte [ExifTool](https://exiftool.org) verschiebt dort die Datumsfelder (`DateTimeOriginal`, `DateCreated`, `CreateDate`). Zeitzone und Sekundenbruchteile bleiben erhalten. **Die RAW-Dateien selbst werden nie verändert.**
3. Lightroom liest die Metadaten wieder ein (*Metadaten aus Datei lesen*).

Jeder Schritt wird geprüft: Ein Bild gilt erst als korrigiert, wenn der Katalog die neue Zeit zeigt. Bilder, bei denen etwas schiefgeht, werden mit Namen aufgelistet. Die Originaldateien müssen erreichbar sein – Smart-Vorschauen reichen nicht.

Nebenwirkung: Jedes korrigierte RAW-Bild bekommt eine XMP-Begleitdatei.

## Sprachen

Die Oberfläche folgt der Sprache von Lightroom. Enthalten: Englisch, Deutsch.
Für eine weitere Sprache `TranslatedStrings_de.txt` nach `TranslatedStrings_<Kürzel>.txt` kopieren (z. B. `fr`, `es`, `nl`) und den Text nach `=` übersetzen. Die Platzhalter `^1`, `^2`, … bleiben stehen. Pull Requests sind willkommen.

## Entwicklung

Ausprobieren ohne eigene Bilder: `python3 tools/demo_shoot.py <Ordner>` erzeugt ein Demo-Shooting mit zwei erfundenen Kameras (braucht Pillow). Aufbau, Tests und Releases: siehe [englische Fassung](README.en.md#development). Sicherheitslücken bitte vertraulich melden: [SECURITY.md](SECURITY.md).

## Lizenz

[MIT](LICENSE)

Mitgeliefert: [ExifTool](https://exiftool.org) von Phil Harvey, freie Software unter denselben Bedingungen wie Perl (Perl Artistic License oder GPL), siehe `CaptureTimeSync.lrplugin/exiftool/README`.
