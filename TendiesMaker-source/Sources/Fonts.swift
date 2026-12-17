import SwiftUI
import UIKit
import CoreText
import UniformTypeIdentifiers

// MARK: - Разбор шрифта слоя

/// Один способ собрать шрифт текстового слоя: и редактор (CATextLayer), и экспорт (PNG) берут его отсюда,
/// поэтому на обоях текст выглядит так же, как в приложении.
enum TextStyle {
    static let defaultFamily = "Helvetica Neue"

    struct Resolved {
        let font: UIFont
        /// У семейства нет жирного/курсивного начертания: рисуем «искусственное» (обводка / наклон).
        let synthBold: Bool
        let synthItalic: Bool
    }

    private static func make(_ family: String, _ size: CGFloat, _ bold: Bool, _ italic: Bool) -> UIFont {
        var d = UIFontDescriptor(fontAttributes: [.family: family])
        var traits: UIFontDescriptor.SymbolicTraits = []
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        if !traits.isEmpty, let withTraits = d.withSymbolicTraits(traits) { d = withTraits }
        return UIFont(descriptor: d, size: size)
    }

    static func resolve(family: String?, size: CGFloat, bold: Bool, italic: Bool) -> Resolved {
        let fam = (family?.isEmpty == false) ? family! : defaultFamily
        var f = make(fam, size, bold, italic)
        // семейства нет (файл шрифта удалили): возвращаемся к Helvetica Neue
        if fam != defaultFamily, f.familyName.caseInsensitiveCompare(fam) != .orderedSame {
            f = make(defaultFamily, size, bold, italic)
        }
        let traits = f.fontDescriptor.symbolicTraits
        return Resolved(font: f,
                        synthBold: bold && !traits.contains(.traitBold),
                        synthItalic: italic && !traits.contains(.traitItalic))
    }

    static func resolve(_ l: WLayer, size: CGFloat? = nil) -> Resolved {
        resolve(family: l.fontFamily, size: size ?? CGFloat(l.fontSize),
                bold: l.fontBold ?? false, italic: l.fontItalic ?? false)
    }

    /// Атрибуты для NSAttributedString / NSString.draw: шрифт, цвет, центр, подчёркивание и «искусственные» начертания.
    static func attributes(_ l: WLayer, color: UIColor, resolved: Resolved? = nil) -> [NSAttributedString.Key: Any] {
        let r = resolved ?? resolve(l)
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byWordWrapping
        var a: [NSAttributedString.Key: Any] = [
            .font: r.font,
            .foregroundColor: color,
            .paragraphStyle: para,
        ]
        if l.fontUnderline == true {
            a[.underlineStyle] = NSUnderlineStyle.single.rawValue
            a[.underlineColor] = color
        }
        if r.synthBold {
            a[.strokeWidth] = -3
            a[.strokeColor] = color
        }
        if r.synthItalic { a[.obliqueness] = 0.2 }
        return a
    }

    /// Подчёркивание и «искусственные» начертания CATextLayer умеет только из атрибутированной строки.
    static func needsAttributed(_ l: WLayer, _ r: Resolved) -> Bool {
        l.fontUnderline == true || r.synthBold || r.synthItalic
    }
}

// MARK: - Свои шрифты из файлов

/// Шрифты, которые пользователь добавил из файлов (.ttf / .otf). Лежат в Documents/Fonts и регистрируются
/// при каждом запуске. В .tendies текст уходит картинкой, поэтому свой шрифт виден и на самих обоях.
enum CustomFonts {
    struct Entry: Identifiable {
        let url: URL
        let family: String
        var id: String { url.lastPathComponent + "|" + family }
    }

    enum FontError: LocalizedError {
        case invalid
        var errorDescription: String? { "Не получилось прочитать шрифт. Нужен файл .ttf или .otf." }
    }

