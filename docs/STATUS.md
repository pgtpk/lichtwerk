# Stand der Entwicklung

## Ehrlicher Prüfstand

Der Code dieser Stufe wurde in einer Umgebung ohne Xcode und ohne Swift-Compiler geschrieben.

| | Stand |
|---|---|
| Geschrieben | ja |
| Kompiliert | **nein** |
| Unit-Tests ausgeführt | **nein** (Sollwerte der Geometrietests sind unabhängig nachgerechnet) |
| Im Simulator gestartet | **nein** |
| Auf einem iPhone 16 geprüft | **nein** |

Die Projektdatei `Lichtwerk.xcodeproj` ist von Hand erzeugt und nur auf Syntax und vollständige Verweise geprüft, nicht in Xcode geöffnet. Der erste Schritt ist deshalb: öffnen, bauen, Fehlermeldungen des Compilers zurückmelden.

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
- App-Icon. Der Katalog ist angelegt, das Bild fehlt; Xcode meldet das als Warnung.

## Am Gerät zu prüfen

1. Meldet das aktive Format 48 MP als größte Fotoauflösung, und liefert die Aufnahme sie? Die Megapixel-Anzeige im Sucher zeigt den Wert, mit dem gerechnet wird.
2. Stimmt die aus dem Bildwinkel berechnete Basisbrennweite (erwartet: etwa 26 mm)?
3. Deckt sich der Leuchtrahmen mit dem Bild in der Bildkontrolle? Am besten mit einem Motiv mit klaren Kanten bei 35 und 90 mm prüfen.
4. Ist die Vorschau aufrecht, und läuft der Wechsel in das Vollbild ruckfrei?
5. Greift die Belichtungskorrektur, und springt das Einstellrad sauber in die Rastung?
6. Bleibt nach erzwungenem Beenden direkt nach dem Auslösen die Aufnahme erhalten?

## Bekannte Risiken im ungeprüften Code

- Swift 6 prüft Nebenläufigkeit streng. Rund um AVFoundation sind Fehlermeldungen des Compilers wahrscheinlich, die sich erst beim Bauen zeigen.
- Das Einstellrad nutzt `scrollPosition(id:)` und `scrollTargetBehavior(.viewAligned)`; das Zusammenspiel mit der Wischgeste des Panels ist nur am Gerät zu beurteilen.
- Bei 28 mm im Vollbild bleiben oben und unten schwarze Streifen, weil der Sensor dort kein Bild liefert.
