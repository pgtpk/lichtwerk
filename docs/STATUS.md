# Stand der Entwicklung

## Prüfstand

| | Stand |
|---|---|
| Kompiliert | **ja**, auf GitHub Actions mit Xcode 26.6, Swift-6-Modus, ohne Compilerwarnungen |
| Unit-Tests | **198 von 198 bestanden**, darunter vier, die die Shader im Simulator auf der GPU rechnen, und vier, die Langzeitbelichtungen zusammenrechnen |
| Auf dem iPhone bedient | Phasen 1 bis 4 vom Auftraggeber über TestFlight; **der Umbau der Bedienung noch nicht** |

Geprüft ist: Der Code baut, die Geometrie des Suchers stimmt (auch über die ganze Bildschirmfläche), die Filmkurve im Shader liefert dieselben Werte wie die Rechnung in Swift, das Korn ist bei gleichem Seed bitgleich, Aufnahmen und Rezepte überstehen einen Neustart, Bearbeiten lässt das Original unberührt.

Ungeprüft ist alles, was man sehen oder anfassen muss, und alles, was nur am Gerät läuft: Frontkamera, gleichzeitige Aufnahme, Dauerlicht, Langzeitbelichtung, Fokus auf einen Punkt, Ortung und Kompass.

## Bedienung

| Bereich | Was er kann |
|---|---|
| **Leiste** | Camera, Darkroom, Archive mit gleitender Markierung; rechts der eingelegte Film als Taste für das Filmmenü. Eigener Grund, liegt über allem |
| **Camera** | Livebild über den ganzen Bildschirm, Leuchtrahmen in der freien Fläche. Im Rahmen oben Info-Icons, Blickanzeige, Tiefe und Kamerawechsel; unten in einer Reihe Zeit, ISO, Blende, Brennweite, Korrektur und Fokus. Unter dem Rahmen links die Auflösung, rechts das Objektiv. Seitlich wischen im Bild wechselt das Objektiv. Unten: Licht, Farbfilter, Serie, gleichzeitige Aufnahme, Auslöser |
| **Werte im Rahmen** | Über einen Wert wischen verstellt ihn; dabei erscheint seine Skala als Band, das dem Finger folgt. Fest drücken wechselt zwischen Automatik (rot) und Handeinstellung (orange). Wer einen Wert der Automatik anfasst, übernimmt ihn an der gemessenen Stelle. Zeit und ISO einzeln ergeben Zeit- oder ISO-Vorwahl, beide zusammen manuelle Belichtung. Von Hand beginnt die ISO beim Nennwert des Films. Blende und Brennweite kehren auf festen Druck zum Ausgangswert zurück (Blende des Objektivs, 50 mm) |
| **Licht** | Tippen schaltet ein und aus, seitlich wischen dimmt in zehn Stufen |
| **Farbfilter** | Neben dem Licht. Tippen geht zum nächsten, wischen wählt auf der Skala. Nur mit Schwarz-Weiß-Film |
| **Serie** | Eigene Taste; der Auslöser wird rot. Gehalten nimmt er Bild um Bild auf, einzeln gedrückt eins nach dem anderen. Die App bleibt im Sucher und zählt mit. Ohne Serie öffnet nach jeder Aufnahme das Archiv |
| Einstellungen | Griff über der Bedienzone oder Wisch nach oben. Dort auch Raster, Peaking und Zebra |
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

## Archiv: Übersicht

