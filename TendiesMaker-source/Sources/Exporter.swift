import Foundation
import UIKit

// MARK: - Ошибки

enum ExportError: LocalizedError {
    case badTemplate
    case noRoots
    case nothingToExport
    case unreadableTemplate(String)
    case badCAML(String)

    var errorDescription: String? {
        switch self {
        case .unreadableTemplate(let name):
            return "Не удалось прочитать файл «\(name)» внутри шаблона. Файл не экспортирован, чтобы не получить битый .tendies. Пересохрани шаблон обычным ZIP (deflate или без сжатия) и загрузи заново."
        case .badTemplate:
            return "Не удалось прочитать шаблон: это не ZIP-архив (.tendies)."
        case .noRoots:
            return "В шаблоне нет папок Floating.ca, Background.ca или Wallpaper.ca."
        case .nothingToExport:
            return "Нет видимых слоёв для экспорта."
        case .badCAML(let layer):
            return "Сборка main.caml получилась невалидным XML (\(layer)). Файл не создан, чтобы PosterBoard не отбросил обои молча. Проверь названия и текст слоёв на странные символы."
        }
    }
}

// MARK: - CAML

enum CAKind {
    case background, floating, foreground, wallpaper
}

enum CAMLBuilder {
    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "\n", with: "&#10;")
    }

    /// Проверка, что main.caml — корректный XML. Битый CAML PosterBoard молча отбрасывает.
    static func isWellFormed(_ data: Data) -> Bool {
        final class Check: NSObject, XMLParserDelegate {
            var ok = true
            func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) { ok = false }
        }
        let parser = XMLParser(data: data)
        let check = Check()
        parser.delegate = check
        return parser.parse() && check.ok
    }

    /// true: текст в .tendies кладётся картинкой (PNG), а не CATextLayer. PosterBoard
    /// молча не рисует CATextLayer из CAML; картинка выглядит так же, как в приложении.
    /// false: старый путь через CATextLayer.
    static let rasterizeText = true

    /// Высота, которую текст реально занимает при ширине слоя (CATextLayer в редакторе рисует его без обрезки).
    static func textHeight(_ l: WLayer, width: Double) -> Double {
        let attrs = TextStyle.attributes(l, color: .white)
        let rect = (l.text as NSString).boundingRect(
            with: CGSize(width: max(1, width), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin],
            attributes: attrs, context: nil)
        return Double(ceil(rect.height))
    }

    /// Если текст выше рамки слоя, рамка вытягивается вниз до размера текста, а верх остаётся на месте.
    /// Иначе PNG обрезался бы по рамке и на обоях была бы видна только часть надписи.
    static func fitText(_ l: WLayer) -> WLayer {
        guard rasterizeText, l.kind == .text else { return l }
        let need = textHeight(l, width: l.width)
        guard need > l.height + 0.5 else { return l }
        var out = l
        let d = (need - l.height) / 2
        let th = l.rotation * Double.pi / 180
        out.height = need
        out.x -= d * sin(th)
        out.y += d * cos(th)
        return out
    }

    /// Рисует текст слоя в PNG тем же шрифтом, размером, цветом и выравниванием, что и в редакторе.
    static func textPNG(_ l: WLayer, width: Double, height: Double) -> Data? {
        guard width >= 1, height >= 1 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        let attrs = TextStyle.attributes(l, color: UIColor(cgColor: l.fill.cg))
        return renderer.pngData { _ in
            (l.text as NSString).draw(with: CGRect(x: 0, y: 0, width: width, height: height),
                                      options: [.usesLineFragmentOrigin], attributes: attrs, context: nil)
        }
    }

    static func assetName(_ l: WLayer) -> String {
        "img_" + String(l.id.uuidString.prefix(8)) + ".png"
    }

    /// Тип пакета .ca по имени папки. В реальных .tendies имена с префиксом,
    /// например `7400.WWDC_2022_Floating-390w-844h@3x~iphone.ca`.
    static func kind(ofFolder name: String) -> CAKind? {
        let n = name.lowercased()
        guard n.hasSuffix(".ca") else { return nil }
        if n.contains("background") { return .background }
        if n.contains("floating") { return .floating }
        if n.contains("foreground") { return .foreground }
        if n.contains("wallpaper") { return .wallpaper }
        return nil
    }

    static let assetManifest = [
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
        "",
        "<caml xmlns=\"http://www.apple.com/CoreAnimation/1.0\">",
        "  <MicaAssetManifest>",
        "    <modules type=\"NSArray\"/>",
        "  </MicaAssetManifest>",
        "</caml>",
        "",
    ].joined(separator: "\n")

    /// Собирает один пакет .ca: main.caml, index.xml, assetManifest.caml и картинки.
    /// Возвращает файлы с путями относительно папки *.ca
    /// Собирает один пакет .ca: main.caml, index.xml, assetManifest.caml и картинки.
    /// Возвращает файлы с путями относительно папки *.ca.
    /// dark == nil: один набор слоёв, три состояния (Lock/Home/Sleep), как раньше.
    /// dark != nil: светлый и тёмный наборы идут ОДНИМ пакетом (без отдельной _dark.ca —
    /// так в реальных appearance-aware обоях: переключение темы живёт внутри main.caml через
    /// состояния вида "Lock PortraitUp Dark", а не через второй набор файлов). Тёмный набор по
    /// умолчанию скрыт (opacity 0) и получает opacity 1 только в состояниях с "Dark" в имени;
    /// светлый — наоборот. Ориентация не из редактора: одно и то же значение на все 4 ориентации.
    static func package(light: [WLayer], dark: [WLayer]?, project: Project, background: RGBA, darkBackground: RGBA? = nil, targetSize: (w: Double, h: Double)? = nil, withBackground: Bool) -> [String: Data] {
        let W = Double(project.canvasSize.width)
        let H = Double(project.canvasSize.height)
        let flip = project.flipY   // true: ось Y сверху вниз (geometryFlipped = 1)
        // Размер корня = экран этого iPhone (так же переименована папка пакета).
        // Если холст проекта другой, содержимое кладём в контейнер по центру экрана:
        // иначе обои съезжают (корень 393x852 на экране 390x844 уезжает вправо/вниз).
        let rootW = targetSize?.w ?? W
        let rootH = targetSize?.h ?? H
        let needsContainer = abs(rootW - W) > 0.01 || abs(rootH - H) > 0.01
        let T = max(0.2, project.transitionDuration)

        // Фон тёмной темы: в CAML у корня один backgroundColor, поэтому при двух темах фон рисуют два
        // слоя на весь экран. Светлый виден в Light-состояниях, тёмный в Dark (opacity переключает общий код ниже).
        var light = light
        var dark = dark
        if withBackground, let darkBg = darkBackground, dark != nil {
            let coverW = max(W, rootW), coverH = max(H, rootH)
            var lb = WLayer(name: "Background Light", kind: .shape, x: W / 2, y: H / 2, width: coverW, height: coverH)
            lb.id = UUID(uuidString: "B0B0B0B0-0000-4000-8000-00000000001A") ?? UUID()
            lb.fill = background
            var db = WLayer(name: "Background Dark", kind: .shape, x: W / 2, y: H / 2, width: coverW, height: coverH)
            db.id = UUID(uuidString: "B0B0B0B0-0000-4000-8000-00000000001B") ?? UUID()
            db.fill = darkBg
            light.insert(lb, at: 0)
            dark?.insert(db, at: 0)
        }

        // Перевод координат редактора (Y вниз) в координаты CAML.
        func Y(_ v: Double) -> Double { flip ? v : H - v }
        func A(_ v: Double) -> Double { flip ? v : -v }   // угол в радианах

        let props: [(String, (Frame) -> Double)] = [
            ("position.x", { $0.x }),
            ("position.y", { Y($0.y) }),
            ("bounds.size.width", { $0.width }),
            ("bounds.size.height", { $0.height }),
            ("transform.rotation.z", { A($0.rotation * Double.pi / 180) }),
            ("opacity", { $0.opacity }),
        ]

        func loopSign(_ keyPath: String, _ v: Double) -> Double {
            (!flip && (keyPath == "position.y" || keyPath == "transform.rotation.z")) ? -v : v
        }

        // light вперемешку с dark одним списком: isDark решает, в каких состояниях слой виден.
        // рисунок превращается в картинку (прорисовка → прозрачность), текст при необходимости вытягивается по высоте
        func prepared(_ l: WLayer) -> WLayer { fitText(DrawingExport.bake(l)) }
        let tagged: [(layer: WLayer, isDark: Bool)] = light.map { (layer: prepared($0), isDark: false) } + (dark ?? []).map { (layer: prepared($0), isDark: true) }

        struct Varying { let layer: WLayer; let isDark: Bool; let keyPath: String; let fn: (Frame) -> Double }

        // Свойства, которые отличаются хотя бы в одном из состояний «Lock/Home/Sleep».
        // Для них пишем значения во ВСЕХ состояниях (как делает CAPlayground),
        // чтобы при возврате в Locked слой гарантированно возвращался на место.
        // opacity — отдельный случай: когда есть тёмный набор, она обязана «меняться»
        // даже если сама по себе постоянна, иначе нечем будет гасить чужую тему.
        var varying: [Varying] = []
        for (l, isDark) in tagged {
            for (kp, fn) in props {
                var lo = Double.greatestFiniteMagnitude
                var hi = -Double.greatestFiniteMagnitude
                for st in WState.allCases {
                    let v = fn(l.frame(st))
                    lo = min(lo, v)
                    hi = max(hi, v)
                }
                let variesByState = hi - lo > 0.0001
                let forcedByAppearance = dark != nil && kp == "opacity"
                if variesByState || forcedByAppearance {
                    varying.append(Varying(layer: l, isDark: isDark, keyPath: kp, fn: fn))
                }
            }
        }

        var assets: [String: Data] = [:]
        var sub = ""

        for (l, isDark) in tagged {
            let f = l.frame(.locked)
            var tag = "CALayer"
            // Тёмный набор по умолчанию скрыт (на случай, если состояния вообще не применятся) —
            // так же, как в рабочем образце скрыт слой "... Dark" (opacity="0" по умолчанию).
            let baseOpacity = (isDark && dark != nil) ? 0 : f.opacity
            var attrs: [(String, String)] = [
                ("id", l.id.uuidString),
                ("name", l.name),
                ("bounds", "0 0 \(fmt(f.width)) \(fmt(f.height))"),
                ("position", "\(fmt(f.x)) \(fmt(Y(f.y)))"),
                ("opacity", fmt(baseOpacity)),
            ]
            if f.rotation != 0 {
                let rad = A(f.rotation * Double.pi / 180)
                attrs.append(("transform.rotation.z", fmt(rad)))
                attrs.append(("transform", "rotate(\(fmt(rad * 180 / Double.pi))deg)"))
            }

            var children = ""
            var videoAnimation = ""
            var rasterText = false
            switch l.kind {
            case .shape:
                attrs.append(("backgroundColor", l.fill.caml))
                attrs.append(("cornerRadius", l.shape == .ellipse ? "9999" : fmt(l.cornerRadius)))
            case .gradient:
                tag = "CAGradientLayer"
                attrs.append(("startPoint", flip ? "0.5 0" : "0.5 1"))
                attrs.append(("endPoint", flip ? "0.5 1" : "0.5 0"))
                children += "<colors><CGColor value=\"\(l.fill.caml)\"/><CGColor value=\"\(l.fill2.caml)\"/></colors>\n"
            case .text:
                if rasterizeText, let png = textPNG(l, width: f.width, height: f.height) {
                    let name = "text_\(l.id.uuidString.prefix(8)).png"
                    assets["assets/" + name] = png
                    attrs.append(("contentsGravity", "resize"))
                    children += "<contents>\n<CGImage src=\"assets/\(name)\"/>\n</contents>\n"
                    rasterText = true
                    break
                }
                tag = "CATextLayer"
                attrs.append(("string", l.text))
                attrs.append(("font", "HelveticaNeue"))
                attrs.append(("fontFamily", "HelveticaNeue"))
                attrs.append(("fontSize", fmt(l.fontSize)))
                let tc = l.fill
                attrs.append(("foregroundColor", tc.a >= 0.9999 ? "\(fmt(tc.r)) \(fmt(tc.g)) \(fmt(tc.b))" : tc.caml))
                attrs.append(("alignmentMode", "center"))
                attrs.append(("truncationMode", "none"))
                attrs.append(("wrapped", "1"))
                attrs.append(("contentsScale", "3"))
            case .particles:
                // Эмиттер Core Animation: формат атрибутов взят из рабочих обоев CAPlayground.
                let sp = ParticleField.emitter(l)
                tag = "CAEmitterLayer"
                // своя картинка частицы: имя привязано к id слоя, чтобы не путать слои между собой
                let imageName = l.particleImageData != nil ? "particle_custom_\(l.id.uuidString.prefix(8)).png"
                    : (sp.drop ? "particle_drop.png" : "particle_mote.png")
                assets["assets/" + imageName] = l.particleImageData ?? (sp.drop ? ParticleImages.drop : ParticleImages.mote)
                let hh = f.height
                let ey = flip ? sp.y : hh - sp.y
                let down = flip ? Double.pi / 2 : -Double.pi / 2
                let longitude = sp.direction == 0 ? 0 : (sp.direction > 0 ? down : -down)
                let range = sp.direction == 0 ? 2 * Double.pi : sp.spread
                attrs.append(("emitterPosition", "\(fmt(sp.x)) \(fmt(ey))"))
                attrs.append(("emitterSize", "\(fmt(sp.width)) \(fmt(sp.height))"))
                attrs.append(("emitterShape", sp.shape))
                attrs.append(("emitterMode", "volume"))
                attrs.append(("renderMode", "unordered"))
                attrs.append(("birthRate", "1"))
                let c = l.fill
                var cell = "<CAEmitterCell id=\"cell-\(l.id.uuidString)\" name=\"cell\" enabled=\"1\" contentsScale=\"1\" "
                cell += "birthRate=\"\(fmt(sp.birthRate))\" lifetime=\"\(fmt(sp.lifetime))\" lifetimeRange=\"\(fmt(sp.lifetimeRange))\" "
                cell += "velocity=\"\(fmt(sp.velocity))\" velocityRange=\"\(fmt(sp.velocityRange))\" "
                cell += "emissionRange=\"\(fmt(range))\" emissionLongitude=\"\(fmt(longitude))\" emissionLatitude=\"0\" "
                cell += "scale=\"\(fmt(sp.scale))\" scaleRange=\"\(fmt(sp.scaleRange))\" scaleSpeed=\"\(fmt(sp.scaleSpeed))\" "
                cell += "alphaRange=\"\(fmt(sp.alphaRange))\" alphaSpeed=\"\(fmt(sp.alphaSpeed))\" "
                cell += "spin=\"0\" spinRange=\"0\" xAcceleration=\"0\" yAcceleration=\"0\">\n"
                cell += "<color value=\"\(fmt(c.r)) \(fmt(c.g)) \(fmt(c.b))\" opacity=\"\(fmt(c.a * sp.alpha))\"/>\n"
                cell += "<contents>\n<CGImage src=\"assets/\(imageName)\"/>\n</contents>\n</CAEmitterCell>\n"
                children += "<emitterCells>\n\(cell)</emitterCells>\n"
            case .video:
                attrs.append(("contentsGravity", "resize"))
                attrs.append(("masksToBounds", "1"))
                attrs.append(("cornerRadius", fmt(l.cornerRadius)))
                let frames = l.videoFrames ?? []
                if frames.count > 1 {
                    // покадровая анимация contents: CAKeyframeAnimation в режиме discrete
                    let tag8 = l.id.uuidString.prefix(8)
                    var values = ""
                    for (i, d) in frames.enumerated() {
                        let name = "video_\(tag8)_\(i).jpg"
                        assets["assets/" + name] = d
                        values += "<CGImage src=\"assets/\(name)\"/>\n"
                    }
                    children += "<contents>\n<CGImage src=\"assets/video_\(tag8)_0.jpg\"/>\n</contents>\n"
                    let dur = max(0.5, l.videoDuration ?? Double(frames.count) / 8)
                    videoAnimation += "<animation key=\"video\" type=\"CAKeyframeAnimation\" keyPath=\"contents\" "
                    videoAnimation += "autoreverses=\"0\" beginTime=\"1e-100\" duration=\"\(fmt(dur))\" "
                    videoAnimation += "speed=\"1\" removedOnCompletion=\"0\" repeatCount=\"inf\" repeatDuration=\"inf\" "
                    videoAnimation += "calculationMode=\"discrete\">\n<values>\n\(values)</values>\n</animation>\n"
                }
            case .drawing:
                break   // рисунок к этому моменту уже превращён в .image (DrawingExport.bake)
            case .image:
                attrs.append(("contentsGravity", "resize"))
                attrs.append(("masksToBounds", "1"))
                attrs.append(("cornerRadius", fmt(l.cornerRadius)))
                if let d = l.imageData {
                    let name = assetName(l)
                    assets["assets/" + name] = d
                    // Формат как в реальных обоях: <contents><CGImage src="..."/></contents>
                    children += "<contents>\n<CGImage src=\"assets/\(name)\"/>\n</contents>\n"
                }
            }

            // текст-картинка анимируется как обычный слой (pulse = размер рамки, а не fontSize)
            var loopSource = l
            if rasterText { loopSource.kind = .image }
            let loops = loopSource.loopAnims(for: f)
            if !loops.isEmpty || !videoAnimation.isEmpty {
                children += "<animations>\n"
                children += videoAnimation
                for (i, a) in loops.enumerated() {
                    let timing = a.autoreverses ? "easeInEaseOut" : "linear"
                    children += "<animation key=\"animation-\(i)\" type=\"CAKeyframeAnimation\" keyPath=\"\(a.keyPath)\" "
                    children += "autoreverses=\"\(a.autoreverses ? 1 : 0)\" beginTime=\"1e-100\" duration=\"\(fmt(a.duration))\" "
                    children += "speed=\"1\" removedOnCompletion=\"0\" repeatCount=\"inf\" repeatDuration=\"inf\" "
                    children += "calculationMode=\"linear\" timingFunction=\"\(timing)\" additive=\"1\">\n"
                    children += "<values>\n"
                    children += "<real value=\"\(fmt(loopSign(a.keyPath, a.from)))\"/>\n"
                    children += "<real value=\"\(fmt(loopSign(a.keyPath, a.to)))\"/>\n"
                    children += "</values>\n</animation>\n"
                }
                children += "</animations>\n"
            }

            let attrString = attrs.map { "\($0.0)=\"\(esc($0.1))\"" }.joined(separator: " ")
            if children.isEmpty {
                sub += "<\(tag) \(attrString)/>\n"
            } else {
                sub += "<\(tag) \(attrString)>\n\(children)</\(tag)>\n"
            }
        }

        // Имена состояний: без тёмной темы — как раньше, три контекста ("Lock"/"Home"/"Sleep").
        // С тёмной темой — полный набор контекст×ориентация×тема ("Lock PortraitUp Dark" и т.п.),
        // как в реальных appearance-aware обоях: система сама выбирает нужное состояние по тому,
        // что сейчас на экране и какая системная тема включена. Ориентацию не моделируем —
        // одно и то же значение повторяется на все 4.
        let orientations = ["PortraitUp", "LandscapeLeft", "PortraitDown", "LandscapeRight"]
        func stateNames() -> [String] {
            guard dark != nil else {
                // Lock/Home/Sleep (системные имена) + Locked/Unlock (CAPlayground): значения одинаковые
                return WState.allCases.flatMap { st in [st.caml] + (st.legacyCaml.map { [$0] } ?? []) }
            }
            var names: [String] = []
            for st in WState.allCases {
                for orient in orientations {
                    for appearance in ["Light", "Dark"] {
                        names.append("\(st.caml) \(orient) \(appearance)")
                    }
                }
            }
            return names
        }
        func value(_ v: Varying, forState name: String) -> Double {
            guard dark != nil else {
                let st = WState.from(caml: name) ?? .locked
                return v.fn(v.layer.frame(st))
            }
            let parts = name.split(separator: " ")
            let appearance = String(parts.last ?? "Light")
            let contextName = String(parts.first ?? "")
            let st = WState.allCases.first { $0.caml == contextName } ?? .locked
            if v.keyPath == "opacity" {
                let active = (appearance == "Dark") == v.isDark
                if !active { return 0 }
            }
            return v.fn(v.layer.frame(st))
        }

        // Состояния: значения всех меняющихся свойств записываются в каждом состоянии.
        var states = "<states>\n"
        for name in stateNames() {
            var elements = ""
            for v in varying {
                let val = fmt(value(v, forState: name))
                elements += "<LKStateSetValue targetId=\"\(v.layer.id.uuidString)\" keyPath=\"\(v.keyPath)\">\n"
                elements += "<value type=\"real\" value=\"\(val)\"/>\n"
                elements += "</LKStateSetValue>\n"
            }
            if elements.isEmpty {
                states += "<LKState name=\"\(esc(name))\">\n<elements/>\n</LKState>\n"
            } else {
                states += "<LKState name=\"\(esc(name))\">\n<elements>\n\(elements)</elements>\n</LKState>\n"
            }
        }
        states += "</states>\n"

        // Пружинные переходы: «любое → состояние» и «состояние → любое», как в CAPlayground
        // и в рабочем образце (одни и те же параметры пружины для любого состояния).
        // Параметры подобраны так, чтобы при длительности 0.8 с получались значения CAPlayground (mass 2, stiffness 300, damping 50).
        let ratio = 0.8 / T
        let stiffness = 300 * ratio * ratio
        let damping = 50 * ratio
        var transitionElements = ""
        for v in varying {
            transitionElements += "<LKStateTransitionElement targetId=\"\(v.layer.id.uuidString)\" key=\"\(v.keyPath)\">\n"
            transitionElements += "<animation type=\"CASpringAnimation\" damping=\"\(fmt(damping))\" mass=\"2\" "
            transitionElements += "stiffness=\"\(fmt(stiffness))\" velocity=\"0\" duration=\"\(fmt(T))\" "
            transitionElements += "fillMode=\"backwards\" keyPath=\"\(v.keyPath)\" mica_autorecalculatesDuration=\"1\"/>\n"
            transitionElements += "</LKStateTransitionElement>\n"
        }
        let transitionBody = transitionElements.isEmpty ? "<elements/>\n" : "<elements>\n\(transitionElements)</elements>\n"
        var transitions = "<stateTransitions>\n"
        for name in stateNames() {
            transitions += "<LKStateTransition fromState=\"*\" toState=\"\(esc(name))\">\n\(transitionBody)</LKStateTransition>\n"
            transitions += "<LKStateTransition fromState=\"\(esc(name))\" toState=\"*\">\n\(transitionBody)</LKStateTransition>\n"
        }
        transitions += "</stateTransitions>\n"

        var main = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        main += "<caml xmlns=\"http://www.apple.com/CoreAnimation/1.0\">\n"
        main += "<CALayer id=\"root\" allowsEdgeAntialiasing=\"1\" allowsGroupOpacity=\"1\" contentsFormat=\"RGBA8\" hidden=\"0\" "
        main += "name=\"Root Layer\" bounds=\"0 0 \(fmt(rootW)) \(fmt(rootH))\" "
        main += "position=\"\(fmt(rootW / 2)) \(fmt(rootH / 2))\" geometryFlipped=\"\(flip ? 1 : 0)\""
        if withBackground { main += " backgroundColor=\"\(background.caml)\"" }
        var content = sub
        if needsContainer {
            content = "<CALayer id=\"content\" name=\"Content\" bounds=\"0 0 \(fmt(W)) \(fmt(H))\" "
                + "position=\"\(fmt(rootW / 2)) \(fmt(rootH / 2))\" geometryFlipped=\"\(flip ? 1 : 0)\" hidden=\"0\">\n"
                + "<sublayers>\n\(sub)</sublayers>\n</CALayer>\n"
        }
        main += ">\n<sublayers>\n\(content)</sublayers>\n<scriptComponents/>\n\(states)\(transitions)</CALayer>\n</caml>\n"

        // Как в реальных пакетах Background/Floating: в index.xml только rootDocument.
        let index = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">",
            "<plist version=\"1.0\">",
            "<dict>",
            "  <key>rootDocument</key>",
            "  <string>main.caml</string>",
            "</dict>",
            "</plist>",
            "",
        ].joined(separator: "\n")

        var files = assets
        files["main.caml"] = Data(main.utf8)
        files["index.xml"] = Data(index.utf8)
        files["assetManifest.caml"] = Data(assetManifest.utf8)
        return files
    }

}

