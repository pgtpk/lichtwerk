# Eigene Filmprofile

Die Profile stehen in `Form35/Resources/Profiles/films.json`. Ein neuer Eintrag im Feld `profiles` genügt; die App zeigt ihn nach dem nächsten Build im Filmmenü.

```json
{
  "id": "mein400",
  "name": "MEIN 400",
  "type": "bw",
  "iso": 400,
  "baseExposureOffset": 0,
  "contrast": [1.12, 1.12, 1.12],
  "channelOffset": [0, 0, 0],
  "toe": 0.4,
  "shoulder": 0.7,
  "blackPoint": 0.01,
  "whitePoint": 1,
  "colorMatrix": [1, 0, 0, 0, 1, 0, 0, 0, 1],
  "saturation": 1,
  "monoWeights": [0.34, 0.44, 0.22],
  "shadowTint": [0, 0, 0],
  "highlightTint": [0, 0, 0],
  "grain": { "amplitude": 0.055, "size": 1.2, "densityResponse": 0.7, "channelCorrelation": 1 },
  "halation": { "radius": 0.016, "intensity": 0.3, "color": [1, 1, 1] },
  "pushResponse": 0.1
}
```

## Die Felder

| Feld | Wirkung | Üblicher Bereich |
|---|---|---|
| `id` | eindeutiger Schlüssel; steht in den Metadaten jeder Aufnahme. Nicht mehr ändern, sobald Aufnahmen damit existieren | |
| `type` | `bw` oder `color` | |
| `iso` | Nennwert des Films. Bestimmt im Modus Classic die Sensor-ISO | 25 bis 3200 |
| `baseExposureOffset` | Grundbelichtung in Blendenstufen | −0,5 bis 0,5 |
| `contrast` | Steilheit je Farbkanal. Unterschiedliche Werte verschieben die Farben mit der Helligkeit | 0,85 bis 1,4 |
| `channelOffset` | Versatz je Kanal in log-Belichtung; ergibt einen Farbstich über die ganze Kurve | −0,05 bis 0,05 |
| `toe` | Fuß: wie stark die Schatten zulaufen | 0 bis 0,7 |
| `shoulder` | Knie der Schulter. Niedrig heißt früher, weicher Auslauf der Lichter | 0,55 bis 0,85 |
| `blackPoint` | angehobenes Schwarz | 0 bis 0,06 |
| `whitePoint` | Papierweiß | 0,94 bis 1 |
| `colorMatrix` | 3 × 3, zeilenweise. Die Zeilen sollten sich jeweils zu etwa 1 summieren | |
| `saturation` | Farbsättigung | 0,85 bis 1,3 |
| `monoWeights` | Anteil von Rot, Grün, Blau am Grauwert. Viel Rot dunkelt Himmel ab | Summe etwa 1 |
| `shadowTint`, `highlightTint` | Tönung der Schatten und Lichter als Aufschlag je Kanal | −0,02 bis 0,02 |
| `grain.amplitude` | Stärke des Korns | 0,01 bis 0,15 |
| `grain.size` | Korngröße | 0,5 bis 2,5 |
| `grain.densityResponse` | 1: Korn vor allem in den Mitteltönen; 0: überall gleich | 0,3 bis 0,8 |
| `grain.channelCorrelation` | 1: einfarbiges Korn; 0,5: farbiges Korn | 0,5 bis 1 |
| `halation.radius` | Größe des Lichthofs als Anteil der Bildbreite | 0,01 bis 0,04 |
| `halation.intensity` | Stärke | 0,1 bis 1 |
| `halation.color` | Farbe; bei Farbfilm meist rötlich | |
| `pushResponse` | Kontrastzuwachs je Blendenstufe Push | 0,08 bis 0,12 |

Alle Felder mit drei Werten brauchen genau drei, die Matrix genau neun. Fehlt etwas oder passt eine Länge nicht, weist die App die ganze Datei zurück und arbeitet mit einem neutralen Ersatzprofil; sie meldet das beim Start.

## Vorgehen

1. Ein vorhandenes Profil kopieren, `id` und `name` ändern.
2. Erst Kurve einstellen (`contrast`, `toe`, `shoulder`), dann Farbe, zuletzt Korn und Halation.
3. In Xcode ⌘U: Die Tests prüfen, dass die Kurve monoton steigt, im Wertebereich bleibt und sich das Profil von jedem anderen unterscheidet.
4. Am Gerät mit einem Motiv prüfen, das Schatten, Hauttöne und eine Lichtquelle enthält.

Im Filmmenü zeigt jede Zeile den Tonwertkeil des Films, oben stehen Kurve und Keil des eingelegten Films; beides stammt aus derselben Formel wie das Bild.

## Version

`schemaVersion` steht am Kopf der Datei. Ändert sich die Struktur der Profile, steigt die Zahl, und ältere Apps weisen die Datei zurück, statt sie falsch zu lesen. Objektivprofile liegen nach demselben Muster in `lenses.json`.