| Funktion | Anmerkung |
|---|---|
| **Übersicht** | Ersetzt Kachelansicht und Filmstreifen. Ein reines Raster im vollen Format 2:3, nur nach Zeit geordnet, die jüngste Aufnahme oben. Über alles hinweg gliedern Monate, in einem Monat Tage; die Überschrift nennt Zeitraum und Zahl |
| **Dichte** | Ein, zwei, vier oder sechs Bilder je Reihe. Zwei Finger auseinander zeigt weniger Bilder größer, zusammen mehr kleiner; das Rastersymbol oben schaltet ebenfalls durch. Die Wahl bleibt erhalten |
| **Zeitfilter** | Links oben steht der Zeitraum. Seitlich darüber wischen geht durch die Monate mit Aufnahmen, eine Skala zeigt dabei die Nachbarn; fest drücken kehrt zu „Alles" zurück. Dieselbe Geste wie bei den Werten im Sucher. Das Blättern im Einzelbild folgt dem Zeitraum |
| **Favoriten** | tragen unten rechts ein kleines rotes Herz. Jede als Favorit markierte Aufnahme wird entwickelt in die Fotos-App gesichert, einmal je Aufnahme. Bereits vorhandene Favoriten folgen beim Öffnen des Archivs |
| **Ladezeit** | Entwickelte Miniaturen liegen auf der Platte und stehen beim nächsten Öffnen sofort. Nur beim ersten Mal, und nach jeder Änderung an Entwicklung oder Profilen, rechnet die App neu |
| Übergang | Die Übersicht bleibt unter dem Einzelbild stehen. Öffnen und Schließen ist ein Überblenden mit leichtem Zoom; zusammenziehen schließt schon während der Geste |
| **Mehrfachauswahl** | Ein Bild gedrückt halten oder das Häkchen oben antippen. Unten: teilen oder sichern (HEIF, JPEG), Kontaktbogen der Auswahl als JPEG oder PDF, löschen mit Rückfrage |

**Berechtigung:** `NSPhotoLibraryAddUsageDescription` (Fotos, nur hinzufügen). iOS fragt beim ersten Favoriten. Lesen oder löschen kann die App in Fotos nichts: Wer ein Herz wieder entfernt, behält das Bild dort.

## iPad

Dieselbe App, dieselbe Bundle-ID. Das iPhone ist die Kamera, das iPad das Studio: Archiv, Darkroom, Canvas und Live. Die Aufnahmen kommen über iCloud.

