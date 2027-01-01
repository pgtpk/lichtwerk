import CoreGraphics
import Metal
import XCTest
@testable import Form35

final class DepthMapTests: XCTestCase {
    func testRejectsWrongSize() {
        XCTAssertNil(DepthMap(width: 2, height: 2, values: [1, 2, 3]))
        XCTAssertNotNil(DepthMap(width: 2, height: 2, values: [1, 2, 3, 4]))
    }

    func testCropTakesTheSameRegionAsThePhoto() throws {
        // 4 × 4, Wert = Zeile * 10 + Spalte
        let values = (0..<16).map { Float($0 / 4 * 10 + $0 % 4) }
        let map = try XCTUnwrap(DepthMap(width: 4, height: 4, values: values))
        let cropped = map.cropped(to: CropRect(x: 0.25, y: 0.5, width: 0.5, height: 0.5))
        XCTAssertEqual(cropped.width, 2)
        XCTAssertEqual(cropped.height, 2)
        XCTAssertEqual(cropped.values, [21, 22, 31, 32])
    }

    func testDisparityIsAMedianSoOneOutlierDoesNotMoveTheFocus() throws {
        var values = [Float](repeating: 0.5, count: 40 * 40)
        values[20 * 40 + 20] = 9
        let map = try XCTUnwrap(DepthMap(width: 40, height: 40, values: values))
        XCTAssertEqual(map.disparity(at: CGPoint(x: 0.5, y: 0.5)), 0.5)
        XCTAssertEqual(map.disparity(at: CGPoint(x: 2, y: -1)), 0.5, "Punkte außerhalb werden an den Rand gelegt")
    }

    func testNormalisationKeepsFlatFarScenesFlat() throws {
        let far = try XCTUnwrap(DepthMap(width: 2, height: 1, values: [0.10, 0.12]))
        XCTAssertEqual(far.scale, 1)
        XCTAssertEqual(far.normalizedBytes(), [26, 31])
        let near = try XCTUnwrap(DepthMap(width: 2, height: 1, values: [1, 4]))
        XCTAssertEqual(near.normalizedBytes(), [64, 255])
        XCTAssertEqual(near.normalized(2), 0.5)
    }
}

