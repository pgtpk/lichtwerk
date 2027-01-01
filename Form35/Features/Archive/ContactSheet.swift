import SwiftUI

/// Der Kontaktbogen: die Aufnahmen als Filmstreifen, wie Negative in ihrer Hülle.
/// Ein neuer Streifen beginnt mit jedem Tag und jedem Filmwechsel; jeder Streifen fasst sechs Bilder.
enum ContactSheet {
    static let framesPerStrip = 6

    struct Strip: Identifiable {
        let id: UUID
        let filmID: String
        let date: Date
        /// Erster Streifen eines Films an einem Tag; nur er trägt Datum und Filmname groß am Rand.
        let opensGroup: Bool
        let frames: [ShotRecord]
    }

    /// Ordnet die Aufnahmen in Streifen. Die jüngste Gruppe steht oben; innerhalb einer Gruppe läuft die Zeit
    /// von links nach rechts und von oben nach unten, wie auf dem Film.
    static func strips(_ shots: [ShotRecord], calendar: Calendar = .current) -> [Strip] {
        var groups: [[ShotRecord]] = []
        for shot in shots.sorted(by: { $0.capturedAt < $1.capturedAt }) {
            if let last = groups.last?.last, last.filmID == shot.filmID,
               calendar.isDate(last.capturedAt, inSameDayAs: shot.capturedAt) {
                groups[groups.count - 1].append(shot)
            } else {
                groups.append([shot])
            }
        }
        var result: [Strip] = []
        for group in groups.reversed() {
            for start in stride(from: 0, to: group.count, by: framesPerStrip) {
                let frames = Array(group[start..<min(start + framesPerStrip, group.count)])
                guard let first = frames.first else { continue }
                result.append(Strip(id: first.id, filmID: first.filmID, date: first.capturedAt, opensGroup: start == 0, frames: frames))
            }
        }
        return result
    }

    /// Der Streifen, auf dem eine Aufnahme liegt.
    static func stripID(of shot: UUID?, in strips: [Strip]) -> UUID? {
        guard let shot else { return nil }
        return strips.first { strip in strip.frames.contains { $0.id == shot } }?.id
    }
}

/// Ein Filmstreifen mit Perforation, Randbeschriftung und bis zu sechs Bildern im vollen Kleinbildformat.
struct ContactStrip: View {
    let strip: ContactSheet.Strip
    let filmName: String
    let current: UUID?
    let selecting: Bool
    let picked: Set<UUID>
    let onTap: (ShotRecord) -> Void
    let onHold: (ShotRecord) -> Void

    @Environment(\.theme) private var theme

    private static let film = Color(hex: 0x0B0B0A)

    var body: some View {
        VStack(spacing: 0) {
            Perforation(hole: theme.body)
                .frame(height: 9)
            HStack(spacing: Spacing.xs) {
                Text(filmName)
                Spacer(minLength: 0)
                if strip.opensGroup {
                    Text(strip.date.formatted(.dateTime.day().month(.abbreviated).year()))
                }
            }
            .font(.system(size: 8, weight: .semibold).monospacedDigit())
            .tracking(1)
            .foregroundStyle(Palette.amber.opacity(0.85))
            .lineLimit(1)
            .frame(height: 13)
            .padding(.horizontal, 7)

            HStack(spacing: 3) {
                ForEach(0..<ContactSheet.framesPerStrip, id: \.self) { slot in
                    if slot < strip.frames.count {
                        frame(strip.frames[slot])
                    } else {
                        Color.clear.aspectRatio(2.0 / 3.0, contentMode: .fit)
                    }
                }
            }
            .padding(.horizontal, 6)

            HStack(spacing: 3) {
                ForEach(0..<ContactSheet.framesPerStrip, id: \.self) { slot in
                    Text(slot < strip.frames.count ? String(format: "%02d", strip.frames[slot].frameNumber) : "")
                        .frame(maxWidth: .infinity)
                }
            }
            .font(.system(size: 8, weight: .semibold).monospacedDigit())
            .foregroundStyle(Palette.amber.opacity(0.85))
            .frame(height: 13)
            .padding(.horizontal, 6)
            Perforation(hole: theme.body)
                .frame(height: 9)
        }
        .background(Self.film)
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
    }

    private func frame(_ shot: ShotRecord) -> some View {
        let isPicked = picked.contains(shot.id)
        return Color(hex: 0x1A1A19)
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay { DevelopedImage(shot: shot, maxLongSide: 300, fill: true) }
            .clipped()
            .overlay {
                // Beim Auswählen tritt zurück, was nicht gewählt ist.
                Color.black.opacity(selecting && !isPicked ? 0.5 : 0)
            }
            .overlay {
                if shot.id == current, !selecting {
                    Rectangle().strokeBorder(Palette.ivory, lineWidth: 1)
                }
            }
            .overlay {
                if shot.favorite { GreaseMark() }
            }
            .overlay(alignment: .topTrailing) {
                if isPicked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .heavy))
                        .foregroundStyle(Palette.ivory)
                        .frame(width: 16, height: 16)
                        .background(Palette.signalRed)
                        .clipShape(Circle())
                        .padding(3)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { onTap(shot) }
            .onLongPressGesture(minimumDuration: 0.35) { onHold(shot) }
            .animation(Motion.quick, value: isPicked)
            .animation(Motion.quick, value: selecting)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Aufnahme \(shot.frameNumber)\(shot.favorite ? ", Favorit" : "")")
            .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
    }
}

/// Favoriten sind eingekreist wie mit dem Fettstift auf dem Kontaktbogen.
private struct GreaseMark: View {
    var body: some View {
        Ellipse()
            .stroke(Palette.signalRed, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .padding(-2)
            .rotationEffect(.degrees(-7))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Die Lochreihe am Rand des Films.
private struct Perforation: View {
    let hole: Color

    var body: some View {
        Canvas { context, size in
            let width: CGFloat = 5
            let height: CGFloat = 3.5
            let pitch: CGFloat = 9.5
            var x: CGFloat = 4
            while x + width <= size.width - 2 {
                let rect = CGRect(x: x, y: (size.height - height) / 2, width: width, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(hole))
                x += pitch
            }
        }
        .accessibilityHidden(true)
    }
}
