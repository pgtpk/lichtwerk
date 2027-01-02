import CoreGraphics
import XCTest
@testable import Form35

final class BoardTests: XCTestCase {
    func testNewPiecesLandOnTopAndKeepTheFilmFormat() {
        var board = Board(name: "Serie")
        let first = board.addPhoto(UUID(), at: CGPoint(x: 0, y: 0))
        let second = board.addPhoto(UUID(), at: CGPoint(x: 10, y: 10))
        let note = board.addNote("Licht von links", at: CGPoint(x: 400, y: 0))
        XCTAssertEqual(board.ordered.map(\.id), [first, second, note])
        let photo = board.items[0]
        XCTAssertEqual(photo.height, photo.width * 1.5, accuracy: 1e-9)
        XCTAssertEqual(board.item(at: CGPoint(x: 5, y: 5))?.id, second, "Das obere Stück wird getroffen")
        XCTAssertNil(board.item(at: CGPoint(x: 900, y: 900)))
    }

    func testLayerOrder() {
        var board = Board(name: "Serie")
        let a = board.addPhoto(UUID(), at: .zero)
        let b = board.addPhoto(UUID(), at: .zero)
        let c = board.addPhoto(UUID(), at: .zero)
        board.bringToFront(a)
        XCTAssertEqual(board.ordered.map(\.id), [b, c, a])
        board.sendToBack(c)
        XCTAssertEqual(board.ordered.map(\.id), [c, b, a])
        board.remove(b)
        XCTAssertEqual(board.ordered.map(\.id), [c, a])
    }

    func testHitTestFollowsTheRotation() {
        let item = BoardItem(kind: .photo(UUID()), x: 0, y: 0, width: 100, rotation: 90)
        // Aufrecht ist das Stück 100 breit und 150 hoch; um 90° gedreht liegt es quer.
        XCTAssertTrue(item.contains(CGPoint(x: 70, y: 0)))
        XCTAssertFalse(item.contains(CGPoint(x: 0, y: 70)))
        let upright = BoardItem(kind: .photo(UUID()), x: 0, y: 0, width: 100)
        XCTAssertFalse(upright.contains(CGPoint(x: 70, y: 0)))
        XCTAssertTrue(upright.contains(CGPoint(x: 0, y: 70)))
    }

    func testSizeStaysWithinLimits() {
        var board = Board(name: "Serie")
        let id = board.addPhoto(UUID(), at: .zero)
        board.update(id) { $0.width = 2 }
        XCTAssertEqual(board.items[0].width, Board.minimumWidth)
        board.update(id) { $0.width = 90_000 }
        XCTAssertEqual(board.items[0].width, Board.maximumWidth)
    }

    func testMovingSnapsToEdgesAndCentresOfOtherPieces() {
        let fixed = BoardItem(kind: .photo(UUID()), x: 0, y: 0, width: 100)
        var moving = BoardItem(kind: .photo(UUID()), x: 103, y: 4, width: 100)
        // Linke Kante bei 53, drei Einheiten neben der rechten Kante des anderen bei 50.
        let snapped = BoardMath.snap(moving, among: [fixed, moving], threshold: 6, grid: false)
        XCTAssertEqual(snapped.x, 100, accuracy: 1e-9)
        XCTAssertEqual(snapped.y, 0, accuracy: 1e-9, "Die Mitten liegen auf einer Höhe")
        XCTAssertEqual(Set(snapped.guides), [BoardMath.Guide(vertical: true, position: 50), BoardMath.Guide(vertical: false, position: 0)])

        moving.x = 400
        moving.y = 333
        let free = BoardMath.snap(moving, among: [fixed, moving], threshold: 6, grid: false)
        XCTAssertEqual(free.x, 400)
        XCTAssertTrue(free.guides.isEmpty)
        let gridded = BoardMath.snap(moving, among: [fixed, moving], threshold: 6, grid: true)
        XCTAssertEqual(gridded.x, 400)
        XCTAssertEqual(gridded.y, 320, "Ohne Nachbarn rastet der Mittelpunkt im Raster ein")
    }

