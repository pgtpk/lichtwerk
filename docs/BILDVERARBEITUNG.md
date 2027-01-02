# Bildverarbeitung

Sucher und Export laufen durch dieselben Shader (`Rendering/Shaders.metal`) und dieselbe Parameterfunktion (`FilmMath.uniforms`). Was im Sucher zu sehen ist, entsteht aus denselben Werten wie die entwickelte Datei.

## Ablauf

| Schritt | Wo | Was geschieht |
|---|---|---|
| Quelle | `FilmRenderer.enqueue` / `ImageLoader` | Sucher: Kamerabild als Metal-Textur ohne Kopie über den Prozessor. Export: Ausschnitt des Originals, nach sRGB umgerechnet |
| Linearisieren | `lensSample` | Gamma 2,2 |
| Objektiv | `lensSample` | Verzeichnung, Farbsaum, Randunschärfe, bezogen auf die Rahmenmitte |
| Mikrokontrast | `f35Film` | Differenz zu einer unscharfen Mip-Stufe |
| Weißabgleich, Belichtung | `f35Film` | Farbtemperatur, Push/Pull, Grundversatz des Films |
| Vignette | `f35Film` | Randabfall des Objektivs |
| Bloom | `glow` | neutrale Überstrahlung heller Stellen |
| Halation | `glow` | farbiger Lichthof, Radius und Farbe aus dem Filmprofil |
| Farbreaktion | `f35Film` | 3 × 3-Matrix; bei Schwarz-Weiß gewichtete Summe der Kanäle mit Farbfilter |
| Filmkurve | `filmCurve` | Dichtekurve über der log-Belichtung mit Fuß und Schulter, je Farbkanal eigene Steilheit und eigener Versatz |
| Sättigung, Tönung | `f35Film` | Tönung getrennt für Schatten und Lichter |
| Korn | `grainLayer` | drei gedrehte Frequenzbänder, abhängig von der Helligkeit |
| Ausgabe | `FilmRenderer.render` | sRGB, 8 Bit |

## Bloom und Halation

Ein erster Durchgang (`f35Highlights`) zieht nur die hellen Stellen aus, mit weicher Schwelle, in eine Textur mit einem Viertel der Auflösung. Aus deren Mip-Stufen liest der Hauptdurchgang neun Proben: die Mitte und acht auf einem Ring. Der Radius ist ein Anteil der Rahmenbreite; im Sucher und im Export ist der Lichthof deshalb gleich groß im Bild. Dunkle Flächen werden nicht aufgehellt, weil unter der Schwelle nichts in die Lichtertextur gelangt.

## Korn

Das Korn wird für jeden Bildpunkt berechnet, ohne Bilddatei und ohne Kachel. Drei Lagen Rauschen mit unterschiedlicher Frequenz und Drehung überlagern sich; eine Ganzzahl-Hashfunktion liefert die Zufallswerte. Die Koordinaten beziehen sich auf den Rahmen, nicht auf Pixel: Eine Kornzelle ist ein fester Bruchteil der Bildbreite. Reicht die Auflösung nicht für einzelne Körner, wird die Amplitude gesenkt.

Jede Aufnahme bekommt beim Auslösen einen Seed, der in ihren Metadaten steht. Derselbe Seed mit denselben Werten ergibt bitgleich dasselbe Bild (`RendererTests.testSameSeedGivesTheSameGrain`). Im Sucher ist der Seed fest, das Korn steht still.

## Filmkurve

`FilmMath.tone` in Swift und `filmCurve` im Shader sind dieselbe Formel; ein Test rechnet ein graues Bild auf der GPU und vergleicht mit dem Wert aus Swift.

```
linear = 0,459 · e^(1,0466 · Steilheit · logBelichtung)
fuß    = linear · (1 − Fuß · e^(−linear² / 0,045))
aus    = Schwarz + (Weiß − Schwarz) · schulter(fuß) / schulter(1,12)
```

`schulter` lässt Werte unter dem Knie unverändert und führt sie darüber mit einem Tangens hyperbolicus an 1 heran. `logBelichtung` ist der Zehnerlogarithmus der Belichtung relativ zu Mittelgrau (18 %).

## Farbmanagement

Die Originale der Kamera bleiben unverändert, einschließlich ihres Farbraums. Für die Entwicklung rechnet Core Graphics den Ausschnitt nach sRGB um; die Shader arbeiten linear und geben sRGB aus. Exportierte Dateien sind sRGB.

Nicht umgesetzt: Rechnen in 16-Bit-Float, Display P3 in der Ausgabe.

## Grenzen

- Export höchstens 6000 Pixel an der langen Seite, ohne Kacheln.
- Ein Durchgang je Bild; Bloom und Halation teilen sich die Lichtertextur.
- Die Mip-Stufen der Quelle ersetzen einen echten Weichzeichner. Bei sehr großen Radien kann das blockig wirken.
