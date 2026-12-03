# Capture Time Sync

*[English version](README.md)*

Ein Zusatzmodul für Lightroom Classic, das den **Zeitversatz zwischen zwei oder mehr Kameras** eines Shootings findet, damit die Bilder aller Kameras richtig nach Aufnahmezeit sortiert sind.

Typischer Fall: Du fotografierst eine Hochzeit mit zwei Bodys, die Uhr einer Kamera geht eine Minute falsch, und nach dem Import liegen die Bilder beider Kameras durcheinander.

## So funktioniert es

Wenn **eine Person abwechselnd mit mehreren Kameras** fotografiert, lösen die Kameras nie im selben Augenblick aus. Capture Time Sync probiert jeden Versatz innerhalb von ±15 Minuten aus und wählt den, bei dem

1. kein Bild der einen Kamera innerhalb weniger Sekunden neben einem Bild der anderen liegt und
2. sich die Bilder beider Kameras trotzdem eng verzahnen.

Das Ergebnis stimmt meist auf etwa eine Sekunde genau. Danach zeigt das Zusatzmodul **Kontrollpaare** als Vorschaubilder: die Stellen, an denen nach der Korrektur die Kamera wechselt. So siehst du auf einen Blick, ob es passt.

> **Grenze:** Fotografieren zwei Personen dieselben Momente gleichzeitig, gibt es keinen konfliktfreien Versatz. Das Zusatzmodul erkennt das und sagt es, statt zu raten.

## Modi

| Modus | Stand | Was er macht |
|---|---|---|
| **Manuell** | verfügbar | Berechnet den Versatz und sagt dir genau, welchen Wert du in Lightroom unter *Aufnahmezeit bearbeiten* einträgst. Kann alle Bilder der zu korrigierenden Kamera auswählen. Ändert selbst nichts. |
| **Automatisch** | geplant | Wendet den Versatz direkt an (über ExifTool, weil die Lightroom-SDK keine Aufnahmezeiten schreiben kann). |

## Installation

1. Neueste Version herunterladen und entpacken. Du erhältst einen Ordner `CaptureTimeSync.lrplugin`.
2. In Lightroom Classic: **Datei > Zusatzmodul-Manager > Hinzufügen**, den Ordner `CaptureTimeSync.lrplugin` wählen.

Voraussetzung: Lightroom Classic (SDK 6 oder neuer).

## Benutzung

1. **Bibliothek > Zusatzmoduloptionen > Kamerazeiten abgleichen …** – mit oder ohne Auswahl.
2. Im Fenster wählen, welche Bilder geprüft werden:
   - **Markierte Bilder** (Standard, wenn mindestens zwei Bilder markiert sind),
   - **Aktuelle Quelle** – der Ordner oder die Sammlung, die du gerade ansiehst,
   - **Ordner wählen …** – ein beliebiger Ordner im Katalog.

   Das Ergebnis aktualisiert sich direkt im Fenster. Du kannst jederzeit die Quelle wechseln oder auf **Neu berechnen** klicken.
3. Versatz und Anleitung lesen, Kontrollpaare prüfen.
4. Auf **Bilder auswählen** klicken. Damit sind alle Bilder der zu korrigierenden Kamera markiert, das Beispielbild ist aktiv. (Laufen alle Kameras schon synchron, ist der Button ausgegraut.)
5. **Metadaten > Aufnahmezeit bearbeiten > Auf angegebenes Datum und Uhrzeit einstellen**, die angezeigte Zielzeit eintragen, **Alle ändern**.

Tipp: Wenn du schon an den Aufnahmezeiten herumprobiert hast, zuerst **Metadaten > Aufnahmezeit auf Original zurücksetzen**. Änderungen der Aufnahmezeit addieren sich.

Die Kameras werden nach Seriennummer gruppiert, ohne Seriennummer nach Kameramodell, danach nach Dateinamen-Präfix (z. B. `TN4_`, `TN5_`). Die Kamera mit den meisten Bildern ist die Referenz.

## Sprachen

Die Oberfläche folgt der Sprache von Lightroom. Enthalten: Englisch, Deutsch.
Für eine weitere Sprache `TranslatedStrings_de.txt` nach `TranslatedStrings_<Kürzel>.txt` kopieren (z. B. `fr`, `es`, `nl`) und den Text nach `=` übersetzen. Die Platzhalter `^1`, `^2`, … bleiben stehen. Pull Requests sind willkommen.

## Lizenz

[MIT](LICENSE)