| Funktion | Anmerkung |
|---|---|
| **Archiv** | Dieselbe Übersicht mit Zeitfilter, Suche, Alben und Mehrfachauswahl, mit zwei bis acht Bildern je Reihe. Alle Ausrichtungen |
| **Vergleich** | Zwei bis vier Aufnahmen wählen, dann das Vergleichssymbol: Sie stehen groß nebeneinander. Ein Tipp öffnet eine im Darkroom |
| **Teststreifen** | Im Darkroom neben „Zurück zum Original". Das Bild steht in fünf Streifen mit gestuftem Wert des gewählten Reglers, wie der Probestreifen unter dem Vergrößerer. Ein Tipp auf einen Streifen übernimmt seinen Wert |
| **Licht** | Eigenes Werkzeug: Abwedeln hellt auf, Nachbelichten dunkelt ab, gemalt mit Stift oder Finger. Der Druck des Stifts bestimmt die Stärke; drei Pinselbreiten. Die Maske gehört zur Entwicklung: nichtdestruktiv, im Verlauf rückgängig zu machen, und sie wandert über iCloud mit. Voller Ausschlag sind anderthalb Blenden |
| **Ausschnitt** | Werkzeug auf beiden Geräten: Bild verschieben, mit zwei Fingern vergrößern, am Lineal bis ±15° drehen, per Taste in Vierteldrehungen (das Bild steht dann quer). **Ausrichten** liest die Schieflage an Horizont und Kanten und dreht gerade; **Zuschneiden** sucht das Motiv (Vision) und legt den Ausschnitt mit Luft darum. Beides im Verlauf rückgängig zu machen, nichtdestruktiv |
| **Rezepte auf viele** | Im Archiv wählen (einzeln oder „Alle" für das geöffnete Album, den Zeitraum, die Suche), dann das Reglersymbol: Das Rezept kommt nach Rückfrage auf alle gewählten Aufnahmen. Es bringt den Look; Ausschnitt, gemaltes Licht, Blende und Schärfeebene jeder Aufnahme bleiben |
| **Original beim Export** | Schalter „Original beilegen" im Exportmenü, einzeln wie in der Auswahl: Neben der entwickelten Datei geht das unveränderte Original mit, benannt wie sie mit dem Zusatz „original". Liegt es nur in iCloud, wird es geholt |
| **Inspektor** | iPad im Querformat: Das Bild steht groß, rechts eine Spalte mit Histogramm, allen Reglern, Filter, Verlauf und Rezepten; sie lässt sich einklappen (⌘I). ⌘Z und ⇧⌘Z nehmen zurück und stellen wieder her, die Pfeiltasten blättern. Im Hochformat bleibt die Werkbank unter dem Bild |
| **Canvas** | Freie Arbeitsfläche mit mehreren Boards. Aufnahmen aus der Ablage antippen oder hineinziehen, frei legen, an der Ecke vergrößern und drehen, Hilfslinien rasten an Kanten und Mitten anderer Bilder, Raster zuschaltbar. Notizen, Striche mit Stift oder Finger, Reihenfolge, Verlauf mit Rückgängig, Export des Boards als Bild. Die Aufnahmen selbst bleiben unberührt; das Board merkt sich nur ihre Lage und wandert über iCloud mit |
| **Live** | Das iPad als Monitor der iPhone-Kamera, siehe unten |

## Live: iPad als Studio für bis zu vier iPhones

Auf dem iPhone in den Einstellungen „iPad als Monitor" einschalten, auf dem iPad den Bereich Live öffnen und die Kamera wählen. Das iPhone fragt beim ersten Mal; danach ist das iPad gekoppelt und verbindet sich von selbst. Die Liste der gekoppelten iPads steht in den Einstellungen des iPhones und lässt sich dort zurücknehmen.

| Funktion | Anmerkung |
|---|---|
| Livebild | Der Leuchtrahmen der Kamera, etwa neun Bilder je Sekunde bei 720 Punkten, auf dem iPad durch den gewählten Film und das Objektiv gerechnet |
| Auslöser | Großer Auslöser oder Leertaste. Die neue Aufnahme erscheint entwickelt für zweieinhalb Sekunden, dann kehrt das Livebild zurück. Die Miniatur daneben (oder L) wechselt zwischen Livebild und letzter Aufnahme |
| Werte | Belichtungszeit, ISO, Blende, Brennweite, Korrektur und Fokus mit derselben Geste wie im Sucher: wischen verstellt, fest drücken wechselt Automatik (rot) und Hand (orange) |
| Lupe | Bild gedrückt halten: Die Kamera schickt die Stelle vierfach vergrößert in voller Schärfe |
| Hilfen | Histogramm und Anteil ausgefressener Lichter aus dem Bild der Kamera, Warnmaske, Drittelraster (G), Horizont aus dem Lagesensor des iPhones, Wechsel der Kamera |
| **Mehrere Kameras** | Über das Plus kommen weitere iPhones dazu, bis zu vier. Sie heißen A bis D und zeigen sich als kleine Livebilder; ein Tipp holt eine nach vorn. Werte, Lupe und Hilfen gelten der gewählten Kamera |
| **Gemeinsames Auslösen** | Mit „Alle" löst der Auslöser sämtliche Kameras zum selben Zeitpunkt aus. Das iPad gleicht dafür die Uhren ab (mehrere Messungen, die mit dem kürzesten Weg gilt) und nennt jeder Kamera den Zeitpunkt auf ihrer eigenen Uhr, 0,45 s im Voraus |
| **Sitzung** | Die Kameras bleiben verbunden, solange form35 auf dem iPad offen ist; in Archiv, Darkroom und Canvas ruht nur das Livebild. Bekannte Kameras verbindet das iPad von selbst, auch nachdem das iPhone im Hintergrund war. Bei einem Abriss bleibt das letzte Bild gedämpft stehen. Das iPhone bleibt wach, solange ein Studio verbunden ist |
| **3D aus mehreren Kameras** | Nach gemeinsamem Auslösen legt das iPad die Vorschauen am Motiv aufeinander (Verschiebung, Drehung, Maßstab, Kippung; es nimmt die Variante, die am besten deckt) und zeigt das Wackelbild, bis es weggetippt wird. Im Archiv: zwei bis vier Aufnahmen wählen, Teilen, „3D-Wackelbild". Die Ansicht sichert als GIF oder für die Rot-Cyan-Brille |
| **Einrichthilfe** | Mit mehreren Kameras legt eine Taste das Livebild der Nachbarkamera halb durchsichtig über das gewählte: Ausschnitt, Höhe und Abstand lassen sich vor der Aufnahme angleichen |
| **3D aus einer Aufnahme** | Hat eine Aufnahme eine Tiefenkarte (Blendensymbol im Sucher), bietet ihr Exportmenü „3D-Wackelbild": fünf Ansichten, die Schärfeebene bleibt stehen, Nahes und Fernes wandern gegeneinander |
| **Ins Archiv des Studios** | Jede Aufnahme einer verbundenen Kamera kommt mit Original und Daten über die Verbindung auf das iPad, ins Album „Session" mit Datum und mit dem Tag „Kamera A" bis „D". Ein gemeinsames iCloud-Konto ist nicht nötig; gibt es eines, kommt die Aufnahme nicht doppelt |
| Verbindung | Lokal zwischen den Geräten über WLAN oder Bluetooth (MultipeerConnectivity), verschlüsselt, ohne Server. Zustände: suchen, warten auf Bestätigung, verbunden, wird wiederhergestellt, andere Version. Nach einem Abriss versucht das iPad es 45 Sekunden lang; ein gekoppeltes iPad kommt ohne neue Frage zurück |
| Protokoll | Versioniert (`LiveProtocol.version`); Geräte mit anderer Version werden nicht angeboten. Livebilder gehen ohne Wiederholung, Befehle und Zustand zuverlässig. Jeder Befehl trägt eine Kennung, wird bestätigt und höchstens einmal ausgeführt; bleibt die Bestätigung drei Sekunden aus, meldet es das iPad |

**Konfiguration:** `ci/Info.plist` ergänzt die erzeugte Info.plist um `NSLocalNetworkUsageDescription` und `NSBonjourServices` (`_form35-live._tcp`, `_form35-live._udp`). iOS fragt beim ersten Einschalten auf beiden Geräten nach dem Zugriff auf das lokale Netz.

**Grenzen, bekannt:**
- **Nie zwischen zwei Geräten gelaufen.** Im Simulator getestet sind Protokoll, Einmal-Ausführung, Uhrenabgleich, Lupenausschnitt, Neigung, Lichterwarnung, das Zuschneiden der Livebilder, das Aufeinanderlegen verschobener Bilder, Anaglyphe und GIF. Finden, Bestätigen, Bildrate, Verzögerung, Wiederaufbau, Dateiübertragung und mehrere Kameras zugleich sind ungeprüft.
- **Gleichzeitigkeit:** Der Abgleich der Uhren ist auf wenige Millisekunden angelegt, die Kamera selbst reagiert aber unterschiedlich schnell. Zu erwarten sind einige Hundertstelsekunden Abstand: genug für ruhige Motive, nicht für schnelle Bewegung. Gemessen ist das nicht.
- **3D aus mehreren Kameras:** Am ruhigsten wirkt es mit etwa Augenabstand zwischen den Kameras, gleicher Brennweite und A bis D von links nach rechts. Stehen sie weit auseinander, springt der Hintergrund. Das Ausrichten ist im Simulator an künstlichen Bildern geprüft, an echten Aufnahmen nicht.
- **3D aus einer Aufnahme:** An Kanten zwischen nah und fern dehnt sich das Bild leicht, weil hinter dem Motiv nichts aufgenommen wurde; die Verschiebung ist darum klein gehalten (2,2 % der Breite). Gerechnet wird ohne Ausschnitt und gemaltes Licht.
- Ein räumliches Foto für Vision Pro und ein 3D-Modell entstehen nicht.
- **Koppeln:** Das iPhone erkennt ein gekoppeltes iPad an einer Kennung, die das iPad mitschickt. Die Verbindung ist verschlüsselt, die Kennung aber kein Geheimnis im strengen Sinn; wer sie kennt und im selben Netz ist, könnte sich als dieses iPad ausgeben.
- Teilen sich Studio und Kamera doch ein iCloud-Konto und kommt die Aufnahme erst über die Verbindung, kann iCloud ihre Daten später als Konflikt melden.
- Das Livebild läuft nur, solange form35 auf dem iPhone im Vordergrund ist.
- Film, Objektiv, Filter und Dauerlicht werden am iPhone gewählt; das iPad zeigt sie an.
- Der Horizont gilt für das hochkant gehaltene iPhone.

**Grenzen, bekannt:**
- **Auf keinem iPad gelaufen.** Gebaut und im Simulator getestet ist nur der gemeinsame Kern: Maske, Lichtdurchgang, Streifenwerte, Ausschnitt, Histogramm, Boards mit Einrasten, Verlauf und Speichern. Layout, Stift, Ziehen und Ausrichtungen sind ungeprüft.
- Das iPad rechnet seine Miniaturen selbst und lädt dafür beim ersten Öffnen die Originale aus iCloud. Das dauert und braucht Netz.
- Eine Aufnahme mit gemaltem Licht zeigt es auch auf dem iPhone; malen lässt es sich dort nicht.
- Canvas: Gruppen und der Export nur eines gewählten Bereichs fehlen; exportiert wird das ganze Board. Quer gedrehte Aufnahmen stehen dort im Hochformat-Rahmen.
- Gemaltes Licht bezieht sich auf das Bild, wie es steht: Wer nach dem Malen um 90° dreht, verschiebt es. Die Kacheln der Übersicht bleiben hochkant und beschneiden quer gedrehte Bilder.
- Nicht gebaut: Schärfe nachzeichnen, Ausflecken, eigene Filmkurven, Bildfolge, Abzug mit Papier und Rand.

## iCloud

| Funktion | Anmerkung |
|---|---|
| **Ablage** | Ist der Nutzer bei iCloud angemeldet, liegt das Archiv im iCloud-Ordner der App (Container `iCloud.pgtk.lichtwerk`): Originale, Aufnahmedaten, Rollen, Rezepte. Den Abgleich übernimmt iOS. Ohne iCloud liegt alles wie bisher auf dem Gerät |
| Umzug | Beim ersten Start mit iCloud zieht das bisherige Archiv dorthin um. Vorhandenes wird nie überschrieben |
| **Speicher sparen** | Ältere Originale werden vom Gerät genommen, sobald sie vollständig in iCloud liegen; die jüngsten 40 bleiben. Abschaltbar in den Einstellungen |
| Zurückholen | Wird ein ausgelagertes Original gebraucht (Darkroom, Export), lädt die App es, ohne die übrige Arbeit anzuhalten |
| Vorschauen | Jedes Gerät legt zu seinen Aufnahmen eine entwickelte Vorschau (600 Punkte) in iCloud. Übersicht und Einzelbild zeigen sie, solange das Original nicht auf dem Gerät liegt; ausgelagert wird erst, wenn die Vorschau existiert |
| Anzeige | Einstellungen nennen, ob iCloud aktiv ist. Die Aufnahmedaten nennen, ob das Original auf dem Gerät oder in iCloud liegt |

**Konfiguration:** Berechtigungen in `ci/Form35.entitlements` (iCloud Documents, ein Container). Im Entwickler-Account ist bei der App-ID die Fähigkeit iCloud mit diesem Container eingeschaltet. Der TestFlight-Workflow trägt die Berechtigungen vor dem Export in das unsignierte Archiv ein.

**Grenzen, bekannt:**
- **Am Gerät ungeprüft.** Der ganze Weg ist ohne iCloud-Konto gebaut: Signatur mit Berechtigung, Umzug, Auslagern, Zurückholen. Geprüft ist nur, dass ohne iCloud alles beim Alten bleibt.
- Ohne Netz ist ein ausgelagertes Bild nur als Miniatur da.
- Meldet sich der Nutzer von iCloud ab, ist das Archiv auf dem Gerät nicht mehr zu sehen, bis er sich wieder anmeldet.
- Alben ohne Aufnahmen und die Einstellungen gleichen sich nicht ab; Tags an Aufnahmen schon.
- Änderungen eines zweiten Geräts erscheinen nach spätestens 15 Sekunden im Archiv oder beim Herunterziehen der Übersicht.

## Alben und Suche

| Funktion | Anmerkung |
|---|---|
| **Album** | Ein Album ist ein Tag mit eigenem Namen. Plus in der Übersicht legt eines an; danach wählt man die Aufnahmen und bestätigt mit „Fertig". In der Mehrfachauswahl teilt das Plus unten die gewählten Aufnahmen einem vorhandenen oder neuen Album zu |
| **Bausteine** | Die Suche setzt Bausteine, die gemeinsam gelten: Tags, Alben und Zeiträume. Sie stehen als orange Kapseln über den Bildern; ein Tipp entfernt einen |
| **Datum** | Die Suche liest „31.12.2026", „31. Dezember", „Dezember 2026", „12/2026", „2026", „heute", „gestern" und Zeiträume wie „Dezember 2026 bis Januar 2027" |
| Vorschläge | Ohne Eingabe die Alben; bei einer Eingabe das erkannte Datum und passende Tags |

## Objektive

Sieben Charaktere, jeder mit einem Merkmal, in dem er alle anderen übertrifft (ein Test prüft das). Die Vorbilder sind Bauarten, keine Marken.

| Objektiv | Vorbild | Woran man es erkennt |
|---|---|---|
| CLASSIC | Normalobjektiv der Sechziger, symmetrisch gebaut | ausgewogen, sanfter Randabfall |
| LUMINOUS | Lichtriese für die Nacht | Lichter glühen eng und kräftig, Ränder versinken, Ecken weich |
| REPORTAGE | modernes Weitwinkel mit asphärischen Flächen | höchster Kontrast und Mikrokontrast, tonnenförmige Verzeichnung, erst die Ecken dunkeln ab |
| VINTAGE | unvergütetes Dreilinser der Dreißiger | Streulicht hebt die Schatten, warm vergilbt, Farbsäume am Rand |
| PORTRAIT | Weichzeichner | scharfer Kern, weiter weicher Schein um Lichter, kaum Randabfall |
| SWIRL | Porträtobjektiv nach der Rechnung von 1840 | scharfe Mitte, der Rand dreht sich um die Bildmitte |
| NEUTRAL | rechnerisch ideal | nichts |

Neu im Shader: Wirbel (Drehung des Rands um die Mitte), Streulicht (Schleier in der mittleren Farbe des Bilds), Weite des Scheins, Form des Randabfalls. Abgeblendet beruhigt sich alles; das Streulicht bleibt zur Hälfte.

## Darkroom: Werkbank

Werkzeuge als Kapseln wie in der Leiste, das gewählte rot. Der Wert steht groß in der Mitte und wird orange, sobald er verändert ist; veränderte Werkzeuge tragen einen orangen Punkt. Rückgängig, Wiederholen und Zurück zum Original sind runde Tasten. Beim Wechsel des Werkzeugs blendet der Regler weich über. Die Werkzeuge tragen deutsche Namen.

**Entfallen:** das Technik-Panel mit Einstellrad, der Modus „Classic" (an seine Stelle tritt: ISO von Hand beginnt beim Nennwert des Films), die Brennweitenreihe unten, die Farbfilter im Filmmenü, die Tag-Tasten im Archiv.

## Schärfentiefe (Bokeh)

| Funktion | Anmerkung |
|---|---|
| **Tiefenkarte aufnehmen** | Blenden-Symbol oben rechts im Leuchtrahmen. Eingeschaltet nimmt die Kamera mit jedem Foto eine Tiefenkarte auf: hinten aus Haupt- und Ultraweitwinkelkamera, vorn über die TrueDepth-Kamera. Die Karte liegt in der Originaldatei. Ab Werk aus |
| **Schärfentiefe in der Entwicklung** | Für Aufnahmen mit Tiefenkarte rechnet die Entwicklung je Bildpunkt einen Unschärfekreis aus dem Abstand zur Schärfeebene. ƒ1.4 gibt die stärkste Unschärfe, ƒ16 praktisch keine. Erst das Objektiv, dann der Film |
| **Darkroom: Bokeh** | Eigenes Werkzeug, nur bei Aufnahmen mit Tiefenkarte. Die Blende steht zur Wahl, ein Tipp ins Bild legt die Schärfeebene fest; eine rote Marke zeigt sie. Nichtdestruktiv wie alle Regler |
| Objektivcharakter | Kontrastreiche Objektive zeichnen Unschärfescheiben mit hellerem Rand, überstrahlende lassen Lichter im Hintergrund stärker leuchten |

**Grenzen, bekannt:**
- Im Sucher ist die Schärfentiefe nicht zu sehen. Sie erscheint im Archiv, das nach jeder Aufnahme öffnet.
- Mit Tiefenkarte arbeitet die Kamera in der Fotogröße, die iOS dafür vorsieht (voraussichtlich 12 MP statt 48 MP). Gleichzeitige Aufnahme mit beiden Kameras und Tiefenkarte schließen sich aus.
- Die Karte ist viel gröber als das Foto und reicht nur einige Meter weit. An Haaren und feinen Kanten kann die Unschärfe ausfransen.
- Unscharfes im Vordergrund legt sich nicht über Scharfes dahinter; die Rechnung ist für ein scharfes Motiv vor unscharfem Hintergrund gemacht.
- Aufnahmen ohne Tiefenkarte, also alle älteren, bekommen keine Schärfentiefe.
- **Ungeprüft am Gerät:** die ganze Aufnahme der Tiefenkarte, ihre Ausrichtung zum Bild und die Brennweite im Tiefenmodus. Geprüft ist die Rechnung selbst, mit einer künstlichen Tiefenkarte im Simulator.

## Tags

| Funktion | Anmerkung |
|---|---|
| **Erkannte Motive** | Die Bilderkennung von iOS (Vision) ordnet jede Aufnahme im Hintergrund bis zu fünf Begriffen zu, nur bei hoher Sicherheit. Alles geschieht auf dem Gerät. Rund 430 häufige Begriffe tragen deutsche Namen; seltene bleiben englisch stehen |
| **Abgeleitete Tags** | Aus den Daten der Aufnahme, immer richtig: Schwarz-Weiß oder Farbe, Film, Objektiv, Brennweite, Selfie, Langzeit, Tiefe, Ort, goldene oder blaue Stunde |
| **Eigene Tags** | In den Aufnahmedaten (im Archiv nach oben wischen): Plus fügt hinzu, ein Tipp auf einen erkannten oder eigenen Tag entfernt ihn |
| **Suche** | Lupe in der Übersicht. Jedes Wort der Eingabe muss in einem Tag der Aufnahme vorkommen; passende Tags des Archivs erscheinen als Vorschlag. Das Blättern in der Einzelansicht folgt der Suche, wie bei den Favoriten |

**Ungeprüft am Gerät:** die Qualität der Erkennung an echten Fotos. Geprüft ist, dass alle übersetzten Begriffe zum Wortschatz der Bilderkennung gehören.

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
- **Leiste.** Der gewählte Bereich steht ausgeschrieben auf Rot, die anderen sind kleine Formen. Tippen oder seitlich über die Leiste wischen wechselt. Der Pfeil für das Filmmenü erscheint nur in der Kamera.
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
19. Blenden-Symbol im Rahmen einschalten: Läuft der Sucher weiter, stimmt der Bildausschnitt mit dem ohne Tiefe überein?
20. Mit Tiefenkarte ein Motiv in etwa einem Meter Abstand aufnehmen: Ist der Hintergrund im Archiv unscharf, und liegt die Unschärfe an der richtigen Stelle (nicht gedreht oder gespiegelt)?
21. Darkroom → Bokeh: Ändert die Blende die Unschärfe, und wandert die Schärfe beim Tipp ins Bild?
22. Archiv: Erscheinen nach kurzer Zeit Tags an neuen und alten Aufnahmen? Passen sie zum Motiv?
23. Werte im Rahmen: Lässt sich jeder Wert per Wisch verstellen, ohne dass dabei das Objektiv wechselt? Ist die Reihe breit genug zum Treffen?
24. Fester Druck auf Zeit und ISO: Wechselt die Farbe zwischen Rot und Orange, und hält die Kamera den gesetzten Wert? Regelt bei ISO von Hand die Zeit nach?
25. Licht: Dimmt der Wisch in zehn spürbaren Stufen?
26. Serie: Nimmt der gehaltene Auslöser fortlaufend auf, und wie schnell?
27. Übersicht: Steht sie beim zweiten Öffnen sofort? Wechselt die Dichte per Zwei-Finger-Geste? Ist der Übergang zum Einzelbild jetzt weich?
27a. Zeitfilter: Lässt sich der Zeitraum durch Wischen über die Überschrift wechseln?
27b. Favorit setzen: Fragt iOS nach Fotos, und liegt das Bild danach dort?
27c. Objektive: Sind die sieben im Sucher klar zu unterscheiden? Ist SWIRL zu stark oder zu schwach?
27d. iCloud: Nennen die Einstellungen „Das Archiv liegt in iCloud"? Erscheinen die bisherigen Aufnahmen nach dem Start wieder? Steht bei älteren Aufnahmen nach einiger Zeit „in iCloud", und öffnen sie sich trotzdem?
27e. Suche: Findet „Dezember 2026 bis Januar 2027" die richtigen Bilder? Lassen sich zwei Bausteine kombinieren?
27f. Album anlegen, Bilder wählen, „Fertig": Tragen die Bilder das Album?
27g. iPad: Erscheinen die Aufnahmen des iPhones? Dreht sich die App mit? Malt der Stift im Werkzeug Licht, und folgt die Stärke dem Druck? Zeigt der Teststreifen fünf verschiedene Streifen?
27h. Leiste: Wechselt der Wisch zuverlässig, ohne im Sucher das Objektiv zu wechseln?
28. Mehrfachauswahl: Kommen alle gewählten Bilder im Share Sheet an, lässt sich „Bilder sichern" wählen?
29. Wird das iPhone nach einigen Minuten im Sucher spürbar warm?

## Bekannte Risiken

- Frontkamera, Mehrkamera-Session und Langzeitbelichtung sind nie auf einem Gerät gelaufen. Hier ist der erste Fehler am wahrscheinlichsten.
- Der Tipp in den Sucher hat zwei Bedeutungen: mit MF stellt er scharf, ohne MF blendet er die Anzeigen aus.
- Wisch im Sucher (Objektiv), Wisch nach oben (Technik) und Tipp (Anzeigen ausblenden) teilen sich dieselbe Fläche.
- Das Archiv lädt je Seite ein Bild mit 2400 Pixeln; bei vielen Aufnahmen ist der Speicherbedarf zu beobachten.
- Die Farbabstimmung der Filme stammt aus dem Browser-Entwurf und braucht Nacharbeit an echten Motiven.
