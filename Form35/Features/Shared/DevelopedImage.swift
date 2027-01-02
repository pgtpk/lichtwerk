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
            // Erst die Platte: Dort liegt das Bild, wenn es schon einmal entwickelt wurde.
            let shot = shot
            let size = maxLongSide
            let stored = await Task.detached(priority: .userInitiated) {
                ThumbnailStore.read(shot, size: size).map(SendableImage.init(cgImage:))
            }.value
            guard !Task.isCancelled else { return }
            if let stored {
                app.thumbnails.store(stored.cgImage, for: key)
                image = stored.cgImage
                return
            }
            // Liegt das Original nur in iCloud, genügt für die Übersicht die Vorschau von dort.
            if size <= ThumbnailStore.maximumSize, !app.isOriginalLocal(shot), let preview = await ThumbnailStore.readPreview(shot) {
                guard !Task.isCancelled else { return }
                app.thumbnails.store(preview.cgImage, for: key)
                withAnimation(Motion.fade) { image = preview.cgImage }
                return
            }
            guard let developer = app.developer else {
                failed = true
                return
            }
            let result = await developer.image(for: shot, maxLongSide: maxLongSide)
            guard !Task.isCancelled else { return }
            if let result {
                app.thumbnails.store(result.cgImage, for: key)
                withAnimation(Motion.fade) { image = result.cgImage }
                Task.detached(priority: .utility) {
                    ThumbnailStore.write(result.cgImage, shot: shot, size: size)
                    if size == ThumbnailStore.previewSize { ThumbnailStore.writePreview(result.cgImage, shot: shot) }
                }
            } else {
                failed = true
            }
        }
    }
}

/// Eine Datei für das Share Sheet.
struct ShareItem: Identifiable {
    let id = UUID()
    let urls: [URL]

    init(url: URL) { urls = [url] }
    init(urls: [URL]) { self.urls = urls }
}

/// Das Share Sheet von iOS: Sichern in Fotos, AirDrop, Dateien und andere Apps.
struct ActivitySheet: UIViewControllerRepresentable {
    let urls: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: urls, applicationActivities: nil)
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

/// Ein Bild zum Zoomen: zwei Finger vergrößern, Doppeltipp springt zwischen ganzem Bild und Detail.
/// Ein einfacher Tipp wird nach außen gemeldet.
struct ZoomableImage: UIViewRepresentable {
    let image: CGImage
    var onTap: () -> Void
    var onZoomChange: (Bool) -> Void
    /// Das Bild wurde mit zwei Fingern unter seine Größe zusammengezogen.
    var onPinchClose: () -> Void = {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onTap: onTap, onZoomChange: onZoomChange)
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 8
        scroll.bouncesZoom = true
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.backgroundColor = .black

        let imageView = context.coordinator.imageView
        imageView.contentMode = .scaleAspectFit
        imageView.frame = scroll.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = "Aufnahme"
        scroll.addSubview(imageView)

        let double = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        double.numberOfTapsRequired = 2
        let single = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.singleTap))
        single.require(toFail: double)
        scroll.addGestureRecognizer(double)
        scroll.addGestureRecognizer(single)
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onTap = onTap
        coordinator.onZoomChange = onZoomChange
        coordinator.onPinchClose = onPinchClose
        if coordinator.current !== image {
            coordinator.current = image
            coordinator.imageView.image = UIImage(cgImage: image)
            scroll.setZoomScale(1, animated: false)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate {
        let imageView = UIImageView()
        var current: CGImage?
        var onTap: () -> Void
        var onZoomChange: (Bool) -> Void
        var onPinchClose: () -> Void = {}
        private var pinchedSmall = false

        init(onTap: @escaping () -> Void, onZoomChange: @escaping (Bool) -> Void) {
            self.onTap = onTap
            self.onZoomChange = onZoomChange
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            onZoomChange(scrollView.zoomScale > 1.01)
            // Schließt, sobald das Bild deutlich zusammengezogen ist, nicht erst beim Loslassen.
            if scrollView.isZooming, scrollView.zoomScale < 0.8, !pinchedSmall {
                pinchedSmall = true
                onPinchClose()
            }
        }

        func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
            pinchedSmall = false
        }

        @objc func singleTap() { onTap() }

        @objc func doubleTap(_ recognizer: UITapGestureRecognizer) {
            guard let scroll = recognizer.view as? UIScrollView else { return }
            if scroll.zoomScale > 1.01 {
                scroll.setZoomScale(1, animated: true)
            } else {
                let point = recognizer.location(in: imageView)
                let size = CGSize(width: scroll.bounds.width / 3, height: scroll.bounds.height / 3)
                scroll.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
            }
        }
    }
}

/// Ein Wackelbild: benachbarte Ansichten im Wechsel, hin und zurück. So wird der Raum ohne Brille sichtbar.
struct WiggleView: View {
    let frames: [CGImage]
    var interval = 0.14

    var body: some View {
        TimelineView(.periodic(from: .now, by: interval)) { context in
            let order = StereoMath.sweep(count: frames.count)
            if !order.isEmpty {
                let step = Int(context.date.timeIntervalSinceReferenceDate / interval) % order.count
                Image(decorative: frames[order[step]], scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            }
        }
        .accessibilityLabel("Räumliches Wackelbild aus \(frames.count) Ansichten")
    }
}
