import SwiftUI
import UIKit
import Combine

func fmt(_ v: Double) -> String {
    var s = String(format: "%.4f", v)
    while s.hasSuffix("0") { s.removeLast() }
    if s.hasSuffix(".") { s.removeLast() }
    if s.isEmpty || s == "-0" { s = "0" }
    return s
}

// MARK: - Перечисления

enum LayerKind: String, Codable, CaseIterable {
    case shape, gradient, text, image, particles, video, drawing
}

/// Вид частиц.
enum ParticleKind: String, Codable, CaseIterable, Identifiable {
    case snow = "Снег"
    case rain = "Дождь"
    case bubbles = "Пузырьки (вверх)"
    case twinkle = "Мерцание"
    var id: String { rawValue }
}

struct ParticleSettings: Codable, Equatable {
    var kind: ParticleKind = .snow
    var count: Double = 30      // количество частиц
    var size: Double = 8        // размер, pt
    var speed: Double = 1       // множитель скорости
    var sway: Double = 0.5      // покачивание (снег, пузырьки) или наклон (дождь)
    /// Исчезание: nil и 1 — как раньше (частицы живут недолго и плавно гаснут), 0 — не гаснут и летят до края слоя.
    /// Необязательное поле, чтобы старые проекты без него читались как раньше.
    var fade: Double?

    var fadeAmount: Double {
        get { fade ?? 1 }
        set { fade = newValue }
    }
}

/// Параметры эмиттера частиц. Координаты: ось Y вниз, от левого верхнего угла слоя.
/// Один и тот же расчёт используется в превью и в экспорте.
struct EmitterSpec {
    var shape: String          // "line" или "rectangle"
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var birthRate: Double
    var lifetime: Double
    var lifetimeRange: Double
    var velocity: Double
    var velocityRange: Double
    var direction: Int         // 1 вниз, -1 вверх, 0 без направления
    var spread: Double         // разброс угла, радианы
    var scale: Double
    var scaleRange: Double
    var scaleSpeed: Double
    var alpha: Double
    var alphaRange: Double
    var alphaSpeed: Double
    var drop: Bool             // true: картинка капли, иначе мягкая точка
}