// MARK: - .tendies

enum TendiesBuilder {
    struct Root {
        let path: String      // например descriptors/UUID/versions/1/contents/X.wallpaper/7400.NAME_Floating-390w-844h@3x~iphone.ca
        let parent: String
        let name: String
        let kind: CAKind
    }

    /// Находит в списке файлов пакеты .ca (Background / Floating / Foreground / Wallpaper).
    static func findRoots(_ paths: [String]) -> [Root] {
        var seen = Set<String>()
        var roots: [Root] = []
        for p in paths {
            let comps = p.split(separator: "/").map(String.init)
            guard let i = comps.firstIndex(where: { CAMLBuilder.kind(ofFolder: $0) != nil }),
                  let kind = CAMLBuilder.kind(ofFolder: comps[i]) else { continue }
            let path = comps[0...i].joined(separator: "/")
            if seen.insert(path).inserted {
                roots.append(Root(path: path, parent: comps[0..<i].joined(separator: "/"), name: comps[i], kind: kind))
            }
        }
        return roots
    }

    /// Быстрая проверка шаблона: возвращает имена найденных пакетов или nil, если это не ZIP.
    static func inspect(_ data: Data) -> [String]? {
        guard let zip = ZipArchive(data: data) else { return nil }
        let roots = findRoots(zip.entries.map { $0.name })
        return roots.map { $0.name }
    }

