import CoreImage
import ImageIO
import XCTest
@testable import Form35

final class LiveTests: XCTestCase {
    private var status: CameraStatus {
        CameraStatus(
            values: [LiveValue(id: "iso", title: "ISO", text: "400", manual: true, adjustable: true, index: 2, labels: ["100", "200", "400"])],
            filmID: "film", filmName: "Film", lensID: "lens", lensName: "CLASSIC", filter: "neutral",
            aperture: 2, capturing: false, front: false, roll: -1.5
        )
    }

    func testMessagesSurviveTheWire() throws {
        let id = UUID()
        let messages: [LiveMessage] = [
            .hello(version: LiveProtocol.version, name: "iPad"),
            .status(status),
            .command(id: id, .shutter),
            .command(id: id, .setIndex(value: "iso", index: 3)),
            .command(id: id, .toggleAuto(value: "shutter")),
            .command(id: id, .loupe(x: 0.25, y: 0.75)),
            .command(id: id, .loupeOff),
            .command(id: id, .stream(false)),
            .command(id: id, .flip),
            .done(id: id),
            .shot(id: id, frame: 12, preview: Data([1, 2, 3]), group: nil),
            .shot(id: id, frame: 12, preview: Data([1, 2, 3]), group: id),
            .command(id: id, .shutterAt(clock: 1234.5, group: id)),
            .record(Data("{}".utf8)),
            .ping(id: id),
            .pong(id: id, clock: 99.25),
            .bye
        ]
        for message in messages {
            let data = try XCTUnwrap(LivePacket.message(message).encoded())
            XCTAssertEqual(LivePacket.decode(data), .message(message))
        }
    }

    func testFramesTravelAsPlainBytes() throws {
        let jpeg = Data([0xFF, 0xD8, 0x01, 0x02])
        let data = try XCTUnwrap(LivePacket.frame(jpeg).encoded())
        XCTAssertEqual(data.count, jpeg.count + 1)
        XCTAssertEqual(LivePacket.decode(data), .frame(jpeg))
        XCTAssertTrue(LivePacket.frame(jpeg).isFrame)
        XCTAssertFalse(LivePacket.message(.bye).isFrame)
    }

    func testGarbageIsRejected() {
        XCTAssertNil(LivePacket.decode(Data()))
        XCTAssertNil(LivePacket.decode(Data([1])))
        XCTAssertNil(LivePacket.decode(Data([9, 1, 2, 3])))
        XCTAssertNil(LivePacket.decode(Data([2]) + Data("kein JSON".utf8)))
    }

    func testCommandRunsOnlyOnce() {
        var ledger = CommandLedger(capacity: 3)
        let first = UUID()
        XCTAssertTrue(ledger.admit(first))
        XCTAssertFalse(ledger.admit(first))
        // Sehr alte Kennungen dürfen vergessen werden, junge nicht.
        let later = (0..<3).map { _ in UUID() }
        later.forEach { XCTAssertTrue(ledger.admit($0)) }
        XCTAssertFalse(ledger.admit(later[2]))
        XCTAssertTrue(ledger.admit(first))
    }

