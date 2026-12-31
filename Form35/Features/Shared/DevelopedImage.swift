import SwiftUI

/// Zeigt eine Aufnahme entwickelt, in der gewünschten Größe. Lädt im Hintergrund und merkt sich das Ergebnis.
struct DevelopedImage: View {
    let shot: ShotRecord
    let maxLongSide: Int
    var fill = false

    @Environment(AppModel.self) private var app
    @State private var image: CGImage?
    @State private var failed = false

    private var key: String { ThumbnailCache.key(shot, size: maxLongSide) }

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: fill ? .fill : .fit)
                    .transition(.opacity)
            } else if failed {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(Palette.silver)
                    .accessibilityLabel("Die Aufnahme ließ sich nicht entwickeln")
            } else {
                Color(hex: 0x1A1A19)
            }
        }
        .task(id: key) {
            if let cached = app.thumbnails.image(for: key) {
                image = cached
                return
            }
            guard let developer = app.developer else {
                failed = true
                return
            }
            let result = await developer.image(for: shot, maxLongSide: maxLongSide)?.cgImage
            guard !Task.isCancelled else { return }
            if let result {
                app.thumbnails.store(result, for: key)
                withAnimation(Motion.fade) { image = result }
            } else {
                failed = true
            }
        }
    }
}

/// Eine Datei für das Share Sheet.
struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

/// Das Share Sheet von iOS: Sichern in Fotos, AirDrop, Dateien und andere Apps.
struct ActivitySheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Überschrift eines Abschnitts.
struct SectionLabel: View {
    let text: String
    @Environment(\.theme) private var theme

    var body: some View {
        Text(text)
            .font(Typography.label)
            .foregroundStyle(theme.dim)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Schaltfläche in voller Breite.
struct WideButton: View {
    let title: String
    var prominent = true
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: prominent ? .semibold : .medium))
                .foregroundStyle(prominent ? theme.body : theme.ink)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(prominent ? theme.ink : theme.fill)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressScale())
    }
}

/// Auswahl aus mehreren Kapseln, etwa Farbfilter.
struct ChipPicker<Value: Hashable & Identifiable>: View {
    let options: [Value]
    let title: (Value) -> String
    let selection: Value
    let select: (Value) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.xs) {
                ForEach(options) { option in
                    let selected = option == selection
                    Button {
                        withAnimation(Motion.quick) { select(option) }
                    } label: {
                        Text(title(option))
                            .font(Typography.control)
                            .foregroundStyle(selected ? theme.body : theme.dim)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 38)
                            .background(selected ? theme.ink : theme.fill)
                            .clipShape(Capsule())
                            .frame(minHeight: Spacing.touch)
                    }
                    .buttonStyle(PressScale())
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }
}
