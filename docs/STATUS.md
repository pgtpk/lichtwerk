# Stand der Entwicklung

## Prüfstand

| | Stand |
|---|---|
| Kompiliert | **ja**, auf GitHub Actions mit Xcode 26.6 für den iOS-Simulator, Swift-6-Modus, ohne Compilerwarnungen |
| Unit-Tests | **21 von 21 bestanden** (Geometrie, Formate, Speicherung) |
| Für das Gerät archiviert und signiert | **nein**, der TestFlight-Workflow ist noch nie gelaufen |
| App im Simulator gestartet und bedient | **nein** |
| Auf einem iPhone 16 geprüft | **nein** |

Geprüft ist damit, dass der Code baut und die Rechnungen stimmen. Ungeprüft ist alles, was man sehen oder anfassen muss: Livebild, Layout, Gesten, Aufnahme.

## Phase 1: enthalten

| Funktion | Datei | Anmerkung |
|---|---|---|
| Xcode-Projekt, Swift 6, iOS 18 | `Lichtwerk.xcodeproj` | Ordner werden automatisch synchronisiert |
| Designsystem | `DesignSystem/` | acht Farben, Black body und Silver body, SF Pro mit Tabellenziffern, Abstandsraster |
| Kameraberechtigung | `CameraModel.start()` | Ablehnung führt zu einem Hinweis mit Sprung in die Einstellungen |
| AVFoundation-Session | `CameraSession` | Hauptkamera, Voreinstellung Foto, eigene Queue |
| Live-Vorschau | `PreviewView` | `AVCaptureVideoPreviewLayer`; die Metal-Vorschau folgt in Phase 2 |
| Messsucher | `ViewfinderView`, `ViewfinderGeometry` | Rahmen für 28, 35, 50, 75, 90 mm, Kontext außerhalb, Abdunklung, Raster, Messfeld |
| Vollbildsucher | `ViewfinderScreen` | derselbe Ausschnitt, Livebild über den ganzen Bildschirm |
| Aufnahme und Speicherung | `CameraSession.capturePhoto()`, `FilePhotoRepository` | HEIF in größter Auflösung des Formats, JPEG als Rückfall, atomar gesichert |
| Messwerte | `CameraSession.readExposure()` | Zeit, ISO und Messabweichung der Kamera, fünfmal pro Sekunde |
| Belichtungskorrektur | `TechnicalPanel`, `Dial` | −3 bis +3 in Drittelstufen, auf den Bereich des Geräts begrenzt |
| Technik-Panel per Wisch | `ViewfinderScreen` | folgt dem Finger, rastet ein |
| Bildkontrolle | `ReviewView` | zeigt den gespeicherten Ausschnitt, teilt das Original |
| Startseite | `CoverView` | öffnet nach 2,4 s oder beim Antippen |
| Haptik | `Haptics` | Core Haptics für Auslöser und Rastung |
| Tests | `LichtwerkTests/` | Geometrie, Formate, Speicherung und Wiederherstellung |

## Bewusst noch nicht enthalten

- Films, Darkroom, Archive und die Leiste dafür. Sie kommen mit den Phasen 2 bis 4; leere Bereiche gibt es nicht.
- Filmsimulation, Metal-Rendering, Export des entwickelten Bilds (Phase 2).
- Manuelle Zeit, ISO und Fokus, Camera Control (Phase 3).
- Querformat. Die App ist auf Hochformat festgelegt.
- RAW. Phase 1 speichert HEIF.
- Export in die Fotomediathek. Die Aufnahmen liegen im Dokumentenordner der App; die Bildkontrolle teilt das Original über das Share Sheet.
- SwiftData. Phase 1 legt je Aufnahme eine JSON-Datei neben das Original. Das Repository steckt hinter einem Protokoll und wird mit den Filmrollen in Phase 4 ersetzt.

## Am Gerät zu prüfen

1. Meldet das aktive Format 48 MP als größte Fotoauflösung, und liefert die Aufnahme sie? Die Megapixel-Anzeige im Sucher zeigt den Wert, mit dem gerechnet wird.
2. Stimmt die aus dem Bildwinkel berechnete Basisbrennweite (erwartet: etwa 26 mm)?
3. Deckt sich der Leuchtrahmen mit dem Bild in der Bildkontrolle? Am besten mit einem Motiv mit klaren Kanten bei 35 und 90 mm prüfen.
4. Ist die Vorschau aufrecht, und läuft der Wechsel in das Vollbild ruckfrei?
5. Greift die Belichtungskorrektur, und springt das Einstellrad sauber in die Rastung?
6. Bleibt nach erzwungenem Beenden direkt nach dem Auslösen die Aufnahme erhalten?

## Bekannte Risiken

- Das Einstellrad nutzt `scrollPosition(id:)` und `scrollTargetBehavior(.viewAligned)`; das Zusammenspiel mit der Wischgeste des Panels ist nur am Gerät zu beurteilen.
- Bei 28 mm im Vollbild bleiben oben und unten schwarze Streifen, weil der Sensor dort kein Bild liefert.
