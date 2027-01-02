import CoreGraphics
import Foundation

/// Ein Stück auf dem Board: eine Aufnahme oder eine Notiz. Lage und Größe in den Einheiten der Arbeitsfläche.
struct BoardItem: Codable, Hashable, Identifiable, Sendable {
    enum Kind: Codable, Hashable, Sendable {
        case photo(UUID)
        case note(String)
    }

    var id = UUID()
    var kind: Kind
    /// Mittelpunkt.
    var x: Double
    var y: Double
    var width: Double
    /// Drehung in Grad, im Uhrzeigersinn.
    var rotation = 0.0
    /// Reihenfolge der Ebenen; größer liegt weiter oben.
    var z = 0

    /// Breite durch Höhe: Aufnahmen im Kleinbildformat, Notizen als Querformat.
    var aspect: Double {
        switch kind {
        case .photo: 2.0 / 3.0
        case .note: 1.6
        }
    }

    var height: Double { width / aspect }

    var shotID: UUID? {
        if case .photo(let id) = kind { return id }
        return nil
    }

    /// Das achsparallele Rechteck ohne Drehung, für Ausrichtungshilfen.
    var frame: CGRect { CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height) }

    /// Ob ein Punkt der Arbeitsfläche auf dem Stück liegt; die Drehung zählt mit.
    func contains(_ point: CGPoint) -> Bool {
        let angle = -rotation * .pi / 180
        let dx = Double(point.x) - x
        let dy = Double(point.y) - y
        let localX = dx * cos(angle) - dy * sin(angle)
        let localY = dx * sin(angle) + dy * cos(angle)
        return abs(localX) <= width / 2 && abs(localY) <= height / 2
    }
}

/// Ein Strich mit Stift oder Finger. Punkte als x0, y0, x1, y1 … in den Einheiten der Arbeitsfläche.
struct InkStroke: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var points: [Double]
    var width: Double
    var red: Bool
}

/// Ein Board: Aufnahmen, Notizen und Striche auf einer freien Fläche. Die Aufnahmen selbst bleiben unberührt;
/// das Board merkt sich nur, welche wo liegt.
struct Board: Codable, Hashable, Identifiable, Sendable {
    static let photoWidth = 220.0
    static let noteWidth = 200.0
    static let minimumWidth = 48.0
    static let maximumWidth = 2400.0

    var id = UUID()
    var name: String
    var createdAt = Date()
    var items: [BoardItem] = []
    var strokes: [InkStroke] = []
    var grid = false

    /// Die Stücke von unten nach oben.
    var ordered: [BoardItem] { items.sorted { $0.z != $1.z ? $0.z < $1.z : $0.id.uuidString < $1.id.uuidString } }

    private var top: Int { (items.map(\.z).max() ?? 0) + 1 }

    @discardableResult
    mutating func addPhoto(_ shot: UUID, at point: CGPoint) -> UUID {
        let item = BoardItem(kind: .photo(shot), x: Double(point.x), y: Double(point.y), width: Self.photoWidth, z: top)
        items.append(item)
        return item.id
    }

    @discardableResult
    mutating func addNote(_ text: String, at point: CGPoint) -> UUID {
        let item = BoardItem(kind: .note(text), x: Double(point.x), y: Double(point.y), width: Self.noteWidth, z: top)
        items.append(item)
        return item.id
    }

    mutating func update(_ id: UUID, _ body: (inout BoardItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        body(&items[index])
        items[index].width = min(max(items[index].width, Self.minimumWidth), Self.maximumWidth)
    }

    mutating func remove(_ id: UUID) { items.removeAll { $0.id == id } }

    mutating func bringToFront(_ id: UUID) {
        let z = top
        update(id) { $0.z = z }
    }

    mutating func sendToBack(_ id: UUID) {
        let z = (items.map(\.z).min() ?? 0) - 1
        update(id) { $0.z = z }
    }

    /// Das oberste Stück an einer Stelle.
    func item(at point: CGPoint) -> BoardItem? { ordered.last { $0.contains(point) } }

    /// Die Fläche, die alle Stücke und Striche umschließt.
    var bounds: CGRect? {
        var rect: CGRect?
        func include(_ other: CGRect) { rect = rect.map { $0.union(other) } ?? other }
        for item in items {
            // Gedreht braucht ein Stück mehr Platz: sicher ist der Kreis um seine Diagonale.
            let radius = (item.width * item.width + item.height * item.height).squareRoot() / 2
            include(item.rotation == 0 ? item.frame : CGRect(x: item.x - radius, y: item.y - radius, width: radius * 2, height: radius * 2))
        }
        for stroke in strokes {
            for index in stride(from: 0, to: stroke.points.count - 1, by: 2) {
                include(CGRect(x: stroke.points[index] - stroke.width, y: stroke.points[index + 1] - stroke.width,
                               width: stroke.width * 2, height: stroke.width * 2))
            }
        }
        return rect
    }
}

enum BoardMath {
    /// Hilfslinie beim Ausrichten.
    struct Guide: Hashable {
        var vertical: Bool
        var position: Double
    }

