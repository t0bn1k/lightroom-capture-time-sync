# Capture Time Sync

*[English version](README.md)*

Ein Zusatzmodul für Lightroom Classic, das den **Zeitversatz zwischen zwei oder mehr Kameras** eines Shootings findet, damit die Bilder aller Kameras richtig nach Aufnahmezeit sortiert sind.

Typischer Fall: Du fotografierst eine Hochzeit mit zwei Bodys, die Uhr einer Kamera geht eine Minute falsch, und nach dem Import liegen die Bilder beider Kameras durcheinander.

## So funktioniert es

Wenn **eine Person abwechselnd mit mehreren Kameras** fotografiert, lösen die Kameras nie im selben Augenblick aus. Capture Time Sync probiert jeden Versatz innerhalb von ±15 Minuten aus und wählt den, bei dem

1. kein Bild der einen Kamera innerhalb weniger Sekunden neben einem Bild der anderen liegt und
2. sich die Bilder beider Kameras trotzdem eng verzahnen.

Das Ergebnis stimmt meist auf etwa eine Sekunde genau. Danach zeigt das Zusatzmodul **Kontrollbilder**: ein Bild der korrigierten Kamera zwischen den beiden Bildern der Bezugskamera, zwischen die es fällt. Zeigt es einen Moment dazwischen, stimmt der Versatz.

> **Grenze:** Fotografieren zwei Personen dieselben Momente gleichzeitig, gibt es keinen konfliktfreien Versatz. Das Zusatzmodul erkennt das und sagt es, statt zu raten.

## Korrektur

Capture Time Sync korrigiert die Aufnahmezeit selbst: ein Klick auf **… jetzt korrigieren**, eine Rückfrage, fertig. Weil die Lightroom-SDK keine Aufnahmezeiten schreiben kann, geht das über die Dateien mit dem mitgelieferten [ExifTool](https://exiftool.org) – deshalb vorerst nur unter macOS.

### Was dabei mit deinen Dateien passiert

1. Lightroom speichert die Metadaten der Bilder in die Dateien (*Metadaten in Datei speichern*). Bei RAW-Dateien ist das die XMP-Begleitdatei, bei JPEG, DNG, HEIC und TIFF die Datei selbst.
2. ExifTool verschiebt dort die Datumsfelder (`DateTimeOriginal`, `DateCreated`, `CreateDate`). Zeitzone und Sekundenbruchteile bleiben erhalten. **Die RAW-Dateien selbst werden nie verändert.**
3. Lightroom liest die Metadaten wieder ein (*Metadaten aus Datei lesen*).

Jeder Schritt wird geprüft: Ein Bild wird erst eingelesen, wenn Lightroom seine Datei wirklich geschrieben hat, und es gilt erst als korrigiert, wenn der Katalog die neue Zeit zeigt. Bilder, bei denen etwas schiefgeht, werden mit Namen aufgelistet.

**Rückgängig:** Das Plugin merkt sich die letzte Korrektur. Solange es sie gibt, bietet das Fenster einen Button **… rückgängig machen** an – dieselben Bilder werden auf demselben Weg zurückverschoben.

Lightroom fragt bei jedem Bild *Metadaten aus ausgewählter Datei lesen?* – einmal *Nicht erneut anzeigen* ankreuzen.

Nebenwirkung: Jedes korrigierte RAW-Bild bekommt eine XMP-Begleitdatei. Vor dem ersten Lauf den Katalog sichern.

## Installation

1. Neueste Version herunterladen und entpacken. Du erhältst einen Ordner `CaptureTimeSync.lrplugin`.
2. In Lightroom Classic: **Datei > Zusatzmodul-Manager > Hinzufügen**, den Ordner `CaptureTimeSync.lrplugin` wählen.

Voraussetzung: Lightroom Classic (SDK 6 oder neuer).

**Updates:** Im Zusatzmodul-Manager zeigt der Bereich *Capture Time Sync* an, ob es eine neue Version gibt. Unter macOS installiert **Update installieren** sie mit einem Klick, danach Lightroom neu starten.

## Benutzung

1. **Bibliothek > Zusatzmoduloptionen > Kamerazeiten abgleichen …** – mit oder ohne Auswahl.
2. Das Fenster zeigt oben groß das Ergebnis und führt in drei Schritten durch den Abgleich:
   1. **Bilder** – vorausgewählt ist der **aktuelle Ordner** (oder die Sammlung), alternativ **Markierte Bilder** oder **Ordner wählen …**. Nach einem Wechsel oder **Neu berechnen** öffnet sich das Fenster mit dem neuen Ergebnis.
   2. **Ergebnis** – je Kamera ✓ synchron, ⚠ mit Versatz oder ✗ unklar, dazu Modell, Seriennummer, Anzahl der Bilder und Sicherheit (grün/gelb/rot) sowie Kontrollbilder.
   3. **Korrigieren** (nur wenn nötig) – was verschoben wird.
3. Kontrollbilder ansehen und auf **… jetzt korrigieren** klicken (der blaue Button unten rechts).
4. Danach öffnet sich das Fenster mit dem neuen Ergebnis: Die Kamera sollte jetzt als ✓ synchron erscheinen.

Tipp: Wenn du schon von Hand an den Aufnahmezeiten herumprobiert hast, zuerst **Metadaten > Aufnahmezeit auf Original zurücksetzen**.

Die Kameras werden nach Seriennummer gruppiert, ohne Seriennummer nach Kameramodell, danach nach Dateinamen-Präfix (z. B. `TN4_`, `TN5_`). Die Kamera mit den meisten Bildern ist die Referenz.

## Sprachen

Die Oberfläche folgt der Sprache von Lightroom. Enthalten: Englisch, Deutsch.
Für eine weitere Sprache `TranslatedStrings_de.txt` nach `TranslatedStrings_<Kürzel>.txt` kopieren (z. B. `fr`, `es`, `nl`) und den Text nach `=` übersetzen. Die Platzhalter `^1`, `^2`, … bleiben stehen. Pull Requests sind willkommen.

## Lizenz

[MIT](LICENSE)

Mitgeliefert: [ExifTool](https://exiftool.org) von Phil Harvey, freie Software unter denselben Bedingungen wie Perl (Perl Artistic License oder GPL), siehe `CaptureTimeSync.lrplugin/exiftool/README`.
