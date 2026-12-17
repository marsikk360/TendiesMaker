import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct ExportItem: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct EditorView: View {
    @StateObject private var project: Project
    @State private var tab = 0
    @State private var pickerItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var showVideoPicker = false
    @State private var exportItem: ExportItem?
    @State private var showPublish = false
    @ObservedObject private var publishStore = PublishStore.shared
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("brushPanelOnLeft") private var brushOnLeft = false
    @State private var videoItem: PhotosPickerItem?
    @State private var videoBusy = false
    @State private var errorText: String?
    @State private var showImporter = false
    @State private var showPreview = false
    @State private var nameKind: ExportKind?          // какой формат экспортируем (открывает лист с именем)
    @State private var exportName = ""
    @State private var pendingExport: (kind: ExportKind, name: String)?

    init(project: Project) {
        _project = StateObject(wrappedValue: project)
    }

    var body: some View {
        VStack(spacing: 0) {
            CanvasStage(project: project)
                .frame(maxHeight: .infinity)
                .background(Color(white: 0.08))
                .overlay(alignment: brushOnLeft ? .leading : .trailing) {
                    if project.drawingLayerID != nil {
                        DrawingToolbar(project: project, onLeft: $brushOnLeft)
                    }
                }

            stateBar

            Picker("", selection: $tab) {
                Text("Слои").tag(0)
                Text("Свойства").tag(1)
                Text("Состояния").tag(2)
                Text("Проект").tag(3)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 8)
            .padding(.bottom, 6)

            panel
                .frame(height: 270)
        }
        .navigationTitle(project.name)
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if videoBusy {
                ProgressView("Обработка видео…")
                    .padding(20)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
        }

        .toolbar {
            ToolbarItemGroup(placement: .navigationBarLeading) {
                // Один значок на всю добавку слоёв — отдельные иконки для фото/видео рядом с ним
                // забивали панель и сталкивали «глаз» предпросмотра за край (его не было видно).
                Menu {
                    Button("Фигура") { project.add(.shape) }
                    Button("Градиент") { project.add(.gradient) }
                    Button("Текст") { project.add(.text) }
                    Button("Частицы (снег, дождь…)") { project.add(.particles) }
                    Button { project.beginDrawing() } label: { Label("Кисть (рисунок)", systemImage: "paintbrush.pointed") }
                    Button { showPhotoPicker = true } label: { Label("Фото", systemImage: "photo") }
                    Button { showVideoPicker = true } label: { Label("Видео", systemImage: "video") }
                } label: {
                    Image(systemName: "plus")
                }
                .photosPicker(isPresented: $showPhotoPicker, selection: $pickerItem, matching: .images)
                .photosPicker(isPresented: $showVideoPicker, selection: $videoItem, matching: .videos)
            }
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    project.finishDrawing()
                    project.selectedID = nil
                    showPreview = true
                } label: {
                    Image(systemName: "eye")
                }
                Button { project.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(!project.canUndo)
                Button { project.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(!project.canRedo)
                Menu {
                    Button { startExport(.tendies) } label: {
                        Label("Экспорт .tendies", systemImage: "square.and.arrow.up")
                    }
                    Button { openPublish() } label: {
                        Label(publishStore.isPublished(project.id) ? "Опубликовано…" : "Опубликовать",
                              systemImage: "paperplane")
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
            }
        }
        .onChange(of: videoItem) { item in
            guard let item else { return }
            Task {
                videoBusy = true
                defer { videoBusy = false; videoItem = nil }
                do {
                    guard let movie = try await item.loadTransferable(type: PickedMovie.self) else { throw VideoError.empty }
                    let result = try await VideoFrames.extract(from: movie.url)
                    try? FileManager.default.removeItem(at: movie.url)
                    project.addVideo(result)
                    tab = 1
                } catch {
                    errorText = error.localizedDescription
                }
            }
        }
        .onChange(of: pickerItem) { item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    project.addImage(data)
                    tab = 1
                }
                pickerItem = nil
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url):
                do { try project.importTemplate(from: url) } catch { errorText = error.localizedDescription }
            case .failure(let error):
                errorText = error.localizedDescription
            }
        }
        .fullScreenCover(isPresented: $showPreview) {
            PreviewView(project: project)
        }
        .sheet(item: $nameKind, onDismiss: finishExport) { kind in
            ExportNameSheet(kind: kind, name: $exportName) { name in
                pendingExport = (kind, name)
                nameKind = nil
            } onCancel: {
                nameKind = nil
            }
        }
        .sheet(isPresented: $showPublish) {
            PublishSheet(name: project.name,
                         initial: publishStore.info(project.id)?.description ?? "",
                         isPublished: publishStore.isPublished(project.id)) { desc in
                project.stopTour()
                project.saveNow()
                publishStore.publish(project.id, description: desc)
                showPublish = false
            } onUnpublish: {
                publishStore.unpublish(project.id)
                showPublish = false
            } onCancel: {
                showPublish = false
            }
        }
        .sheet(item: $exportItem) { item in
            ActivityView(items: item.urls)
        }
        .alert("Ошибка", isPresented: Binding(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
        .onChange(of: project.selectedID) { id in
            if let d = project.drawingLayerID, id != d { project.finishDrawing() }
        }
        .onChange(of: tab) { _ in project.finishDrawing() }
        .onChange(of: scenePhase) { phase in
            if phase != .active {
                project.finishDrawing()
                project.saveNow()
            }
        }
        .onDisappear {
            project.finishDrawing()
            project.saveNow()
        }
    }

    private var stateBar: some View {
        HStack(spacing: 8) {
            Picker("Состояние", selection: $project.state) {
                ForEach(WState.allCases) { s in
                    Text(s.short).tag(s)
                }
            }
            .pickerStyle(.segmented)

            Button {
                if project.isTouring { project.stopTour() } else { project.playTour() }
            } label: {
                Image(systemName: project.isTouring ? "stop.fill" : "play.fill")
                    .frame(width: 34, height: 30)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var panel: some View {
        switch tab {
        case 0:
            LayersPanel(project: project)
        case 1:
            if let id = project.selectedID, let binding = project.binding(for: id) {
                InspectorView(layer: binding, project: project)
            } else {
                Text("Слой не выбран")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        case 2:
            StatesPanel(project: project)
        default:
            ProjectPanel(project: project, showImporter: $showImporter)
        }
    }

    /// Публикация (пока локальная): лист с описанием обоев, дальше проект появляется в «Смотреть».
    private func openPublish() {
        project.finishDrawing()
        project.stopTour()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { showPublish = true }
    }

    /// Шаг 1: останавливаем показ и просим название файла.
    private func startExport(_ kind: ExportKind) {
        project.finishDrawing()
        project.stopTour()
        openNameSheet(kind)
    }

    /// Шаг 2: лист с названием файла (по умолчанию — название проекта).
    private func openNameSheet(_ kind: ExportKind) {
        exportName = ExportFiles.sanitize(project.name)
        // небольшая пауза, чтобы закрылось меню и лист открылся без конфликта
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { nameKind = kind }
    }

    /// Шаг 3: лист с именем закрылся — собираем файл и показываем «Поделиться».
    private func finishExport() {
        guard let item = pendingExport else { return }
        pendingExport = nil
        do {
            let urls: [URL]
            switch item.kind {
            case .tendies: urls = [try project.exportTendies(named: item.name)]
            }
            exportItem = ExportItem(urls: urls)
        } catch {
            errorText = error.localizedDescription
        }
    }

}

/// Лист публикации: описание обоев → в ленту «Смотреть» (пока только на этом устройстве).
struct PublishSheet: View {
    let name: String
    let isPublished: Bool
    var onPublish: (String) -> Void
    var onUnpublish: () -> Void
    var onCancel: () -> Void
    @State private var text: String
    @FocusState private var focused: Bool

    private static let limit = 300

    init(name: String, initial: String, isPublished: Bool,
         onPublish: @escaping (String) -> Void,
         onUnpublish: @escaping () -> Void,
         onCancel: @escaping () -> Void) {
        self.name = name
        self.isPublished = isPublished
        self.onPublish = onPublish
        self.onUnpublish = onUnpublish
        self.onCancel = onCancel
        _text = State(initialValue: initial)
    }

    private var cleaned: String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.limit))
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    ZStack(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("О чём эти обои, что в них особенного…")
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $text)
                            .focused($focused)
                            .frame(minHeight: 110)
                            .onChange(of: text) { v in
                                if v.count > Self.limit { text = String(v.prefix(Self.limit)) }
                            }
                    }
                } header: {
                    Text("Описание — «\(name)»")
                } footer: {
                    HStack {
                        Text("Пока публикация локальная: обои появятся в ленте «Смотреть» на этом устройстве.")
                        Spacer(minLength: 8)
                        Text("\(text.count)/\(Self.limit)").monospacedDigit()
                    }
                }

                if isPublished {
                    Section {
                        Button("Снять с публикации", role: .destructive, action: onUnpublish)
                    }
                }
            }
            .navigationTitle(isPublished ? "Обновить публикацию" : "Публикация")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isPublished ? "Обновить" : "Опубликовать") { onPublish(cleaned) }
                }
            }
        }
        .onAppear { if !isPublished { focused = true } }
        .presentationDetents([.medium, .large])
    }
}

