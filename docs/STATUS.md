# Stand der Entwicklung

## Prüfstand

| | Stand |
|---|---|
| Kompiliert | **ja**, auf GitHub Actions mit Xcode 26.6, Swift-6-Modus, ohne Compilerwarnungen |
| Unit-Tests | **95 von 95 bestanden**, darunter vier, die die Shader im Simulator auf der GPU rechnen, und vier, die Langzeitbelichtungen zusammenrechnen |
| Auf dem iPhone bedient | Phasen 1 bis 4 vom Auftraggeber über TestFlight; **der Umbau der Bedienung noch nicht** |

Geprüft ist: Der Code baut, die Geometrie des Suchers stimmt (auch über die ganze Bildschirmfläche), die Filmkurve im Shader liefert dieselben Werte wie die Rechnung in Swift, das Korn ist bei gleichem Seed bitgleich, Aufnahmen und Rezepte überstehen einen Neustart, Bearbeiten lässt das Original unberührt.

Ungeprüft ist alles, was man sehen oder anfassen muss, und alles, was nur am Gerät läuft: Frontkamera, gleichzeitige Aufnahme, Dauerlicht, Langzeitbelichtung, Fokus auf einen Punkt, Ortung und Kompass.

## Bedienung

| Bereich | Was er kann |
|---|---|
| **Leiste** | Camera, Darkroom, Archive mit gleitender Markierung; rechts der eingelegte Film als Taste für das Filmmenü. Eigener Grund, liegt über allem |
| **Camera** | Livebild über den ganzen Bildschirm, Leuchtrahmen in der freien Fläche. Im Rahmen oben Info-Icons, Blickanzeige und Kamerawechsel, unten in einer Reihe Zeit, ISO, Belichtungsmesser und Modus (rot auf grauer Platte). Unter dem Rahmen links Brennweite mit Auflösung, rechts das Objektiv. Seitlich wischen wechselt das Objektiv und nennt kurz dessen Charakter. Unten: Licht, Brennweiten, gleichzeitige Aufnahme, Auslöser. Nach jeder Aufnahme zeigt das Archiv das neue Bild |
| **Blickanzeige** | Nur bei der Frontkamera. Ein Auge im Rahmen: blass ohne Gesicht, mit Pfeil nach oben bei abgewandtem Blick, rot gefüllt mit leichtem Tick bei Blick in die Kamera. Gerechnet auf dem Gerät aus Kopfhaltung und Lage der Pupillen (Vision), etwa acht Mal pro Sekunde; kein Bild wird dafür gespeichert. Eine Näherung: Die Schwellen sind nicht am Gerät geeicht, und der kleine Unterschied zwischen Blick auf den Bildschirm und Blick in die Linse ist so kaum zu erkennen |
| **Filmmenü** | fährt von rechts herein; links bleibt ein Streifen Livebild, in dem der Film sofort wirkt. Je Film Tonwertkeil und Nennwert, oben groß Kurve und Keil des eingelegten Films; Farbfilter bei Schwarz-Weiß |
| **Darkroom** | Bild groß, darunter ein Wert zur Zeit am Lineal. Gedrückt halten zeigt das Original, seitlich wischen wechselt die Aufnahme, Doppeltipp auf den Wert setzt ihn zurück. **Verlauf**: jeder Stand der Sitzung als Marke auf einer Zeitleiste, Antippen kehrt dorthin zurück. Rückgängig, Wiederholen, Rezepte |
| **Archive** | öffnet mit der letzten Aufnahme im Vollbild; blättern, zoomen, nach oben wischen für die Aufnahmedaten. Unten: Kamera, Papierkorb, Export, Darkroom, Herz. Löschen fragt nach und entfernt Original und Entwicklung endgültig. Pfeil oben links führt zu den Kacheln (vier je Reihe) |

## Sucher und Info-Icons

