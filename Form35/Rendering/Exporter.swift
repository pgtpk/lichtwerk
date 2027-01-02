import CoreGraphics
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

enum ExportFormat: String, CaseIterable, Identifiable, Sendable {
    case heif, jpeg

    var id: String { rawValue }
    var title: String { self == .heif ? "HEIF" : "JPEG" }
    var fileExtension: String { self == .heif ? "heic" : "jpg" }
    var typeIdentifier: String { self == .heif ? UTType.heic.identifier : UTType.jpeg.identifier }
}

enum ExportError: LocalizedError {
    case encodingFailed

    var errorDescription: String? { "Der Export ist fehlgeschlagen. Die Aufnahme ist unverändert vorhanden." }
}

/// Schreibt entwickelte Bilder als Datei. Reale Aufnahmewerte stehen in den üblichen EXIF-Feldern,
/// die simulierten Filmwerte getrennt davon im Kommentarfeld. Ortsdaten erfasst die App nicht.
enum Exporter {
    static func fileName(shot: ShotRecord, roll: Roll?, format: ExportFormat) -> String {
        String(format: "form35-r%03d-%02d.%@", roll?.number ?? 0, shot.frameNumber, format.fileExtension)
    }

    /// Name des beigelegten Originals: wie die entwickelte Datei, mit dem Zusatz „original“.
    static func originalFileName(shot: ShotRecord, roll: Roll?) -> String {
        let fileExtension = (shot.originalFile as NSString).pathExtension
        return String(format: "form35-r%03d-%02d-original.%@", roll?.number ?? 0, shot.frameNumber, fileExtension.isEmpty ? "heic" : fileExtension)
    }

    static func metadata(shot: ShotRecord, film: FilmProfile, lens: LensProfile) -> [CFString: Any] {
        var exif: [CFString: Any] = [
            kCGImagePropertyExifFocalLenIn35mmFilm: shot.focalLength,
            kCGImagePropertyExifUserComment: simulatedDescription(shot: shot, film: film, lens: lens)
        ]
        if let iso = shot.iso { exif[kCGImagePropertyExifISOSpeedRatings] = [Int(iso.rounded())] }
        if let time = shot.exposureTime { exif[kCGImagePropertyExifExposureTime] = time }
        exif[kCGImagePropertyExifExposureBiasValue] = shot.exposureBias
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        exif[kCGImagePropertyExifDateTimeOriginal] = formatter.string(from: shot.capturedAt)
        return [
            kCGImagePropertyExifDictionary: exif,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFSoftware: "form35"] as [CFString: Any]
        ]
    }

    /// Die simulierten Werte als lesbarer Text, klar als Simulation gekennzeichnet.
    static func simulatedDescription(shot: ShotRecord, film: FilmProfile, lens: LensProfile) -> String {
        var parts = [
            "form35 Simulation",
            "Film \(film.name) (Nennwert ISO \(film.iso))",
            "Objektivprofil \(lens.name)"
        ]
        if film.isMonochrome { parts.append("Filter \(shot.settings.filter.title)") }
        if shot.settings.push != 0 { parts.append("Push \(ExposureFormat.stops(shot.settings.push))") }
        parts.append("Korn-Seed \(shot.seed)")
        return parts.joined(separator: "; ")
    }

    static func data(image: CGImage, format: ExportFormat, metadata: [CFString: Any]) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, format.typeIdentifier as CFString, 1, nil) else {
            throw ExportError.encodingFailed
        }
        var properties = metadata
        properties[kCGImageDestinationLossyCompressionQuality] = 0.93
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ExportError.encodingFailed }
        return data as Data
    }

    /// Schreibt den Ortsstempel unten links ins Bild. Geschieht nur beim Export und nur, wenn der Nutzer es eingeschaltet hat;
    /// das Original und die Entwicklung im Archiv bleiben ohne Stempel.
    static func stamp(_ image: CGImage, text: String) -> CGImage {
        let size = CGSize(width: image.width, height: image.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let stamped = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size))
            let fontSize = max(11, size.width * 0.022)
            let margin = fontSize * 1.4
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: fontSize, weight: .medium),
                .foregroundColor: UIColor(red: 0xEF / 255, green: 0xEC / 255, blue: 0xE3 / 255, alpha: 0.92)
            ]
            let string = text as NSString
            let bounds = string.size(withAttributes: attributes)
            let plate = CGRect(
                x: margin, y: size.height - margin - bounds.height - fontSize * 0.5,
                width: bounds.width + fontSize, height: bounds.height + fontSize * 0.5
            )
            UIColor(red: 0x10 / 255, green: 0x11 / 255, blue: 0x10 / 255, alpha: 0.5).setFill()
            UIBezierPath(roundedRect: plate, cornerRadius: fontSize * 0.4).fill()
            string.draw(at: CGPoint(x: plate.minX + fontSize * 0.5, y: plate.minY + fontSize * 0.25), withAttributes: attributes)
        }
        return stamped.cgImage ?? image
    }

    /// Legt die Datei im temporären Ordner ab, bereit für das Share Sheet.
    static func writeTemporary(_ data: Data, name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("form35-export", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }
}