    static var dir: URL {
        let d = Project.documents.appendingPathComponent("Fonts", isDirectory: true)
        if !FileManager.default.fileExists(atPath: d.path) {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        return d
    }

    private static var files: [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return all.filter { ["ttf", "otf", "ttc"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func registerAll() {
        for u in files { register(u) }
    }

    @discardableResult
    static func register(_ url: URL) -> Bool {
        var err: Unmanaged<CFError>?
        return CTFontManagerRegisterFontsForURL(url as CFURL, .process, &err)
    }

    static func families(in url: URL) -> [String] {
        guard let descs = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] else { return [] }
        var out: [String] = []
        for d in descs {
            if let f = CTFontDescriptorCopyAttribute(d, kCTFontFamilyNameAttribute) as? String, !out.contains(f) {
                out.append(f)
            }
        }
        return out
    }

    static func entries() -> [Entry] {
        files.flatMap { u in families(in: u).map { Entry(url: u, family: $0) } }
    }

    /// Копирует файл в Documents/Fonts, регистрирует и возвращает имя семейства.
    static func importFont(from src: URL) throws -> String {
        let scoped = src.startAccessingSecurityScopedResource()
        defer { if scoped { src.stopAccessingSecurityScopedResource() } }
        let dest = dir.appendingPathComponent(src.lastPathComponent)
        if FileManager.default.fileExists(atPath: dest.path) { try? FileManager.default.removeItem(at: dest) }
        try FileManager.default.copyItem(at: src, to: dest)
        guard let family = families(in: dest).first else {
            try? FileManager.default.removeItem(at: dest)
            throw FontError.invalid
        }
        register(dest)
        return family
    }

    static func remove(_ e: Entry) {
        try? FileManager.default.removeItem(at: e.url)
    }
}

// MARK: - Каталог встроенных шрифтов

struct FontInfo: Identifiable {
    let family: String
    let cyrillic: Bool
    let latin: Bool
    var id: String { family }
}

enum FontCatalog {
    /// Все семейства iOS, в которых есть латиница и/или кириллица (символьные и эмодзи-шрифты отсеяны).
    /// Кириллицу определяем по тому, есть ли в шрифте «Ж» и «ж».
    static let all: [FontInfo] = {
        var out: [FontInfo] = []
        for fam in UIFont.familyNames.sorted() {
            guard let name = UIFont.fontNames(forFamilyName: fam).first else { continue }
            let ct = CTFontCreateWithName(name as CFString, 16, nil)
            let set = CTFontCopyCharacterSet(ct) as CharacterSet
            let cyr = set.contains(Unicode.Scalar(0x0416)!) && set.contains(Unicode.Scalar(0x0436)!)
            let lat = set.contains("A") && set.contains("a")
            if cyr || lat { out.append(FontInfo(family: fam, cyrillic: cyr, latin: lat)) }
        }
        return out
    }()
}

// MARK: - Выбор шрифта

struct FontPickerView: View {
    @Binding var selected: String?
    let sample: String
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var filter = 0            // 0 — все, 1 — кириллица, 2 — латиница
    @State private var custom: [CustomFonts.Entry] = CustomFonts.entries()
    @State private var showImporter = false
    @State private var errorText: String?

    private var shown: [FontInfo] {
        FontCatalog.all.filter { f in
            (filter == 0 || (filter == 1 && f.cyrillic) || (filter == 2 && f.latin))
                && (query.isEmpty || f.family.localizedCaseInsensitiveContains(query))
        }
    }

    private var preview: String {
        let t = sample.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "Привет, Hello 123" : String(t.prefix(28))
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    Picker("", selection: $filter) {
                        Text("Все").tag(0)
                        Text("Кириллица").tag(1)
                        Text("Латиница").tag(2)
                    }
                    .pickerStyle(.segmented)
                }

                Section("Мои шрифты") {
                    ForEach(custom.filter { query.isEmpty || $0.family.localizedCaseInsensitiveContains(query) }) { e in
                        row(e.family, tag: "свой")
                    }
                    .onDelete { offsets in
                        let list = custom.filter { query.isEmpty || $0.family.localizedCaseInsensitiveContains(query) }
                        for o in offsets {
                            if selected == list[o].family { selected = nil }
                            CustomFonts.remove(list[o])
                        }
                        custom = CustomFonts.entries()
                    }
                    Button { showImporter = true } label: {
                        Label("Добавить шрифт из файла…", systemImage: "square.and.arrow.down")
                    }
                }

                Section("Встроенные · \(shown.count)") {
                    if query.isEmpty && filter != 1 || (query.isEmpty && filter == 1) {
                        Button {
                            selected = nil
                            dismiss()
                        } label: {
                            HStack {
                                Text("По умолчанию (\(TextStyle.defaultFamily))")
                                Spacer()
                                if selected == nil { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(shown) { f in
                        row(f.family, tag: f.cyrillic ? "RU · EN" : "EN")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, prompt: "Поиск шрифта")
            .navigationTitle("Шрифт")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [UTType.font, UTType(filenameExtension: "ttf"), UTType(filenameExtension: "otf")]
                              .compactMap { $0 },
                          allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    do {
                        selected = try CustomFonts.importFont(from: url)
                        custom = CustomFonts.entries()
                        dismiss()
                    } catch {
                        errorText = error.localizedDescription
                    }
                case .failure(let error):
                    errorText = error.localizedDescription
                }
            }
            .alert("Не удалось", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("ОК") { errorText = nil }
            } message: {
                Text(errorText ?? "")
            }
        }
    }

    private func row(_ family: String, tag: String) -> some View {
        Button {
            selected = family
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(preview)
                        .font(.custom(family, size: 22))
                        .lineLimit(1)
                    Text(family)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(tag)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if selected == family { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Кнопка-переключатель для «Ж», «К», «Ч»: подсвечена, когда стиль включён.
struct FontStyleButton: View {
    let icon: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(isOn ? Color.accentColor : Color.secondary.opacity(0.18),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.borderless)
    }
}