enum ParticleField {
    /// Настройка «Исчезание» (0...1). 1 — как раньше: частицы живут недолго и плавно гаснут.
    /// 0 — частицы не гаснут и живут, пока не долетят до края слоя: снег просто падает и уходит за границу.
    /// Между ними: чем меньше значение, тем дольше жизнь и слабее угасание.
    static func emitter(_ l: WLayer) -> EmitterSpec {
        let p = l.particles
        let w = max(1, l.width)
        let h = max(1, l.height)
        let count = max(1, min(80, p.count.rounded()))
        let speed = max(0.1, p.speed)
        let size = max(1, p.size)
        let dot = size / 64
        let fade = max(0, min(1, p.fadeAmount))
        let keep = 1 - fade

        /// Жизнь, разброс жизни, скорость угасания и частота рождения под выбранное исчезание.
        /// baseLife: прежняя жизнь. rangeFrac: прежний разброс жизни долей от неё. baseDrop: на сколько прозрачность
        /// падала за жизнь. crossTime: за сколько самая медленная частица пролетает весь слой (nil: стоит на месте).
        /// avgVisible: сколько в среднем частица видна внутри слоя при долгой жизни; от него зависит частота рождения,
        /// чтобы количество видимых частиц оставалось тем, что задано.
        func tune(baseLife: Double, rangeFrac: Double, baseDrop: Double, crossTime: Double?,
                  avgVisible: Double) -> (life: Double, range: Double, alphaSpeed: Double, birth: Double) {
            let persistLife = min(60, max(baseLife, crossTime ?? baseLife * 3))
            let life = baseLife + (persistLife - baseLife) * keep
            let visible = baseLife + (avgVisible - baseLife) * keep
            return (life: life,
                    range: rangeFrac * life * fade,
                    alphaSpeed: baseDrop * fade / life,
                    birth: min(150, count / max(0.2, visible)))
        }

        // Частицы появляются сразу по всей области (rectangle), чтобы экран заполнялся за секунды,
        // а не за время полного падения сверху вниз.
        switch p.kind {
        case .snow:
            let vel = 50 * speed
            let base = min(10, max(2, 6 / speed))
            let t = tune(baseLife: base, rangeFrac: 0.3, baseDrop: -0.6,
                         crossTime: h / (vel * 0.65), avgVisible: h / (2 * vel))
            return EmitterSpec(shape: "rectangle", x: w / 2, y: h / 2, width: w, height: h,
                               birthRate: t.birth, lifetime: t.life, lifetimeRange: t.range,
                               velocity: vel, velocityRange: vel * 0.35, direction: 1, spread: p.sway * 0.6,
                               scale: dot, scaleRange: dot * 0.6, scaleSpeed: 0,
                               alpha: 1, alphaRange: 0.4, alphaSpeed: t.alphaSpeed, drop: false)
        case .rain:
            let vel = 600 * speed
            let drop = size / 10
            let base = max(0.4, h * 0.5 / vel)
            let t = tune(baseLife: base, rangeFrac: 0.2, baseDrop: -0.4,
                         crossTime: h / (vel * 0.8), avgVisible: h / (2 * vel))
            return EmitterSpec(shape: "rectangle", x: w / 2, y: h / 2, width: w, height: h,
                               birthRate: t.birth, lifetime: t.life, lifetimeRange: t.range,
                               velocity: vel, velocityRange: vel * 0.2, direction: 1, spread: p.sway * 0.25,
                               scale: drop, scaleRange: drop * 0.3, scaleSpeed: 0,
                               alpha: 0.8, alphaRange: 0.3, alphaSpeed: t.alphaSpeed, drop: true)
        case .bubbles:
            let vel = 40 * speed
            let base = min(10, max(2, 6 / speed))
            let t = tune(baseLife: base, rangeFrac: 0.3, baseDrop: -0.6,
                         crossTime: h / (vel * 0.65), avgVisible: h / (2 * vel))
            return EmitterSpec(shape: "rectangle", x: w / 2, y: h / 2, width: w, height: h,
                               birthRate: t.birth, lifetime: t.life, lifetimeRange: t.range,
                               velocity: vel, velocityRange: vel * 0.35, direction: -1, spread: p.sway * 0.6,
                               scale: dot, scaleRange: dot * 0.6, scaleSpeed: 0,
                               alpha: 0.9, alphaRange: 0.3, alphaSpeed: t.alphaSpeed, drop: false)
        case .twinkle:
            let base = max(0.5, 3 / speed)
            let t = tune(baseLife: base, rangeFrac: 0.2, baseDrop: -1,
                         crossTime: nil, avgVisible: base * 3)
            return EmitterSpec(shape: "rectangle", x: w / 2, y: h / 2, width: w, height: h,
                               birthRate: t.birth, lifetime: t.life, lifetimeRange: t.range,
                               velocity: 0, velocityRange: 0, direction: 0, spread: 0,
                               scale: dot, scaleRange: dot * 0.5, scaleSpeed: -dot * fade / t.life,
                               alpha: 1, alphaRange: 0.3, alphaSpeed: t.alphaSpeed, drop: false)
        }
    }
}

enum ShapeType: String, Codable, CaseIterable, Identifiable {
    case rect = "Прямоугольник"
    case ellipse = "Эллипс"
    var id: String { rawValue }
}

enum AnimKind: String, Codable, CaseIterable, Identifiable {
    case none = "Нет"
    case rotate = "Вращение"
    case sway = "Покачивание"
    case pulse = "Пульсация"
    case moveX = "Сдвиг по X"
    case moveY = "Сдвиг по Y"
    case fade = "Мерцание"
    var id: String { rawValue }
}

/// Три состояния обоев: экран блокировки, домашний экран (после разблокировки), AOD.
enum WState: String, Codable, CaseIterable, Identifiable {
    case locked, unlock, sleep
    var id: String { rawValue }

    var title: String {
        switch self {
        case .locked: return "Заблокирован"
        case .unlock: return "Разблокирован"
        case .sleep: return "AOD"
        }
    }

    var short: String {
        switch self {
        case .locked: return "Блок"
        case .unlock: return "Разблок"
        case .sleep: return "AOD"
        }
    }

    /// Имя состояния в CAML. Словарь Apple, не наш: экран блокировки — "Lock", главный экран —
    /// "Home" (не "Unlock" — в рабочих .tendies такого слова нет), AOD — "Sleep".
    var caml: String {
        switch self {
        case .locked: return "Lock"
        case .unlock: return "Home"
        case .sleep: return "Sleep"
        }
    }

    /// Те же состояния под именами CAPlayground и встроенного шаблона Apple ("Locked" / "Unlock" / "Sleep").
    /// В экспорт добавляются оба набора имён с одинаковыми значениями: система берёт свои, а твики и движки
    /// вроде Zone, которые ищут состояния по именам CAPlayground, находят свои.
    var legacyCaml: String? {
        switch self {
        case .locked: return "Locked"
        case .unlock: return "Unlock"
        case .sleep: return nil
        }
    }

