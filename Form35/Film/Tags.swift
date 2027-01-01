import Foundation

/// Tags einer Aufnahme. Zwei Quellen: was die App sicher weiß (Film, Objektiv, Brennweite, Ort, Lichtphase)
/// und was die Bilderkennung im Motiv findet. Die ersten werden jedes Mal neu abgeleitet und sind immer richtig;
/// die zweiten liegen in der Aufnahme und lassen sich von Hand ändern.
enum ShotTags {
    /// Höchstens so viele erkannte Motive je Aufnahme.
    static let limit = 5
    static let maximumLength = 24

    /// Was sich aus den Daten der Aufnahme ergibt.
    static func derived(for shot: ShotRecord, profiles: ProfileLibrary) -> [String] {
        let film = profiles.film(shot.filmID)
        var tags = [film.isMonochrome ? "Schwarz-Weiß" : "Farbe", film.name]
        let lens = profiles.lens(shot.lensID)
        if lens.id != LensProfile.neutral.id { tags.append(lens.name) }
        tags.append("\(shot.focalLength) mm")
        if shot.camera == .front { tags.append("Selfie") }
        if let time = shot.exposureTime, time >= 1 { tags.append("Langzeit") }
        if shot.hasDepth { tags.append("Tiefe") }
        if let place = shot.place {
            if let name = place.name, !name.isEmpty { tags.append(name) }
            let sun = SolarCalculator.position(at: shot.capturedAt, latitude: place.latitude, longitude: place.longitude)
            if SolarPhase.golden.elevationRange.contains(sun.elevation) { tags.append("Goldene Stunde") }
            if SolarPhase.blue.elevationRange.contains(sun.elevation) { tags.append("Blaue Stunde") }
        }
        return tags
    }

    /// Alle Tags einer Aufnahme, erkannte und eigene zuerst, ohne Doppelte.
    static func all(for shot: ShotRecord, profiles: ProfileLibrary) -> [String] {
        var seen = Set<String>()
        return ((shot.tags ?? []) + derived(for: shot, profiles: profiles)).filter { seen.insert($0.lowercased()).inserted }
    }

    static func has(_ tag: String, shot: ShotRecord, profiles: ProfileLibrary) -> Bool {
        let needle = tag.lowercased()
        return all(for: shot, profiles: profiles).contains { $0.lowercased() == needle }
    }

    /// Die häufigsten Tags des Archivs, häufigste zuerst; bei Gleichstand nach Alphabet.
    static func frequent(in shots: [ShotRecord], profiles: ProfileLibrary, limit: Int = 16) -> [String] {
        var counts: [String: Int] = [:]
        for shot in shots {
            for tag in all(for: shot, profiles: profiles) { counts[tag, default: 0] += 1 }
        }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(limit).map(\.key)
    }

    /// Bringt eine Eingabe in Form: ohne Rand, ohne Zeilenumbruch, begrenzte Länge. Leeres gibt `nil`.
    static func clean(_ raw: String) -> String? {
        let text = raw.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        return text.isEmpty ? nil : String(text.prefix(maximumLength))
    }

    /// Fügt einen Tag hinzu, sofern er noch nicht vorhanden ist.
    static func adding(_ raw: String, to tags: [String]?) -> [String] {
        var list = tags ?? []
        guard let tag = clean(raw), !list.contains(where: { $0.lowercased() == tag.lowercased() }) else { return list }
        list.append(tag)
        return list
    }

    /// Wählt aus den Treffern der Bilderkennung die sichersten aus und benennt sie.
    /// Oberbegriffe ohne Aussage fallen weg; zwei Treffer mit demselben Namen zählen einmal.
    static func pick(from hits: [(identifier: String, confidence: Float)], limit: Int = ShotTags.limit) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for hit in hits.sorted(by: { $0.confidence > $1.confidence }) {
            guard result.count < limit, !ignored.contains(hit.identifier) else { continue }
            let name = label(for: hit.identifier)
            if seen.insert(name).inserted { result.append(name) }
        }
        return result
    }

    /// Deutscher Name eines Begriffs der Bilderkennung. Unbekannte Begriffe bleiben lesbar stehen.
    static func label(for identifier: String) -> String {
        if let known = names[identifier] { return known }
        return identifier.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// Begriffe, die über ein Bild nichts sagen.
    static let ignored: Set<String> = ["structure", "material", "object", "adult", "people", "land", "liquid", "outdoor", "indoor"]

    static let names: [String: String] = [:]
}
