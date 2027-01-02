import CoreGraphics

/// Virtuelle Brennweiten, kleinbildäquivalent.
enum FocalLength: Int, CaseIterable, Identifiable, Sendable, Codable {
    case f28 = 28, f35 = 35, f50 = 50, f75 = 75, f90 = 90
    var id: Int { rawValue }
}

/// Rechnet zwischen Sensor, Sucheranzeige und gespeichertem Ausschnitt um.
///
/// Alle Rechtecke sind normiert (0…1) mit Ursprung oben links und beziehen sich auf das Hochformat.
/// Dieselbe Rechnung gilt für den normalen Sucher und für den Vollbildsucher; nur `viewAspect` ändert sich.
struct ViewfinderGeometry: Equatable, Sendable {
    /// Kleinbildrahmen im Hochformat (Breite / Höhe).
    static let frameAspect: CGFloat = 2.0 / 3.0
    /// So viel der Sucherbreite bzw. -höhe soll der Rahmen höchstens einnehmen, damit außen Kontext bleibt.
    static let preferredFrameWidth: CGFloat = 0.88
    static let preferredFrameHeight: CGFloat = 0.84

    /// Seitenverhältnis des Sensorbilds im Hochformat (Breite / Höhe), bei 4:3 also 0,75.
    var sensorAspect: CGFloat
    /// Kleinbildäquivalente Brennweite der Kamera, bezogen auf die lange Sensorseite.
    var baseFocalLength: CGFloat
    /// Gewählte virtuelle Brennweite.
    var focalLength: CGFloat

    /// Der Ausschnitt, der gespeichert wird, in Sensorkoordinaten.
    var frameInSensor: CGRect {
        let crop = min(1, baseFocalLength / max(focalLength, 1))
        var height = crop
        var width = height * Self.frameAspect / sensorAspect
        if width > 1 {
            height /= width
            width = 1
        }
        return CGRect(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height)
    }

    /// Der Teil des Sensors, den ein Sucher mit dem Seitenverhältnis `viewAspect` zeigt.
    /// Kann über 0…1 hinausreichen: dort liefert der Sensor kein Bild, der Sucher bleibt schwarz.
    func visibleSensorRect(viewAspect: CGFloat) -> CGRect {
        let frame = frameInSensor
        let cap = viewAspect / sensorAspect
        let wanted = max(frame.width / Self.preferredFrameWidth, frame.height * cap / Self.preferredFrameHeight)
        let width = max(frame.width, min(wanted, cap))
        let height = width / cap
        return CGRect(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height)
    }

    /// Lage des Leuchtrahmens im Sucher.
    func frameInView(viewAspect: CGFloat) -> CGRect {
        let visible = visibleSensorRect(viewAspect: viewAspect)
        let frame = frameInSensor
        let width = frame.width / visible.width
        let height = frame.height / visible.height
        return CGRect(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height)
    }

    /// Lage des gesamten Sensorbilds im Sucher. Größer als der Sucher, wenn hineingezoomt wird.
    func sensorInView(viewAspect: CGFloat) -> CGRect {
        let visible = visibleSensorRect(viewAspect: viewAspect)
        let width = 1 / visible.width
        let height = 1 / visible.height
        return CGRect(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height)
    }

    /// Sucherpunkt (0…1) in Sensorkoordinaten, etwa für Fokus und Belichtungsmessung.
    func sensorPoint(forViewPoint point: CGPoint, viewAspect: CGFloat) -> CGPoint {
        let visible = visibleSensorRect(viewAspect: viewAspect)
        return CGPoint(x: visible.minX + point.x * visible.width, y: visible.minY + point.y * visible.height)
    }

    /// Sucher über den ganzen Bildschirm, bei dem nur `viewport` frei von Bedienelementen ist.
    ///
    /// Der Rahmen wird in den Viewport gelegt; das Bild läuft darüber hinaus unter die Bedienelemente.
    /// `viewport` ist normiert auf die Ansicht, `viewAspect` das Seitenverhältnis der ganzen Ansicht.
    /// Ergebnis: sichtbarer Sensorausschnitt der ganzen Ansicht und Lage des Rahmens in der ganzen Ansicht.
    func fullBleed(viewAspect: CGFloat, viewport: CGRect) -> (visible: CGRect, frame: CGRect) {
        let aspect = viewAspect * viewport.width / max(viewport.height, 0.0001)
        let inner = visibleSensorRect(viewAspect: aspect)
        let innerFrame = frameInView(viewAspect: aspect)
        let visible = CGRect(
            x: inner.minX - viewport.minX / viewport.width * inner.width,
            y: inner.minY - viewport.minY / viewport.height * inner.height,
            width: inner.width / viewport.width,
            height: inner.height / viewport.height
        )
        let frame = CGRect(
            x: viewport.minX + innerFrame.minX * viewport.width,
            y: viewport.minY + innerFrame.minY * viewport.height,
            width: innerFrame.width * viewport.width,
            height: innerFrame.height * viewport.height
        )
        return (visible, frame)
    }

    /// Auflösung des gespeicherten Ausschnitts in Megapixeln.
    func megapixels(sensorPixelWidth: Int, sensorPixelHeight: Int) -> Double {
        let frame = frameInSensor
        return Double(sensorPixelWidth) * Double(sensorPixelHeight) * Double(frame.width * frame.height) / 1_000_000
    }
}

extension CGRect {
    /// Normiertes Rechteck in Punkte einer Fläche umrechnen.
    func scaled(to size: CGSize) -> CGRect {
        CGRect(x: minX * size.width, y: minY * size.height, width: width * size.width, height: height * size.height)
    }
}