    static func from(caml name: String) -> WState? {
        allCases.first { $0.caml == name || $0.legacyCaml == name }
    }
}

enum FitMode {
    case fit, fill, stretch
}

// MARK: - Цвет

struct RGBA: Codable, Equatable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double = 1

    var cg: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    var caml: String { "\(fmt(r)) \(fmt(g)) \(fmt(b)) \(fmt(a))" }

    var color: Color {
        get { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
        set {
            let ui = UIColor(newValue)
            var rr: CGFloat = 0, gg: CGFloat = 0, bb: CGFloat = 0, aa: CGFloat = 0
            if ui.getRed(&rr, green: &gg, blue: &bb, alpha: &aa) {
                r = Double(rr); g = Double(gg); b = Double(bb); a = Double(aa)
            } else if let cs = CGColorSpace(name: CGColorSpace.sRGB),
                      let c = ui.cgColor.converted(to: cs, intent: .defaultIntent, options: nil),
                      let comps = c.components, comps.count >= 3 {
                // цвет из другого пространства (например, Display P3 из палитры): переводим в sRGB
                r = Double(comps[0]); g = Double(comps[1]); b = Double(comps[2])
                a = comps.count > 3 ? Double(comps[3]) : 1
            }
        }
    }
}

// MARK: - Кадр слоя и переопределения по состояниям

/// Анимируемые между состояниями свойства слоя.
struct Frame: Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var rotation: Double   // градусы, по часовой стрелке
    var opacity: Double
    /// Только для рисунка: какая доля линий нарисована (0…1). У остальных слоёв всегда 1.
    var reveal: Double = 1
}

struct StateOverride: Codable, Equatable {
    var x: Double?
    var y: Double?
    var width: Double?
    var height: Double?
    var rotation: Double?
    var opacity: Double?
    var reveal: Double?

    var isEmpty: Bool {
        x == nil && y == nil && width == nil && height == nil && rotation == nil && opacity == nil && reveal == nil
    }
}

/// Бесконечная анимация слоя. Все значения «аддитивные»: прибавляются к текущему состоянию,
/// поэтому не конфликтуют с переходами между состояниями.
struct LoopAnim: Equatable {
    let keyPath: String
    let from: Double
    let to: Double
    let autoreverses: Bool
    let duration: Double
}

/// То, из-за чего слой нужно пересоздавать (всё, кроме кадра и анимаций).
struct LayerStyle: Equatable {
    var kind: LayerKind
    var shape: ShapeType
    var cornerRadius: Double
    var fill: RGBA
    var fill2: RGBA
    var text: String
    var fontSize: Double
    var imageBytes: Int
    var particles: ParticleSettings
    var particleImageBytes: Int
    var videoFrameCount: Int
    var areaW: Double      // размер области частиц (для других слоёв 0)
    var areaH: Double
    var strokes: [Stroke]  // только у рисунка
    var drawW: Double
    var drawH: Double
    var fontFamily: String // только у текста
    var fontBold: Bool
    var fontItalic: Bool
    var fontUnderline: Bool
}

// MARK: - Слой

