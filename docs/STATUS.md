# Stand der Entwicklung

## Prüfstand

| | Stand |
|---|---|
| Kompiliert | **ja**, auf GitHub Actions mit Xcode 26.6, Swift-6-Modus |
| Unit-Tests | **53 von 53 bestanden**, darunter vier, die die Shader im Simulator wirklich auf der GPU rechnen |
| Für das Gerät signiert und zu TestFlight geladen | **ja** für Phase 1; für die Phasen 2 bis 4 noch nicht |
| App bedient, im Simulator oder auf einem iPhone | **nein** für die Phasen 2 bis 4 |

Geprüft ist: Der Code baut, die Geometrie stimmt, die Filmkurve im Shader liefert dieselben Werte wie die Rechnung in Swift, das Korn ist bei gleichem Seed bitgleich, Rollen und Rezepte überstehen einen Neustart, Bearbeiten lässt das Original unberührt.

Ungeprüft ist alles, was man sehen oder anfassen muss: wie die Filme auf echten Motiven aussehen, Layout, Gesten, Bildrate, manuelle Belichtung, Fokus, Camera Control.

## Phase 1 (im TestFlight-Build)

Projekt, Designsystem, Kameraberechtigung, Session, Messsucher mit fünf Leuchtrahmen, Vollbild, Aufnahme und atomare Ablage, Technik-Panel, Startseite.

## Phase 2: Filmsimulation

| Funktion | Datei |
|---|---|
| Metal-Sucher mit Filmsimulation, 30 Bilder je Sekunde angefordert | `Rendering/FilmRenderer.swift`, `Features/Viewfinder/ViewfinderView.swift` |
| Shader: Objektiv, Bloom, Halation, Filmkurve, Korn | `Rendering/Shaders.metal` |
| Zwölf Filmprofile, sechs Objektivprofile als versionierte JSON-Dateien | `Resources/Profiles/` |
| Eine Parameterfunktion für Sucher und Export | `Film/FilmMath.swift` |
| Entwicklung gespeicherter Aufnahmen, Export | `Rendering/Developer.swift`, `Rendering/Exporter.swift` |

## Phase 3: Kamerasteuerung

| Funktion | Anmerkung |
|---|---|
| Belichtungsmodi Auto, Zeit, Manuell, Classic | Zeitvorwahl kennt iOS nicht; die App führt die ISO fünfmal je Sekunde der Messung nach |
| Classic | Sensor-ISO folgt dem Nennwert des Films, begrenzt auf den Bereich des Sensors |
| Manueller Fokus | Schalter MF und Regler im Technik-Panel |
| Farbfilter für Schwarz-Weiß | Neutral, Gelb, Orange, Rot, Grün, Blau |
| Focus Peaking, Zebra | im Shader |
| Camera Control | Brennweite und Belichtungskorrektur als Bedienelemente; Druck löst aus. Nur aktiv, wenn das Gerät es meldet |

## Phase 4: Rollen, Dunkelkammer, Archiv

| Funktion | Anmerkung |
|---|---|
| Rollen Digital, Analog, Purist | 12, 24 oder 36 Aufnahmen; Film fest, bei Purist auch das Objektiv und keine Bildkontrolle |
| Gemeinsame Entwicklung | „Zurückspulen und entwickeln“ unter Films |
| Dunkelkammer | zwölf Regler, Undo und Redo, Vorher, Zurücksetzen, Rezepte, Übertragung auf die Rolle |
| Archiv | Kontaktbögen, Favoriten mit rotem Kreis, Suche, Sortierung, 100-Prozent-Ansicht, Metadaten |
| Export | HEIF, JPEG, unverändertes Original; Kontaktbogen als JPEG und PDF; über das Share Sheet, auch in die Fotomediathek |

## Abweichungen von der Vorgabe

- **Ablage in JSON-Dateien statt SwiftData.** Je Aufnahme, Rolle und Rezeptliste eine Datei, atomar geschrieben. Das ist gegen Datenverlust leicht zu prüfen und getestet.
- **Rechnen in 8 Bit je Kanal, sRGB.** Die Vorgabe nennt 16-Bit-Float und Display P3. Die Originale bleiben unverändert erhalten; die Entwicklung rechnet sie nach sRGB um. Bei starken Korrekturen sind Tonwertabrisse möglich.
- **Kein RAW, kein 16-Bit-TIFF.**
- **Export höchstens 6000 Pixel an der langen Seite.** Größere Ausschnitte (28 mm) werden verkleinert, bis gekacheltes Rendern eingebaut ist.
- **Kein Crop und kein Regler „Development“** in der Dunkelkammer. Keine Vergleichsansicht im Archiv.
- **Kein Histogramm, keine Lupe, kein Horizont** im Sucher.
- **Nur Hochformat.**
- **Objektiv „ELMAR 50“ heißt „VINTAGE 50“**, weil Elmar ein Markenname von Leica ist.
- **Keine LockedCameraCapture-Erweiterung, keine App Intents.**
- **Keine thermische Anpassung.**

## Am Gerät zu prüfen

1. Läuft der Sucher flüssig, und sieht jeder Film anders aus? Nachts mit CINEMA 800 auf Lichthöfe achten.
2. Deckt sich der Leuchtrahmen mit dem entwickelten Bild im Archiv, bei 35 und 90 mm?
3. Stimmen Sucher und entwickeltes Bild in Helligkeit und Farbe überein?
4. Greifen Zeit und ISO in den Modi Zeit und Manuell? Pendelt die ISO in der Zeitvorwahl?
5. Fokus: MF einschalten, Regler bewegen, Peaking dazu.
6. Camera Control: erscheinen „Brennweite“ und „Korrektur“, löst der Druck aus?
7. Analog-Rolle mit 12 Aufnahmen: Zählwerk, Sperre des Films, App mittendrin beenden und neu starten, entwickeln.
8. Dunkelkammer: Regler, Undo, Vorher; reagiert das Bild ohne spürbare Verzögerung?
9. Export als HEIF in die Fotomediathek; Kontaktbogen als PDF.
10. Wird das iPhone nach einigen Minuten im Sucher spürbar warm?

## Bekannte Risiken

- Die Farbabstimmung der Filme stammt aus dem Browser-Entwurf mit generierten Testbildern. Auf echten Fotos wird sie Nacharbeit brauchen.
- Das Livebild der Kamera und das gespeicherte Foto durchlaufen bei Apple unterschiedliche Verarbeitung. Sucher und Ergebnis können deshalb leicht voneinander abweichen.
- Das Einstellrad und die Wischgeste des Panels teilen sich die Berührung; das Zusammenspiel ist nur am Gerät zu beurteilen.
- Ein Export in voller Größe belegt kurzzeitig mehrere hundert Megabyte.
- Bei 28 mm im Vollbild bleiben oben und unten schwarze Streifen, weil der Sensor dort kein Bild liefert.
