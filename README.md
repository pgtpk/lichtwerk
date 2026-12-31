# Form 35

Native iOS-Kamera für das iPhone 16: ein digitaler Messsucher mit Leuchtrahmen für 28, 35, 50, 75 und 90 mm, zwölf Filmprofilen, Filmrollen, Dunkelkammer und Archiv.

Stand: **Phasen 1 bis 4**. Was genau implementiert, kompiliert und am Gerät geprüft ist, steht in [docs/STATUS.md](docs/STATUS.md).

## Voraussetzungen

- Xcode 16 oder neuer
- iPhone mit iOS 18 oder neuer
- Apple-ID (ein kostenloser Account genügt für die private Installation)

## Auf dem iPhone installieren

1. `Form35.xcodeproj` in Xcode öffnen.
2. Target **Form35** → *Signing & Capabilities* → unter *Team* die eigene Apple-ID wählen. Falls Xcode die Bundle-ID ablehnt, `app.form35.camera` durch eine eigene ersetzen.
3. iPhone per Kabel verbinden, als Ziel wählen, *Run* (⌘R).
4. Beim ersten Start am iPhone unter *Einstellungen → Allgemein → VPN & Geräteverwaltung* dem eigenen Entwicklerzertifikat vertrauen. Auf dem iPhone muss außerdem der Entwicklermodus aktiv sein (*Einstellungen → Datenschutz & Sicherheit → Entwicklermodus*).

Mit einem kostenlosen Account läuft die Installation sieben Tage, danach erneut aus Xcode starten.

Ohne eigenen Mac geht es über TestFlight: siehe [docs/TESTFLIGHT.md](docs/TESTFLIGHT.md).

Lässt sich das Projekt nicht öffnen: `brew install xcodegen && xcodegen generate` erzeugt es aus `project.yml` neu.

## Tests

In Xcode ⌘U. Die Tests brauchen keine Kamera und laufen im Simulator. Auf GitHub baut und testet der Workflow **Build** jeden Push und jeden Pull Request.

## Aufbau

```
Form35/
  App/            Einstieg, Abhängigkeiten, Leiste der vier Bereiche
  Camera/         AVCaptureSession, Belichtung, Fokus, Camera Control
  Core/           Suchergeometrie, Belichtungsformate
  Film/           Filmprofile, Entwicklungswerte, Filmmathematik, Rollen und Bibliothek
  Rendering/      Metal-Shader, Renderer, Entwicklung, Export
  DesignSystem/   Farben, Typografie, Abstände, Bewegung, Haptik, Bedienelemente, Logo
  Features/       Startseite, Sucher, Films, Darkroom, Archive
  Persistence/    Originaldateien, Metadaten, Rollen, Rezepte
  Resources/      Filmprofile und Objektivprofile als JSON
Form35Tests/      Unit-Tests
docs/             Stand, Bildverarbeitung, eigene Filmprofile, TestFlight, Entwurf
```

Weiterlesen: [Bildverarbeitung](docs/BILDVERARBEITUNG.md) · [Eigene Filmprofile](docs/FILMPROFILE.md) · [TestFlight](docs/TESTFLIGHT.md)

## Architekturentscheidungen

- **Die Session lebt auf einer eigenen seriellen Queue.** `CameraSession` ist die einzige Stelle, die AVFoundation konfiguriert. Die Oberfläche spricht sie über Methoden an; `CameraModel` hält den Zustand auf dem MainActor.
- **Die Geometrie ist reine Rechnung.** `ViewfinderGeometry` bestimmt Leuchtrahmen, sichtbaren Sensorausschnitt und gespeicherten Ausschnitt. Sucher, Vollbild, Shader und Ablage benutzen dieselben Werte.
- **Ein Weg für Sucher und Export.** `FilmMath.uniforms` erzeugt die Parameter, `Shaders.metal` rechnet. Es gibt keine zweite Implementierung, die abweichen könnte.
- **Das Original bleibt unverändert.** Ausschnitt und Entwicklung stehen als Werte in den Metadaten und werden erst beim Anzeigen und Exportieren angewendet.
- **Speichern ist atomar.** Erst das Original, dann die Metadaten. Eine Aufnahme zählt erst, wenn beides vollständig auf dem Speicher liegt.
- **Fähigkeiten werden abgefragt, nicht angenommen.** Brennweite, Auflösung, ISO- und Zeitbereich, manueller Fokus und Camera Control kommen zur Laufzeit vom Gerät.
- **Reale und simulierte Werte sind getrennt.** Sensor-ISO und Zeit stehen in den üblichen EXIF-Feldern, Film und Objektivprofil als gekennzeichnete Simulation im Kommentar.
- **Keine Abhängigkeiten.** Nur Apple-Frameworks.

## Datenschutz

Kein Konto, kein Netzwerkzugriff. Alle Aufnahmen liegen im Dokumentenordner der App.