struct WLayer: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var kind: LayerKind
    var x: Double          // центр слоя в точках холста, ось Y направлена вниз (состояние Locked)
    var y: Double
    var width: Double
    var height: Double
    var rotation: Double = 0
    var opacity: Double = 1
    var cornerRadius: Double = 0
    var shape: ShapeType = .rect
    var fill = RGBA(r: 1, g: 1, b: 1)
    var fill2 = RGBA(r: 0.2, g: 0.4, b: 1)
    var text = "Текст"
    var fontSize: Double = 48
    var imageData: Data?
    var naturalAspect: Double = 1
    var lockAspect = true
    var anim: AnimKind = .none
    var duration: Double = 4
    var amount: Double = 0.2
    var visible = true
    var floating = false   // true: слой поверх часов, false: под часами (Background.ca)
    var pset: ParticleSettings?
    /// Своя картинка для частиц (одна штука). nil: используется встроенная (капля для дождя, точка для остальных).
    var particleImageData: Data?
    /// Кадры видео (JPEG) и длительность одного круга, секунды. Видео играет покадровой анимацией.
    var videoFrames: [Data]?
    var videoDuration: Double?
    /// Экраны, на которых слой скрыт (AOD / заблокирован / разблокирован). nil: виден везде.
    var hiddenOn: [WState]?
    /// Рисунок: мазки кисти, размер их системы координат и прорисовка на экране блокировки (nil — 1).
    /// Необязательные поля, чтобы старые проекты читались как раньше.
    var strokes: [Stroke]?
    var drawW: Double?
    var drawH: Double?
    var drawReveal: Double?
    /// Текст: семейство шрифта (nil — Helvetica Neue) и начертания. Необязательные, чтобы старые проекты читались как раньше.
    var fontFamily: String?
    var fontBold: Bool?
    var fontItalic: Bool?
    var fontUnderline: Bool?
    var overrides: [String: StateOverride] = [:]

    static let placeholder = WLayer(name: "", kind: .shape, x: 0, y: 0, width: 1, height: 1)

    var particles: ParticleSettings {
        get { pset ?? ParticleSettings() }
        set { pset = newValue }
    }

    var style: LayerStyle {
        LayerStyle(kind: kind, shape: shape, cornerRadius: cornerRadius, fill: fill, fill2: fill2,
                   text: text, fontSize: fontSize, imageBytes: imageData?.count ?? 0,
                   particles: kind == .particles ? particles : ParticleSettings(),
                   particleImageBytes: kind == .particles ? (particleImageData?.count ?? 0) : 0,
                   videoFrameCount: kind == .video ? (videoFrames?.count ?? 0) : 0,
                   areaW: kind == .particles ? width.rounded() : 0,
                   areaH: kind == .particles ? height.rounded() : 0,
                   strokes: kind == .drawing ? (strokes ?? []) : [],
                   drawW: kind == .drawing ? (drawW ?? width) : 0,
                   drawH: kind == .drawing ? (drawH ?? height) : 0,
                   fontFamily: kind == .text ? (fontFamily ?? "") : "",
                   fontBold: kind == .text ? (fontBold ?? false) : false,
                   fontItalic: kind == .text ? (fontItalic ?? false) : false,
                   fontUnderline: kind == .text ? (fontUnderline ?? false) : false)
    }

    func isHidden(on s: WState) -> Bool { hiddenOn?.contains(s) ?? false }

    /// Кадр с учётом «показывать на экранах»: на скрытом экране прозрачность 0.
    func frame(_ s: WState) -> Frame {
        var f = rawFrame(s)
        if isHidden(on: s) { f.opacity = 0 }
        return f
    }

    /// Кадр без учёта скрытия: то, что хранится в слое.
    func rawFrame(_ s: WState) -> Frame {
        var f = Frame(x: x, y: y, width: width, height: height, rotation: rotation, opacity: opacity,
                      reveal: drawReveal ?? 1)
        if s != .locked, let o = overrides[s.rawValue] {
            if let v = o.x { f.x = v }
            if let v = o.y { f.y = v }
            if let v = o.width { f.width = v }
            if let v = o.height { f.height = v }
            if let v = o.rotation { f.rotation = v }
            if let v = o.opacity { f.opacity = v }
            if let v = o.reveal { f.reveal = v }
        }
        return f
    }

    mutating func setFrame(_ input: Frame, in s: WState) {
        // на скрытом экране прозрачность показывается как 0, но в слой её записывать нельзя
        var f = input
        if isHidden(on: s) { f.opacity = rawFrame(s).opacity }
        if s == .locked {
            x = f.x; y = f.y; width = f.width; height = f.height
            rotation = f.rotation; opacity = f.opacity
            drawReveal = f.reveal == 1 ? nil : f.reveal
            return
        }
        var o = StateOverride()
        o.x = f.x == x ? nil : f.x
        o.y = f.y == y ? nil : f.y
        o.width = f.width == width ? nil : f.width
        o.height = f.height == height ? nil : f.height
        o.rotation = f.rotation == rotation ? nil : f.rotation
        o.opacity = f.opacity == opacity ? nil : f.opacity
        o.reveal = f.reveal == (drawReveal ?? 1) ? nil : f.reveal
        overrides[s.rawValue] = o.isEmpty ? nil : o
    }

    func loopAnims(for f: Frame) -> [LoopAnim] {
        let d = max(0.1, duration)
        switch anim {
        case .none:
            return []
        case .rotate:
            return [LoopAnim(keyPath: "transform.rotation.z", from: 0, to: 2 * .pi, autoreverses: false, duration: d)]
        case .sway:
            return [LoopAnim(keyPath: "transform.rotation.z", from: -amount * 0.5, to: amount * 0.5,
                             autoreverses: true, duration: d)]
        case .pulse:
            if kind == .text {
                return [LoopAnim(keyPath: "fontSize", from: 0, to: fontSize * amount, autoreverses: true, duration: d)]
            }
            return [
                LoopAnim(keyPath: "bounds.size.width", from: 0, to: f.width * amount, autoreverses: true, duration: d),
                LoopAnim(keyPath: "bounds.size.height", from: 0, to: f.height * amount, autoreverses: true, duration: d),
            ]
        case .moveX:
            return [LoopAnim(keyPath: "position.x", from: 0, to: amount * 200, autoreverses: true, duration: d)]
        case .moveY:
            return [LoopAnim(keyPath: "position.y", from: 0, to: amount * 200, autoreverses: true, duration: d)]
        case .fade:
            return [LoopAnim(keyPath: "opacity", from: 0, to: -f.opacity * amount, autoreverses: true, duration: d)]
        }
    }
}