    /// template == nil → встроенный шаблон.
    /// Подставляет название обоев в Wallpaper.plist (то, что видно в списке обоев на iPhone).
    /// appearanceAware: true, если в проекте включена тёмная тема — светлый и тёмный вариант
    /// в этом случае живут ОДНИМ пакетом .ca (см. package(light:dark:...) выше), и единственное,
    /// что просит за это Wallpaper.plist — этот флаг. Отдельного ключа assets.lockAndHome.dark
    /// по рабочему образцу НЕ бывает: в нём тоже только default, переключение целиком внутри CAML.
    /// oldID/newID: подмена числового "identifier" в Wallpaper.plist — без неё все обои этого
    /// приложения несут один и тот же каталожный номер из шаблона, и инструмент установки может
    /// схлопнуть их в один слот.
    /// Что менять при переносе шаблона под этот iPhone и этот проект. Всё одним набором, чтобы имена
    /// папок и ВСЕ ссылки на них (Wallpaper.plist, userInfo, suggestionMetadata) менялись одинаково:
    /// если папка переименована, а ссылка в plist осталась старой, PosterBoard не находит обои и не применяет их.
    struct Retoken {
        let screen: String      // например 393w-852h@3x
        let oldID: Int?
        let newID: Int?
        let oldDesc: String?
        let newDesc: String

