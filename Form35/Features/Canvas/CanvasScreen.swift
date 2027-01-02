import SwiftUI

/// Canvas: eine freie Arbeitsfläche für Aufnahmen. Bilder lassen sich legen, drehen, vergrößern und ordnen,
/// dazu Notizen und Striche mit dem Stift. Nichts davon ändert eine Aufnahme; das Board merkt sich nur die Lage.
struct CanvasScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.safeInsets) private var insets

    @State private var board: Board?
    @State private var history: BoardHistory?
    /// Lage und Maßstab der Arbeitsfläche im Fenster.
    @State private var offset = CGSize.zero
    @State private var scale: CGFloat = 1
    @State private var panStart: CGSize?
    @State private var zoomStart: CGFloat?
    @State private var selected: UUID?
    @State private var drawing = false
    @State private var inkRed = true
    @State private var draft: [CGPoint] = []
    @State private var guides: [BoardMath.Guide] = []
    /// Stand eines Stücks, bevor es bewegt oder am Griff gezogen wird.
    @State private var moving: BoardItem?
    @State private var shelfOpen = true
    @State private var naming = false
    @State private var renaming = false
    @State private var nameText = ""
    @State private var noting = false
    @State private var noteText = ""
    @State private var editingNote: UUID?
    @State private var confirmDelete = false
    @State private var share: ShareItem?
    @State private var busy = false

    private var store: BoardStore { app.boards }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                theme.body
                if let board {
                    surface(board, size: size)
                    chrome(board, size: size)
                } else {
                    empty
                }
            }
            .coordinateSpace(.named("canvas"))
        }
        .task {
            await store.load()
            if board == nil, let first = store.boards.last { open(first) }
        }
        .alert("Neues Board", isPresented: $naming) {
            TextField("Name", text: $nameText)
            Button("Anlegen") { open(store.create(named: nameText)) }
            Button("Abbrechen", role: .cancel) {}
        }
        .alert("Board umbenennen", isPresented: $renaming) {
            TextField("Name", text: $nameText)
            Button("Sichern") {
                if let name = ShotTags.clean(nameText) { change { $0.name = name } }
            }
            Button("Abbrechen", role: .cancel) {}
        }
        .alert(editingNote == nil ? "Neue Notiz" : "Notiz ändern", isPresented: $noting) {
            TextField("Text", text: $noteText)
            Button("Sichern") { saveNote() }
            Button("Abbrechen", role: .cancel) { editingNote = nil }
        }
        .confirmationDialog("Dieses Board löschen?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) {
                if let id = board?.id { store.delete(id) }
                board = nil
                history = nil
                if let next = store.boards.last { open(next) }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Die Aufnahmen bleiben im Archiv.")
        }
        .sheet(item: $share) { item in
            ActivitySheet(urls: item.urls)
        }
        .background { shortcuts }
    }

    private var shortcuts: some View {
        ZStack {
            Button("Rückgängig") { undo() }.keyboardShortcut("z", modifiers: .command)
            Button("Wiederholen") { redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
            Button("Entfernen") { removeSelected() }.keyboardShortcut(.delete, modifiers: [])
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var empty: some View {
        VStack(spacing: Spacing.m) {
            Text("Noch kein Board.")
                .font(Typography.value)
                .foregroundStyle(theme.dim)
            WideButton(title: "Board anlegen", prominent: true) {
                nameText = ""
                naming = true
            }
            .frame(maxWidth: 240)
        }
    }

    // MARK: - Abbildung

    private func toView(_ point: CGPoint, size: CGSize) -> CGPoint {
        CGPoint(x: point.x * scale + offset.width + size.width / 2, y: point.y * scale + offset.height + size.height / 2)
    }

    private func toWorld(_ point: CGPoint, size: CGSize) -> CGPoint {
        CGPoint(x: (point.x - offset.width - size.width / 2) / scale, y: (point.y - offset.height - size.height / 2) / scale)
    }

    // MARK: - Fläche

    private func surface(_ board: Board, size: CGSize) -> some View {
        ZStack {
            // Grund: Ziehen verschiebt die Fläche, zwei Finger vergrößern, ein Tipp hebt die Auswahl auf.
            Canvas { context, canvasSize in
                guard board.grid else { return }
                let step = BoardMath.gridStep * scale
                guard step >= 12 else { return }
                let origin = toView(.zero, size: canvasSize)
                var x = origin.x.truncatingRemainder(dividingBy: step)
                while x < canvasSize.width {
                    var y = origin.y.truncatingRemainder(dividingBy: step)
                    while y < canvasSize.height {
                        context.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: .color(theme.dim.opacity(0.45)))
                        y += step
                    }
                    x += step
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        let start = panStart ?? offset
                        panStart = start
                        offset = CGSize(width: start.width + value.translation.width, height: start.height + value.translation.height)
                    }
                    .onEnded { _ in panStart = nil }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        let start = zoomStart ?? scale
                        zoomStart = start
                        let next = min(max(start * value.magnification, 0.15), 6)
                        // Die Mitte des Fensters bleibt beim Vergrößern stehen.
                        offset = CGSize(width: offset.width * next / scale, height: offset.height * next / scale)
                        scale = next
                    }
                    .onEnded { _ in zoomStart = nil }
            )
            .onTapGesture { selected = nil }
            .dropDestination(for: String.self) { ids, location in
                drop(ids, at: toWorld(location, size: size))
            }

            ForEach(board.ordered) { item in
                piece(item, size: size)
            }

            ink(board, size: size)
                .allowsHitTesting(false)

            ForEach(guides, id: \.self) { guide in
                let position = toView(CGPoint(x: guide.position, y: guide.position), size: size)
                Rectangle()
                    .fill(Palette.signalRed)
                    .frame(width: guide.vertical ? 1 : size.width, height: guide.vertical ? size.height : 1)
                    .position(x: guide.vertical ? position.x : size.width / 2, y: guide.vertical ? size.height / 2 : position.y)
                    .allowsHitTesting(false)
            }

            if let id = selected, let item = board.items.first(where: { $0.id == id }), !drawing {
                handle(item, size: size)
            }

            if drawing {
                // Stift oder Finger zeichnen; die Stücke darunter bleiben währenddessen liegen.
                StrokeCanvas(
                    onSegment: { _, to, _ in draft.append(toWorld(to, size: size)) },
                    onEnd: { finishStroke() }
                )
            }
        }
        .clipped()
    }

    /// Ein Stück auf der Fläche.
    private func piece(_ item: BoardItem, size: CGSize) -> some View {
        let position = toView(CGPoint(x: item.x, y: item.y), size: size)
        let isSelected = item.id == selected
        return Group {
            switch item.kind {
            case .photo(let id):
                if let shot = app.library.shots.first(where: { $0.id == id }) {
                    Color(hex: 0x1A1A19)
                        .overlay { DevelopedImage(shot: shot, maxLongSide: item.width * Double(scale) > 320 ? 1200 : 600, fill: true) }
                        .clipped()
                } else {
                    // Die Aufnahme wurde gelöscht; ihr Platz bleibt sichtbar, damit das Board nicht stillschweigend anders aussieht.
                    Color(hex: 0x1A1A19)
                        .overlay {
                            Image(systemName: "photo")
                                .foregroundStyle(Palette.silver)
                        }
                }
            case .note(let text):
                Palette.paper
                    .overlay(alignment: .topLeading) {
                        Text(text)
                            .font(.system(size: max(item.width * 0.075 * Double(scale), 4), weight: .medium))
                            .foregroundStyle(Palette.carbon)
                            .padding(item.width * 0.07 * Double(scale))
                    }
                    .clipped()
            }
        }
        .frame(width: item.width * Double(scale), height: item.height * Double(scale))
        .overlay {
            if isSelected { Rectangle().strokeBorder(Palette.signalRed, lineWidth: 1.5) }
        }
        .rotationEffect(.degrees(item.rotation))
        .position(position)
        .onTapGesture {
            app.camera.haptics.detent()
            selected = isSelected ? nil : item.id
        }
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    let start = moving ?? item
                    if moving == nil {
                        moving = item
                        selected = item.id
                    }
                    var moved = start
                    moved.x = start.x + Double(value.translation.width / scale)
                    moved.y = start.y + Double(value.translation.height / scale)
                    let snapped = BoardMath.snap(moved, among: board?.items ?? [], threshold: Double(8 / scale), grid: board?.grid == true)
                    guides = snapped.guides
                    mutate { $0.update(item.id) { $0.x = snapped.x; $0.y = snapped.y } }
                }
                .onEnded { _ in
                    moving = nil
                    guides = []
                    commit()
                }
        )
        .hoverEffect(.lift)
        .allowsHitTesting(!drawing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.shotID == nil ? "Notiz" : "Aufnahme")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// Der Griff an der Ecke des gewählten Stücks: ziehen ändert Größe und Drehung zugleich.
    private func handle(_ item: BoardItem, size: CGSize) -> some View {
        let angle = item.rotation * .pi / 180
        let cornerX = item.width / 2
        let cornerY = item.height / 2
        let world = CGPoint(
            x: item.x + cornerX * cos(angle) - cornerY * sin(angle),
            y: item.y + cornerX * sin(angle) + cornerY * cos(angle)
        )
        return Circle()
            .fill(Palette.signalRed)
            .frame(width: 18, height: 18)
            .overlay(Circle().strokeBorder(Palette.ivory, lineWidth: 1.5))
            .frame(width: Spacing.touch, height: Spacing.touch)
            .contentShape(Rectangle())
            .position(toView(world, size: size))
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas"))
                    .onChanged { value in
                        let start = moving ?? item
                        moving = start
                        let result = BoardMath.resize(
                            start, handleFrom: toWorld(value.startLocation, size: size), to: toWorld(value.location, size: size)
                        )
                        mutate { $0.update(item.id) { $0.width = result.width; $0.rotation = result.rotation } }
                    }
                    .onEnded { _ in
                        moving = nil
                        commit()
                    }
            )
            .accessibilityLabel("Größe und Drehung")
    }

    private func ink(_ board: Board, size: CGSize) -> some View {
        let scale = scale
        let offset = offset
        let draft = draft
        let inkRed = inkRed
        return Canvas { context, canvasSize in
            func path(_ points: [CGPoint]) -> Path {
                var path = Path()
                func project(_ point: CGPoint) -> CGPoint {
                    CGPoint(x: point.x * scale + offset.width + canvasSize.width / 2, y: point.y * scale + offset.height + canvasSize.height / 2)
                }
                guard let first = points.first else { return path }
                path.move(to: project(first))
                for point in points.dropFirst() { path.addLine(to: project(point)) }
                return path
            }
            for stroke in board.strokes {
                let points = stride(from: 0, to: stroke.points.count - 1, by: 2).map { CGPoint(x: stroke.points[$0], y: stroke.points[$0 + 1]) }
                context.stroke(
                    path(points), with: .color(stroke.red ? Palette.signalRed : Palette.ivory),
                    style: StrokeStyle(lineWidth: stroke.width * scale, lineCap: .round, lineJoin: .round)
                )
            }
            if draft.count > 1 {
                context.stroke(
                    path(draft), with: .color(inkRed ? Palette.signalRed : Palette.ivory),
                    style: StrokeStyle(lineWidth: 3 * scale, lineCap: .round, lineJoin: .round)
                )
            }
        }
    }

    // MARK: - Bedienung

    private func chrome(_ board: Board, size: CGSize) -> some View {
        ZStack {
            // Ablage: die jüngsten Aufnahmen. Antippen legt eine in die Mitte, ziehen legt sie an die Stelle.
            if shelfOpen, !drawing {
                shelf(size: size)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }

            VStack(spacing: Spacing.xs) {
                if let id = selected, let item = board.items.first(where: { $0.id == id }), !drawing {
                    selectionBar(item)
                        .transition(.opacity.combined(with: .offset(y: 8)))
                }
                toolBar(board, size: size)
            }
            .padding(.bottom, insets.bottom + Spacing.s)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)

            boardMenu(board)
                .padding(.top, insets.top + MenuBar.height + Spacing.xs)
                .padding(.trailing, Spacing.s)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .animation(Motion.quick, value: selected)
        .animation(Motion.settle, value: shelfOpen)
        .animation(Motion.quick, value: drawing)
    }

    private func shelf(size: CGSize) -> some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(app.library.shots.reversed().prefix(120)) { shot in
                    Color(hex: 0x1A1A19)
                        .aspectRatio(2.0 / 3.0, contentMode: .fit)
                        .overlay { DevelopedImage(shot: shot, maxLongSide: 300, fill: true) }
                        .clipped()
                        .contentShape(Rectangle())
                        .draggable(shot.id.uuidString)
                        .onTapGesture {
                            app.camera.haptics.detent()
                            let centre = toWorld(CGPoint(x: size.width / 2, y: size.height / 2), size: size)
                            mutate { selected = $0.addPhoto(shot.id, at: centre) }
                            commit()
                        }
                        .hoverEffect(.highlight)
                        .accessibilityLabel("Aufnahme \(shot.frameNumber) auf das Board legen")
                        .accessibilityAddTraits(.isButton)
                }
            }
            .padding(6)
        }
        .scrollIndicators(.hidden)
        .frame(width: 96)
        .background(Palette.carbon.opacity(0.86))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.leading, Spacing.s)
        .padding(.top, insets.top + MenuBar.height + Spacing.xs)
        .padding(.bottom, insets.bottom + 84)
    }

    private func toolBar(_ board: Board, size: CGSize) -> some View {
        HStack(spacing: 0) {
            tool("photo.on.rectangle", label: "Ablage", active: shelfOpen && !drawing) { shelfOpen.toggle() }
            tool("note.text.badge.plus", label: "Notiz") {
                editingNote = nil
                noteText = ""
                noting = true
            }
            tool(drawing ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle", label: "Zeichnen", active: drawing) {
                selected = nil
                drawing.toggle()
            }
            if drawing {
                Button {
                    inkRed.toggle()
                } label: {
                    Circle()
                        .fill(inkRed ? Palette.signalRed : Palette.ivory)
                        .frame(width: 18, height: 18)
                        .overlay(Circle().strokeBorder(Palette.ivory.opacity(0.5)))
                        .frame(width: 48, height: Spacing.touch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScale())
                .accessibilityLabel("Farbe des Strichs")
                .accessibilityValue(inkRed ? "Rot" : "Hell")
            }
            tool(board.grid ? "circle.grid.3x3.fill" : "circle.grid.3x3", label: "Raster", active: board.grid) {
                change { $0.grid.toggle() }
            }
            tool("arrow.uturn.backward", label: "Rückgängig", enabled: history?.canUndo == true) { undo() }
            tool("arrow.uturn.forward", label: "Wiederholen", enabled: history?.canRedo == true) { redo() }
            tool("arrow.up.left.and.arrow.down.right", label: "Alles zeigen", enabled: board.bounds != nil) { fit(board, size: size) }
            tool(busy ? "ellipsis" : "square.and.arrow.up", label: "Board als Bild ausgeben", enabled: board.bounds != nil && !busy) { export(board) }
        }
        .foregroundStyle(Palette.ivory)
        .padding(.horizontal, Spacing.xs)
        .frame(height: 52)
        .background(Palette.carbon.opacity(0.9))
        .clipShape(Capsule())
    }

    private func tool(_ symbol: String, label: String, active: Bool = false, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button {
            app.camera.haptics.detent()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(active ? Palette.signalRed : Palette.ivory)
                .frame(width: 48, height: Spacing.touch)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .hoverEffect(.highlight)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// Was mit dem gewählten Stück geschieht.
    private func selectionBar(_ item: BoardItem) -> some View {
        HStack(spacing: 0) {
            tool("square.3.layers.3d.top.filled", label: "Nach vorn") {
                change { $0.bringToFront(item.id) }
            }
            tool("square.3.layers.3d.bottom.filled", label: "Nach hinten") {
                change { $0.sendToBack(item.id) }
            }
            if let shotID = item.shotID, let shot = app.library.shots.first(where: { $0.id == shotID }) {
                tool("slider.horizontal.3", label: "Im Darkroom öffnen") {
                    withAnimation(Motion.settle) { app.openInDarkroom(shot) }
                }
            } else if case .note(let text) = item.kind {
                tool("pencil", label: "Notiz ändern") {
                    editingNote = item.id
                    noteText = text
                    noting = true
                }
            }
            tool("trash", label: "Vom Board nehmen") { removeSelected() }
        }
        .padding(.horizontal, Spacing.xs)
        .frame(height: 48)
        .background(Palette.carbon.opacity(0.9))
        .clipShape(Capsule())
    }

    private func boardMenu(_ board: Board) -> some View {
        Menu {
            ForEach(store.boards) { other in
                Button {
                    open(other)
                } label: {
                    if other.id == board.id {
                        Label(other.name, systemImage: "checkmark")
                    } else {
                        Text(other.name)
                    }
                }
            }
            Divider()
            Button {
                nameText = ""
                naming = true
            } label: {
                Label("Neues Board", systemImage: "plus")
            }
            Button {
                nameText = board.name
                renaming = true
            } label: {
                Label("Umbenennen", systemImage: "pencil")
            }
            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                Label("Board löschen", systemImage: "trash")
            }
        } label: {
            HStack(spacing: 6) {
                Text(board.name)
                    .font(.system(size: 15, weight: .bold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(theme.dim)
            }
            .foregroundStyle(theme.ink)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(theme.fill)
            .clipShape(Capsule())
        }
        .accessibilityLabel("Board: \(board.name)")
    }

    // MARK: - Ablauf

    private func open(_ target: Board) {
        board = target
        history = BoardHistory(target)
        selected = nil
        offset = .zero
        scale = 1
    }

    /// Ändert das Board, ohne den Stand schon festzuhalten; für laufende Gesten.
    private func mutate(_ body: (inout Board) -> Void) {
        guard var current = board else { return }
        body(&current)
        board = current
    }

    /// Hält den Stand im Verlauf fest und sichert ihn.
    private func commit() {
        guard let board else { return }
        history?.push(board)
        store.save(board)
    }

    private func change(_ body: (inout Board) -> Void) {
        mutate(body)
        commit()
    }

    private func undo() {
        guard let previous = history?.undo() else { return }
        board = previous
        selected = nil
        store.save(previous)
    }

    private func redo() {
        guard let next = history?.redo() else { return }
        board = next
        selected = nil
        store.save(next)
    }

    private func removeSelected() {
        guard let id = selected else { return }
        selected = nil
        change { $0.remove(id) }
    }

    private func drop(_ ids: [String], at point: CGPoint) -> Bool {
        let known = Set(app.library.shots.map(\.id))
        let shots = ids.compactMap(UUID.init(uuidString:)).filter(known.contains)
        guard !shots.isEmpty else { return false }
        mutate { board in
            for (index, shot) in shots.enumerated() {
                selected = board.addPhoto(shot, at: CGPoint(x: point.x + CGFloat(index) * 24, y: point.y + CGFloat(index) * 24))
            }
        }
        commit()
        return true
    }

    private func finishStroke() {
        defer { draft = [] }
        guard draft.count > 1 else { return }
        let points = draft.flatMap { [Double($0.x), Double($0.y)] }
        change { $0.strokes.append(InkStroke(points: points, width: 3, red: inkRed)) }
    }

    private func saveNote() {
        guard let text = noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : noteText else {
            editingNote = nil
            return
        }
        if let id = editingNote {
            change { $0.update(id) { $0.kind = .note(text) } }
        } else {
            // Neue Notizen landen in der Mitte des Fensters.
            let centre = CGPoint(x: -offset.width / scale, y: -offset.height / scale)
            mutate { selected = $0.addNote(text, at: centre) }
            commit()
        }
        editingNote = nil
    }

    /// Zeigt das ganze Board im Fenster.
    private func fit(_ board: Board, size: CGSize) {
        guard let bounds = board.bounds, bounds.width > 0, bounds.height > 0 else { return }
        let next = min(max(min(size.width * 0.8 / bounds.width, size.height * 0.7 / bounds.height), 0.15), 6)
        withAnimation(Motion.settle) {
            scale = next
            offset = CGSize(width: -bounds.midX * next, height: -bounds.midY * next)
        }
    }

    /// Gibt das Board als Bild aus. Die Aufnahmen werden dafür frisch entwickelt.
    private func export(_ board: Board) {
        guard let developer = app.developer else { return }
        busy = true
        Task {
            var images: [UUID: CGImage] = [:]
            for id in Set(board.items.compactMap(\.shotID)) {
                guard let shot = app.library.shots.first(where: { $0.id == id }) else { continue }
                images[id] = await developer.image(for: shot, maxLongSide: 1200)?.cgImage
            }
            let data = BoardRenderer.render(board, images: images)?.jpegData(compressionQuality: 0.92)
            busy = false
            let safeName = board.name.components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: "-")
            if let data, let url = try? Exporter.writeTemporary(data, name: "form35-\(safeName).jpg") {
                share = ShareItem(url: url)
            } else {
                app.library.notice = "Das Board ließ sich nicht ausgeben."
            }
        }
    }
}