// MARK: - Проект

struct SavedProject: Codable {
    var name: String = "Проект"
    var layers: [WLayer]
    var background: RGBA
    var canvasW: Double
    var canvasH: Double
    var state: WState
    var transition: Double
    var showClock: Bool
    var flipY: Bool
    var templateName: String?
    var foregroundFront: Bool?
    var darkEnabled: Bool?
    var editingDark: Bool?
    var otherLayers: [WLayer]?
    var otherBackground: RGBA?
}

private struct Snapshot {
    var layers: [WLayer]
    var background: RGBA
}

/// Карточка проекта для списка на главном экране — лёгкий индекс без чтения всего файла.
struct ProjectMeta: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var modified: Date
    var canvasW: Double
    var canvasH: Double
    var layerCount: Int
}

/// Папка со всеми проектами: индекс для списка + файлы каждого проекта.
enum ProjectStore {
    static var dir: URL {
        let d = Project.documents.appendingPathComponent("Projects", isDirectory: true)
        if !FileManager.default.fileExists(atPath: d.path) {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        return d
    }

    static var indexURL: URL { dir.appendingPathComponent("index.json") }

    static func jsonURL(_ id: UUID) -> URL { dir.appendingPathComponent("\(id.uuidString).json") }
    static func templateURL(_ id: UUID) -> URL { dir.appendingPathComponent("\(id.uuidString).tendies") }

    static func loadIndex() -> [ProjectMeta] {
        guard let data = try? Data(contentsOf: indexURL),
              let metas = try? JSONDecoder().decode([ProjectMeta].self, from: data) else { return [] }
        return metas.sorted { $0.modified > $1.modified }
    }

    static func saveIndex(_ metas: [ProjectMeta]) {
        if let data = try? JSONEncoder().encode(metas) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    static func upsert(_ meta: ProjectMeta) {
        var metas = loadIndex()
        if let i = metas.firstIndex(where: { $0.id == meta.id }) {
            metas[i] = meta
        } else {
            metas.append(meta)
        }
        saveIndex(metas)
    }

    static func nextDefaultName() -> String {
        let used = Set(loadIndex().map { $0.name })
        if !used.contains("Новый проект") { return "Новый проект" }
        var i = 2
        while used.contains("Новый проект \(i)") { i += 1 }
        return "Новый проект \(i)"
    }

    @discardableResult
    static func createProject(name: String) -> ProjectMeta {
        let meta = ProjectMeta(id: UUID(), name: name, modified: Date(),
                               canvasW: 393, canvasH: 852, layerCount: 0)
        upsert(meta)
        return meta
    }

    static func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: jsonURL(id))
        try? FileManager.default.removeItem(at: templateURL(id))
        try? FileManager.default.removeItem(at: ProjectCover.url(id))
        saveIndex(loadIndex().filter { $0.id != id })
    }

    static func rename(_ id: UUID, to name: String) {
        var metas = loadIndex()
        if let i = metas.firstIndex(where: { $0.id == id }) {
            metas[i].name = name
            metas[i].modified = Date()
        }
        saveIndex(metas)
        if let data = try? Data(contentsOf: jsonURL(id)),
           var s = try? JSONDecoder().decode(SavedProject.self, from: data) {
            s.name = name
            if let out = try? JSONEncoder().encode(s) {
                try? out.write(to: jsonURL(id), options: .atomic)
            }
        }
    }

    @discardableResult
    static func duplicate(_ id: UUID) -> ProjectMeta? {
        guard let data = try? Data(contentsOf: jsonURL(id)),
              var s = try? JSONDecoder().decode(SavedProject.self, from: data) else { return nil }
        let newId = UUID()
        s.name += " копия"
        guard let out = try? JSONEncoder().encode(s) else { return nil }
        try? out.write(to: jsonURL(newId), options: .atomic)
        if FileManager.default.fileExists(atPath: templateURL(id).path) {
            try? FileManager.default.copyItem(at: templateURL(id), to: templateURL(newId))
        }
        if FileManager.default.fileExists(atPath: ProjectCover.url(id).path) {
            try? FileManager.default.copyItem(at: ProjectCover.url(id), to: ProjectCover.url(newId))
        }
        let meta = ProjectMeta(id: newId, name: s.name, modified: Date(),
                               canvasW: s.canvasW, canvasH: s.canvasH, layerCount: s.layers.count)
        upsert(meta)
        return meta
    }
}

