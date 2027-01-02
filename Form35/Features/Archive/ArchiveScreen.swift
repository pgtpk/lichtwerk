import SwiftUI

/// Archive. Öffnet mit der zuletzt aufgenommenen Aufnahme im Vollbild; seitlich wischen blättert,
/// zwei Finger zoomen, nach oben wischen zeigt die Aufnahmedaten. Zwei Finger zusammenziehen führt in die
/// Übersicht: alle Aufnahmen nach Zeit geordnet, in wählbarer Dichte, mit Zeitfilter, Suche und Mehrfachauswahl.
struct ArchiveScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.safeInsets) private var insets

    @State private var selection: UUID?
    @State private var zoomed = false
    @State private var showInfo = false
    @State private var share: ShareItem?
    @State private var busy = false
    @State private var confirmDelete = false
    @State private var searching = false
    @FocusState private var searchFocused: Bool
    /// Mehrfachauswahl auf dem Kontaktbogen.
    @State private var selecting = false
    @State private var picked: Set<UUID> = []
    @State private var confirmDeletePicked = false
    /// Rezept, das auf die Auswahl angewendet werden soll; wartet auf die Bestätigung.
    @State private var pendingRecipe: Recipe?
    /// Ansichten eines 3D-Bilds, das gerade groß gezeigt wird.
    @State private var stereo: [CGImage] = []
    @AppStorage("form35.export.original") private var withOriginal = false
    @State private var progress: String?
    /// Bilder je Reihe in der Übersicht.
    @AppStorage("form35.archive.columns") private var columns = 4
    /// Skala des Zeitfilters: offen, solange über den Zeitraum gewischt wird.
    @State private var periodBand = false
    @State private var periodStart: Int?
    @State private var periodDrift: CGFloat = 0
    @State private var periodTick = 0

    /// Neues Album: Eingabe des Namens, und das Album, dem gerade Aufnahmen zugeteilt werden.
    @State private var namingAlbum = false
    @State private var albumName = ""
    @State private var assigning: String?

    /// Auf dem iPad: die gewählten Aufnahmen groß nebeneinander.
    @State private var comparing: [ShotRecord] = []

    /// Bilder je Reihe, zwischen denen die Übersicht wechselt. Das iPad hat Platz für mehr.
    private static var densities: [Int] { AppModel.isPad ? [2, 3, 4, 6, 8] : [1, 2, 4, 6] }

    private var library: Library { app.library }

    var body: some View {
        ZStack {
            if library.shots.isEmpty {
                theme.body
                Text("Noch keine Aufnahme.")
                    .font(Typography.value)
                    .foregroundStyle(theme.dim)
            } else {
                // Die Übersicht bleibt stehen, auch unter dem Einzelbild. So muss beim Zurückkehren nichts neu
                // aufgebaut werden, und der Übergang ist nur ein Überblenden mit leichtem Zoom.
                overview
                    .opacity(app.archiveGrid ? 1 : 0)
                    .scaleEffect(app.archiveGrid ? 1 : 1.05)
                    .allowsHitTesting(app.archiveGrid)
                    .accessibilityHidden(!app.archiveGrid)
                if !app.archiveGrid {
                    pager
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                        .zIndex(1)
                }
            }
        }
        .animation(.spring(response: 0.46, dampingFraction: 0.94), value: app.archiveGrid)
        .onAppear {
            selection = app.archiveShotID ?? library.shots.last?.id
            searching = !app.archiveQuery.isEmpty
            app.tagPending()
            app.saveFavoritesToPhotos()
        }
        .alert("Neues Album", isPresented: $namingAlbum) {
            TextField("Name", text: $albumName)
            Button("Anlegen") { createAlbum() }
            Button("Abbrechen", role: .cancel) { albumName = "" }
        } message: {
            Text(picked.isEmpty ? "Danach wählst Du die Aufnahmen dafür aus." : "Die gewählten Aufnahmen kommen hinein.")
        }
        .task {
            // Mit iCloud: Was ein anderes Gerät ergänzt oder ändert, erscheint hier nach kurzer Zeit von selbst.
            guard app.usesCloud else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                await library.refresh()
            }
        }
        .task(id: periodTick) {
            guard periodTick > 0 else { return }
            try? await Task.sleep(for: .seconds(0.9))
            guard !Task.isCancelled, periodStart == nil else { return }
            withAnimation(Motion.quick) { periodBand = false }
        }
        .onChange(of: app.archiveGrid) { _, grid in
            if !grid { endSelecting() }
        }
        .confirmationDialog(
            picked.count == 1 ? "Diese Aufnahme löschen?" : "\(picked.count) Aufnahmen löschen?",
            isPresented: $confirmDeletePicked, titleVisibility: .visible
        ) {
            Button("Löschen", role: .destructive) { deletePicked() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Originale und Entwicklungen werden endgültig entfernt.")
        }
        .confirmationDialog(
            pendingRecipe.map { "„\($0.name)“ auf \(picked.count == 1 ? "1 Aufnahme" : "\(picked.count) Aufnahmen") anwenden?" } ?? "",
            isPresented: Binding(get: { pendingRecipe != nil }, set: { if !$0 { pendingRecipe = nil } }), titleVisibility: .visible
        ) {
            Button("Anwenden") {
                if let recipe = pendingRecipe { applyRecipe(recipe) }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Die Entwicklung der Aufnahmen wird ersetzt. Ausschnitt, gemaltes Licht und Blende bleiben, die Originale ohnehin.")
        }
        .onChange(of: app.archiveShotID) { _, id in
            if let id { selection = id }
        }
        .overlay {
            if stereo.count > 1 {
                stereoViewer
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .sheet(item: $share) { item in
            ActivitySheet(urls: item.urls)
        }
        .confirmationDialog("Diese Aufnahme löschen?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Aufnahme löschen", role: .destructive) {
                if let shot = current { delete(shot) }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Original und Entwicklung werden endgültig entfernt.")
        }
        .sheet(isPresented: $showInfo) {
            if let shot = current {
                ShotInfo(shot: shot)
                    .environment(\.theme, theme)
                    .presentationDetents([.height(480)])
                    .presentationDragIndicator(.visible)
                    .presentationBackground(theme.panel)
            }
        }
    }

    private var current: ShotRecord? {
        pagerShots.first { $0.id == selection } ?? pagerShots.last
    }

    /// Was sich durchblättern lässt. Mit Favoritenfilter nur die Favoriten; die gerade gezeigte Aufnahme
    /// bleibt stehen, auch wenn ihr Herz eben entfernt wurde.
    private var pagerShots: [ShotRecord] {
        ArchiveFilter.pager(
            library.shots, favoritesOnly: app.archiveFavoritesOnly, keeping: selection,
            query: app.archiveQuery, profiles: library.profiles, period: app.archivePeriod, tokens: app.archiveTokens
        )
    }

    // MARK: - Einzelbild

    private var pager: some View {
        ZStack {
            Color.black

            TabView(selection: $selection) {
                ForEach(pagerShots) { shot in
                    ShotPage(shot: shot, onTap: {
                        withAnimation(Motion.fade) { app.chromeHidden.toggle() }
                    }, onZoomChange: { value in
                        if shot.id == selection { zoomed = value }
                    }, onPinchClose: {
                            app.archiveGrid = true
                    })
                    .tag(Optional(shot.id))
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            // Nach oben wischen öffnet die Aufnahmedaten, solange nicht gezoomt ist.
            .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { value in
                let dy = value.translation.height
                guard !zoomed, dy < -70, abs(dy) > abs(value.translation.width) * 1.5 else { return }
                showInfo = true
            })

            if let shot = current {
                pagerChrome(shot)
                    .opacity(app.chromeHidden ? 0 : 1)
                    .allowsHitTesting(!app.chromeHidden)
            }
        }
        .onChange(of: selection) { _, _ in zoomed = false }
    }

    private func pagerChrome(_ shot: ShotRecord) -> some View {
        let shots = pagerShots
        let index = (shots.firstIndex { $0.id == shot.id } ?? 0) + 1
        return VStack(spacing: 0) {
            HStack {
                glyph("chevron.left", label: "Zur Übersicht") {
                    app.archiveGrid = true
                }
                Spacer()
                TagLabel(
                    text: (app.archiveFavoritesOnly ? "Favoriten  " : "") + app.archiveTokens.map { $0.label + "  " }.joined()
                        + String(format: "%03d / %03d", index, shots.count)
                )
                    .padding(.trailing, Spacing.s)
            }
            .padding(.top, insets.top + MenuBar.height + Spacing.xxs)
            .padding(.horizontal, Spacing.xxs)

            Spacer()

            Button { showInfo = true } label: {
                Capsule()
                    .fill(Palette.ivory.opacity(0.55))
                    .frame(width: 36, height: 4)
                    .frame(width: 88, height: 24)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Aufnahmedaten zeigen")

            HStack(spacing: 0) {
                glyph("camera", label: "Zur Kamera") {
                    app.show(.camera)
                }
                Spacer()
                glyph("trash", label: "Aufnahme löschen") {
                    confirmDelete = true
                }
                Menu {
                    ForEach(ExportFormat.allCases) { format in
                        Button(format.title) { export(shot, format: format) }
                    }
                    Button("Nur das Original") { exportOriginal(shot) }
                    if shot.hasDepth {
                        // Die Tiefenkarte der Aufnahme genügt für ein räumliches Bild.
                        Button("3D-Wackelbild") { showDepth(shot) }
                    }
                    Divider()
                    Toggle("Original beilegen", isOn: $withOriginal)
                } label: {
                    Image(systemName: busy ? "ellipsis" : "square.and.arrow.up")
                        .font(.system(size: 19, weight: .regular))
                        .foregroundStyle(Palette.ivory)
                        .frame(width: 56, height: Spacing.touch)
                        .contentShape(Rectangle())
                }
                .disabled(busy)
                .accessibilityLabel("Exportieren")
                glyph("slider.horizontal.3", label: "Im Darkroom entwickeln") {
                    app.openInDarkroom(shot)
                }
                glyph(shot.favorite ? "heart.fill" : "heart", label: shot.favorite ? "Favorit entfernen" : "Als Favorit markieren") {
                    app.camera.haptics.detent()
                    Task {
                        await library.toggleFavorite(shot)
                        app.saveFavoritesToPhotos()
                    }
                }
            }
            .padding(.horizontal, Spacing.xs)
            .padding(.bottom, insets.bottom + Spacing.xxs)
        }
        .background(alignment: .bottom) {
            // Ruhiger Grund unter den Symbolen, damit sie auf hellen Bildern lesbar bleiben.
            Palette.carbon.opacity(0.45)
                .frame(height: insets.bottom + Spacing.touch + 32)
                .allowsHitTesting(false)
        }
    }

    private func glyph(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Motion.settle) { action() }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .regular))
                .foregroundStyle(Palette.ivory)
                .frame(width: 56, height: Spacing.touch)
                .contentShape(Rectangle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(label)
    }

    // MARK: - Übersicht

    /// Die Aufnahmen der Übersicht, nach Favoriten, Suche und Zeitraum gefiltert.
    private var overviewShots: [ShotRecord] {
        let profiles = library.profiles
        let query = app.archiveQuery
        let tokens = app.archiveTokens
        let period = app.archivePeriod
        let now = Date()
        return library.shots.filter { shot in
            (!app.archiveFavoritesOnly || shot.favorite)
                && ArchiveTime.contains(period, shot.capturedAt)
                && ArchiveSearch.matches(shot, tokens: tokens, draft: query, profiles: profiles, now: now)
        }
    }

    /// Größe der Miniatur je Dichte: gerade so groß, wie das Bild auf dem Schirm steht.
    private var thumbnailSize: Int {
        let perScreen = AppModel.isPad ? columns / 2 : columns
        switch perScreen {
        case ...1: return 1200
        case 2: return 600
        default: return 300
        }
    }

    private var overview: some View {
        let shots = overviewShots
        let sections = ArchiveTime.sections(shots, byDay: app.archivePeriod != .all)
        let gap: CGFloat = columns == 1 ? 12 : 2
        return VStack(spacing: 0) {
            overviewHeader(count: shots.count)
                .padding(.top, insets.top + MenuBar.height + Spacing.xs)
                .padding(.bottom, Spacing.xxs)
                .animation(Motion.quick, value: searching)
                .animation(Motion.quick, value: selecting)

            if periodBand {
                let periods = ArchiveTime.periods(library.shots)
                ValueScale(
                    title: "Zeitraum", labels: periods.map(ArchiveTime.shortTitle),
                    position: CGFloat(periods.firstIndex(of: app.archivePeriod) ?? 0) + periodDrift,
                    tint: app.archivePeriod == .all ? Palette.signalRed : Palette.amber, cell: 68
                )
                .padding(.horizontal, 20)
                .padding(.bottom, Spacing.xs)
                .transition(.opacity.combined(with: .offset(y: -6)))
            }
            if !app.archiveTokens.isEmpty, !selecting {
                tokenRow
            }
            if searching, !selecting {
                suggestions
            }

            ScrollViewReader { reader in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: max(columns, 1)), spacing: gap) {
                        ForEach(sections) { section in
                            Section {
                                ForEach(section.shots) { shot in
                                    cell(shot)
                                        .id(shot.id)
                                }
                            } header: {
                                HStack {
                                    Text(section.title.uppercased())
                                    Spacer()
                                    Text("\(section.shots.count)")
                                }
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .tracking(1.2)
                                .foregroundStyle(theme.dim)
                                .padding(.horizontal, 18)
                                .padding(.top, Spacing.m)
                                .padding(.bottom, Spacing.xs)
                            }
                        }
                    }
                    .padding(.bottom, insets.bottom + (selecting ? 84 : Spacing.l))
                    .animation(Motion.settle, value: columns)

                    if shots.isEmpty {
                        Text(emptyText)
                            .font(Typography.value)
                            .foregroundStyle(theme.dim)
                            .multilineTextAlignment(.center)
                            .padding(Spacing.xl)
                    }
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.immediately)
                // Nach unten ziehen liest neu ein, was ein anderes Gerät über iCloud ergänzt hat.
                .refreshable { await library.refresh() }
                // Zwei Finger: auseinander zeigt weniger Bilder größer, zusammen mehr Bilder kleiner.
                .simultaneousGesture(MagnifyGesture().onEnded { value in
                    if value.magnification > 1.2 { stepDensity(-1) }
                    if value.magnification < 0.83 { stepDensity(1) }
                })
                .onAppear {
                    if let selection { reader.scrollTo(selection, anchor: .center) }
                }
                .onChange(of: app.archiveGrid) { _, grid in
                    // Zurück aus dem Einzelbild steht die Übersicht an dessen Stelle.
                    if grid, let selection { reader.scrollTo(selection, anchor: .center) }
                }
            }
        }
        .background(theme.body)
        .overlay(alignment: .bottom) {
            if selecting {
                selectionBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Motion.settle, value: selecting)
        .animation(Motion.quick, value: periodBand)
        .animation(Motion.quick, value: app.archiveTokens)
        .overlay {
            if !comparing.isEmpty {
                comparison
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .animation(Motion.settle, value: comparing.map(\.id))
    }

    /// Vergleich auf dem iPad: zwei bis vier Aufnahmen nebeneinander, jede so groß wie möglich.
    /// Ein Tipp auf ein Bild öffnet es im Darkroom.
    private var comparison: some View {
        ZStack(alignment: .topTrailing) {
            Color.black
            HStack(spacing: 6) {
                ForEach(comparing) { shot in
                    DevelopedImage(shot: shot, maxLongSide: 1200)
                        .overlay(alignment: .bottomLeading) {
                            TagLabel(text: String(format: "%03d · ", shot.frameNumber) + library.profiles.film(shot.filmID).name)
                                .padding(Spacing.s)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            comparing = []
                            endSelecting()
                            withAnimation(Motion.settle) { app.openInDarkroom(shot) }
                        }
                        .accessibilityLabel("Aufnahme \(shot.frameNumber) im Darkroom öffnen")
                }
            }
            .padding(.top, insets.top + MenuBar.height + Spacing.s)
            .padding(.bottom, insets.bottom + Spacing.s)
            .padding(.horizontal, Spacing.s)

            Button {
                comparing = []
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Palette.ivory)
                    .frame(width: 38, height: 38)
                    .background(Palette.carbon.opacity(0.7))
                    .clipShape(Circle())
                    .frame(width: Spacing.touch, height: Spacing.touch)
            }
            .padding(.top, insets.top + MenuBar.height + Spacing.xs)
            .padding(.trailing, Spacing.s)
            .accessibilityLabel("Vergleich schließen")
        }
    }

    private var emptyText: String {
        if !app.archiveQuery.isEmpty || !app.archiveTokens.isEmpty { return "Keine Aufnahme passt zur Suche." }
        if app.archiveFavoritesOnly { return "Noch keine Favoriten." }
        return "Keine Aufnahme in diesem Zeitraum."
    }

    private func stepDensity(_ delta: Int) {
        let all = Self.densities
        let index = all.firstIndex(of: columns) ?? 2
        let next = min(max(index + delta, 0), all.count - 1)
        guard next != index else { return }
        app.camera.haptics.detent()
        withAnimation(Motion.settle) { columns = all[next] }
    }

    /// Ein Bild der Übersicht, im vollen Format. Favoriten tragen unten rechts ein kleines rotes Herz.
    private func cell(_ shot: ShotRecord) -> some View {
        let isPicked = picked.contains(shot.id)
        let heart: CGFloat = columns == 1 ? 20 : (columns == 2 ? 15 : (columns == 4 ? 11 : 9))
        return Color(hex: 0x1A1A19)
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay { DevelopedImage(shot: shot, maxLongSide: thumbnailSize, fill: true) }
            .clipped()
            .overlay { Color.black.opacity(selecting && !isPicked ? 0.5 : 0) }
            .overlay(alignment: .bottomTrailing) {
                if shot.favorite {
                    Image(systemName: "heart.fill")
                        .font(.system(size: heart, weight: .semibold))
                        .foregroundStyle(Palette.signalRed)
                        .shadow(color: .black.opacity(0.35), radius: 1.5)
                        .padding(heart * 0.45)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .topTrailing) {
                if isPicked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(Palette.ivory)
                        .frame(width: 18, height: 18)
                        .background(Palette.signalRed)
                        .clipShape(Circle())
                        .padding(4)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { tapFrame(shot) }
            .onLongPressGesture(minimumDuration: 0.35) {
                app.camera.haptics.press()
                withAnimation(Motion.quick) {
                    selecting = true
                    picked.insert(shot.id)
                }
            }
            .animation(Motion.quick, value: isPicked)
            .animation(Motion.quick, value: selecting)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Aufnahme \(shot.frameNumber)\(shot.favorite ? ", Favorit" : "")")
            .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
    }

    /// Ein Tipp öffnet das Bild; beim Auswählen wählt er es an oder ab.
    private func tapFrame(_ shot: ShotRecord) {
        if selecting {
            app.camera.haptics.detent()
            if picked.contains(shot.id) {
                picked.remove(shot.id)
            } else {
                picked.insert(shot.id)
            }
            return
        }
        searchFocused = false
        selection = shot.id
        app.archiveShotID = shot.id
        app.archiveGrid = false
    }

    private var allPicked: Bool {
        let visible = overviewShots
        return !visible.isEmpty && visible.allSatisfy { picked.contains($0.id) }
    }

    private func applyRecipe(_ recipe: Recipe) {
        let ids = picked
        busy = true
        Task {
            let count = await library.apply(recipe, to: ids)
            busy = false
            app.camera.haptics.detent()
            library.notice = count == 1 ? "„\(recipe.name)“ auf 1 Aufnahme angewendet." : "„\(recipe.name)“ auf \(count) Aufnahmen angewendet."
            withAnimation(Motion.quick) { endSelecting() }
        }
    }

    private func endSelecting() {
        selecting = false
        picked = []
        assigning = nil
    }

    /// „Fertig“: Läuft gerade die Zuteilung zu einem Album, kommen die gewählten Aufnahmen hinein.
    private func finishSelecting() {
        if let album = assigning, !picked.isEmpty {
            assign(album, to: picked)
        }
        withAnimation(Motion.quick) { endSelecting() }
    }

    private func assign(_ album: String, to ids: Set<UUID>) {
        Task {
            let count = await library.assign(tag: album, to: ids)
            app.camera.haptics.detent()
            library.notice = count == 1 ? "1 Aufnahme in „\(album)“." : "\(count) Aufnahmen in „\(album)“."
        }
    }

    /// Legt das Album an. Sind schon Aufnahmen gewählt, kommen sie sofort hinein; sonst beginnt die Auswahl dafür.
    private func createAlbum() {
        guard let album = library.addAlbum(albumName) else { return }
        albumName = ""
        if selecting, !picked.isEmpty {
            assign(album, to: picked)
            withAnimation(Motion.quick) { endSelecting() }
        } else {
            withAnimation(Motion.quick) {
                assigning = album
                selecting = true
            }
        }
    }

    /// Setzt einen Baustein der Suche und leert die Eingabe.
    private func addToken(_ token: SearchToken) {
        app.camera.haptics.detent()
        withAnimation(Motion.quick) {
            app.archiveTokens = ArchiveSearch.adding(token, to: app.archiveTokens)
            app.archiveQuery = ""
        }
    }

    /// Die gesetzten Bausteine der Suche: Tags, Alben und Zeiträume, die gemeinsam gelten. Ein Tipp entfernt einen.
    /// Orange wie alles, was von Hand gesetzt ist.
    private var tokenRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(app.archiveTokens) { token in
                    Button {
                        app.camera.haptics.detent()
                        withAnimation(Motion.quick) { app.archiveTokens.removeAll { $0.id == token.id } }
                    } label: {
                        HStack(spacing: 6) {
                            if token.isDate {
                                Image(systemName: "calendar")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            Text(token.label)
                                .font(.system(size: 13, weight: .medium).monospacedDigit())
                                .lineLimit(1)
                            Image(systemName: "xmark")
                                .font(.system(size: 8, weight: .bold))
                                .opacity(0.6)
                        }
                        .foregroundStyle(Palette.amber)
                        .padding(.horizontal, 11)
                        .frame(height: 30)
                        .background(theme.fill)
                        .clipShape(Capsule())
                        .frame(height: 36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScale())
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                    .accessibilityLabel("\(token.label) aus der Suche entfernen")
                }
            }
            .padding(.horizontal, 18)
        }
        .padding(.bottom, Spacing.xxs)
        .transition(.opacity.combined(with: .offset(y: -6)))
    }

    @ViewBuilder
    private func overviewHeader(count: Int) -> some View {
        HStack(spacing: 0) {
            if selecting {
                VStack(alignment: .leading, spacing: 1) {
                    Text(assigning ?? "Auswahl")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(assigning == nil ? theme.ink : Palette.amber)
                    Text("\(picked.count)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(theme.dim)
                        .contentTransition(.numericText())
                }
                .lineLimit(1)
                Spacer()
                // Alles, was gerade zu sehen ist: das geöffnete Album, der Zeitraum, die Suche.
                Button(allPicked ? "Keine" : "Alle") {
                    app.camera.haptics.detent()
                    picked = allPicked ? [] : Set(overviewShots.map(\.id))
                }
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(theme.ink)
                .frame(minWidth: Spacing.touch, minHeight: Spacing.touch)
                .padding(.trailing, Spacing.xs)
                Button("Fertig") { finishSelecting() }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.ink)
                .frame(minWidth: Spacing.touch, minHeight: Spacing.touch)
                .padding(.trailing, Spacing.xs)
            } else if searching {
                HStack(spacing: Spacing.xs) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(theme.dim)
                    TextField("Tag, Album oder Datum", text: Binding(get: { app.archiveQuery }, set: { app.archiveQuery = $0 }))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(theme.ink)
                        .tint(Palette.signalRed)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused($searchFocused)
                        .onSubmit {
                            // Die Eingabe wird zum Baustein; das Feld bleibt für den nächsten offen.
                            if let token = ArchiveSearch.token(for: app.archiveQuery) {
                                addToken(token)
                                searchFocused = true
                            } else {
                                searchFocused = false
                            }
                        }
                    Button {
                        app.archiveQuery = ""
                        searchFocused = false
                        searching = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(theme.dim)
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Suche beenden")
                }
                .padding(.leading, 14)
                .padding(.trailing, 4)
                .frame(height: 40)
                .background(theme.fill)
                .clipShape(Capsule())
                .padding(.trailing, 12)
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            } else {
                periodLabel(count: count)
                Spacer(minLength: Spacing.xxs)
                gridGlyph("plus", label: "Neues Album") {
                    albumName = ""
                    namingAlbum = true
                }
                gridGlyph("magnifyingglass", label: "Suchen") {
                    searching = true
                    searchFocused = true
                }
                gridGlyph(app.archiveFavoritesOnly ? "heart.fill" : "heart", label: "Nur Favoriten") {
                    withAnimation(Motion.quick) { app.archiveFavoritesOnly.toggle() }
                }
                gridGlyph(densitySymbol, label: "Dichte: \(columns) je Reihe") {
                    let all = Self.densities
                    let index = all.firstIndex(of: columns) ?? 2
                    app.camera.haptics.detent()
                    withAnimation(Motion.settle) { columns = all[(index + 1) % all.count] }
                }
                gridGlyph("checkmark.circle", label: "Mehrere auswählen") {
                    withAnimation(Motion.quick) { selecting = true }
                }
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, Spacing.xxs)
        .frame(height: Spacing.touch)
    }

    private var densitySymbol: String {
        switch columns {
        case 1: "square"
        case 2: "square.grid.2x2"
        case 4: "square.grid.3x3"
        default: "square.grid.4x3.fill"
        }
    }

    /// Der Zeitfilter: Zeitraum und Zahl der Aufnahmen. Seitlich darüber wischen geht durch die Monate,
    /// fest drücken kehrt zu allem zurück, wie bei den Werten im Sucher.
    private func periodLabel(count: Int) -> some View {
        let period = app.archivePeriod
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                Text(ArchiveTime.title(period))
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(period == .all ? theme.ink : Palette.amber)
                    .contentTransition(.numericText())
                Image(systemName: "chevron.left.chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(theme.dim.opacity(0.7))
            }
            Text("\(count)")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(theme.dim)
                .contentTransition(.numericText())
        }
        .lineLimit(1)
        .frame(height: Spacing.touch)
        .contentShape(Rectangle())
        .gesture(periodDrag)
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.4, maximumDistance: 8).onEnded { _ in
                app.camera.haptics.press()
                withAnimation(Motion.quick) {
                    app.archivePeriod = .all
                    periodBand = true
                }
                periodTick += 1
            }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Zeitraum")
        .accessibilityValue(ArchiveTime.title(period) + ", \(count) Aufnahmen")
        .accessibilityAdjustableAction { direction in
            let periods = ArchiveTime.periods(library.shots)
            let index = (periods.firstIndex(of: period) ?? 0) + (direction == .increment ? 1 : -1)
            if periods.indices.contains(index) { app.archivePeriod = periods[index] }
        }
    }

    private var periodDrag: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                let periods = ArchiveTime.periods(library.shots)
                let current = periods.firstIndex(of: app.archivePeriod) ?? 0
                if periodStart == nil {
                    periodStart = current
                    periodBand = true
                }
                guard let start = periodStart else { return }
                let position = min(max(CGFloat(start) - value.translation.width / 56, 0), CGFloat(max(periods.count - 1, 0)))
                let wanted = Int(position.rounded())
                if wanted != current, periods.indices.contains(wanted) {
                    app.camera.haptics.detent()
                    withAnimation(Motion.quick) { app.archivePeriod = periods[wanted] }
                }
                periodDrift = min(max(position - CGFloat(wanted), -0.5), 0.5)
            }
            .onEnded { _ in
                periodStart = nil
                withAnimation(Motion.quick) { periodDrift = 0 }
                periodTick += 1
            }
    }

    /// Unter dem Suchfeld: ohne Eingabe die Alben, bei einer Eingabe das erkannte Datum und passende Tags.
    /// Ein Tipp setzt den Vorschlag als Baustein.
    @ViewBuilder
    private var suggestions: some View {
        let query = app.archiveQuery.trimmingCharacters(in: .whitespaces)
        let taken = Set(app.archiveTokens.map(\.id))
        let span = ArchiveSearch.parseDate(query).map(SearchToken.span)
        let names = query.isEmpty
            ? library.allAlbums
            : ShotTags.suggestions(for: query, in: library.shots, profiles: library.profiles)
        let found = ([span].compactMap { $0 } + names.map(SearchToken.tag)).filter { !taken.contains($0.id) }
        if !found.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.m) {
                    ForEach(found) { token in
                        Button {
                            addToken(token)
                        } label: {
                            HStack(spacing: 5) {
                                if token.isDate {
                                    Image(systemName: "calendar")
                                        .font(.system(size: 10, weight: .semibold))
                                }
                                Text(token.label)
                                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                            }
                            .foregroundStyle(theme.dim)
                            .frame(height: 32)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScale())
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.bottom, Spacing.xxs)
            .transition(.opacity)
        }
    }

    /// Was mit den gewählten Aufnahmen geschieht: teilen oder sichern über das Share Sheet von iOS, als Kontaktbogen
    /// ausgeben oder löschen.
    private var selectionBar: some View {
        HStack(spacing: 0) {
            Button {
                confirmDeletePicked = true
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 19, weight: .regular))
                    .frame(width: 64, height: Spacing.touch)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Gewählte Aufnahmen löschen")
            Spacer()
            // Einem Album zuteilen: ein vorhandenes wählen oder ein neues anlegen.
            Menu {
                ForEach(library.allAlbums, id: \.self) { album in
                    Button(album) {
                        assign(album, to: picked)
                        withAnimation(Motion.quick) { endSelecting() }
                    }
                }
                if !library.allAlbums.isEmpty { Divider() }
                Button {
                    albumName = ""
                    namingAlbum = true
                } label: {
                    Label("Neues Album", systemImage: "plus")
                }
            } label: {
                Group {
                    if let progress {
                        Text(progress)
                            .font(.system(size: 13, weight: .medium).monospacedDigit())
                            .contentTransition(.numericText())
                    } else {
                        Image(systemName: "plus")
                            .font(.system(size: 19, weight: .regular))
                    }
                }
                .frame(width: 64, height: Spacing.touch)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Gewählte Aufnahmen einem Album zuteilen")
            Spacer()
            if !library.recipes.isEmpty {
                // Ein Rezept aus dem Darkroom auf alle gewählten Aufnahmen.
                Menu {
                    ForEach(library.recipes) { recipe in
                        Button(recipe.name) { pendingRecipe = recipe }
                    }
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 19, weight: .regular))
                        .frame(width: 64, height: Spacing.touch)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Rezept auf die gewählten Aufnahmen anwenden")
                Spacer()
            }
            if AppModel.isPad {
                Button {
                    comparing = library.shots.filter { picked.contains($0.id) }
                } label: {
                    Image(systemName: "rectangle.split.2x1")
                        .font(.system(size: 19, weight: .regular))
                        .frame(width: 64, height: Spacing.touch)
                        .contentShape(Rectangle())
                }
                .disabled(!(2...4).contains(picked.count))
                .opacity((2...4).contains(picked.count) ? 1 : 0.45)
                .accessibilityLabel("Gewählte Aufnahmen vergleichen")
                .accessibilityHint("Zwei bis vier Aufnahmen")
                Spacer()
            }
            Menu {
                ForEach(ExportFormat.allCases) { format in
                    Button(format.title) { sharePicked(format: format) }
                }
                Toggle("Original beilegen", isOn: $withOriginal)
                if (2...4).contains(picked.count) {
                    // Derselbe Augenblick aus benachbarten Blickwinkeln wird räumlich.
                    Divider()
                    Button("3D-Wackelbild") { showStereo() }
                }
                Divider()
                Button("Kontaktbogen als JPEG") { exportSheet(pdf: false) }
                Button("Kontaktbogen als PDF") { exportSheet(pdf: true) }
            } label: {
                Image(systemName: busy ? "ellipsis" : "square.and.arrow.up")
                    .font(.system(size: 19, weight: .regular))
                    .frame(width: 64, height: Spacing.touch)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Gewählte Aufnahmen teilen oder sichern")
        }
        .foregroundStyle(Palette.ivory)
        .disabled(picked.isEmpty || busy)
        .opacity(picked.isEmpty ? 0.45 : 1)
        .padding(.horizontal, Spacing.s)
        .frame(height: 56)
        .background(Palette.carbon.opacity(0.92))
        .clipShape(Capsule())
        .padding(.horizontal, Spacing.m)
        .padding(.bottom, insets.bottom + Spacing.xs)
    }

    private func gridGlyph(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(theme.ink)
                .frame(width: 40, height: Spacing.touch)
                .contentShape(Rectangle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(label)
    }

    /// Entwickelt die gewählten Aufnahmen nacheinander und reicht sie gemeinsam an das Share Sheet.
    private func sharePicked(format: ExportFormat) {
        let shots = library.shots.filter { picked.contains($0.id) }
        guard !shots.isEmpty else { return }
        busy = true
        Task {
            var urls: [URL] = []
            var exported = 0
            var missingOriginals = 0
            for (index, shot) in shots.enumerated() {
                progress = "\(index + 1) / \(shots.count)"
                guard let url = await app.exportFile(shot, format: format) else { continue }
                urls.append(url)
                exported += 1
                if withOriginal {
                    if let original = await app.originalFile(shot) { urls.append(original) } else { missingOriginals += 1 }
                }
            }
            busy = false
            progress = nil
            if urls.isEmpty {
                library.notice = "Der Export ist fehlgeschlagen. Die Aufnahmen sind unverändert vorhanden."
            } else {
                if exported < shots.count {
                    library.notice = "\(shots.count - exported) Aufnahmen ließen sich nicht exportieren."
                } else if missingOriginals > 0 {
                    library.notice = missingOriginals == 1 ? "1 Original ließ sich nicht beilegen." : "\(missingOriginals) Originale ließen sich nicht beilegen."
                }
                share = ShareItem(urls: urls)
            }
        }
    }

    private func deletePicked() {
        let shots = library.shots.filter { picked.contains($0.id) }
        Task {
            for shot in shots { _ = await library.delete(shot) }
            app.camera.haptics.detent()
            withAnimation(Motion.settle) {
                endSelecting()
                if let selection, !library.shots.contains(where: { $0.id == selection }) {
                    self.selection = library.shots.last?.id
                    app.archiveShotID = self.selection
                }
            }
        }
    }

    // MARK: - Löschen

    /// Löscht die Aufnahme und zeigt danach die benachbarte.
    private func delete(_ shot: ShotRecord) {
        let shots = pagerShots
        let index = shots.firstIndex { $0.id == shot.id } ?? 0
        let neighbour = index + 1 < shots.count ? shots[index + 1].id : (index > 0 ? shots[index - 1].id : nil)
        Task {
            guard await library.delete(shot) else { return }
            app.camera.haptics.detent()
            withAnimation(Motion.settle) {
                selection = neighbour
                app.archiveShotID = neighbour
                if neighbour == nil { app.chromeHidden = false }
            }
        }
    }

    // MARK: - Export

    /// Entwickelt in voller Größe des Ausschnitts, begrenzt auf die größte Exportseite, und reicht die Datei an das Share Sheet.
    private func export(_ shot: ShotRecord, format: ExportFormat) {
        busy = true
        Task {
            let url = await app.exportFile(shot, format: format)
            let original = withOriginal && url != nil ? await app.originalFile(shot) : nil
            busy = false
            if let url {
                share = ShareItem(urls: [url] + (original.map { [$0] } ?? []))
                if withOriginal, original == nil { library.notice = "Das Original ließ sich nicht beilegen." }
            } else {
                library.notice = "Der Export ist fehlgeschlagen. Die Aufnahme ist unverändert vorhanden."
            }
        }
    }

    /// Legt zwei bis vier gewählte Aufnahmen am Motiv aufeinander und zeigt sie als Wackelbild.
    /// Die Reihenfolge folgt den Kameras A bis D, sonst der Zeit.
    private func showStereo() {
        guard let developer = app.developer else { return }
        func camera(_ shot: ShotRecord) -> String { shot.tags?.first { $0.hasPrefix("Kamera ") } ?? "" }
        let shots = library.shots.filter { picked.contains($0.id) }
            .sorted { (camera($0), $0.capturedAt) < (camera($1), $1.capturedAt) }
        guard shots.count > 1 else { return }
        busy = true
        Task {
            var images: [SendableImage] = []
            for (index, shot) in shots.enumerated() {
                progress = "\(index + 1) / \(shots.count)"
                if let image = await developer.image(for: shot, maxLongSide: 1600) { images.append(image) }
            }
            let developed = images
            let frames = await Task.detached(priority: .userInitiated) {
                developed.count > 1 ? StereoComposer.aligned(developed.map(\.cgImage)).map(SendableImage.init(cgImage:)) : []
            }.value
            busy = false
            progress = nil
            present(frames)
        }
    }

    /// Räumliche Ansichten aus einer einzigen Aufnahme mit Tiefenkarte.
    private func showDepth(_ shot: ShotRecord) {
        guard let developer = app.developer else { return }
        busy = true
        Task {
            let frames = await developer.depthFrames(for: shot)
            busy = false
            present(frames)
        }
    }

    private func present(_ frames: [SendableImage]) {
        if frames.count > 1 {
            withAnimation(Motion.settle) { stereo = frames.map(\.cgImage) }
        } else {
            library.notice = "Das 3D-Bild ließ sich nicht erstellen."
        }
    }

    private func shareStereo(anaglyph: Bool) {
        let frames = stereo.map(SendableImage.init(cgImage:))
        busy = true
        Task {
            let url = await Task.detached(priority: .userInitiated) { () -> URL? in
                if anaglyph {
                    guard let left = frames.first?.cgImage, let right = frames.last?.cgImage,
                          let image = StereoComposer.anaglyph(left: left, right: right),
                          let data = try? Exporter.data(image: image, format: .jpeg, metadata: [:])
                    else { return nil }
                    return try? Exporter.writeTemporary(data, name: "form35-3d-anaglyph.jpg")
                }
                guard let data = StereoComposer.gif(frames.map(\.cgImage)) else { return nil }
                return try? Exporter.writeTemporary(data, name: "form35-3d.gif")
            }.value
            busy = false
            if let url {
                share = ShareItem(url: url)
            } else {
                library.notice = "Das 3D-Bild ließ sich nicht sichern."
            }
        }
    }

    /// Das Wackelbild groß, mit Teilen und Schließen.
    private var stereoViewer: some View {
        ZStack(alignment: .topTrailing) {
            Color.black
            WiggleView(frames: stereo)
                .padding(.top, insets.top + MenuBar.height + Spacing.s)
                .padding(.bottom, insets.bottom + Spacing.s)
                .padding(.horizontal, Spacing.s)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 0) {
                Menu {
                    Button("Wackelbild (GIF)") { shareStereo(anaglyph: false) }
                    Button("Für Rot-Cyan-Brille (JPEG)") { shareStereo(anaglyph: true) }
                } label: {
                    Image(systemName: busy ? "ellipsis" : "square.and.arrow.up")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.ivory)
                        .frame(width: 38, height: 38)
                        .background(Palette.carbon.opacity(0.7))
                        .clipShape(Circle())
                        .frame(width: Spacing.touch, height: Spacing.touch)
                }
                .disabled(busy)
                .accessibilityLabel("3D-Bild teilen oder sichern")
                Button {
                    withAnimation(Motion.settle) { stereo = [] }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Palette.ivory)
                        .frame(width: 38, height: 38)
                        .background(Palette.carbon.opacity(0.7))
                        .clipShape(Circle())
                        .frame(width: Spacing.touch, height: Spacing.touch)
                }
                .accessibilityLabel("3D-Bild schließen")
            }
            .padding(.top, insets.top + MenuBar.height + Spacing.xs)
            .padding(.trailing, Spacing.s)
        }
    }

    private func exportOriginal(_ shot: ShotRecord) {
        busy = true
        Task {
            let url = await app.originalFile(shot)
            busy = false
            if let url {
                share = ShareItem(url: url)
            } else {
                library.notice = "Das Original ließ sich nicht laden."
            }
        }
    }

    private func exportSheet(pdf: Bool) {
        guard let developer = app.developer else { return }
        // Der Kontaktbogen zeigt die gewählten Aufnahmen in der Folge ihrer Entstehung.
        let shots = library.shots.filter { picked.contains($0.id) }
        let title = "form 35    " + Date().formatted(date: .numeric, time: .omitted) + (app.archiveFavoritesOnly ? "    Favoriten" : "")
        let name = "form35-kontaktbogen." + (pdf ? "pdf" : "jpg")
        let profiles = library.profiles
        busy = true
        Task {
            var frames: [ContactSheetRenderer.Frame] = []
            for shot in shots {
                if let image = await developer.image(for: shot, maxLongSide: 360)?.cgImage {
                    frames.append(.init(number: shot.frameNumber, image: image, favorite: shot.favorite, caption: profiles.film(shot.filmID).name))
                }
            }
            let sheetFrames = frames
            let url = await Task.detached(priority: .userInitiated) { () -> URL? in
                let data = pdf ? ContactSheetRenderer.pdf(title: title, frames: sheetFrames) : ContactSheetRenderer.jpeg(title: title, frames: sheetFrames)
                return try? Exporter.writeTemporary(data, name: name)
            }.value
            busy = false
            if let url {
                share = ShareItem(url: url)
            } else {
                library.notice = "Der Kontaktbogen ließ sich nicht erstellen."
            }
        }
    }
}