/// Zeichnet den Kontaktbogen einer Rolle als JPEG oder PDF.
enum ContactSheetRenderer {
    struct Frame: @unchecked Sendable {
        let number: Int
        let image: CGImage
        let favorite: Bool
        let caption: String
    }

    private static let columns = 6
    private static let cell = CGSize(width: 240, height: 360)
    private static let gap: CGFloat = 10
    private static let margin: CGFloat = 60
    private static let header: CGFloat = 70
    private static let footer: CGFloat = 44

    static func size(frameCount: Int) -> CGSize {
        let rows = CGFloat(max(1, Int((Double(frameCount) / Double(columns)).rounded(.up))))
        return CGSize(
            width: margin * 2 + CGFloat(columns) * cell.width + CGFloat(columns - 1) * gap,
            height: margin * 2 + header + rows * (cell.height + footer)
        )
    }

    static func jpeg(title: String, frames: [Frame]) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size(frameCount: frames.count), format: format)
        return renderer.jpegData(withCompressionQuality: 0.92) { _ in draw(title: title, frames: frames) }
    }

    static func pdf(title: String, frames: [Frame]) -> Data {
        let bounds = CGRect(origin: .zero, size: size(frameCount: frames.count))
        return UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            context.beginPage()
            draw(title: title, frames: frames)
        }
    }

    private static func draw(title: String, frames: [Frame]) {
        let paper = UIColor(red: 0xE9 / 255, green: 0xE4 / 255, blue: 0xD8 / 255, alpha: 1)
        let carbon = UIColor(red: 0x10 / 255, green: 0x11 / 255, blue: 0x10 / 255, alpha: 1)
        let brass = UIColor(red: 0xAE / 255, green: 0x94 / 255, blue: 0x64 / 255, alpha: 1)
        let red = UIColor(red: 0xC5 / 255, green: 0x2B / 255, blue: 0x23 / 255, alpha: 1)

        paper.setFill()
        UIRectFill(CGRect(origin: .zero, size: size(frameCount: frames.count)))
        (title as NSString).draw(
            at: CGPoint(x: margin, y: margin),
            withAttributes: [.font: UIFont.systemFont(ofSize: 26, weight: .semibold), .foregroundColor: carbon]
        )
        for (index, frame) in frames.enumerated() {
            let x = margin + CGFloat(index % columns) * (cell.width + gap)
            let y = margin + header + CGFloat(index / columns) * (cell.height + footer)
            let rect = CGRect(origin: CGPoint(x: x, y: y), size: cell)
            carbon.setFill()
            UIRectFill(rect.insetBy(dx: -5, dy: -5).union(CGRect(x: x - 5, y: y + cell.height, width: cell.width + 10, height: 30)))
            UIImage(cgImage: frame.image).draw(in: rect)
            (String(format: "%02d  ", frame.number) + frame.caption as NSString).draw(
                at: CGPoint(x: x + 2, y: y + cell.height + 6),
                withAttributes: [.font: UIFont.monospacedDigitSystemFont(ofSize: 15, weight: .semibold), .foregroundColor: brass]
            )
            if frame.favorite {
                red.setStroke()
                let circle = UIBezierPath(ovalIn: rect.insetBy(dx: -2, dy: -2))
                circle.lineWidth = 4
                circle.stroke()
            }
        }
    }
}