final class Project: ObservableObject {
    let id: UUID
    @Published var name: String
    @Published var layers: [WLayer] = [] { didSet { layersDidChange(oldValue) } }
    @Published var background = RGBA(r: 0.05, g: 0.05, b: 0.12)
    @Published var selectedID: UUID?
    @Published var canvasSize = DeviceScreen.cgSize
    @Published var state: WState = .locked
    @Published var transitionDuration: Double = 0.8
    @Published var showClock = true
    @Published var flipY = false
    @Published var frontInForeground = false   // true: слои «поверх часов» кладём в Foreground.ca, иначе в Floating.ca
    @Published var templateName: String?
    @Published var darkEnabled = false          // отдельные обои для тёмной темы
    @Published var editingDark = false          // сейчас редактируется тёмная тема
    @Published var otherLayers: [WLayer] = []   // слои темы, которая сейчас НЕ редактируется
    @Published var otherBackground = RGBA(r: 0.05, g: 0.05, b: 0.12)
    @Published var isTouring = false
    @Published var drawingLayerID: UUID?        // слой, в который сейчас рисуем кистью (nil — режим кисти выключен)
    @Published var brushColor = RGBA(r: 1, g: 1, b: 1)
    @Published var brushWidth: Double = 8
    @Published var eraser = false

    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private var lastPush = Date.distantPast
    private var restoring = false
    private var tourTask: Task<Void, Never>?
    private var bag = Set<AnyCancellable>()

    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private var jsonURL: URL { ProjectStore.jsonURL(id) }
    var templateURL: URL { ProjectStore.templateURL(id) }

