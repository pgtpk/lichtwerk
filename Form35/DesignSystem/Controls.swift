import SwiftUI

/// Griff über der Bedienzone: öffnet die Einstellungen.
struct Grabber: View {
    @Environment(\.theme) private var theme

    var body: some View {
        Capsule()
            .fill(theme.dim.opacity(0.55))
            .frame(width: 36, height: 4)
            .frame(maxWidth: .infinity, minHeight: 18)
            .contentShape(Rectangle())
    }
}

/// Kreisförmiger Auslöser. Meldet Drücken und Loslassen getrennt, damit eine Serie läuft, solange er gehalten wird.
/// In der Serie ist die Scheibe rot.
struct ShutterButton: View {
    var series = false
    let onDown: () -> Void
    let onUp: () -> Void
    @Environment(\.theme) private var theme
    @State private var pressed = false

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(theme.ink, lineWidth: 2)
                .frame(width: 74, height: 74)
            Circle()
                .fill(series ? Palette.signalRed : theme.ink)
                .frame(width: 60, height: 60)
                .scaleEffect(pressed ? 0.86 : 1)
        }
        .animation(Motion.quick, value: pressed)
        .animation(Motion.quick, value: series)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !pressed else { return }
                    pressed = true
                    onDown()
                }
                .onEnded { _ in
                    pressed = false
                    onUp()
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(series ? "Auslösen, Serie" : "Auslösen")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            onDown()
            onUp()
        }
    }
}

/// Quadratische Nebentaste (Archiv, Vollbild).
struct SideButton<Content: View>: View {
    let label: String
    let action: () -> Void
    @ViewBuilder var content: Content
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            content
                .frame(width: 48, height: 48)
                .background(theme.fill)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.line))
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(label)
    }
}

struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}

/// Belichtungsmesser: Skala von −2 bis +2 mit Zeiger. Rot nur außerhalb der Skala.
struct MeterView: View {
    let offset: Double
    @Environment(\.theme) private var theme

    var body: some View {
        Canvas { context, size in
            let span = 4.4
            func x(_ value: Double) -> CGFloat { (value + span / 2) / span * size.width }
            for step in -4...4 {
                let value = Double(step) / 2
                let major = step % 2 == 0
                let height: CGFloat = major ? 9 : 4
                let rect = CGRect(x: x(value) - 0.5, y: size.height - height, width: 1, height: height)
                context.fill(Path(rect), with: .color(major ? theme.ink : theme.dim.opacity(0.7)))
            }
            let clamped = min(max(offset, -span / 2), span / 2)
            let needle = CGRect(x: x(clamped) - 1, y: 0, width: 2, height: size.height)
            context.fill(Path(roundedRect: needle, cornerRadius: 1), with: .color(abs(offset) > span / 2 ? Palette.signalRed : theme.ink))
        }
        .frame(width: 72, height: 12)
        .animation(Motion.quick, value: offset)
        .accessibilityLabel("Belichtungsmesser")
        .accessibilityValue(ExposureFormat.stops(offset) + " Blendenstufen")
    }
}

/// Zweiteiliger Umschalter.
struct Segmented<Value: Hashable & Identifiable>: View {
    let options: [Value]
    let title: (Value) -> String
    @Binding var selection: Value
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options) { option in
                let selected = option == selection
                Button {
                    withAnimation(Motion.quick) { selection = option }
                } label: {
                    Text(title(option))
                        .font(Typography.control)
                        .foregroundStyle(selected ? theme.body : theme.dim)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(selected ? theme.ink : .clear)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(PressScale())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(theme.fill)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Ein-Aus-Schalter als Kapsel.
struct ChipToggle: View {
    let title: String
    @Binding var isOn: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        Button {
            withAnimation(Motion.quick) { isOn.toggle() }
        } label: {
            Text(title)
                .font(Typography.control)
                .foregroundStyle(isOn ? theme.body : theme.dim)
                .padding(.horizontal, 14)
                .frame(minHeight: 38)
                .background(isOn ? theme.ink : theme.fill)
                .clipShape(Capsule())
                .frame(minHeight: Spacing.touch)
        }
        .buttonStyle(PressScale())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Einstellrad mit Rastung: waagerecht wischen, der Wert unter der Marke gilt.
struct Dial: View {
    let labels: [String]
    @Binding var selection: Int?
    @Environment(\.theme) private var theme
    private let itemWidth: CGFloat = 56

    var body: some View {
        GeometryReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(labels.indices, id: \.self) { index in
                        VStack(spacing: 5) {
                            Rectangle()
                                .fill(theme.dim.opacity(0.6))
                                .frame(width: 1, height: 7)
                            Text(labels[index])
                                .font(.system(size: 13, weight: selection == index ? .semibold : .medium).monospacedDigit())
                                .foregroundStyle(selection == index ? theme.ink : theme.dim)
                        }
                        .frame(width: itemWidth, height: proxy.size.height)
                        .id(index)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $selection, anchor: .center)
            .contentMargins(.horizontal, max(0, (proxy.size.width - itemWidth) / 2), for: .scrollContent)
        }
        .frame(height: 50)
        .background(theme.fill)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Palette.brass)
                .frame(width: 2, height: 10)
        }
    }
}

/// Die Skala eines Werts: ein Band aus Stufen, der gewählte Wert steht in der Mitte über der Marke.
struct ValueScale: View {
    let title: String
    let labels: [String]
    /// Stelle auf der Skala; zwischen zwei Stufen, solange der Finger zieht.
    let position: CGFloat
    let tint: Color

    /// Abstand zweier Stufen.
    var cell: CGFloat = 50

    var body: some View {
        GeometryReader { proxy in
            let mid = proxy.size.width / 2
            let center = Int(position.rounded())
            let last = max(0, min(labels.count - 1, center + 4))
            let range = min(max(0, center - 4), last)...last
            ZStack {
                ForEach(Array(range), id: \.self) { index in
                    if labels.indices.contains(index) {
                        let distance = CGFloat(index) - position
                        let selected = index == center
                        Text(labels[index])
                            .font(.system(size: 15, weight: selected ? .semibold : .medium).monospacedDigit())
                            .foregroundStyle(selected ? tint : Palette.ivory)
                            .opacity(Double(max(0, 1 - abs(distance) * 0.28)))
                            .scaleEffect(selected ? 1.1 : 1)
                            .lineLimit(1)
                            .fixedSize()
                            .position(x: mid + distance * cell, y: proxy.size.height / 2 + 4)
                    }
                }
                Text(title.uppercased())
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(1)
                    .foregroundStyle(Palette.ivory.opacity(0.55))
                    .position(x: mid, y: 9)
                Capsule()
                    .fill(tint)
                    .frame(width: 14, height: 2)
                    .position(x: mid, y: proxy.size.height - 5)
            }
        }
        .frame(height: 54)
        .background(Palette.carbon.opacity(0.66))
        .mask {
            LinearGradient(
                stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.16),
                        .init(color: .black, location: 0.84), .init(color: .clear, location: 1)],
                startPoint: .leading, endPoint: .trailing
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityHidden(true)
    }
}