    func testLoupeStaysInsideTheFrame() {
        let frame = CGRect(x: 0.1, y: 0.2, width: 0.8, height: 0.6)
        let centre = LiveMath.loupeRect(frame: frame, point: CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(centre.width, 0.2, accuracy: 1e-9)
        XCTAssertEqual(centre.height, 0.15, accuracy: 1e-9)
        XCTAssertEqual(centre.midX, frame.midX, accuracy: 1e-9)
        XCTAssertEqual(centre.midY, frame.midY, accuracy: 1e-9)

        let corner = LiveMath.loupeRect(frame: frame, point: CGPoint(x: 1.4, y: -0.3))
        XCTAssertEqual(corner.maxX, frame.maxX, accuracy: 1e-9)
        XCTAssertEqual(corner.minY, frame.minY, accuracy: 1e-9)
        XCTAssertEqual(corner.width / corner.height, frame.width / frame.height, accuracy: 1e-9)
    }

    func testRollFollowsGravity() throws {
        XCTAssertEqual(try XCTUnwrap(LiveMath.roll(gravityX: 0, gravityY: -1)), 0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(LiveMath.roll(gravityX: 1, gravityY: 0)), 90, accuracy: 1e-9)
        let slight = try XCTUnwrap(LiveMath.roll(gravityX: sin(2.0 * .pi / 180), gravityY: -cos(2.0 * .pi / 180)))
        XCTAssertEqual(slight, 2, accuracy: 0.26)
        // Flach auf dem Tisch gibt es keine Neigung.
        XCTAssertNil(LiveMath.roll(gravityX: 0.05, gravityY: -0.05))
    }

    func testClippingCountsBlownHighlights() {
        let result = LiveMath.clipped([0, 120, 249, 250, 255, 255, 10, 20])
        XCTAssertEqual(result.share, 3.0 / 8.0, accuracy: 1e-9)
        XCTAssertEqual(result.mask, [false, false, false, true, true, true, false, false])
        XCTAssertEqual(LiveMath.clipped([]).share, 0)
    }

    func testFrameSourceCropsToTheFrame() throws {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        CVPixelBufferCreate(nil, 300, 400, kCVPixelFormatType_32BGRA, attributes, &buffer)
        let pixels = try XCTUnwrap(buffer)
        let data = try XCTUnwrap(LiveFrameSource.encode(
            pixels, crop: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.75), context: CIContext()
        ))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 150)
        XCTAssertEqual(image.height, 300)
        XCTAssertNil(LiveFrameSource.encode(pixels, crop: .zero, context: CIContext()))
    }

    func testClockSyncTrustsTheShortestTrip() throws {
        var sync = ClockSync()
        XCTAssertNil(sync.offset)
        // Die Uhr der Kamera geht 100 s vor. Erste Messung: langer, einseitiger Weg.
        sync.add(sent: 10, received: 10.4, remote: 110.35)
        XCTAssertEqual(try XCTUnwrap(sync.offset), 100.15, accuracy: 1e-9)
        // Zweite Messung: kurzer Weg, also genauer.
        sync.add(sent: 11, received: 11.02, remote: 111.01)
        XCTAssertEqual(try XCTUnwrap(sync.offset), 100, accuracy: 1e-9)
        // Eine spätere, schlechtere Messung ändert nichts.
        sync.add(sent: 12, received: 12.5, remote: 112.4)
        XCTAssertEqual(try XCTUnwrap(sync.offset), 100, accuracy: 1e-9)
        XCTAssertEqual(sync.samples, 3)
        XCTAssertEqual(try XCTUnwrap(sync.remote(for: 20)), 120, accuracy: 1e-9)
        // Unsinnige Messungen zählen nicht.
        sync.add(sent: 13, received: 12, remote: 0)
        XCTAssertEqual(sync.samples, 3)
    }

    func testTrustIsKeptAndCanBeTakenBack() {
        let defaults = UserDefaults(suiteName: "form35.tests.trust")!
        defaults.removePersistentDomain(forName: "form35.tests.trust")
        let trust = LiveTrust(key: "trusted", defaults: defaults)
        XCTAssertFalse(trust.contains("a"))
        trust.add(id: "b", name: "Studio")
        trust.add(id: "a", name: "Atelier")
        trust.add(id: "", name: "ohne Kennung")
        XCTAssertTrue(trust.contains("a"))
        XCTAssertEqual(trust.devices.map(\.name), ["Atelier", "Studio"])
        // Ein zweiter Zugriff liest dasselbe: Das Vertrauen übersteht den Neustart.
        XCTAssertTrue(LiveTrust(key: "trusted", defaults: defaults).contains("b"))
        trust.remove("a")
        XCTAssertFalse(trust.contains("a"))
        XCTAssertEqual(trust.devices.count, 1)
    }

    func testDeviceIdentityIsStable() {
        let defaults = UserDefaults(suiteName: "form35.tests.live")!
        defaults.removePersistentDomain(forName: "form35.tests.live")
        let first = LiveLink.deviceID(defaults)
        XCTAssertEqual(LiveLink.deviceID(defaults), first)
        XCTAssertFalse(first.isEmpty)
    }

    func testPadOffersLiveAndCanvas() {
        XCTAssertEqual(AppModel.Tab.live.title, "Live")
        XCTAssertEqual(LiveProtocol.service.count <= 15, true)
    }
}