/// Eine Seite des Archivs: das entwickelte Bild, zoombar.
private struct ShotPage: View {
    let shot: ShotRecord
    let onTap: () -> Void
    let onZoomChange: (Bool) -> Void
    var onPinchClose: () -> Void = {}

    @Environment(AppModel.self) private var app
    @State private var image: CGImage?
    @State private var failed = false

    private var key: String { ThumbnailCache.key(shot, size: 2400) }

    var body: some View {
        ZStack {
            Color.black
            if let image {
                ZoomableImage(image: image, onTap: onTap, onZoomChange: onZoomChange, onPinchClose: onPinchClose)
            } else if failed {
                Text("Die Aufnahme ließ sich nicht entwickeln. Das Original ist unverändert vorhanden.")
                    .font(Typography.value)
                    .foregroundStyle(Palette.silver)
                    .multilineTextAlignment(.center)
                    .padding(Spacing.xl)
            } else {
                // Bis das große Bild steht, zeigt die Seite die Miniatur.
                DevelopedImage(shot: shot, maxLongSide: 300)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onTap)
            }
        }
        .ignoresSafeArea()
        .task(id: key) {
            if let cached = app.thumbnails.image(for: key) {
                image = cached
                return
            }
            guard let developer = app.developer else {
                failed = true
                return
            }
            let result = await developer.image(for: shot, maxLongSide: 2400)?.cgImage
            guard !Task.isCancelled else { return }
            if let result {
                app.thumbnails.store(result, for: key)
                image = result
            } else {
                failed = true
            }
        }
    }
}

