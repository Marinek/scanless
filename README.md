# Scanless

Aus Stapel wird System: Scanless macht am Mac aus losem Papier geordnete Dokumente in Paperless-ngx.
Du trennst schon beim Scannen, stempelst per Klick, und eine lokale KI schlägt Titel, Korrespondent und Tags vor.

[![Scanless: Eine lokale KI schlägt Titel, Korrespondent, Dokumenttyp und Tags vor](docs/assets/poster.jpg)](https://marinek.github.io/scanless/)

**[Website mit Film](https://marinek.github.io/scanless/)** · **[Aktuelle Version laden](https://marinek.github.io/scanless/download/Scanless.zip)** (macOS 26, Apple Silicon)

Die App ist noch nicht von Apple beglaubigt. Beim ersten Start blockiert macOS sie deshalb: Systemeinstellungen ›
Datenschutz & Sicherheit öffnen und bei Scanless auf „Dennoch öffnen“ klicken.

Scanless ist ein unabhängiges Projekt und gehört nicht zu Paperless-ngx oder Epson.

## Bauen und starten

Voraussetzung: macOS 26 oder neuer und Xcode aus dem App Store. Die Command Line Tools allein reichen nicht:
Ihnen fehlt das Makro-Plugin für SwiftUI, der Build bricht dann mit `SwiftUIMacros not found` ab.
`build.sh` sucht Xcode selbst, auch wenn `xcode-select` auf die Command Line Tools zeigt. Für `swift build` und
`swift test` von Hand stellst du einmalig um: `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`

    ./build.sh
    open Scanless.app

Beim ersten Start in den Einstellungen (⌘,) den API-Token eintragen und „Speichern und testen“ drücken.
Der Token liegt in `~/Library/Application Support/ScanStapel/paperless-token`, lesbar nur für dein Benutzerkonto.
Voreingestellt ist `http://localhost:8000`. Hat dein Docker-Container einen anderen Port, passe die Adresse an.
Adressen mit `http` gehen auch im Heimnetz, etwa `http://paperless.fritz.box:8000`. Der Token wird dann unverschlüsselt
übertragen; über das Internet gehört `https` davor. Ist Paperless gerade nicht erreichbar, zeigt Scanless das links an
und verbindet sich von selbst, sobald es wieder geht.

Nach jedem neuen Bauen kann macOS erneut nach dem lokalen Netzwerk fragen,
weil die App nur lokal signiert ist.

## Bedienung

| Taste | Wirkung |
|---|---|
| Leertaste | nächste Seite, gleiches Dokument |
| N | neues Dokument beginnen und gleich scannen |
| Blatt einlegen | scannt ins aktuelle Dokument (nur Einzug, abschaltbar in den Einstellungen) |
| ⌘N | leeres Dokument anlegen; das nächste Blatt landet darin |
| ↑ ↓ | vorheriges / nächstes Dokument |
| ← → | vorherige / nächste Seite im Dokument |
| ⌘O | PDFs oder Bilder importieren, jede Datei wird ein eigenes Dokument (geht auch per Drag and drop in die Liste links) |

**Vom iPhone:** Der Knopf „Vom iPhone“ über der Seite öffnet ein Menü mit deinem iPhone oder iPad. „Foto aufnehmen“ oder
„Dokumente scannen“ wählen, am Gerät auslösen und bestätigen: Die Seite erscheint im aktuellen Dokument. Einen Scanner
brauchst du dafür nicht, auf dem iPhone auch keine App. Nötig sind derselbe Apple Account sowie WLAN und Bluetooth auf beiden Geräten.

Nachträglich: Schere = trennen, „Zusammenfügen“ = an das Dokument darüber hängen,
Seiten lassen sich per Drag and drop verschieben. ⌘Z widerruft Löschen, Verschieben, Drehen, Trennen, Zusammenfügen und Stempel,
⇧⌘Z wiederholt. Das geht, bis das Dokument gesendet oder Scanless beendet ist. „Hier weiterscannen“ öffnet ein früheres Dokument wieder.

## Datum

Im Feld „Datum“ steht das Dokumentdatum: `27.12.2026`, `27.12.26` oder nur `27.12.` tippen oder im Kalender wählen.
Bleibt es leer, liest Paperless das Datum wie bisher selbst aus dem Text.

## Vorschläge

Nach dem Scannen liest Scanless die ersten zwei Seiten und schlägt Titel, Korrespondent, Dokumenttyp und Tags vor.
Die Vorschläge stehen gestrichelt unter den leeren Feldern: einzeln anklicken oder „Alle Vorschläge übernehmen“.
Ohne Klick wird nichts eingetragen und nichts davon gesendet. Dokumenttyp und Tags kommen nur aus deinen
Paperless-Listen; einen unbekannten Absender kannst du per Klick als Korrespondenten anlegen.

Texterkennung und Sprachmodell laufen auf dem Mac. Nötig ist eingeschaltetes Apple Intelligence.
Abschalten lässt sich das in den Einstellungen (⌘,) unter „Allgemein“.

## Stempel

Rechts im Inspektor steht die Stempelpalette. Anklicken setzt einen Stempel an seine Standardposition auf der
groß angezeigten Seite, Ziehen legt ihn genau dort ab. Auf der Seite lässt er sich mit der Maus verschieben,
Rechtsklick entfernt ihn. Den Text eines gesetzten Stempels (z. B. ein anderes Eingangsdatum) änderst du im Inspektor.

Die Palette richtest du in den Einstellungen (⌘,) unter „Stempel“ ein: Text mit Platzhaltern (`{datum}`, `{uhrzeit}`, `{jahr}`, `{dokumenttyp}`),
Farbe, Schriftgröße, Rahmen (keiner, einfach, doppelt, abgerundet), Strichstärke, Innenabstand, Neigung,
Standardposition und Abstand vom Rand. Vorbelegt sind Eingang, Bezahlt, Erledigt, Gebucht, Kopie und ein ASN-Etikett.

**ASN-Etikett**: QR-Code plus fortlaufende Nummer (z. B. `ASN00042`), darunter der Dokumenttyp (Platzhalter `{dokumenttyp}`, zieht bei Änderung nach) und das Tagesdatum. Die Nummer wird beim Verbinden mit
Paperless abgeglichen, damit keine doppelt vergeben wird, und beim Senden als Archivnummer mitgeschickt.

Stempel kommen erst beim Senden ins PDF, als Bild über der Seite. Die gescannten Bilder bleiben unverändert.

## Scanner-Einstellungen (⌘,)

- **Papier**: Automatisch erkennen (nutzt die Zuschnitt-Funktion des Treibers, falls vorhanden, sonst A4), A4, A5, A6 oder volle Scanfläche. Gilt für Einzug und Glasplatte.
- **Quelle**: Automatisch, Einzug oder Glasplatte. Erscheint nur, wenn der Scanner beides hat; das weiß die App erst nach der ersten Verbindung. Automatisch nimmt den Einzug, falls vorhanden. Hat der Scanner die gewählte Quelle nicht, gilt Automatisch.
- **Beidseitig scannen**: erscheint nur, wenn der Einzug Duplex kann; standardmäßig aus. Vorder- und Rückseite kommen in der gelieferten Reihenfolge ins selbe Dokument, leere Rückseiten bleiben erhalten.
- **Scannen, sobald ein Blatt eingelegt wird**: wirkt nur beim Einzug. Auf der Glasplatte startet jeder Scan mit der Leertaste.

Quelle und Beidseitig werden pro Scanner gespeichert.

Nicht gesendete Seiten bleiben nach einem Neustart erhalten (`~/Library/Application Support/ScanStapel`).
Lässt sich der gespeicherte Stapel einmal nicht lesen, legt Scanless ihn dort als `stapel beschädigt ….json` beiseite.

## Dokumente aus Paperless bearbeiten

⌘F öffnet das Paperless-Archiv: Volltextsuche links, Dokument rechts, frühere Versionen über das Menü oben.
„Bearbeiten“ holt eine Arbeitskopie der neuesten Version in den Stapel. Dort lassen sich Seiten dazuscannen, verschieben,
drehen, stempeln, löschen und abtrennen. „Senden“ hängt das Ergebnis als **neue Version** an das Dokument an;
Original und frühere Versionen bleiben unverändert in Paperless. Abgetrennte Teile werden neue Dokumente.
Braucht Paperless-ngx 3 oder neuer. Lesen und Suchen geht auch mit älteren Servern.

## Updates

Beim Start sucht Scanless auf GitHub nach einer neuen Version und zeigt, was sich geändert hat. Du entscheidest:
aktualisieren, später oder Version überspringen. Abschalten lässt sich das in den Einstellungen (⌘,) unter „Updates“.

## Aufbau

- `Sources/ScanCore`: Stapel-Logik und Paperless-API, ohne Mac-Frameworks. Tests: `swift test` (braucht Xcode)
- `Sources/ScanStapel`: Scanner (ImageCaptureCore), PDF, Oberfläche (SwiftUI)
- `docs`: Website mit Film und animierten Szenen (GitHub Pages)

## Sprachen

App und Website gibt es auf Deutsch, Englisch und Polnisch. Die App richtet sich nach der Sprache des Macs; einzeln
umstellen lässt sie sich in den Systemeinstellungen unter Allgemein › Sprache & Region › Apps.

Im Code stehen die Texte auf Deutsch, die Übersetzungen in `Resources/Localizable.xcstrings`. `build.sh` meldet Texte ohne
Übersetzung, beim Release bricht der Bau dann ab. Die Website liegt in `docs`, `docs/en` und `docs/pl`, die Texte der
Animationen in `docs/scenes.en.js` und `docs/scenes.pl.js`. Änderungen gehören in alle drei Fassungen.

## Neue Version veröffentlichen

    git tag v0.2
    git push origin v0.2

GitHub Actions testet und baut die App, legt ein Release mit `Scanless.zip` an und aktualisiert danach die Website.
Die Betreffzeilen der Commits in `Sources` und `Resources` seit dem letzten Tag stehen in der App beim Update unter
„Das hat sich geändert“, also verständlich formulieren.
Die Versionsnummer kommt aus dem Tag, in der App wie auf der Website. Änderungen an `docs` gehen beim Push auf `main` online.

Einmalig nötig: im Repo unter Settings › Pages als Quelle „GitHub Actions“ wählen.

## Film

Sprecherin: computergenerierte Stimme, [VoxCPM2](https://github.com/OpenBMB/VoxCPM) von OpenBMB (Apache 2.0). Musik: eigens für den Film erzeugt.

Die Quellen liegen in `film`: Sprechertext in `lines.json`, Bildtexte und Ablauf in `film.html`, die Szenen kommen aus `docs/scenes.js`.
Die Stimme gibt `stimme.flac` vor. Wie einzelne Wörter gesprochen werden und welche Aufnahme genommen wird, steht in `voice.py`.
`film/build.sh` baut nach `film/out`, mit `--install` landet das Ergebnis in `docs/assets`. Nötig sind ein Mac mit Apple Silicon, Google Chrome, Node 22 und Python 3.11; der erste Lauf lädt das Sprachmodell (4,6 GB) nach `film/modelle`.

## Lizenz

Scanless steht unter der [MIT-Lizenz](LICENSE): kostenlos nutzen, ändern und weitergeben, auch kommerziell, solange der Lizenzhinweis erhalten bleibt.
Die Schriften in `docs/fonts` haben eine eigene Lizenz, die SIL Open Font License.