        /// Одна строка из plist или одна часть пути.
        func string(_ s: String) -> String {
            var q = s.replacingOccurrences(of: #"\d+w-\d+h@\dx"#, with: screen, options: .regularExpression)
            if let o = oldID, let n = newID {
                let old = String(o)
                if q == old {
                    q = String(n)
                } else if q.hasPrefix(old + ".") {
                    q = String(n) + q.dropFirst(old.count)
                }
            }
            return q
        }

        func path(_ p: String) -> String {
            var q = p
            if let d = oldDesc {
                q = q.replacingOccurrences(of: "descriptors/\(d)/", with: "descriptors/\(newDesc)/")
            }
            return q.split(separator: "/", omittingEmptySubsequences: false)
                .map { string(String($0)) }
                .joined(separator: "/")
        }
    }

    /// Wallpaper.plist (name == название обоев, appearanceAware) и userInfo (name == nil): строки с именами папок
    /// и размером экрана приводятся к новым, формат plist сохраняется.
    static func adjusted(_ data: Data, name: String?, appearanceAware: Bool, tokens: Retoken) -> Data {
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard let parsed = try? PropertyListSerialization.propertyList(from: data, options: [], format: &format),
              var root = rewritten(parsed, name: name, tokens: tokens) as? [String: Any] else {
            return data
        }
        if appearanceAware { root["appearanceAware"] = true }
        guard let result = try? PropertyListSerialization.data(fromPropertyList: root, format: format, options: 0) else {
            return data
        }
        return result
    }

