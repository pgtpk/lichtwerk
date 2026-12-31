import SwiftUI

/// Der Kamerabildschirm: Sucher oben, Bedienzone unten, Technik-Panel per Wisch von unten.
/// Im Vollbild füllt das Livebild den Bildschirm; der Leuchtrahmen zeigt weiter den gespeicherten Ausschnitt.
struct ViewfinderScreen: View {
    @Binding var bodyKind: Theme.Kind

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL
    @State private var overlaysHidden = false
    @State private var panelOpen = false
    @State private var drag: CGFloat = 0
    @State private var showGrid = false
    @State private var peaking = false
    @State private var zebra = false
    @State private var dim = 0.45
    @State private var blackout = false

    private let controlsHeight: CGFloat = 224
    private let panelHeight: CGFloat = 500

    private var model: CameraModel { app.camera }
    private var fullscreen: Bool { app.fullscreen }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let insets = proxy.safeAreaInsets
            let viewfinderHeight = fullscreen ? size.height : size.width * 4 / 3
            let viewfinderTop = fullscreen ? 0 : insets.top + TabBar.height + Spacing.xs
            let travel = panelHeight + insets.bottom
            let panelOffset = panelOpen ? min(max(0, drag), travel) : max(0, travel + min(0, drag))

            ZStack(alignment: .top) {
                theme.body

                viewfinder
                    .frame(width: size.width, height: viewfinderHeight)
                    .offset(y: viewfinderTop)

                controls
                    .frame(height: controlsHeight)
                    .padding(.bottom, max(insets.bottom - 12, 0))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .environment(\.theme, fullscreen ? .overImage : theme)

                Color.black
                    .opacity(0.4 * (1 - panelOffset / travel))
                    .allowsHitTesting(panelOpen)
                    .onTapGesture { setPanel(false) }

                TechnicalPanel(
                    showGrid: $showGrid, peaking: $peaking, zebra: $zebra, dim: $dim,
                    bodyKind: $bodyKind, close: { setPanel(false) }
                )
                .padding(.bottom, insets.bottom)
                .frame(height: travel, alignment: .top)
                .background(theme.panel)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26, style: .continuous))
                .offset(y: panelOffset)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .simultaneousGesture(panelDrag(opening: false))
                .accessibilityHidden(!panelOpen)
            }
            .animation(Motion.settle, value: fullscreen)
            .animation(Motion.settle, value: model.focal)
        }
        .ignoresSafeArea()
    }

    // MARK: - Sucher

    private var previewState: PreviewState {
        PreviewState(
            film: app.library.film, lens: app.library.lens, filter: app.library.effectiveFilter,
            geometry: model.geometry, dim: dim, peaking: peaking, zebra: zebra
        )
    }

    private var viewfinder: some View {
        ZStack {
            ViewfinderView(
                renderer: app.renderer,
                isLive: model.phase == .running || model.phase == .starting,
                state: previewState,
                showOverlays: !overlaysHidden,
                showGrid: showGrid,
                onCapture: shoot
            )
            .onTapGesture {
                withAnimation(Motion.fade) { overlaysHidden.toggle() }
            }

            tags
                .opacity(overlaysHidden ? 0 : 1)
                .allowsHitTesting(false)

            Color.black
                .opacity(blackout ? 1 : 0)
                .allowsHitTesting(false)

            stateMessage
        }
    }

    private var tags: some View {
        VStack {
            HStack {
                TagLabel(text: filmText)
                Spacer()
                TagLabel(text: app.library.counterText)
            }
            Spacer()
            HStack {
                TagLabel(text: focalText)
                Spacer()
                if model.manualFocus { TagLabel(text: "MF") }
            }
        }
        .padding(Spacing.s)
        .padding(.top, fullscreen ? 50 : 0)
        .padding(.bottom, fullscreen ? controlsHeight + 12 : 0)
    }

    private var filmText: String {
        let library = app.library
        let filter = library.effectiveFilter
        return library.film.name + (filter == .neutral ? "" : " · " + filter.title)
    }

    private var focalText: String {
        if let megapixels = model.megapixels {
            return "\(model.focal.rawValue) mm · " + String(format: "%.1f MP", megapixels)
        }
        return "\(model.focal.rawValue) mm"
    }

    @ViewBuilder
    private var stateMessage: some View {
        switch model.phase {
        case .denied:
            VStack(spacing: Spacing.m) {
                Text("Form 35 braucht Zugriff auf die Kamera.")
                    .font(Typography.value)
                    .foregroundStyle(Palette.ivory)
                Button("Einstellungen öffnen") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .font(Typography.control)
                .foregroundStyle(Palette.carbon)
                .padding(.horizontal, 18)
                .frame(minHeight: Spacing.touch)
                .background(Palette.ivory)
                .clipShape(Capsule())
            }
            .padding(Spacing.l)
        case .unavailable(let message):
            Text(message)
                .font(Typography.value)
                .foregroundStyle(Palette.ivory)
                .multilineTextAlignment(.center)
                .padding(Spacing.l)
        default:
            if app.renderer == nil {
                Text("Metal steht auf diesem Gerät nicht zur Verfügung.")
                    .font(Typography.value)
                    .foregroundStyle(Palette.ivory)
                    .padding(Spacing.l)
            }
        }
    }

    // MARK: - Bedienzone

    private var lastReviewable: ShotRecord? {
        RollLogic.canReview(active: app.library.activeRoll) ? app.library.developedShots.last : nil
    }

    private var controls: some View {
        VStack(spacing: 0) {
            Button { setPanel(true) } label: { Grabber() }
                .accessibilityLabel("Technische Einstellungen einblenden")

            Button { setPanel(true) } label: {
                ControlSummary(
                    duration: model.reading.duration, iso: model.reading.iso,
                    offset: model.meterOffset, mode: model.mode
                )
                .frame(height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Belichtung")
            .accessibilityValue("\(ExposureFormat.shutter(model.reading.duration)), ISO \(ExposureFormat.iso(model.reading.iso)), \(model.mode.title)")

            FocalPicker(selection: Binding(get: { model.focal }, set: { model.focal = $0 }))
                .frame(height: Spacing.touch)

            HStack {
                SideButton(label: "Letzte Aufnahme im Archiv", action: openLast) {
                    if let shot = lastReviewable {
                        DevelopedImage(shot: shot, maxLongSide: 160, fill: true)
                    }
                }
                Spacer()
                ShutterButton(action: shoot)
                Spacer()
                SideButton(label: fullscreen ? "Vollbild beenden" : "Vollbildsucher", action: { app.fullscreen.toggle() }) {
                    Image(systemName: fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(fullscreen ? Palette.ivory : theme.ink)
                }
            }
            .padding(.horizontal, 44)
            .frame(maxHeight: .infinity)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(panelDrag(opening: true))
    }

    // MARK: - Aktionen

    private func shoot() {
        guard app.tab == .camera, model.phase == .running, !model.isCapturing else { return }
        blackout = true
        withAnimation(.easeOut(duration: 0.22).delay(0.06)) { blackout = false }
        Task { await model.capture() }
    }

    private func openLast() {
        if !RollLogic.canReview(active: app.library.activeRoll) {
            app.library.notice = "Purist: keine Bildkontrolle vor der Entwicklung."
        } else if let shot = lastReviewable {
            withAnimation(Motion.settle) { app.openInArchive(shot) }
        }
    }

    private func setPanel(_ open: Bool) {
        withAnimation(Motion.settle) {
            panelOpen = open
            drag = 0
        }
    }

    /// Das Panel folgt dem Finger und rastet beim Loslassen ein.
    private func panelDrag(opening: Bool) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let y = value.translation.height
                // Nur senkrechte Bewegungen zählen, damit Einstellrad und Regler ungestört bleiben.
                guard abs(y) > abs(value.translation.width) else { return }
                let towardsTarget = opening ? (y < 0) : (y > 0)
                if towardsTarget { drag = y }
            }
            .onEnded { value in
                guard drag != 0 else { return }
                let y = value.predictedEndTranslation.height
                if opening {
                    setPanel(y < -80)
                } else {
                    setPanel(!(y > 100))
                }
            }
    }
}

/// Kompakte Wertezeile unter dem Sucher: Zeit, ISO, Belichtungsmesser, Modus.
private struct ControlSummary: View {
    let duration: Double
    let iso: Float
    let offset: Double
    let mode: ExposureMode
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            Text(ExposureFormat.shutter(duration))
                .frame(maxWidth: .infinity)
            Text("ISO " + ExposureFormat.iso(iso))
                .frame(maxWidth: .infinity)
            MeterView(offset: offset)
                .frame(maxWidth: .infinity)
            Text(mode.title)
                .foregroundStyle(theme.dim)
                .frame(maxWidth: .infinity)
        }
        .font(Typography.value)
        .foregroundStyle(theme.ink)
        .padding(.horizontal, Spacing.m)
        .contentShape(Rectangle())
    }
}

private struct FocalPicker: View {
    @Binding var selection: FocalLength
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: Spacing.xxs) {
            ForEach(FocalLength.allCases) { focal in
                let selected = focal == selection
                Button {
                    selection = focal
                } label: {
                    Text("\(focal.rawValue)")
                        .font(.system(size: 14, weight: selected ? .semibold : .medium).monospacedDigit())
                        .foregroundStyle(selected ? theme.ink : theme.dim)
                        .scaleEffect(selected ? 1.14 : 1)
                        .frame(width: 52, height: Spacing.touch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(focal.rawValue) Millimeter")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .animation(Motion.quick, value: selection)
    }
}

struct TagLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Typography.tag)
            .foregroundStyle(Palette.ivory)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Palette.carbon.opacity(0.55))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
