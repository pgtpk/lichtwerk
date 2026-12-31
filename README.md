# Lichtwerk

Native iOS-Kamera für das iPhone 16. Ein digitaler Messsucher mit Leuchtrahmen für 28, 35, 50, 75 und 90 mm.

Stand: **Phase 1**. Was genau implementiert, kompiliert und am Gerät geprüft ist, steht in [docs/STATUS.md](docs/STATUS.md).

## Voraussetzungen

- Xcode 16 oder neuer
- iPhone mit iOS 18 oder neuer
- Apple-ID (ein kostenloser Account genügt für die private Installation)

## Auf dem iPhone installieren

1. `Lichtwerk.xcodeproj` in Xcode öffnen.
2. Target **Lichtwerk** → *Signing & Capabilities* → unter *Team* die eigene Apple-ID wählen. Falls Xcode die Bundle-ID ablehnt, `app.lichtwerk.camera` durch eine eigene ersetzen.
3. iPhone per Kabel verbinden, als Ziel wählen, *Run* (⌘R).
4. Beim ersten Start am iPhone unter *Einstellungen → Allgemein → VPN & Geräteverwaltung* dem eigenen Entwicklerzertifikat vertrauen. Auf dem iPhone muss außerdem der Entwicklermodus aktiv sein (*Einstellungen → Datenschutz & Sicherheit → Entwicklermodus*).

Mit einem kostenlosen Account läuft die Installation sieben Tage, danach erneut aus Xcode starten.

Ohne eigenen Mac geht es über TestFlight: siehe [docs/TESTFLIGHT.md](docs/TESTFLIGHT.md).

Lässt sich das Projekt nicht öffnen: `brew install xcodegen && xcodegen generate` erzeugt es aus `project.yml` neu.

## Tests

In Xcode ⌘U. Die Tests brauchen keine Kamera und laufen im Simulator. Auf GitHub baut und testet der Workflow **Build** jeden Push und jeden Pull Request.

## Aufbau

```
Lichtwerk/
  App/            Einstieg, Abhängigkeiten
  Camera/         AVCaptureSession, Fähigkeiten des Geräts, Zustand für die Oberfläche
  Core/           Suchergeometrie, Belichtungsformate (ohne UI, ohne Kamera, voll getestet)
  DesignSystem/   Farben, Typografie, Abstände, Bewegung, Haptik, Bedienelemente
  Features/       Startseite, Sucher, Bildkontrolle
  Persistence/    Originaldateien und Metadaten
LichtwerkTests/   Unit-Tests
docs/mockup/      Bedienbarer HTML-Entwurf als Gestaltungsreferenz
```

## Architekturentscheidungen

- **Die Session lebt auf einer eigenen seriellen Queue.** `CameraSession` ist die einzige Stelle, die AVFoundation konfiguriert. Die Oberfläche spricht sie über `async`-Methoden an; `CameraModel` hält den Zustand auf dem MainActor.
- **Die Geometrie ist reine Rechnung.** `ViewfinderGeometry` bestimmt Leuchtrahmen, sichtbaren Sensorausschnitt und gespeicherten Ausschnitt aus Brennweite und Seitenverhältnis. Normaler Sucher und Vollbild benutzen dieselbe Funktion, deshalb stimmen Rahmen und gespeichertes Bild überein.
- **Das Original bleibt unverändert.** Gespeichert wird die Datei der Kamera in voller Sensorauflösung. Der Ausschnitt steht als normiertes Rechteck in den Metadaten und wird erst beim Anzeigen angewendet.
- **Speichern ist atomar.** Erst das Original, dann die Metadaten, beide mit atomarem Schreiben. Eine Aufnahme gilt erst als vorhanden, wenn beides vollständig ist.
- **Fähigkeiten werden abgefragt, nicht angenommen.** Basisbrennweite (aus dem gemeldeten Bildwinkel), größte Fotoauflösung, ISO- und Zeitbereich kommen zur Laufzeit vom Gerät.
- **Keine Abhängigkeiten.** Nur Apple-Frameworks.

## Datenschutz

Kein Konto, kein Netzwerkzugriff. Alle Aufnahmen liegen im Dokumentenordner der App.