/// Aufnahmedaten: reale Werte links, simulierte Filmwerte rechts.
private struct ShotInfo: View {
    let shot: ShotRecord

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var adding = false
    @State private var newTag = ""

    var body: some View {
        let profiles = app.library.profiles
        let film = profiles.film(shot.filmID)
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .lastTextBaseline) {
                Text(film.name)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(theme.ink)
                Spacer()
                Text(String(format: "%03d", shot.frameNumber))
                    .font(.system(size: 20, weight: .regular).monospacedDigit())
                    .foregroundStyle(theme.dim)
            }
            FilmWedge(film: film, steps: 21)
                .frame(height: 10)
                .clipShape(Capsule())
            HStack(alignment: .top, spacing: 24) {
                column("Aufnahme", rows: [
                    ("Zeit", shot.exposureTime.map(ExposureFormat.shutter) ?? "–"),
                    ("Sensor-ISO", shot.iso.map { "\(Int($0.rounded()))" } ?? "–"),
                    ("Brennweite", "\(shot.focalLength) mm"),
                    ("Korrektur", ExposureFormat.stops(shot.exposureBias)),
                    ("Kamera", shot.camera.title),
                    ("Ort", shot.place?.name ?? shot.place?.coordinateText ?? "–"),
                    ("Original", !app.usesCloud || app.isOriginalLocal(shot) ? "auf dem Gerät" : "in iCloud"),
                    ("Größe", String(format: "%.1f MP", shot.megapixels)),
                    ("Datum", shot.capturedAt.formatted(date: .numeric, time: .shortened))
                ])
                column("Simulation", rows: [
                    ("Film", film.name),
                    ("Nennwert", "ISO \(film.iso)"),
                    ("Objektiv", profiles.lens(shot.lensID).name),
                    ("Filter", film.isMonochrome ? shot.settings.filter.title : "–"),
                    ("Push/Pull", ExposureFormat.stops(shot.settings.push)),
                    ("Korn-Seed", "\(shot.seed)")
                ])
            }
            tagRow
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.top, 32)
        .alert("Tag hinzufügen", isPresented: $adding) {
            TextField("Tag", text: $newTag)
            Button("Hinzufügen") {
                let tags = ShotTags.adding(newTag, to: shot.tags)
                newTag = ""
                Task { await app.library.setTags(tags, for: shot.id) }
            }
            Button("Abbrechen", role: .cancel) { newTag = "" }
        }
    }

    /// Erkannte und eigene Tags lassen sich antippen und entfernen; die abgeleiteten stehen dahinter und bleiben.
    private var tagRow: some View {
        let own = shot.tags ?? []
        let ownKeys = Set(own.map { $0.lowercased() })
        let derived = ShotTags.derived(for: shot, profiles: app.library.profiles).filter { !ownKeys.contains($0.lowercased()) }
        return VStack(alignment: .leading, spacing: 7) {
            Text("Tags")
                .font(Typography.label)
                .foregroundStyle(theme.dim)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(own, id: \.self) { tag in
                        Button {
                            let remaining = own.filter { $0 != tag }
                            Task { await app.library.setTags(remaining, for: shot.id) }
                        } label: {
                            HStack(spacing: 5) {
                                Text(tag)
                                Image(systemName: "xmark")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(theme.dim)
                            }
                            .tagChip(ink: theme.ink, fill: theme.fill)
                        }
                        .buttonStyle(PressScale())
                        .accessibilityLabel("Tag \(tag) entfernen")
                    }
                    ForEach(derived, id: \.self) { tag in
                        Text(tag)
                            .tagChip(ink: theme.dim, fill: .clear)
                            .overlay(Capsule().strokeBorder(theme.line))
                    }
                    Button { adding = true } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                            .tagChip(ink: Palette.signalRed, fill: theme.fill)
                    }
                    .buttonStyle(PressScale())
                    .accessibilityLabel("Tag hinzufügen")
                }
            }
            if shot.tags == nil {
                Text("Motive werden noch erkannt.")
                    .font(Typography.label)
                    .foregroundStyle(theme.dim)
            }
        }
    }

    private func column(_ title: String, rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(Typography.label)
                .foregroundStyle(theme.dim)
                .padding(.bottom, 2)
            ForEach(rows, id: \.0) { row in
                HStack {
                    Text(row.0).foregroundStyle(theme.dim)
                    Spacer(minLength: 4)
                    Text(row.1).foregroundStyle(theme.ink)
                }
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension View {
    func tagChip(ink: Color, fill: Color) -> some View {
        font(.system(size: 13, weight: .medium).monospacedDigit())
            .foregroundStyle(ink)
            .lineLimit(1)
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(fill)
            .clipShape(Capsule())
    }
}

/// Suche und Favoritenfilter über Aufnahmen, ohne Oberfläche.
enum ArchiveFilter {
    /// Die Aufnahmen zum Durchblättern. Mit Favoriten- oder Tagfilter nur die passenden und die gerade gezeigte
    /// Aufnahme; passt keine, bleibt alles sichtbar, damit das Archiv nie leer erscheint.
    static func pager(_ shots: [ShotRecord], favoritesOnly: Bool, keeping current: UUID?,
                      query: String = "", profiles: ProfileLibrary? = nil, period: ArchivePeriod = .all,
                      tokens: [SearchToken] = []) -> [ShotRecord] {
        guard favoritesOnly || !query.isEmpty || period != .all || !tokens.isEmpty else { return shots }
        let matching = shots.filter { shot in
            if shot.id == current { return true }
            if favoritesOnly, !shot.favorite { return false }
            if !ArchiveTime.contains(period, shot.capturedAt) { return false }
            if let profiles, !ArchiveSearch.matches(shot, tokens: tokens, draft: query, profiles: profiles) { return false }
            return true
        }
        return matching.isEmpty ? shots : matching
    }

    static func apply(_ shots: [ShotRecord], query: String, favoritesOnly: Bool, rollNumber: Int,
                      filmName: (String) -> String, lensName: (String) -> String) -> [ShotRecord] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        return shots.filter { shot in
            if favoritesOnly, !shot.favorite { return false }
            if needle.isEmpty { return true }
            let haystack = [
                filmName(shot.filmID), lensName(shot.lensID), "rolle \(rollNumber)",
                "\(shot.focalLength) mm", String(format: "%02d", shot.frameNumber)
            ].joined(separator: " ").lowercased()
            return haystack.contains(needle)
        }
    }
}