    private static func rewritten(_ value: Any, name: String?, tokens: Retoken) -> Any {
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (key, item) in dict {
                if key == "name", let name = name, item is String {
                    out[key] = name
                } else if key == "identifier", let o = tokens.oldID, let n = tokens.newID, (item as? Int) == o {
                    out[key] = n
                } else {
                    out[key] = rewritten(item, name: name, tokens: tokens)
                }
            }
            return out
        }
        if let array = value as? [Any] {
            return array.map { rewritten($0, name: name, tokens: tokens) }
        }
        if let str = value as? String {
            return tokens.string(str)
        }
        return value
    }

    /// Замена ASCII-строки той же длины прямо в байтах (NSKeyedArchiver-plist не пересобрать через PropertyListSerialization).
    private static func replaceBytes(_ data: Data, _ a: String, _ b: String) -> Data {
        guard a.utf8.count == b.utf8.count, let needle = a.data(using: .utf8), let rep = b.data(using: .utf8) else { return data }
        var out = data
        var from = out.startIndex
        while let r = out.range(of: needle, options: [], in: from..<out.endIndex) {
            out.replaceSubrange(r, with: rep)
            from = r.upperBound
        }
        return out
    }

    private enum Role {
        case back, front, all, none
    }

    static func build(project: Project, template: Data?, displayName: String) throws -> Data {
        let light = project.lightSet
        // У тёмной копии слоёв должны быть свои id: одинаковые id у светлого и тёмного слоя
        // делают состояния общими, и объекты «дублируются» и смещаются при смене темы.
        let lightIDs = Set(light.layers.map { $0.id })
        let dark: (layers: [WLayer], background: RGBA)? = project.darkEnabled
            ? { () -> (layers: [WLayer], background: RGBA) in
                let d = project.darkSet
                let fixed = d.layers.map { l -> WLayer in
                    guard lightIDs.contains(l.id) else { return l }
                    var c = l
                    var b = l.id.uuid
                    b.0 ^= 0x5A
                    b.7 ^= 0xA5
                    c.id = UUID(uuid: b)
                    return c
                }
                return (layers: fixed, background: d.background)
            }()
            : nil
        guard light.layers.contains(where: { $0.visible }) else { throw ExportError.nothingToExport }

        func split(_ layers: [WLayer]) -> (back: [WLayer], front: [WLayer]) {
            let visible = layers.filter { $0.visible }
            return (visible.filter { !$0.floating }, visible.filter { $0.floating })
        }
        func pick(_ role: Role, _ parts: (back: [WLayer], front: [WLayer])) -> [WLayer] {
            switch role {
            case .back: return parts.back
            case .front: return parts.front
            case .all: return parts.back + parts.front
            case .none: return []
            }
        }
        let lightParts = split(light.layers)

        var out = ZipWriter()

        guard let zip = ZipArchive(data: template ?? BuiltinTemplate.data()) else { throw ExportError.badTemplate }
        let checked = zip.filesChecked()
        if let bad = checked.failed.first { throw ExportError.unreadableTemplate(bad) }
        let files = checked.files
        let roots = findRoots(files.map { $0.path })
        guard !roots.isEmpty else { throw ExportError.noRoots }

        // Шаблон несёт свой собственный ID слота (папка descriptors/<UUID> + числовой "identifier"
        // в Wallpaper.plist). Он одинаковый во ВСЕХ экспортах из одного шаблона, поэтому без подмены
        // инструмент установки может схлопнуть разные проекты в один слот — снаружи это выглядит как
        // «одни и те же обои». Подменяем на ID, выведенный из id проекта: тот же проект — тот же слот
        // (переэкспорт обновляет его же), другой проект — другой слот.
        let oldDescUUID: String? = {
            let comps = roots[0].path.split(separator: "/").map(String.init)
            return (comps.first == "descriptors" && comps.count > 1) ? comps[1] : nil
        }()
        let oldNumID: Int? = {
            guard let dot = roots[0].name.firstIndex(of: ".") else { return nil }
            let prefix = String(roots[0].name[roots[0].name.startIndex..<dot])
            return (!prefix.isEmpty && prefix.allSatisfy(\.isNumber)) ? Int(prefix) : nil
        }()
        let newDescUUID: String = {
            var b = project.id.uuid
            b.15 = b.15 ^ 0x51
            return UUID(uuid: b).uuidString
        }()
        let newNumID: Int? = oldNumID.map { old -> Int in
            var lo = 1
            for _ in 1..<max(1, String(old).count) { lo *= 10 }
            var h: UInt64 = 1469598103934665603
            withUnsafeBytes(of: project.id.uuid) { buf in
                for byte in buf { h = (h ^ UInt64(byte)) &* 1099511628211 }
            }
            var n = lo + Int(h % UInt64(lo * 9))
            if n == old { n = (n + 1 < lo * 10) ? n + 1 : lo }
            return n
        }
        // имя папки пакета и все ссылки на неё: размер экрана этого iPhone вместо размера шаблона
        let dev = DeviceScreen.size
        let tokens = Retoken(screen: "\(Int(dev.w.rounded()))w-\(Int(dev.h.rounded()))h@\(DeviceScreen.scale)x",
                             oldID: oldNumID, newID: newNumID, oldDesc: oldDescUUID, newDesc: newDescUUID)
        func rewritePath(_ p: String) -> String { tokens.path(p) }

        // для каждой папки-родителя решаем, куда класть какие слои
        // keepMeta: у Foreground оставляем index.xml и assetManifest.caml из шаблона
        var plan: [String: (role: Role, bg: Bool, keepMeta: Bool)] = [:]
        let parents = Set(roots.map { $0.parent })
        for parent in parents {
            let here = roots.filter { $0.parent == parent }
            let f = here.first { $0.kind == .floating }
            let b = here.first { $0.kind == .background }
            let fg = here.first { $0.kind == .foreground }
            let w = here.first { $0.kind == .wallpaper }
            if project.frontInForeground, let fg = fg, let b = b {
                // под часами → Background, поверх часов → Foreground, Floating очищаем
                plan[b.path] = (.back, true, false)
                plan[fg.path] = (.front, false, true)
                if let f = f { plan[f.path] = (.none, false, false) }
            } else if let f = f, let b = b {
                plan[f.path] = (.front, false, false)
                plan[b.path] = (.back, true, false)
            } else if let f = f {
                plan[f.path] = (.all, true, false)
            } else if let b = b {
                plan[b.path] = (.all, true, false)
            } else if let w = w {
                plan[w.path] = (.all, true, false)
            }
        }
        guard !plan.isEmpty else { throw ExportError.noRoots }

        let existing = Set(files.map { $0.path })
        var kept = Set<String>()
        for (path, item) in plan where item.keepMeta {
            for name in ["index.xml", "assetManifest.caml"] where existing.contains(path + "/" + name) {
                kept.insert(path + "/" + name)
            }
        }

        // файлы шаблона (кроме заменяемых пакетов)
        for file in files {
            let replaced = plan.keys.contains { file.path == $0 || file.path.hasPrefix($0 + "/") } && !kept.contains(file.path)
            if replaced { continue }
            if file.path.hasSuffix("/Wallpaper.plist") {
                out.add(rewritePath(file.path), adjusted(file.data, name: displayName, appearanceAware: dark != nil, tokens: tokens))
            } else if file.path.hasSuffix("/com.apple.posterkit.provider.contents.userInfo") {
                // тут имя папки .wallpaper и числовой id: без обновления PosterBoard ищет несуществующую папку
                out.add(rewritePath(file.path), adjusted(file.data, name: nil, appearanceAware: false, tokens: tokens))
            } else if file.path.hasSuffix(".suggestionMetadata.plist"), let o = oldNumID, let n = newNumID {
                out.add(rewritePath(file.path), replaceBytes(file.data, "\(o).DYNAMIC", "\(n).DYNAMIC"))
            } else if file.path.hasSuffix("/com.apple.posterkit.provider.descriptor.identifier"),
                      let oldNumID = oldNumID, let newNumID = newNumID,
                      String(data: file.data, encoding: .utf8) == String(oldNumID) {
                out.add(rewritePath(file.path), Data(String(newNumID).utf8))
            } else {
                out.add(rewritePath(file.path), file.data)
            }
        }

        // Светлый и тёмный (если включён) набор идут ОДНИМ пакетом .ca на каждую роль:
        // так в рабочем образце — переключение темы живёт внутри main.caml, не в отдельном файле.
        let darkParts = dark.map { split($0.layers) }
        for (path, item) in plan.sorted(by: { $0.key < $1.key }) {
            let pkg = CAMLBuilder.package(light: pick(item.role, lightParts),
                                          dark: darkParts.map { pick(item.role, $0) },
                                          project: project,
                                          background: light.background, darkBackground: dark?.background, targetSize: DeviceScreen.size, withBackground: item.bg)
            if let m = pkg["main.caml"], !CAMLBuilder.isWellFormed(m) { throw ExportError.badCAML(path) }
            for (rel, data) in pkg.sorted(by: { $0.key < $1.key }) {
                if kept.contains(path + "/" + rel) { continue }
                out.add(rewritePath(path + "/" + rel), data)
            }
        }
        return out.finish()
    }
}

