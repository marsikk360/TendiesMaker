import SwiftUI
import UIKit

/// Папка проектов — открывается при каждом запуске приложения.
struct ProjectsListView: View {
    @State private var metas: [ProjectMeta] = []
    @State private var path: [UUID] = []
    @State private var renaming: ProjectMeta?
    @State private var newName = ""
    @State private var confirmDelete: ProjectMeta?
    @State private var creating = false
    @State private var showInfo = false
    @State private var covers: [UUID: UIImage] = [:]

    private let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if metas.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "square.stack.3d.up.slash")
                            .font(.system(size: 44))
                            .foregroundStyle(.secondary)
                        Text("Проектов нет")
                            .foregroundStyle(.secondary)
                        Button("Создать проект", action: startCreate)
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(metas) { m in
                            NavigationLink(value: m.id) {
                                row(m)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                // полный свайп удаляет сразу, без второго подтверждения
                                Button(role: .destructive) { remove(m) } label: {
                                    Label("Удалить", systemImage: "trash")
                                }
                                Button { duplicate(m) } label: {
                                    Label("Дублировать", systemImage: "doc.on.doc")
                                }
                                .tint(.gray)
                            }
                            .contextMenu {
                                Button { startRename(m) } label: { Label("Переименовать", systemImage: "pencil") }
                                Button { duplicate(m) } label: { Label("Дублировать", systemImage: "doc.on.doc") }
                                Button(role: .destructive) { confirmDelete = m } label: {
                                    Label("Удалить", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Проекты")
            .navigationDestination(for: UUID.self) { id in
                EditorView(project: Project(id: id, name: metas.first { $0.id == id }?.name ?? "Проект"))
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink { TendiesSettings() } label: {
                        Image(systemName: "gearshape")
                    }.accessibilityLabel("Настройки")
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { withAnimation(.easeOut(duration: 0.2)) { showInfo = true } } label: {
                        Image(systemName: "info.circle")
                    }
                    .accessibilityLabel("О приложении")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: startCreate) {
                        Image(systemName: "plus")
                    }
                }
            }
            .onAppear(perform: reload)
            .alert("Новый проект", isPresented: $creating) {
                TextField("Название", text: $newName)
                Button("Отмена", role: .cancel) {}
                Button("Создать") { createAndOpen() }
            }
            .alert("Переименовать проект", isPresented: Binding(
                get: { renaming != nil },
                set: { if !$0 { renaming = nil } }
            )) {
                TextField("Название", text: $newName)
                Button("Отмена", role: .cancel) {}
                Button("Сохранить") {
                    if let m = renaming, !newName.trimmingCharacters(in: .whitespaces).isEmpty {
                        ProjectStore.rename(m.id, to: newName)
                        reload()
                    }
                }
            }
            .confirmationDialog("Удалить проект «\(confirmDelete?.name ?? "")»?",
                                isPresented: Binding(
                                    get: { confirmDelete != nil },
                                    set: { if !$0 { confirmDelete = nil } }
                                ),
                                titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    if let m = confirmDelete {
                        ProjectStore.delete(m.id)
                        reload()
                    }
                }
                Button("Отмена", role: .cancel) {}
            }
        }
        .overlay {
            if showInfo {
                InfoOverlay { withAnimation(.easeOut(duration: 0.2)) { showInfo = false } }
                    .transition(.opacity)
            }
        }
    }

    private func row(_ m: ProjectMeta) -> some View {
        let w: CGFloat = 44
        let h = min(max(w * CGFloat(m.canvasH) / CGFloat(max(m.canvasW, 1)), 44), 110)
        return HStack(spacing: 12) {
            Group {
                if let img = covers[m.id] {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                } else {
                    Accent.gradient
                }
            }
            .frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.white.opacity(0.15), lineWidth: 0.5))

            VStack(alignment: .leading, spacing: 3) {
                Text(m.name).font(.body).lineLimit(1)
                Text("\(layersWord(m.layerCount)) · \(dateFormatter.string(from: m.modified))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }

    private func layersWord(_ n: Int) -> String {
        let a = n % 100, b = n % 10
        if a >= 11 && a <= 14 { return "\(n) слоёв" }
        if b == 1 { return "\(n) слой" }
        if b >= 2 && b <= 4 { return "\(n) слоя" }
        return "\(n) слоёв"
    }

    private func reload() {
        metas = ProjectStore.loadIndex()
        var map: [UUID: UIImage] = [:]
        for m in metas { map[m.id] = ProjectCover.load(m.id) }
        covers = map
    }

    private func startCreate() {
        newName = ProjectStore.nextDefaultName()
        creating = true
    }

    private func createAndOpen() {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let meta = ProjectStore.createProject(name: trimmed.isEmpty ? ProjectStore.nextDefaultName() : trimmed)
        reload()
        path.append(meta.id)
    }

    private func remove(_ m: ProjectMeta) {
        ProjectStore.delete(m.id)
        reload()
    }

    private func startRename(_ m: ProjectMeta) {
        newName = m.name
        renaming = m
    }

    private func duplicate(_ m: ProjectMeta) {
        ProjectStore.duplicate(m.id)
        reload()
    }
}


// MARK: - Окно «О приложении»

/// Инфо-окно в стиле системного: на iOS 26 — жидкое стекло, на iOS 18 и ниже — обычный материал.
/// Закрывается тапом по любому месту вне окна.
struct InfoOverlay: View {
    let onClose: () -> Void

    private let telegramURL = URL(string: "https://t.me/iostendies")!
    private let tiktokURL = URL(string: "https://www.tiktok.com/@blin4k777_?_r=1&_t=ZT-9BjgnraeWSt")!

    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onClose)

            VStack(spacing: 16) {
                Text("СОЗДАНО: @Blin4k777")
                    .font(.headline.weight(.bold))
                    .multilineTextAlignment(.center)

                VStack(alignment: .leading, spacing: 12) {
                    linkRow(icon: TelegramIcon(), title: "IOS | TENDIES", url: telegramURL)
                    linkRow(icon: TikTokIcon(), title: "@blin4k777_", url: tiktokURL)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text("Tendies Maker — приложение для создания уникальных анимированных обоев на iPhone. Оно позволяет создавать собственные анимации, настраивать их внешний вид и сохранять готовые работы в специальном формате .tendies, чтобы использовать и переносить их на своём устройстве.\n\nTendies Maker — превращай свои идеи в обои!")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(22)
            .frame(maxWidth: 320)
            .infoCardStyle()
            .padding(.horizontal, 24)
        }
    }

    private func linkRow<Icon: View>(icon: Icon, title: String, url: URL) -> some View {
        HStack(spacing: 12) {
            icon
                .frame(width: 38, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Link(destination: url) {
                Text(title)
                    .underline()
                    .font(.body)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }
}

extension View {
    /// Карточка в стиле системного инфо-окна: жидкое стекло на iOS 26+, обычный материал на более старых.
    /// Общий стиль для всех инфо-оверлеев приложения (окно «О приложении» и т.п.).
    @ViewBuilder
    func infoCardStyle() -> some View {
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
        }
        #else
        self.background(.regularMaterial, in: shape)
            .overlay(shape.stroke(Color.white.opacity(0.12), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
        #endif
    }
}

/// Иконка Telegram, нарисованная в коде (без файлов в ресурсах).
private struct TelegramIcon: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.22, green: 0.68, blue: 0.89), Color(red: 0.12, green: 0.59, blue: 0.78)],
                           startPoint: .top, endPoint: .bottom)
            Image(systemName: "paperplane.fill")
                .font(.system(size: 19, weight: .semibold))
                .foregroundColor(.white)
                .offset(x: -1, y: 1)
        }
    }
}

/// Иконка TikTok из ресурсов (Assets.xcassets/TikTokIcon).
private struct TikTokIcon: View {
    var body: some View {
        Image("TikTokIcon")
            .resizable()
            .interpolation(.high)
            .scaledToFill()
    }
}