    init(id: UUID, name: String) {
        self.id = id
        self.name = name
        load()
        undoStack.removeAll()
        redoStack.removeAll()
        lastPush = .distantPast
        objectWillChange
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.save() }
            .store(in: &bag)
    }

    // MARK: Сохранение

    private func save() {
        let s = SavedProject(name: name, layers: layers, background: background,
                             canvasW: Double(canvasSize.width), canvasH: Double(canvasSize.height),
                             state: state, transition: transitionDuration, showClock: showClock,
                             flipY: flipY, templateName: templateName,
                             foregroundFront: frontInForeground,
                             darkEnabled: darkEnabled, editingDark: editingDark,
                             otherLayers: otherLayers, otherBackground: otherBackground)
        if let data = try? JSONEncoder().encode(s) {
            try? data.write(to: jsonURL, options: .atomic)
        }
        ProjectCover.write(id: id, saved: s)
        ProjectStore.upsert(ProjectMeta(id: id, name: name, modified: Date(),
                                        canvasW: Double(canvasSize.width), canvasH: Double(canvasSize.height),
                                        layerCount: layers.count))
    }

    /// Немедленное сохранение — используется при закрытии редактора, чтобы не ждать debounce.
    func saveNow() { save() }

    private func load() {
        guard let data = try? Data(contentsOf: jsonURL),
              let s = try? JSONDecoder().decode(SavedProject.self, from: data) else { return }
        name = s.name
        layers = s.layers.map(\.migratedDrawing)
        background = s.background
        canvasSize = CGSize(width: s.canvasW, height: s.canvasH)
        state = s.state
        transitionDuration = s.transition
        showClock = s.showClock
        flipY = s.flipY
        frontInForeground = s.foregroundFront ?? false
        darkEnabled = s.darkEnabled ?? false
        editingDark = s.editingDark ?? false
        otherLayers = (s.otherLayers ?? []).map(\.migratedDrawing)
        otherBackground = s.otherBackground ?? s.background
        templateName = FileManager.default.fileExists(atPath: templateURL.path) ? s.templateName : nil
    }

    // MARK: Светлая и тёмная тема

    /// Слои и фон светлой темы (независимо от того, какая тема сейчас редактируется).
    var lightSet: (layers: [WLayer], background: RGBA) {
        editingDark ? (layers: otherLayers, background: otherBackground) : (layers: layers, background: background)
    }

    /// Слои и фон тёмной темы.
    var darkSet: (layers: [WLayer], background: RGBA) {
        editingDark ? (layers: layers, background: background) : (layers: otherLayers, background: otherBackground)
    }

    /// Включает отдельные обои для тёмной темы: тёмная тема начинается как копия светлой.
    func enableDark() {
        guard !darkEnabled else { return }
        // у копии новые id: слои двух тем не должны делить один идентификатор
        otherLayers = layers.map { l in
            var c = l
            c.id = UUID()
            return c
        }
        otherBackground = background
        editingDark = false
        darkEnabled = true
    }

    func disableDark() {
        guard darkEnabled else { return }
        if editingDark { switchTheme(toDark: false) }
        darkEnabled = false
        otherLayers = []
    }

    /// Переключает, какую тему редактируем. Отмена/возврат при этом сбрасываются.
    func switchTheme(toDark: Bool) {
        guard darkEnabled, editingDark != toDark else { return }
        restoring = true
        let l = layers
        let b = background
        layers = otherLayers
        background = otherBackground
        otherLayers = l
        otherBackground = b
        restoring = false
        editingDark = toDark
        selectedID = nil
        drawingLayerID = nil
        undoStack.removeAll()
        redoStack.removeAll()
        lastPush = .distantPast
    }

    func clearAll() {
        tourTask?.cancel()
        isTouring = false
        layers = []
        selectedID = nil
        drawingLayerID = nil
        state = .locked
        undoStack.removeAll()
        redoStack.removeAll()
    }

    // MARK: Отмена / возврат

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    private func layersDidChange(_ old: [WLayer]) {
        guard !restoring else { return }
        let now = Date()
        if now.timeIntervalSince(lastPush) > 0.6 {
            undoStack.append(Snapshot(layers: old, background: background))
            if undoStack.count > 60 { undoStack.removeFirst() }
            redoStack.removeAll()
        }
        lastPush = now
    }

    func undo() {
        guard let s = undoStack.popLast() else { return }
        redoStack.append(Snapshot(layers: layers, background: background))
        restore(s)
    }

    func redo() {
        guard let s = redoStack.popLast() else { return }
        undoStack.append(Snapshot(layers: layers, background: background))
        restore(s)
    }

    private func restore(_ s: Snapshot) {
        restoring = true
        layers = s.layers
        background = s.background
        restoring = false
        lastPush = .distantPast
        if let id = selectedID, !layers.contains(where: { $0.id == id }) { selectedID = nil }
        if let id = drawingLayerID, !layers.contains(where: { $0.id == id }) { drawingLayerID = nil }
    }

    // MARK: Доступ к слоям

    /// Порядок отрисовки: сначала слои под часами, потом слои поверх часов.
    var zOrdered: [WLayer] {
        layers.filter { !$0.floating } + layers.filter { $0.floating }
    }

    var selectedIndex: Int? { layers.firstIndex { $0.id == selectedID } }
    var selectedLayer: WLayer? { selectedIndex.map { layers[$0] } }

    func binding(for id: UUID) -> Binding<WLayer>? {
        guard layers.contains(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { self.layers.first(where: { $0.id == id }) ?? WLayer.placeholder },
            set: { new in
                if let i = self.layers.firstIndex(where: { $0.id == id }) { self.layers[i] = new }
            }
        )
    }

    func update(_ id: UUID, _ change: (inout WLayer) -> Void) {
        guard let i = layers.firstIndex(where: { $0.id == id }) else { return }
        var l = layers[i]
        change(&l)
        layers[i] = l
    }

    func setFrame(_ id: UUID, _ f: Frame) {
        let s = state
        update(id) { $0.setFrame(f, in: s) }
    }

    // MARK: Добавление и правка

    func add(_ kind: LayerKind) {
        let c = canvasSize
        var l: WLayer
        switch kind {
        case .shape:
            l = WLayer(name: "Фигура", kind: .shape, x: c.width / 2, y: c.height / 2, width: 160, height: 160)
            l.fill = RGBA(r: 0.62, g: 0.62, b: 0.65)
        case .gradient:
            l = WLayer(name: "Градиент", kind: .gradient, x: c.width / 2, y: c.height / 2,
                       width: c.width, height: c.height)
        case .text:
            l = WLayer(name: "Текст", kind: .text, x: c.width / 2, y: c.height / 2,
                       width: c.width - 40, height: 80)
        case .particles:
            l = WLayer(name: "Частицы", kind: .particles, x: c.width / 2, y: c.height / 2,
                       width: c.width, height: c.height)
            l.floating = true
        case .image, .video, .drawing:
            return
        }
        l.lockAspect = (kind == .shape || kind == .particles) ? false : l.lockAspect
        layers.append(l)
        selectedID = l.id
    }

    func addImage(_ data: Data) {
        guard let (png, size) = Project.normalize(data) else { return }
        let k = min(canvasSize.width / size.width, canvasSize.height / size.height)
        var l = WLayer(name: "Фото", kind: .image, x: canvasSize.width / 2, y: canvasSize.height / 2,
                       width: size.width * k, height: size.height * k)
        l.imageData = png
        l.naturalAspect = Double(size.width / size.height)
        layers.append(l)
        selectedID = l.id
    }

    func addVideo(_ result: VideoFrames.Result) {
        let W = canvasSize.width, H = canvasSize.height
        let a = max(0.01, result.aspect)
        let k = min(W, H * CGFloat(a))
        var l = WLayer(name: "Видео", kind: .video, x: W / 2, y: H / 2, width: k, height: k / CGFloat(a))
        l.videoFrames = result.frames
        l.videoDuration = result.duration
        l.naturalAspect = a
        layers.append(l)
        selectedID = l.id
    }

    func delete(_ id: UUID) {
        layers.removeAll { $0.id == id }
        if selectedID == id { selectedID = nil }
        if drawingLayerID == id { drawingLayerID = nil }
    }

    func duplicate(_ id: UUID) {
        guard var l = layers.first(where: { $0.id == id }) else { return }
        l.id = UUID()
        l.name += " копия"
        l.x += 20
        l.y += 20
        layers.append(l)
        selectedID = l.id
    }

    func move(_ id: UUID, by d: Int) {
        guard let i = layers.firstIndex(where: { $0.id == id }) else { return }
        let j = i + d
        guard layers.indices.contains(j) else { return }
        layers.swapAt(i, j)
    }

    func fitImage(_ id: UUID, mode: FitMode) {
        guard let l = layers.first(where: { $0.id == id }) else { return }
        let W = Double(canvasSize.width), H = Double(canvasSize.height)
        let a = max(0.01, l.naturalAspect)
        var f = l.frame(state)
        switch mode {
        case .fit:
            f.width = min(W, H * a)
            f.height = f.width / a
        case .fill:
            f.width = max(W, H * a)
            f.height = f.width / a
        case .stretch:
            f.width = W
            f.height = H
        }
        f.x = W / 2
        f.y = H / 2
        setFrame(id, f)
    }

    func center(_ id: UUID) {
        guard let l = layers.first(where: { $0.id == id }) else { return }
        var f = l.frame(state)
        f.x = Double(canvasSize.width) / 2
        f.y = Double(canvasSize.height) / 2
        setFrame(id, f)
    }

    // MARK: Состояния

    func resetState(_ s: WState) {
        guard s != .locked else { return }
        for i in layers.indices { layers[i].overrides[s.rawValue] = nil }
    }

    func dimSleep(_ factor: Double) {
        for i in layers.indices {
            var f = layers[i].frame(.sleep)
            f.opacity = layers[i].opacity * factor
            layers[i].setFrame(f, in: .sleep)
        }
    }

    func playTour() {
        tourTask?.cancel()
        isTouring = true
        let wait = UInt64((transitionDuration + 1.3) * 1_000_000_000)
        tourTask = Task { @MainActor [weak self] in
            let seq: [WState] = [.locked, .unlock, .sleep, .locked]
            for s in seq {
                if Task.isCancelled { return }
                self?.state = s
                try? await Task.sleep(nanoseconds: wait)
            }
            self?.isTouring = false
        }
    }

    func stopTour() {
        tourTask?.cancel()
        isTouring = false
    }

    // MARK: Картинки

    static func normalize(_ data: Data, maxSide: CGFloat = 1600) -> (Data, CGSize)? {
        guard let img = UIImage(data: data) else { return nil }
        let s = min(1, maxSide / max(img.size.width, img.size.height))
        let size = CGSize(width: (img.size.width * s).rounded(), height: (img.size.height * s).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let out = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            img.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let png = out.pngData() else { return nil }
        return (png, size)
    }
}


/// Экран этого iPhone в пунктах (портрет). Обои применяются на этом же устройстве,
/// поэтому размер корня и имя папки пакета в экспорте берутся отсюда.
enum DeviceScreen {
    private static func read() -> (w: Double, h: Double, scale: Int) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let screen = scene?.screen ?? UIScreen.main
        let b = screen.bounds
        return (Double(min(b.width, b.height)), Double(max(b.width, b.height)), max(2, Int(screen.scale.rounded())))
    }

    private static let value: (w: Double, h: Double, scale: Int) = {
        Thread.isMainThread ? read() : DispatchQueue.main.sync { read() }
    }()

    static var size: (w: Double, h: Double) { (value.w, value.h) }
    static var scale: Int { value.scale }
    static var cgSize: CGSize { CGSize(width: value.w, height: value.h) }
}