| Funktion | Anmerkung |
|---|---|
| **Aufgeräumter Sucher** | Standard. Nach 3 Sekunden ohne Berührung treten die Anzeigen im Rahmen, Kamerawechsel, Brennweiten und Licht zurück; Auslöser, Leuchtrahmen und Leiste bleiben. Jede Berührung holt alles zurück. Solange Technik, Einstellungen, Filmmenü oder eine Detailansicht offen sind oder eine Aufnahme läuft, blendet nichts aus |
| **Info-Icons** | Ort, goldene Stunde, blaue Stunde, Richtung der Sonne. Einzeln schaltbar, ab Werk aus. Antippen öffnet eine kompakte Detailansicht. Wahlweise dauerhaft sichtbar |
| Sonnenstand | auf dem Gerät gerechnet (Näherung nach NOAA). Goldene Stunde: Sonne zwischen −4° und +6°; blaue Stunde: −6° bis −4° |
| Richtung der Sonne | Pfeil relativ zur Blickrichtung der Kamera, aus dem Kompass. Ohne Kompass steht die Himmelsrichtung als Text |
| Ortung | läuft nur, solange ein Icon eingeschaltet und die Kamera zu sehen ist. Der Ortsname wird erst nach etwa 500 m oder zehn Minuten neu ermittelt |
| **Ortsstempel** | wahlweise beim Export unten links ins Bild, mit oder ohne Koordinaten. Ab Werk aus. Original und Archiv bleiben ohne Stempel; in die EXIF-Daten schreibt die App keinen Ort |
| Einstellungen | eigenes Blatt, erreichbar über „Einstellungen" im Technik-Panel: Sucher, Info-Icons, Export, Gehäuse |

**Berechtigungen:** `NSLocationWhenInUseUsageDescription` (Standort, nur während der Nutzung). iOS fragt erst, wenn das erste Info-Icon eingeschaltet wird. Eine besondere Capability im Entwickler-Account braucht das nicht.

**Nicht gebaut:** Wetter und Temperatur (WeatherKit) und das Sperrbildschirm-Widget. Beide brauchen Einrichtung im Entwickler-Account und zusätzliche Targets.

## Kamera

| Funktion | Anmerkung |
|---|---|
| Belichtungsmodi Auto, Zeit, Manuell, Classic | Zeitvorwahl kennt iOS nicht; die App führt die ISO der Messung nach |
| **Manueller Fokus** | Schalter MF im Technik-Panel. Danach stellt ein Tipp in den Sucher auf diesen Punkt scharf und hält die Schärfe; ein Lineal im Sucher verstellt sie von Hand. Die Stellung bleibt auch nach einer Pause der Kamera |
| **Blende** | ƒ1.4 bis ƒ16 am Einstellrad. Wirkt auf das Objektivprofil: Abgeblendet gehen Vignette, Überstrahlung, Randunschärfe und Farbsäume zurück, der Mikrokontrast steigt. Wird je Aufnahme gespeichert |
| **Zeiten bis 10 s** | Zeiten länger als 1/15 s wirken erst beim Auslösen; der Sucher läuft bis dahin unverändert. Was länger ist als die längste Einzelbelichtung des Sensors, entsteht aus mehreren Aufnahmen hintereinander, gemittelt in linearem Licht |
| Peaking, Zebra, Raster | im Technik-Panel |
| **Dauerlicht** | Tippen schaltet ein und aus, langes Drücken wechselt zwischen 25, 50 und 100 Prozent. Nur an der Rückkamera |
| **Frontkamera** | Taste rechts neben dem Auslöser. Der Sucher ist gespiegelt, das gespeicherte Bild nicht |
| **Gleichzeitige Aufnahme** | Beide Kameras lösen zusammen aus; es entstehen zwei Aufnahmen mit aufeinanderfolgenden Nummern. Braucht eine Mehrkamera-Session; kann das Gerät sie nicht tragen, meldet die App das und bleibt bei einer Kamera |
| Camera Control | Brennweite und Belichtungskorrektur; Druck löst aus |

## Was sich gegenüber der Vorgabe geändert hat