final class BokehMathTests: XCTestCase {
    func testWiderApertureBlursMore() {
        let stops = LensProfile.apertures
        let amounts = stops.map { BokehMath.amount(aperture: $0) }
        XCTAssertEqual(amounts.first ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(amounts.last ?? 1, 0, accuracy: 0.001, "Bei ƒ16 ist alles scharf")
        XCTAssertEqual(amounts, amounts.sorted(by: >))
        XCTAssertEqual(BokehMath.amount(aperture: nil), BokehMath.amount(aperture: LensProfile.referenceAperture))
    }

    func testFocusPlaneStaysSharpAndBlurGrowsWithDistance() {
        XCTAssertEqual(BokehMath.radius(disparity: 0.6, focus: 0.6, aperture: 1.4), 0)
        XCTAssertEqual(BokehMath.radius(disparity: 0.62, focus: 0.6, aperture: 1.4), 0, "Innerhalb der Toleranz bleibt es scharf")
        let near = BokehMath.radius(disparity: 0.4, focus: 0.6, aperture: 1.4)
        let far = BokehMath.radius(disparity: 0.1, focus: 0.6, aperture: 1.4)
        XCTAssertGreaterThan(near, 0)
        XCTAssertGreaterThan(far, near)
        XCTAssertLessThanOrEqual(far, BokehMath.maximumRadius)
        XCTAssertEqual(BokehMath.radius(disparity: 0.8, focus: 0.6, aperture: 1.4), near, accuracy: 1e-9, "Davor und dahinter gleich")
    }

    func testUniformsAreSkippedWhenNothingWouldShow() {
        XCTAssertNil(BokehMath.uniforms(aperture: 16, lens: .neutral, focus: 0.5, width: 1600, height: 2400))
        XCTAssertNil(BokehMath.uniforms(aperture: 1.4, lens: .neutral, focus: 0.5, width: 16, height: 24))
        let uniforms = BokehMath.uniforms(aperture: 1.4, lens: .neutral, focus: 0.5, width: 1600, height: 2400)
        XCTAssertEqual(uniforms?.a.x, 0.5)
        XCTAssertEqual(uniforms?.a.y ?? 0, Float(BokehMath.maximumRadius), accuracy: 1e-6)
        XCTAssertEqual(uniforms?.b.w, 1600)
        XCTAssertEqual(MemoryLayout<BokehUniforms>.stride, 32)
    }

    func testSettingsKeepTheFocusPointWhenCleared() throws {
        var settings = DevelopmentSettings(exposure: 1, aperture: 2.8, focusX: 0.3, focusY: 0.7)
        settings.grain = 0
        XCTAssertEqual(settings.cleared.focusX, 0.3)
        XCTAssertEqual(settings.cleared.aperture, 2.8)
        XCTAssertEqual(settings.cleared.exposure, 0)
        let decoded = try JSONDecoder().decode(DevelopmentSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded, settings)
        // Ältere Aufnahmen kennen keine Schärfeebene.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
        object["focusX"] = nil
        object["focusY"] = nil
        let old = try JSONDecoder().decode(DevelopmentSettings.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(old.focusX)
        XCTAssertEqual(old.aperture, 2.8)
    }
}

final class BokehRenderTests: XCTestCase {
    /// Schachbrett mit feinen Feldern, links nah, rechts fern. Liegt die Schärfe links, bleibt links jeder Bildpunkt,
    /// wie er war, und rechts verschwimmt das Muster.
    func testNearHalfStaysSharpAndFarHalfBlurs() throws {
        let renderer = try XCTUnwrap(FilmRenderer(bundle: Bundle(for: AppModel.self)))
        let width = 256
        let height = 256
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        for y in stride(from: 0, to: height, by: 4) {
            for x in stride(from: 0, to: width, by: 4) {
                let light = (x / 4 + y / 4) % 2 == 0
                context.setFillColor(gray: light ? 0.85 : 0.15, alpha: 1)
                context.fill(CGRect(x: x, y: y, width: 4, height: 4))
            }
        }
        let image = try XCTUnwrap(context.makeImage())
        let source = try XCTUnwrap(renderer.makeSource(from: image))
        let values = (0..<(32 * 32)).map { Float($0 % 32 < 16 ? 1.0 : 0.1) }
        let map = try XCTUnwrap(DepthMap(width: 32, height: 32, values: values))
        let depth = try XCTUnwrap(renderer.makeDepthTexture(map))
        let focus = map.normalized(map.disparity(at: CGPoint(x: 0.2, y: 0.5)))
        XCTAssertEqual(focus, 1)
        let uniforms = try XCTUnwrap(BokehMath.uniforms(aperture: 1.4, lens: .neutral, focus: focus, width: width, height: height))
        let result = try XCTUnwrap(renderer.bokeh(source: source, depth: depth, uniforms: uniforms))

        let before = renderer.bytes(of: source)
        let after = renderer.bytes(of: result)
        func contrast(_ bytes: [UInt8], columns: Range<Int>) -> Double {
            var low = 255.0
            var high = 0.0
            for y in 100..<156 {
                for x in columns {
                    let value = Double(bytes[(y * width + x) * 4])
                    low = min(low, value)
                    high = max(high, value)
                }
            }
            return high - low
        }
        // Links, mit Abstand zur Tiefenkante: unverändert.
        for y in 100..<156 {
            for x in 20..<100 {
                XCTAssertEqual(before[(y * width + x) * 4], after[(y * width + x) * 4])
            }
        }
        XCTAssertGreaterThan(contrast(before, columns: 160..<236), 150)
        XCTAssertLessThan(contrast(after, columns: 160..<236), 40, "Rechts ist das Muster verschwommen")
    }
}

final class ShotTagTests: XCTestCase {
    private let profiles = ProfileLibrary.load()

    private func shot() -> ShotRecord {
        ShotRecord(
            id: UUID(), capturedAt: Date(timeIntervalSince1970: 1_800_000_000), originalFile: "a.heic",
            crop: CropRect(x: 0, y: 0, width: 1, height: 1), focalLength: 50, baseFocalLength: 26,
            exposureBias: 0, pixelWidth: 4000, pixelHeight: 6000
        )
    }

    func testDerivedTagsComeFromTheRecord() {
        var record = shot()
        record.filmID = "mono400"
        record.lensID = "luminous50"
        record.camera = .front
        record.exposureTime = 4
        record.hasDepth = true
        let tags = ShotTags.derived(for: record, profiles: profiles)
        XCTAssertEqual(tags, ["Schwarz-Weiß", "MONO 400", "LUMINOUS", "50 mm", "Selfie", "Langzeit", "Tiefe"])
    }

    func testPlaceAndLightPhase() {
        var record = shot()
        // Berlin, 1. Januar 2027, 07:30 UTC: goldene Stunde am Morgen.
        record.capturedAt = Date(timeIntervalSince1970: 1_798_788_600)
        record.place = PlaceStamp(name: "Berlin", latitude: 52.52, longitude: 13.405)
        let tags = ShotTags.derived(for: record, profiles: profiles)
        XCTAssertTrue(tags.contains("Berlin"))
        XCTAssertTrue(tags.contains("Goldene Stunde"))
        XCTAssertFalse(tags.contains("Blaue Stunde"))
    }

    func testPickKeepsTheSurestAndDropsEmptyTerms() {
        let hits: [(identifier: String, confidence: Float)] = [
            ("structure", 0.99), ("tree", 0.7), ("sky", 0.95), ("blue_sky", 0.9), ("dog", 0.6),
            ("grass", 0.5), ("fence", 0.4), ("road", 0.3)
        ]
        let tags = ShotTags.pick(from: hits)
        XCTAssertEqual(tags.count, ShotTags.limit)
        XCTAssertEqual(tags.first, ShotTags.label(for: "sky"))
        XCTAssertFalse(tags.contains(ShotTags.label(for: "structure")))
        XCTAssertFalse(tags.contains(ShotTags.label(for: "road")))
    }

    func testUnknownTermsStayReadable() {
        XCTAssertEqual(ShotTags.label(for: "zz_unknown_term"), "Zz Unknown Term")
    }

    func testCleanAndAdd() {
        XCTAssertNil(ShotTags.clean("  \n "))
        XCTAssertEqual(ShotTags.clean("  Urlaub \n 2027 "), "Urlaub 2027")
        XCTAssertEqual(ShotTags.clean(String(repeating: "a", count: 60))?.count, ShotTags.maximumLength)
        XCTAssertEqual(ShotTags.adding("Urlaub", to: nil), ["Urlaub"])
        XCTAssertEqual(ShotTags.adding("urlaub", to: ["Urlaub"]), ["Urlaub"], "Kein Tag doppelt")
        XCTAssertEqual(ShotTags.adding(" ", to: ["Urlaub"]), ["Urlaub"])
    }

    func testFrequentTagsAndFilter() {
        var a = shot()
        a.tags = ["Urlaub", "Hund"]
        var b = shot()
        b.tags = ["Urlaub"]
        var c = shot()
        c.filmID = "mono400"
        let frequent = ShotTags.frequent(in: [a, b, c], profiles: profiles, limit: 4)
        XCTAssertEqual(frequent.first, "50 mm", "Steht an allen drei Aufnahmen")
        XCTAssertTrue(frequent.contains("Urlaub"))
        XCTAssertTrue(ShotTags.has("urlaub", shot: a, profiles: profiles))
        XCTAssertFalse(ShotTags.has("Urlaub", shot: c, profiles: profiles))

        let paged = ArchiveFilter.pager([a, b, c], favoritesOnly: false, keeping: nil, query: "Urlaub", profiles: profiles)
        XCTAssertEqual(paged.map(\.id), [a.id, b.id])
        let none = ArchiveFilter.pager([a, b, c], favoritesOnly: false, keeping: nil, query: "Gibt es nicht", profiles: profiles)
        XCTAssertEqual(none.count, 3)
    }

    func testSearchMatchesEveryWordAgainstTheTags() {
        var record = shot()
        record.tags = ["Urlaub", "Sonnenuntergang"]
        XCTAssertTrue(ShotTags.matches("", shot: record, profiles: profiles))
        XCTAssertTrue(ShotTags.matches("sonne", shot: record, profiles: profiles))
        XCTAssertTrue(ShotTags.matches("url 50", shot: record, profiles: profiles), "Jedes Wort darf einen anderen Tag treffen")
        XCTAssertFalse(ShotTags.matches("sonne hund", shot: record, profiles: profiles))
    }

    func testSuggestionsPreferTagsThatStartWithTheInput() {
        var a = shot()
        a.tags = ["Sonnenuntergang", "Abendsonne"]
        var b = shot()
        b.tags = ["Sonnenblume"]
        let found = ShotTags.suggestions(for: "sonn", in: [a, b], profiles: profiles)
        XCTAssertEqual(Set(found.prefix(2)), ["Sonnenuntergang", "Sonnenblume"])
        XCTAssertEqual(found.last, "Abendsonne")
        XCTAssertEqual(ShotTags.suggestions(for: " ", in: [a, b], profiles: profiles), [])
        XCTAssertFalse(ShotTags.suggestions(for: "Sonnenblume", in: [a, b], profiles: profiles).contains("Sonnenblume"))
    }

    func testContactSheetGroupsByDayAndFilmInStripsOfSix() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let day: TimeInterval = 86_400
        let base = Date(timeIntervalSince1970: 1_800_000_000 - 1_800_000_000.truncatingRemainder(dividingBy: day) + 3_600)
        func make(_ offset: TimeInterval, film: String, number: Int) -> ShotRecord {
            var record = shot()
            record.capturedAt = base.addingTimeInterval(offset)
            record.filmID = film
            record.frameNumber = number
            return record
        }
        // Tag 1: acht Bilder auf einem Film. Tag 2: zwei auf demselben Film, dann eins auf einem anderen.
        var shots = (0..<8).map { make(TimeInterval($0 * 60), film: "mono400", number: $0 + 1) }
        shots += [make(day, film: "mono400", number: 9), make(day + 60, film: "mono400", number: 10)]
        shots += [make(day + 120, film: "color200", number: 11)]
        let strips = ContactSheet.strips(shots.shuffled(), calendar: calendar)
        XCTAssertEqual(strips.map { $0.frames.map(\.frameNumber) }, [[11], [9, 10], [1, 2, 3, 4, 5, 6], [7, 8]])
        XCTAssertEqual(strips.map(\.opensGroup), [true, true, true, false])
        XCTAssertEqual(strips.map(\.filmID), ["color200", "mono400", "mono400", "mono400"])
        XCTAssertEqual(ContactSheet.stripID(of: shots[7].id, in: strips), strips[3].id)
        XCTAssertNil(ContactSheet.stripID(of: UUID(), in: strips))
        XCTAssertEqual(Set(strips.map(\.id)).count, strips.count)
    }

    func testOlderRecordsHaveNoTagsAndNoDepth() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var record = shot()
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(record)) as? [String: Any])
        object["tags"] = nil
        object["hasDepth"] = nil
        let old = try decoder.decode(ShotRecord.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(old.tags)
        XCTAssertFalse(old.hasDepth)
        record.tags = ["Hund"]
        record.hasDepth = true
        let back = try decoder.decode(ShotRecord.self, from: encoder.encode(record))
        XCTAssertEqual(back.tags, ["Hund"])
        XCTAssertTrue(back.hasDepth)
    }
}