    func testCornerHandleScalesAndTurns() {
        let item = BoardItem(kind: .photo(UUID()), x: 0, y: 0, width: 100)
        let bigger = BoardMath.resize(item, handleFrom: CGPoint(x: 50, y: 75), to: CGPoint(x: 100, y: 150))
        XCTAssertEqual(bigger.width, 200, accuracy: 1e-6)
        XCTAssertEqual(bigger.rotation, 0, accuracy: 1e-6)
        let turned = BoardMath.resize(item, handleFrom: CGPoint(x: 50, y: 0), to: CGPoint(x: 0, y: 50))
        XCTAssertEqual(turned.rotation, 90, accuracy: 1e-6)
        XCTAssertEqual(turned.width, 100, accuracy: 1e-6)
        let almost = BoardMath.resize(item, handleFrom: CGPoint(x: 50, y: 0), to: CGPoint(x: 50, y: 1.5))
        XCTAssertEqual(almost.rotation, 0, "Nahe der Geraden rastet die Drehung ein")
    }

    func testBoundsCoverPiecesAndStrokes() throws {
        var board = Board(name: "Serie")
        XCTAssertNil(board.bounds)
        board.addPhoto(UUID(), at: .zero)
        XCTAssertEqual(board.bounds, CGRect(x: -110, y: -165, width: 220, height: 330))
        board.strokes.append(InkStroke(points: [300, 0, 320, 10], width: 3, red: true))
        XCTAssertEqual(try XCTUnwrap(board.bounds).maxX, 323, accuracy: 1e-9)
    }

    func testHistoryUndoesAndRedoesAndDropsTheFutureOnANewStep() {
        var board = Board(name: "Serie")
        var history = BoardHistory(board)
        XCTAssertFalse(history.canUndo)
        board.addPhoto(UUID(), at: .zero)
        history.push(board)
        history.push(board)
        XCTAssertEqual(history.states.count, 2, "Derselbe Stand zählt nicht doppelt")
        board.addPhoto(UUID(), at: .zero)
        history.push(board)
        XCTAssertEqual(history.undo()?.items.count, 1)
        XCTAssertEqual(history.undo()?.items.count, 0)
        XCTAssertNil(history.undo())
        XCTAssertEqual(history.redo()?.items.count, 1)
        var other = history.current
        other.grid = true
        history.push(other)
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.current.grid, true)
    }

    func testBoardSurvivesSavingAndLoading() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("form35-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = FilePhotoRepository(storage: try FileStorage(root: root))
        // Die Ablage schreibt Zeiten auf die Sekunde genau.
        var board = Board(name: "Ausstellung", createdAt: Date(timeIntervalSince1970: 1_800_000_000))
        let shot = UUID()
        let id = board.addPhoto(shot, at: CGPoint(x: 12, y: -30))
        board.update(id) { $0.rotation = 12.5 }
        board.addNote("Hängung links", at: CGPoint(x: 300, y: 0))
        board.strokes.append(InkStroke(points: [0, 0, 10, 10], width: 3, red: false))
        try await repository.saveBoard(board)
        let loaded = await repository.loadBoards()
        XCTAssertEqual(loaded, [board])
        XCTAssertEqual(loaded.first?.items.first?.shotID, shot)
        await repository.deleteBoard(board.id)
        let after = await repository.loadBoards()
        XCTAssertTrue(after.isEmpty)
    }

    @MainActor
    func testExportDrawsThePhotoWhereItLies() throws {
        var board = Board(name: "Serie")
        XCTAssertNil(BoardRenderer.render(board, images: [:]), "Ein leeres Board ergibt kein Bild")
        let shot = UUID()
        board.addPhoto(shot, at: .zero)
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 20, height: 30, bitsPerComponent: 8, bytesPerRow: 80,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
        let white = try XCTUnwrap(context.makeImage())
        let image = try XCTUnwrap(BoardRenderer.render(board, images: [shot: white], scale: 1, margin: 40))
        XCTAssertEqual(image.size, CGSize(width: 300, height: 410))
        let pixels = try XCTUnwrap(image.cgImage)
        var bytes = [UInt8](repeating: 0, count: 300 * 410 * 4)
        let target = try XCTUnwrap(CGContext(
            data: &bytes, width: 300, height: 410, bitsPerComponent: 8, bytesPerRow: 1200,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        target.draw(pixels, in: CGRect(x: 0, y: 0, width: 300, height: 410))
        XCTAssertGreaterThan(bytes[(205 * 300 + 150) * 4], 240, "In der Mitte liegt das Bild")
        XCTAssertLessThan(bytes[(10 * 300 + 10) * 4], 40, "Am Rand der dunkle Grund")
    }
}