- **Keine Modi Digital, Analog, Purist.** Es gibt eine fortlaufende Zählung; jede Aufnahme ist sofort im Archiv. Unentwickelte Rollen aus früheren Builds werden beim Start sichtbar gemacht.
- **Kein eigener Bereich Films.** Filme liegen im Menü rechts, das ein Pfeil in der Leiste öffnet und derselbe Pfeil wieder schließt. Das Menü hat keinen Titel, keine Abschnittsnamen und keine ISO-Spalte: Der Filmname nennt die Empfindlichkeit, der Tonwertkeil zeigt Schwarz-Weiß oder Farbe. Objektive wechselt der Wisch im Sucher.
- **Brennweite und Objektiv sind getrennt.** Die Brennweite (28 bis 90) bestimmt den Ausschnitt, das Objektiv nur den Charakter der Abbildung. Objektive tragen deshalb keine Zahl im Namen.
- **Favoriten im Archiv.** Ist der Favoritenfilter gesetzt, blättert auch die Einzelansicht nur durch Favoriten.
- **Farbe.** Das Rot des Logos (#C53C3B) ersetzt das frühere Signalrot.
- **Archiv ohne Textsuche und ohne Rollen-Kontaktbögen.** Es gibt den Favoritenfilter und einen Kontaktbogen über alle gezeigten Aufnahmen (JPEG, PDF).
- **Keine Übertragung einer Entwicklung auf die ganze Rolle**, weil es keine Rollen mehr gibt. Rezepte übernehmen das Bild für Bild.

Unverändert offen: 8 Bit und sRGB statt 16-Bit-Float und Display P3; kein RAW, kein TIFF; Export höchstens 6000 Pixel an der langen Seite; kein Crop; kein Histogramm; nur Hochformat; keine App Intents, keine LockedCameraCapture-Erweiterung; keine thermische Anpassung.

## Grenzen, die das Gerät setzt

- **Blende.** Die Blende des iPhones ist fest. Die Einstellung ändert, wie das Objektivprofil zeichnet, nicht die Schärfentiefe und nicht die Lichtmenge.
- **Langzeitbelichtung.** Zwischen den Einzelbildern liegt eine kurze Pause; schnelle Lichtspuren können gestrichelt wirken. Das Ergebnis hat höchstens 4032 Pixel an der langen Seite und ist eine errechnete Datei, kein einzelnes Original der Kamera. Am Tag ist das Bild schnell zu hell, weil die ISO nicht beliebig sinken kann; die App meldet, um wie viel.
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
10. Löschen im Archiv: Rückfrage, danach die Nachbaraufnahme.
11. MF: Tipp auf ein nahes Objekt, dann auf den Hintergrund. Bleibt die Schärfe stehen, wenn Du die Kamera schwenkst? Folgt das Lineal?
12. Modus Zeit, 10 s vom Stativ oder aufgelegt, nachts: Zählt die Anzeige die Einzelbilder, entsteht ein Bild, verwischt Bewegung?
13. Blende ƒ1.4 gegen ƒ8 mit LUMINOUS: Unterschied an den Bildrändern sichtbar?
14. Aufgeräumter Sucher: Treten die Nebenanzeigen nach 3 Sekunden zurück und kommen bei Berührung wieder? Bleiben Einstellrad und Fokus-Tipp ungestört?
15. Info-Icons einschalten: Fragt iOS nach dem Standort? Stimmen Ort und Zeiten der goldenen Stunde?
16. Richtung der Sonne: Zeigt der Pfeil nach oben, wenn die Kamera auf die Sonne blickt? Hier ist offen, ob der Kompass bei aufrecht gehaltenem iPhone die Blickrichtung der Kamera meldet.
17. Ortsstempel einschalten, exportieren: Steht der Ort unten links im Bild, und nur dort?
18. Selbstaufnahme: Wird das Auge rot, wenn Du in die Linse blickst, und zeigt es den Pfeil, wenn Du auf den Bildschirm oder zur Seite schaust?
19. Wird das iPhone nach einigen Minuten im Sucher spürbar warm?

## Bekannte Risiken

- Frontkamera, Mehrkamera-Session und Langzeitbelichtung sind nie auf einem Gerät gelaufen. Hier ist der erste Fehler am wahrscheinlichsten.
- Der Tipp in den Sucher hat zwei Bedeutungen: mit MF stellt er scharf, ohne MF blendet er die Anzeigen aus.
- Wisch im Sucher (Objektiv), Wisch nach oben (Technik) und Tipp (Anzeigen ausblenden) teilen sich dieselbe Fläche.
- Das Archiv lädt je Seite ein Bild mit 2400 Pixeln; bei vielen Aufnahmen ist der Speicherbedarf zu beobachten.
- Die Farbabstimmung der Filme stammt aus dem Browser-Entwurf und braucht Nacharbeit an echten Motiven.