// MARK: - Имена и место файлов экспорта

enum ExportKind: Identifiable {
    case tendies
    var id: Int { 0 }
    var ext: String { "tendies" }
}

enum ExportFiles {
    /// Убирает символы, недопустимые в имени файла, и лишнее расширение, которое ввёл пользователь.
    static func sanitize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for ext in [".ca.zip", ".tendies", ".zip"] where s.lowercased().hasSuffix(ext) {
            s = String(s.dropLast(ext.count))
        }
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        s = s.components(separatedBy: bad).joined(separator: "_")
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        if s.count > 100 { s = String(s.prefix(100)) }
        return s.isEmpty ? "Wallpaper" : s
    }

    /// Чистая временная папка для файла экспорта: старые файлы не накапливаются.
    static func url(name: String, ext: String, clean: Bool = true) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Exports", isDirectory: true)
        if clean { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(sanitize(name) + "." + ext)
    }
}

// MARK: - Методы проекта

extension Project {
    private var hasTemplate: Bool {
        templateName != nil && FileManager.default.fileExists(atPath: templateURL.path)
    }

    func exportTendies(named name: String) throws -> URL {
        var template: Data?
        if hasTemplate { template = try? Data(contentsOf: templateURL) }
        let data = try TendiesBuilder.build(project: self, template: template, displayName: ExportFiles.sanitize(name))
        let url = try ExportFiles.url(name: name, ext: "tendies")
        try data.write(to: url, options: .atomic)
        return url
    }

    func importTemplate(from url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        guard let found = TendiesBuilder.inspect(data) else { throw ExportError.badTemplate }
        guard !found.isEmpty else { throw ExportError.noRoots }
        try data.write(to: templateURL, options: .atomic)
        templateName = url.lastPathComponent
    }

    func removeTemplate() {
        try? FileManager.default.removeItem(at: templateURL)
        templateName = nil
    }
}