    static let gridStep = 40.0

    /// Richtet ein bewegtes Stück an Kanten und Mitten der anderen aus, wenn es ihnen nah genug kommt.
    /// Mit Raster rastet sonst der Mittelpunkt ein.
    static func snap(_ item: BoardItem, among others: [BoardItem], threshold: Double, grid: Bool) -> (x: Double, y: Double, guides: [Guide]) {
        func axis(own: [Double], targets: [Double]) -> (shift: Double, line: Double)? {
            var best: (shift: Double, line: Double)?
            for value in own {
                for target in targets where abs(target - value) <= threshold {
                    if best == nil || abs(target - value) < abs(best!.shift) { best = (target - value, target) }
                }
            }
            return best
        }
        let frame = item.frame
        let rivals = others.filter { $0.id != item.id }.map(\.frame)
        var x = item.x
        var y = item.y
        var guides: [Guide] = []
        // Mitte vor Kante: Passen mehrere gleich gut, gilt die Mitte.
        if let hit = axis(own: [frame.midX, frame.minX, frame.maxX], targets: rivals.flatMap { [$0.midX, $0.minX, $0.maxX] }.map(Double.init)) {
            x += hit.shift
            guides.append(Guide(vertical: true, position: hit.line))
        } else if grid {
            x = (x / gridStep).rounded() * gridStep
        }
        if let hit = axis(own: [frame.midY, frame.minY, frame.maxY], targets: rivals.flatMap { [$0.midY, $0.minY, $0.maxY] }.map(Double.init)) {
            y += hit.shift
            guides.append(Guide(vertical: false, position: hit.line))
        } else if grid {
            y = (y / gridStep).rounded() * gridStep
        }
        return (x, y, guides)
    }

    /// Größe und Drehung aus dem Griff an der Ecke: Abstand zur Mitte bestimmt die Größe, der Winkel die Drehung.
    static func resize(_ item: BoardItem, handleFrom start: CGPoint, to now: CGPoint) -> (width: Double, rotation: Double) {
        let startDX = Double(start.x) - item.x
        let startDY = Double(start.y) - item.y
        let nowDX = Double(now.x) - item.x
        let nowDY = Double(now.y) - item.y
        let startLength = max((startDX * startDX + startDY * startDY).squareRoot(), 1)
        let nowLength = (nowDX * nowDX + nowDY * nowDY).squareRoot()
        let turn = (atan2(nowDY, nowDX) - atan2(startDY, startDX)) * 180 / .pi
        var rotation = item.rotation + turn
        // Nahe der Geraden rastet die Drehung ein.
        let nearest = (rotation / 90).rounded() * 90
        if abs(rotation - nearest) < 3 { rotation = nearest }
        let width = min(max(item.width * nowLength / startLength, Board.minimumWidth), Board.maximumWidth)
        return (width, rotation)
    }
}

/// Verlauf eines Boards für Rückgängig und Wiederholen.
struct BoardHistory: Sendable {
    static let limit = 80
    private(set) var states: [Board]
    private(set) var index = 0

    init(_ board: Board) { states = [board] }

    var current: Board { states[index] }
    var canUndo: Bool { index > 0 }
    var canRedo: Bool { index < states.count - 1 }

    /// Hält einen neuen Stand fest. Was nach einem Rückschritt noch folgte, entfällt.
    mutating func push(_ board: Board) {
        guard board != current else { return }
        states = Array(states.prefix(index + 1)) + [board]
        if states.count > Self.limit { states.removeFirst(states.count - Self.limit) }
        index = states.count - 1
    }

    mutating func undo() -> Board? {
        guard canUndo else { return nil }
        index -= 1
        return current
    }

    mutating func redo() -> Board? {
        guard canRedo else { return nil }
        index += 1
        return current
    }
}
