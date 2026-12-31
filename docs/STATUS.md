# Stand der Entwicklung

## Prüfstand

| | Stand |
|---|---|
| Kompiliert | **ja**, auf GitHub Actions mit Xcode 26.6, Swift-6-Modus, ohne Compilerwarnungen |
| Unit-Tests | **54 von 54 bestanden**, darunter vier, die die Shader im Simulator auf der GPU rechnen |
| Auf dem iPhone bedient | Phasen 1 bis 4 vom Auftraggeber über TestFlight; **der Umbau der Bedienung noch nicht** |

Geprüft ist: Der Code baut, die Geometrie des Suchers stimmt (auch über die ganze Bildschirmfläche), die Filmkurve im Shader liefert dieselben Werte wie die Rechnung in Swift, das Korn ist bei gleichem Seed bitgleich, Aufnahmen und Rezepte überstehen einen Neustart, Bearbeiten lässt das Original unberührt.

Ungeprüft ist alles, was man sehen oder anfassen muss, und alles, was nur mit echter Kamera läuft: Frontkamera, gleichzeitige Aufnahme, Dauerlicht.

## Bedienung

| Bereich | Was er kann |
|---|---|
| **Leiste** | Camera, Darkroom, Archive mit gleitender Markierung; rechts der eingelegte Film als Taste für das Filmmenü. Eigener Grund, liegt über allem |
| **Camera** | Livebild über den ganzen Bildschirm, Leuchtrahmen in der freien Fläche. Seitlich wischen wechselt das Objektiv. Unten: Licht, Brennweiten, gleichzeitige Aufnahme; Archiv, Auslöser, Kamerawechsel. Nach oben wischen öffnet die Technik |
| **Filmmenü** | fährt von rechts herein; links bleibt ein Streifen Livebild, in dem der Film sofort wirkt. Je Film Tonwertkeil und Nennwert, oben groß Kurve und Keil des eingelegten Films; Farbfilter bei Schwarz-Weiß |
| **Darkroom** | Bild groß, darunter ein Wert zur Zeit am Lineal. Gedrückt halten zeigt das Original, seitlich wischen wechselt die Aufnahme, Doppeltipp auf den Wert setzt ihn zurück. Rückgängig, Wiederholen, Rezepte |
| **Archive** | öffnet mit der letzten Aufnahme im Vollbild; blättern, zoomen, nach oben wischen für die Aufnahmedaten. Unten: Kamera, Export, Darkroom, Herz. Pfeil oben links führt zu den Kacheln (vier je Reihe) |

## Kamera

| Funktion | Anmerkung |
|---|---|
| Belichtungsmodi Auto, Zeit, Manuell, Classic | Zeitvorwahl kennt iOS nicht; die App führt die ISO der Messung nach |
| Manueller Fokus, Peaking, Zebra, Raster | im Technik-Panel |
| **Dauerlicht** | Tippen schaltet ein und aus, langes Drücken wechselt zwischen 25, 50 und 100 Prozent. Nur an der Rückkamera |
| **Frontkamera** | Taste rechts neben dem Auslöser. Der Sucher ist gespiegelt, das gespeicherte Bild nicht |
| **Gleichzeitige Aufnahme** | Beide Kameras lösen zusammen aus; es entstehen zwei Aufnahmen mit aufeinanderfolgenden Nummern. Braucht eine Mehrkamera-Session; kann das Gerät sie nicht tragen, meldet die App das und bleibt bei einer Kamera |
| Camera Control | Brennweite und Belichtungskorrektur; Druck löst aus |

## Was sich gegenüber der Vorgabe geändert hat

- **Keine Modi Digital, Analog, Purist.** Es gibt eine fortlaufende Zählung; jede Aufnahme ist sofort im Archiv. Unentwickelte Rollen aus früheren Builds werden beim Start sichtbar gemacht.
- **Kein eigener Bereich Films.** Filme liegen im Menü rechts, Objektive wechselt der Wisch im Sucher.
- **Archiv ohne Textsuche und ohne Rollen-Kontaktbögen.** Es gibt den Favoritenfilter und einen Kontaktbogen über alle gezeigten Aufnahmen (JPEG, PDF).
- **Keine Übertragung einer Entwicklung auf die ganze Rolle**, weil es keine Rollen mehr gibt. Rezepte übernehmen das Bild für Bild.

Unverändert offen: 8 Bit und sRGB statt 16-Bit-Float und Display P3; kein RAW, kein TIFF; Export höchstens 6000 Pixel an der langen Seite; kein Crop; kein Histogramm; nur Hochformat; keine App Intents, keine LockedCameraCapture-Erweiterung; keine thermische Anpassung.

## Grenzen, die das Gerät setzt

- **Lichtkegel.** Die öffentliche Schnittstelle erlaubt nur die Helligkeit des Lichts, nicht die Breite des Kegels. „Partiell“ heißt hier deshalb: gedimmt.
- **Weitwinkel füllt den Bildschirm nicht.** Bei 28 und 35 mm ist der Ausschnitt breiter, als der Sensor bei voller Bildschirmhöhe liefern kann. Über und unter dem Bild bleibt es dann schwarz; ab 50 mm reicht das Livebild bis an die Ränder.
- **Gleichzeitige Aufnahme löst geringer auf.** Im Mehrkamera-Betrieb gibt das Gerät kleinere Fotos frei als mit einer Kamera allein. Wie groß genau, zeigt die Megapixel-Angabe im Sucher.
- **Frontkamera.** Ihre Auflösung ist niedriger; lange Brennweiten schneiden entsprechend stark zu.

## Am Gerät zu prüfen

1. Füllt die Kamera den Bildschirm, und bleibt die Leiste in jedem Bereich frei und lesbar?
2. Liegt der Leuchtrahmen frei zwischen Leiste und Bedienzone, und deckt er sich mit dem Bild im Archiv?
3. Objektivwechsel per Wisch: Kommt er zuverlässig, ohne dass ein Tipp die Anzeigen ausblendet?
4. Filmmenü: Wirkt der Film sofort im freien Streifen? Lässt es sich nach rechts wegwischen?
5. Darkroom: Läuft das Lineal flüssig, reagiert das Bild ohne spürbare Verzögerung?
6. Archiv: Blättern, Zoomen mit zwei Fingern und Doppeltipp, Aufnahmedaten per Wisch nach oben, Herz, Export.
7. Licht: ein, aus, drei Helligkeiten per langem Druck.
8. Frontkamera: Bild aufrecht, Sucher gespiegelt, Aufnahme im Archiv richtig herum?
9. Gleichzeitige Aufnahme: Entstehen zwei Aufnahmen? Welche Megapixel-Zahl zeigt der Sucher?
10. Wird das iPhone nach einigen Minuten im Sucher spürbar warm?

## Bekannte Risiken

- Frontkamera und Mehrkamera-Session sind nie auf einem Gerät gelaufen. Hier ist der erste Fehler am wahrscheinlichsten.
- Wisch im Sucher (Objektiv), Wisch nach oben (Technik) und Tipp (Anzeigen ausblenden) teilen sich dieselbe Fläche.
- Das Archiv lädt je Seite ein Bild mit 2400 Pixeln; bei vielen Aufnahmen ist der Speicherbedarf zu beobachten.
- Die Farbabstimmung der Filme stammt aus dem Browser-Entwurf und braucht Nacharbeit an echten Motiven.
