import Foundation
import Observation
import UIKit

/// Die Boards der Arbeitsfläche: laden, sichern, anlegen, löschen.
@MainActor
@Observable
final class BoardStore {
    private(set) var boards: [Board] = []
    private let repository: FilePhotoRepository?
    private var didLoad = false

    init(repository: FilePhotoRepository?) {
        self.repository = repository
    }

    func load() async {
        guard !didLoad else { return }
        didLoad = true
        boards = await repository?.loadBoards() ?? []
    }

    /// Sichert ein Board. Ein Fehler beim Schreiben lässt den Stand im Speicher stehen.
    func save(_ board: Board) {
        if let index = boards.firstIndex(where: { $0.id == board.id }) {
            boards[index] = board
        } else {
            boards.append(board)
        }
        Task { try? await repository?.saveBoard(board) }
    }

    @discardableResult
    func create(named raw: String) -> Board {
        let name = ShotTags.clean(raw) ?? "Board \(boards.count + 1)"
        let board = Board(name: name)
        save(board)
        return board
    }

    func delete(_ id: UUID) {
        boards.removeAll { $0.id == id }
        Task { await repository?.deleteBoard(id) }
    }
}

/// Zeichnet ein Board als Bild, für den Export. Die Aufnahmen kommen entwickelt herein.
enum BoardRenderer {
    /// `scale` ist Pixel je Einheit der Arbeitsfläche, `margin` der Rand um den Inhalt in Einheiten.
    @MainActor
    static func render(_ board: Board, images: [UUID: CGImage], scale: CGFloat = 2, margin: CGFloat = 40) -> UIImage? {
        guard let content = board.bounds else { return nil }
        let area = content.insetBy(dx: -margin, dy: -margin)
        let size = CGSize(width: area.width * scale, height: area.height * scale)
        guard size.width >= 1, size.height >= 1, size.width <= 12_000, size.height <= 12_000 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            UIColor(red: 0.063, green: 0.067, blue: 0.063, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -area.minX, y: -area.minY)
            for item in board.ordered {
                context.saveGState()
                context.translateBy(x: item.x, y: item.y)
                context.rotate(by: item.rotation * .pi / 180)
                let rect = CGRect(x: -item.width / 2, y: -item.height / 2, width: item.width, height: item.height)
                switch item.kind {
                case .photo(let id):
                    if let image = images[id] {
                        UIImage(cgImage: image).draw(in: rect)
                    } else {
                        UIColor(white: 0.12, alpha: 1).setFill()
                        context.fill(rect)
                    }
                case .note(let text):
                    UIColor(red: 0.914, green: 0.894, blue: 0.847, alpha: 1).setFill()
                    context.fill(rect)
                    let style = NSMutableParagraphStyle()
                    style.lineBreakMode = .byWordWrapping
                    (text as NSString).draw(
                        in: rect.insetBy(dx: item.width * 0.07, dy: item.width * 0.07),
                        withAttributes: [
                            .font: UIFont.systemFont(ofSize: item.width * 0.075, weight: .medium),
                            .foregroundColor: UIColor(red: 0.063, green: 0.067, blue: 0.063, alpha: 1),
                            .paragraphStyle: style
                        ]
                    )
                }
                context.restoreGState()
            }
            for stroke in board.strokes where stroke.points.count >= 4 {
                context.setLineCap(.round)
                context.setLineJoin(.round)
                context.setLineWidth(stroke.width)
                (stroke.red ? UIColor(red: 0.773, green: 0.235, blue: 0.231, alpha: 1) : UIColor(red: 0.937, green: 0.925, blue: 0.890, alpha: 1)).setStroke()
                context.move(to: CGPoint(x: stroke.points[0], y: stroke.points[1]))
                for index in stride(from: 2, to: stroke.points.count - 1, by: 2) {
                    context.addLine(to: CGPoint(x: stroke.points[index], y: stroke.points[index + 1]))
                }
                context.strokePath()
            }
        }
    }
}