/// Небольшой лист для ввода названия файла перед экспортом.
struct ExportNameSheet: View {
    let kind: ExportKind
    @Binding var name: String
    var onExport: (String) -> Void
    var onCancel: () -> Void
    @FocusState private var focused: Bool

    private var cleaned: String { ExportFiles.sanitize(name) }

    var body: some View {
        NavigationView {
            Form {
                Section("Название файла") {
                    HStack(spacing: 2) {
                        TextField("Название", text: $name)
                            .focused($focused)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .submitLabel(.done)
                            .onSubmit { onExport(cleaned) }
                        Text(".\(kind.ext)").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Экспорт")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Экспорт") { onExport(cleaned) }
                }
            }
        }
        .onAppear { focused = true }
        .presentationDetents([.height(230)])
    }
}

// MARK: - Слои

struct LayersPanel: View {
    @ObservedObject var project: Project

    private func icon(_ k: LayerKind) -> String {
        switch k {
        case .shape: return "square.on.circle"
        case .gradient: return "circle.lefthalf.filled"
        case .text: return "textformat"
        case .image: return "photo"
        case .particles: return "snowflake"
        case .video: return "video"
        case .drawing: return "paintbrush.pointed"
        }
    }

    var body: some View {
        if project.layers.isEmpty {
            Text("Слоёв нет")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(Array(project.zOrdered.reversed())) { l in
                    HStack {
                        Button {
                            project.update(l.id) { $0.visible.toggle() }
                        } label: {
                            Image(systemName: l.visible ? "eye" : "eye.slash")
                                .frame(width: 28)
                        }
                        .buttonStyle(.borderless)

                        Button {
                            project.selectedID = l.id
                        } label: {
                            HStack {
                                Image(systemName: icon(l.kind)).frame(width: 24)
                                Text(l.name)
                                if l.floating {
                                    Text("поверх часов")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if l.id == project.selectedID {
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.primary)
                    }
                }
                .onDelete { offsets in
                    let reversed = Array(project.zOrdered.reversed())
                    for o in offsets { project.delete(reversed[o].id) }
                }
            }
            .listStyle(.plain)
        }
    }
}

// MARK: - Вспомогательные элементы

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var decimals: Int = 0

    var body: some View {
        HStack {
            Text(title)
                .frame(width: 96, alignment: .leading)
            Slider(value: $value, in: range)
            Text(String(format: "%.\(decimals)f", value))
                .monospacedDigit()
                .frame(width: 48, alignment: .trailing)
        }
    }
}

// MARK: - Свойства слоя

struct InspectorView: View {
    @Binding var layer: WLayer
    @ObservedObject var project: Project
    @State private var particlePickerItem: PhotosPickerItem?
    @State private var showFonts = false

    private func frameBinding(_ kp: WritableKeyPath<Frame, Double>) -> Binding<Double> {
        Binding(
            get: { layer.frame(project.state)[keyPath: kp] },
            set: { v in
                var f = layer.frame(project.state)
                f[keyPath: kp] = v
                layer.setFrame(f, in: project.state)
            }
        )
    }

    private var widthBinding: Binding<Double> {
        Binding(
            get: { layer.frame(project.state).width },
            set: { v in
                var f = layer.frame(project.state)
                let ratio = f.height / max(f.width, 0.001)
                f.width = v
                if layer.lockAspect { f.height = max(1, v * ratio) }
                layer.setFrame(f, in: project.state)
            }
        )
    }

    private var heightBinding: Binding<Double> {
        Binding(
            get: { layer.frame(project.state).height },
            set: { v in
                var f = layer.frame(project.state)
                let ratio = f.width / max(f.height, 0.001)
                f.height = v
                if layer.lockAspect { f.width = max(1, v * ratio) }
                layer.setFrame(f, in: project.state)
            }
        )
    }

    var body: some View {
        let c = project.canvasSize
        let W = Double(c.width)
        let H = Double(c.height)
        Form {
            Section("Слой") {
                TextField("Название", text: $layer.name)
                Toggle("Виден", isOn: $layer.visible)
                Toggle("Поверх часов", isOn: $layer.floating)
                ForEach(WState.allCases) { s in
                    Toggle("Показывать: \(s.title)", isOn: Binding(
                        get: { !(layer.hiddenOn ?? []).contains(s) },
                        set: { on in
                            var hidden = Set(layer.hiddenOn ?? [])
                            if on { hidden.remove(s) } else { hidden.insert(s) }
                            layer.hiddenOn = hidden.isEmpty ? nil : WState.allCases.filter { hidden.contains($0) }
                        }
                    ))
                }
                HStack(spacing: 6) {
                    Button("Выше") { project.move(layer.id, by: 1) }
                        .rowButton()
                    Button("Ниже") { project.move(layer.id, by: -1) }
                        .rowButton()
                    Button("Дубль") { project.duplicate(layer.id) }
                        .rowButton()
                    Button("Удалить", role: .destructive) { project.delete(layer.id) }
                        .rowButton()
                }
                .buttonStyle(.borderless)
            }

            Section("Вид") {
                switch layer.kind {
                case .shape:
                    Picker("Форма", selection: $layer.shape) {
                        ForEach(ShapeType.allCases) { Text($0.rawValue).tag($0) }
                    }
                    ColorPicker("Цвет", selection: $layer.fill.color)
                    if layer.shape == .rect {
                        SliderRow(title: "Скругление", value: $layer.cornerRadius, range: 0...200)
                    }
                case .gradient:
                    ColorPicker("Цвет сверху", selection: $layer.fill.color)
                    ColorPicker("Цвет снизу", selection: $layer.fill2.color)
                case .text:
                    TextField("Текст", text: $layer.text, axis: .vertical)
                    Button { showFonts = true } label: {
                        HStack {
                            Text("Шрифт")
                            Spacer()
                            Text(layer.fontFamily ?? TextStyle.defaultFamily)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    HStack(spacing: 8) {
                        FontStyleButton(icon: "bold", isOn: Binding(
                            get: { layer.fontBold ?? false },
                            set: { layer.fontBold = $0 ? true : nil }))
                        FontStyleButton(icon: "italic", isOn: Binding(
                            get: { layer.fontItalic ?? false },
                            set: { layer.fontItalic = $0 ? true : nil }))
                        FontStyleButton(icon: "underline", isOn: Binding(
                            get: { layer.fontUnderline ?? false },
                            set: { layer.fontUnderline = $0 ? true : nil }))
                    }
                    ColorPicker("Цвет", selection: $layer.fill.color)
                    SliderRow(title: "Размер", value: $layer.fontSize, range: 8...300)
                case .particles:
                    Picker("Тип", selection: $layer.particles.kind) {
                        ForEach(ParticleKind.allCases) { Text($0.rawValue).tag($0) }
                    }
                    if layer.particleImageData == nil {
                        ColorPicker("Цвет", selection: $layer.fill.color)
                    }
                    SliderRow(title: "Количество", value: $layer.particles.count, range: 1...80, decimals: 0)
                    SliderRow(title: "Размер", value: $layer.particles.size, range: 1...40, decimals: 0)
                    SliderRow(title: "Скорость", value: $layer.particles.speed, range: 0.2...4, decimals: 1)
                    SliderRow(title: layer.particles.kind == .rain ? "Наклон" : "Покачивание",
                              value: $layer.particles.sway, range: 0...1, decimals: 2)
                    SliderRow(title: "Исчезание", value: $layer.particles.fadeAmount, range: 0...1, decimals: 2)
                    HStack {
                        PhotosPicker(selection: $particlePickerItem, matching: .images) {
                            Text(layer.particleImageData == nil ? "Своя картинка частицы" : "Заменить картинку")
                        }
                        if layer.particleImageData != nil {
                            Button("Сбросить", role: .destructive) { layer.particleImageData = nil }
                        }
                    }
                    .buttonStyle(.borderless)
                    .onChange(of: particlePickerItem) { item in
                        guard let item else { return }
                        Task {
                            if let data = try? await item.loadTransferable(type: Data.self) {
                                layer.particleImageData = data
                            }
                            particlePickerItem = nil
                        }
                    }
                case .image:
                    SliderRow(title: "Скругление", value: $layer.cornerRadius, range: 0...200)
                    HStack {
                        Button("Вписать") { project.fitImage(layer.id, mode: .fit) }
                            .rowButton()
                        Button("Заполнить") { project.fitImage(layer.id, mode: .fill) }
                            .rowButton()
                        Button("Растянуть") { project.fitImage(layer.id, mode: .stretch) }
                            .rowButton()
                    }
                    .buttonStyle(.borderless)
                case .video:
                    SliderRow(title: "Скругление", value: $layer.cornerRadius, range: 0...200)
                    HStack {
                        Button("Вписать") { project.fitImage(layer.id, mode: .fit) }
                            .rowButton()
                        Button("Заполнить") { project.fitImage(layer.id, mode: .fill) }
                            .rowButton()
                        Button("Растянуть") { project.fitImage(layer.id, mode: .stretch) }
                            .rowButton()
                    }
                    .buttonStyle(.borderless)
                    Text("Кадров: \(layer.videoFrames?.count ?? 0)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                case .drawing:
                    Button { project.resumeDrawing(layer.id) } label: {
                        Label("Дорисовать кистью", systemImage: "paintbrush.pointed")
                    }
                    .buttonStyle(.borderless)
                    Button("Стереть весь рисунок", role: .destructive) { project.clearStrokes(layer.id) }
                        .buttonStyle(.borderless)
                    Text("Штрихов: \(layer.strokes?.count ?? 0)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Выбранный рисунок в редакторе всегда виден целиком. Как он дорисовывается — смотри в предпросмотре (глаз) или сними выделение. Ползунок «Прорисовка» ниже задаётся для каждого состояния отдельно. В .tendies вместо рисования по линии рисунок плавно проявляется.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Положение · \(project.state.title)") {
                if project.state != .locked {
                    Button("Сбросить положение") { layer.overrides[project.state.rawValue] = nil }
                        .buttonStyle(.borderless)
                }
                Toggle("Сохранять пропорции", isOn: $layer.lockAspect)
                SliderRow(title: "X", value: frameBinding(\.x), range: -W...(2 * W))
                SliderRow(title: "Y", value: frameBinding(\.y), range: -H...(2 * H))
                SliderRow(title: "Ширина", value: widthBinding, range: 1...(3 * W))
                SliderRow(title: "Высота", value: heightBinding, range: 1...(3 * H))
                SliderRow(title: "Поворот", value: frameBinding(\.rotation), range: -180...180)
                SliderRow(title: "Прозрачность", value: frameBinding(\.opacity), range: 0...1, decimals: 2)
                if layer.kind == .drawing {
                    SliderRow(title: "Прорисовка", value: frameBinding(\.reveal), range: 0...1, decimals: 2)
                }
                Button("По центру") { project.center(layer.id) }
                    .buttonStyle(.borderless)
            }

            Section("Анимация (всегда в цикле)") {
                Picker("Тип", selection: $layer.anim) {
                    ForEach(AnimKind.allCases) { Text($0.rawValue).tag($0) }
                }
                if layer.anim != .none {
                    SliderRow(title: "Длительность", value: $layer.duration, range: 0.5...20, decimals: 1)
                    if layer.anim != .rotate {
                        SliderRow(title: "Сила", value: $layer.amount, range: 0.05...1, decimals: 2)
                    }
                }
            }
        }
        .sheet(isPresented: $showFonts) {
            FontPickerView(selected: $layer.fontFamily, sample: layer.text)
        }
    }
}

// MARK: - Состояния

struct StatesPanel: View {
    @ObservedObject var project: Project
    @State private var dim: Double = 0.5

    var body: some View {
        Form {
            Section("Текущее состояние: \(project.state.title)") {
                Button(project.isTouring ? "Остановить показ" : "Показать все переходы") {
                    if project.isTouring { project.stopTour() } else { project.playTour() }
                }
                if project.state != .locked {
                    Button("Сбросить «\(project.state.title)» как в «Заблокирован»", role: .destructive) {
                        project.resetState(project.state)
                    }
                }
            }

            Section("Переход") {
                SliderRow(title: "Длительность", value: $project.transitionDuration, range: 0.2...2.5, decimals: 1)
                Toggle("Показывать часы в превью", isOn: $project.showClock)
            }

            Section("Быстрый AOD") {
                SliderRow(title: "Яркость", value: $dim, range: 0...1, decimals: 2)
                Button("Применить к AOD") { project.dimSleep(dim) }
            }
        }
    }
}

// MARK: - Проект

struct ProjectPanel: View {
    @ObservedObject var project: Project
    @Binding var showImporter: Bool
    @State private var confirmClear = false

    private var presets: [(String, CGSize)] { [
        ("Этот iPhone · \(Int(DeviceScreen.size.w))×\(Int(DeviceScreen.size.h))", DeviceScreen.cgSize),
        ("iPhone 12–14 · 390×844", CGSize(width: 390, height: 844)),
        ("iPhone 15/16 · 393×852", CGSize(width: 393, height: 852)),
        ("Pro Max · 430×932", CGSize(width: 430, height: 932)),
    ] }

    var body: some View {
        Form {
            Section("Проект") {
                TextField("Название проекта", text: $project.name)
            }

            Section("Светлая и тёмная тема") {
                Toggle("Отдельные обои для тёмной темы", isOn: Binding(
                    get: { project.darkEnabled },
                    set: { on in
                        if on { project.enableDark() } else { project.disableDark() }
                    }))
                if project.darkEnabled {
                    Picker("Редактируем", selection: Binding(
                        get: { project.editingDark },
                        set: { project.switchTheme(toDark: $0) })) {
                        Text("Светлая").tag(false)
                        Text("Тёмная").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
            }

            Section("Холст") {
                ColorPicker("Цвет фона", selection: $project.background.color)
                Menu("Размер: \(Int(project.canvasSize.width))×\(Int(project.canvasSize.height))") {
                    ForEach(presets, id: \.0) { p in
                        Button(p.0) { project.canvasSize = p.1 }
                    }
                }
            }

            Section(header: Text("Экспорт в .tendies"),
                    footer: Text("Под часами — Background, поверх часов — Floating. Чтобы часы были за слоями, включи «Эффект глубины» на экране блокировки.")) {
                if let name = project.templateName {
                    HStack {
                        Image(systemName: "doc.zipper")
                        Text(name).lineLimit(1)
                        Spacer()
                        Button("Убрать", role: .destructive) { project.removeTemplate() }
                            .buttonStyle(.borderless)
                    }
                    Button("Заменить свой шаблон") { showImporter = true }
                } else {
                    Button("Использовать свой шаблон .tendies") { showImporter = true }
                }
                Toggle("Поверх часов: Foreground вместо Floating", isOn: $project.frontInForeground)
                Toggle("Ось Y сверху вниз (geometryFlipped)", isOn: $project.flipY)
            }

            Section {
                Button("Очистить все слои", role: .destructive) { confirmClear = true }
            }
        }
        .confirmationDialog("Удалить все слои этого проекта?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Удалить всё", role: .destructive) { project.clearAll() }
            Button("Отмена", role: .cancel) {}
        }
    }
}

private extension View {
    /// Кнопки в одной строке делят ширину поровну и не переносят подпись, поэтому строка не «ездит».
    func rowButton() -> some View {
        self.frame(maxWidth: .infinity)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}
