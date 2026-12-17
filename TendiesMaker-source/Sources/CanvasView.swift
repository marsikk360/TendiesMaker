import SwiftUI
import UIKit
import QuartzCore

// MARK: - Создание CALayer по описанию слоя (без кадра и анимаций)

enum LayerFactory {
    static func make(_ l: WLayer) -> CALayer {
        let layer: CALayer
        switch l.kind {
        case .shape:
            layer = CALayer()
            layer.backgroundColor = l.fill.cg
            // для эллипса берём огромный радиус: Core Animation сам ограничивает его до половины стороны
            layer.cornerRadius = l.shape == .ellipse ? 9999 : CGFloat(l.cornerRadius)
        case .gradient:
            let g = CAGradientLayer()
            g.colors = [l.fill.cg, l.fill2.cg]
            g.startPoint = CGPoint(x: 0.5, y: 0)
            g.endPoint = CGPoint(x: 0.5, y: 1)
            layer = g
        case .text:
            let t = CATextLayer()
            let size = CGFloat(l.fontSize)
            let r = TextStyle.resolve(l)
            t.alignmentMode = .center
            t.truncationMode = .none
            t.isWrapped = true
            t.contentsScale = 3
            if TextStyle.needsAttributed(l, r) {
                // подчёркивание и «искусственные» жирный/курсив — только через атрибуты (размер при этом задаёт шрифт строки)
                t.string = NSAttributedString(string: l.text,
                                              attributes: TextStyle.attributes(l, color: UIColor(cgColor: l.fill.cg), resolved: r))
            } else {
                t.string = l.text
                t.font = CTFontCreateWithName(r.font.fontName as CFString, size, nil)
                t.fontSize = size
                t.foregroundColor = l.fill.cg
            }
            layer = t
        case .video:
            layer = CALayer()
            layer.contentsGravity = .resize
            layer.masksToBounds = true
            layer.cornerRadius = CGFloat(l.cornerRadius)
            addVideoAnimation(layer, l)
        case .image:
            layer = CALayer()
            if let d = l.imageData, let img = UIImage(data: d) {
                layer.contents = img.cgImage
            }
            // .resize растягивает картинку ровно по рамке (пропорции задаёт замок в свойствах)
            layer.contentsGravity = .resize
            layer.masksToBounds = true
            layer.cornerRadius = CGFloat(l.cornerRadius)
        case .drawing:
            let d = DrawingLayer()
            d.strokes = l.strokes ?? []
            d.designSize = CGSize(width: l.drawW ?? l.width, height: l.drawH ?? l.height)
            d.setNeedsDisplay()
            layer = d
        case .particles:
            layer = CALayer()
            layer.masksToBounds = true
            let sp = ParticleField.emitter(l)
            let emitter = CAEmitterLayer()
            emitter.frame = CGRect(x: 0, y: 0, width: l.width, height: l.height)
            emitter.emitterPosition = CGPoint(x: sp.x, y: sp.y)
            emitter.emitterSize = CGSize(width: sp.width, height: sp.height)
            emitter.emitterShape = sp.shape == "line" ? .line : .rectangle
            emitter.emitterMode = .volume
            emitter.renderMode = .unordered
            // прогрев: показываем частицы так, будто эмиттер уже работает
            emitter.beginTime = CACurrentMediaTime() - max(1, sp.lifetime)
            let cell = CAEmitterCell()
            let imageData = l.particleImageData ?? (sp.drop ? ParticleImages.drop : ParticleImages.mote)
            cell.contents = UIImage(data: imageData)?.cgImage
            let base = l.fill.cg
            cell.color = base.copy(alpha: base.alpha * CGFloat(sp.alpha)) ?? base
            cell.birthRate = Float(sp.birthRate)
            cell.lifetime = Float(sp.lifetime)
            cell.lifetimeRange = Float(sp.lifetimeRange)
            cell.velocity = CGFloat(sp.velocity)
            cell.velocityRange = CGFloat(sp.velocityRange)
            if sp.direction == 0 {
                cell.emissionRange = 2 * CGFloat.pi
            } else {
                cell.emissionLongitude = sp.direction > 0 ? CGFloat.pi / 2 : -CGFloat.pi / 2
                cell.emissionRange = CGFloat(sp.spread)
            }
            cell.scale = CGFloat(sp.scale)
            cell.scaleRange = CGFloat(sp.scaleRange)
            cell.scaleSpeed = CGFloat(sp.scaleSpeed)
            cell.alphaRange = Float(sp.alphaRange)
            cell.alphaSpeed = Float(sp.alphaSpeed)
            emitter.emitterCells = [cell]
            layer.addSublayer(emitter)
        }
        return layer
    }

    /// Покадровая анимация видео. Вынесена отдельно: Core Animation выбрасывает анимации слоя, когда вью уходит
    /// из окна или приложение сворачивается, и их приходится ставить заново.
    static func addVideoAnimation(_ layer: CALayer, _ l: WLayer) {
        let images = (l.videoFrames ?? []).compactMap { UIImage(data: $0)?.cgImage }
        guard let first = images.first else { return }
        layer.contents = first
        guard images.count > 1 else { return }
        let a = CAKeyframeAnimation(keyPath: "contents")
        a.values = images
        a.calculationMode = .discrete
        a.duration = max(0.5, l.videoDuration ?? Double(images.count) / 8)
        a.repeatCount = .infinity
        a.isRemovedOnCompletion = false
        layer.add(a, forKey: "video")
    }
}

/// Промежуточный кадр между двумя состояниями. Предпросмотр использует его, чтобы обои шли за пальцем
/// во время свайпа шторки экрана блокировки (как в CAPlayground), а не прыгали после отпускания.
struct CanvasBlend: Equatable {
    var from: WState
    var to: WState
    var progress: Double
}

// MARK: - UIKit-холст с живыми анимациями и переходами между состояниями

final class CanvasUIView: UIView {
    private var nodes: [UUID: CALayer] = [:]
    private var styles: [UUID: LayerStyle] = [:]
    private var lastFrames: [UUID: Frame] = [:]
    private var loops: [UUID: [LoopAnim]] = [:]
    private var lastOrder: [UUID] = []
    private var lastState: WState?
    private var wasBlending = false
    private var lastLayers: [WLayer] = []
    private let clockID = UUID()
    private static let stateKeys = ["state_position", "state_bounds", "state_transform.rotation.z", "state_opacity", "state_progress"]

    private let clockLayer: CATextLayer = {
        let t = CATextLayer()
        t.string = "9:41"
        t.fontSize = 112
        t.font = "HelveticaNeue-Bold" as NSString
        t.alignmentMode = .center
        t.foregroundColor = UIColor.white.withAlphaComponent(0.85).cgColor
        t.contentsScale = 3
        return t
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.masksToBounds = true
        NotificationCenter.default.addObserver(self, selector: #selector(appBecameActive),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(layers: [WLayer], background: RGBA, state: WState, transition: Double,
               showClock: Bool, canvasSize: CGSize, blend: CanvasBlend? = nil, slideClock: Bool = false,
               fullIDs: Set<UUID> = []) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        layer.backgroundColor = background.cg
        let stateChanged = lastState != nil && lastState != state
        // палец отпущен: кадры, которые вёл свайп, мягко доезжают до своего состояния
        let blendEnded = wasBlending && blend == nil
        let settle = stateChanged || blendEnded
        var dirty = false
        var alive = Set<UUID>()

        for l in layers {
            alive.insert(l.id)
            var f: Frame
            if let b = blend {
                f = Self.mix(l.frame(b.from), l.frame(b.to), b.progress)
            } else {
                f = l.frame(state)
            }
            // выбранный в редакторе рисунок всегда показан целиком, чтобы его было видно и удобно двигать
            if l.kind == .drawing, fullIDs.contains(l.id) { f.reveal = 1 }
            let style = l.style

            var node = nodes[l.id]
            if node == nil || styles[l.id] != style {
                node?.removeFromSuperlayer()
                let created = LayerFactory.make(l)
                nodes[l.id] = created
                styles[l.id] = style
                lastFrames[l.id] = nil
                loops[l.id] = nil
                node = created
                dirty = true
            }
            guard let n = node else { continue }

            n.isHidden = !l.visible

            if blend != nil {
                // кадр ведёт палец: пружины перехода гасим, иначе они спорят с интерполяцией
                for key in CanvasUIView.stateKeys { n.removeAnimation(forKey: key) }
            } else if settle, let old = lastFrames[l.id], old != f {
                animateTransition(n, from: old, to: f, duration: transition)
            }
            setFrame(n, f)
            if let d = n as? DrawingLayer, d.progress != CGFloat(f.reveal) { d.progress = CGFloat(f.reveal) }
            lastFrames[l.id] = f

            // во время свайпа циклы не трогаем: от кадра зависят pulse и fade, они перезапускались бы на каждом шаге
            if blend == nil {
                let specs = l.loopAnims(for: f)
                // анимации могли пропасть сами (вью переехало в другое окно): тогда ставим заново, даже если описание то же
                let lost = !specs.isEmpty && n.animation(forKey: "loop0") == nil
                if loops[l.id] != specs || lost {
                    installLoops(n, specs)
                    loops[l.id] = specs
                }
                if l.kind == .video, (l.videoFrames?.count ?? 0) > 1, n.animation(forKey: "video") == nil {
                    LayerFactory.addVideoAnimation(n, l)
                }
            }
        }

        for id in Array(nodes.keys) where !alive.contains(id) {
            nodes[id]?.removeFromSuperlayer()
            nodes[id] = nil
            styles[id] = nil
            lastFrames[id] = nil
            loops[id] = nil
            dirty = true
        }

        // часы: видны на экране блокировки, приглушены в AOD, скрыты на домашнем экране
        func alpha(_ s: WState) -> Float {
            switch s {
            case .locked: return 1
            case .unlock: return 0
            case .sleep: return 0.55
            }
        }
        // в предпросмотре часы уезжают вверх вместе со шторкой (только когда slideClock включён)
        func shift(_ s: WState) -> CGFloat {
            slideClock && s == .unlock ? -canvasSize.height : 0
        }
        let clockOpacity: Float
        let clockShift: CGFloat
        if let b = blend {
            let t = CGFloat(max(0, min(1, b.progress)))
            clockOpacity = alpha(b.from) + (alpha(b.to) - alpha(b.from)) * Float(t)
            clockShift = shift(b.from) + (shift(b.to) - shift(b.from)) * t
        } else {
            clockOpacity = alpha(state)
            clockShift = shift(state)
        }
        let oldClockY = clockLayer.position.y
        clockLayer.frame = CGRect(x: 0, y: canvasSize.height * 0.11 + clockShift, width: canvasSize.width, height: 140)
        clockLayer.isHidden = !showClock
        if blend != nil {
            clockLayer.removeAnimation(forKey: "clockFade")
            clockLayer.removeAnimation(forKey: "clockSlide")
        } else if settle {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = clockLayer.opacity
            a.toValue = clockOpacity
            a.duration = min(0.5, max(0.2, transition * 0.6))
            clockLayer.add(a, forKey: "clockFade")
            if clockLayer.position.y != oldClockY {
                let slide = CABasicAnimation(keyPath: "position.y")
                slide.fromValue = Double(oldClockY)
                slide.toValue = Double(clockLayer.position.y)
                slide.duration = 0.45
                slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
                clockLayer.add(slide, forKey: "clockSlide")
            }
        }
        clockLayer.opacity = clockOpacity

        // порядок: слои под часами, часы, слои поверх часов
        let order = layers.filter { !$0.floating }.map { $0.id } + [clockID] + layers.filter { $0.floating }.map { $0.id }
        if dirty || order != lastOrder || layer.sublayers == nil {
            var ordered: [CALayer] = []
            for id in order {
                if id == clockID {
                    ordered.append(clockLayer)
                } else if let n = nodes[id] {
                    ordered.append(n)
                }
            }
            layer.sublayers = ordered
            lastOrder = order
        }

        lastState = state
        wasBlending = blend != nil
        lastLayers = layers
    }

    private func installLoops(_ n: CALayer, _ specs: [LoopAnim]) {
        for i in 0..<3 { n.removeAnimation(forKey: "loop\(i)") }
        for (i, a) in specs.enumerated() {
            let anim = CABasicAnimation(keyPath: a.keyPath)
            anim.fromValue = a.from
            anim.toValue = a.to
            anim.duration = a.duration
            anim.repeatCount = .infinity
            anim.autoreverses = a.autoreverses
            anim.isAdditive = true
            anim.timingFunction = CAMediaTimingFunction(name: a.autoreverses ? .easeInEaseOut : .linear)
            n.add(anim, forKey: "loop\(i)")
        }
    }

    /// Core Animation выбрасывает анимации слоёв, когда вью уходит из окна или приложение сворачивается.
    /// Без этого вращение, покачивание и видео в предпросмотре могли стоять на месте. Ставим их заново.
    func reinstallAnimations() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for l in lastLayers {
            guard let n = nodes[l.id], let f = lastFrames[l.id] else { continue }
            let specs = l.loopAnims(for: f)
            installLoops(n, specs)
            loops[l.id] = specs
            if l.kind == .video {
                n.removeAnimation(forKey: "video")
                LayerFactory.addVideoAnimation(n, l)
            }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { reinstallAnimations() }
    }

    @objc private func appBecameActive() {
        if window != nil { reinstallAnimations() }
    }

    private static func mix(_ a: Frame, _ b: Frame, _ t: Double) -> Frame {
        let k = max(0, min(1, t))
        func lerp(_ x: Double, _ y: Double) -> Double { x + (y - x) * k }
        return Frame(x: lerp(a.x, b.x), y: lerp(a.y, b.y),
                     width: lerp(a.width, b.width), height: lerp(a.height, b.height),
                     rotation: lerp(a.rotation, b.rotation), opacity: lerp(a.opacity, b.opacity),
                     reveal: lerp(a.reveal, b.reveal))
    }

    private func setFrame(_ n: CALayer, _ f: Frame) {
        n.bounds = CGRect(x: 0, y: 0, width: f.width, height: f.height)
        n.position = CGPoint(x: f.x, y: f.y)
        n.opacity = Float(f.opacity)
        n.transform = CATransform3DMakeRotation(CGFloat(f.rotation * Double.pi / 180), 0, 0, 1)
    }

    /// Плавный пружинный переход между состояниями (как в CAPlayground).
    private func animateTransition(_ n: CALayer, from a: Frame, to b: Frame, duration: Double) {
        let t = max(0.2, duration)

        func spring(_ key: String, _ from: Any, _ to: Any) {
            let s = CASpringAnimation(keyPath: key)
            s.fromValue = from
            s.toValue = to
            s.mass = 1
            s.stiffness = CGFloat(25 / (t * t))
            s.damping = CGFloat(8 / t)
            s.duration = s.settlingDuration
            s.timingFunction = CAMediaTimingFunction(name: .linear)
            n.add(s, forKey: "state_" + key)
        }

        if a.x != b.x || a.y != b.y {
            spring("position", NSValue(cgPoint: CGPoint(x: a.x, y: a.y)), NSValue(cgPoint: CGPoint(x: b.x, y: b.y)))
        }
        if a.width != b.width || a.height != b.height {
            spring("bounds",
                   NSValue(cgRect: CGRect(x: 0, y: 0, width: a.width, height: a.height)),
                   NSValue(cgRect: CGRect(x: 0, y: 0, width: b.width, height: b.height)))
        }
        if a.rotation != b.rotation {
            spring("transform.rotation.z", a.rotation * Double.pi / 180, b.rotation * Double.pi / 180)
        }
        if a.opacity != b.opacity {
            spring("opacity", Float(a.opacity), Float(b.opacity))
        }
        // рисунок дорисовывается по линии: без пружины, плавное ускорение и замедление, чтобы рисование читалось
        if a.reveal != b.reveal, n is DrawingLayer {
            let anim = CABasicAnimation(keyPath: "progress")
            anim.fromValue = a.reveal
            anim.toValue = b.reveal
            anim.duration = max(0.5, t * 1.6)
            anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            n.add(anim, forKey: "state_progress")
        }
    }
}

struct LayerCanvas: UIViewRepresentable {
    let layers: [WLayer]
    let background: RGBA
    let state: WState
    let transition: Double
    let showClock: Bool
    let canvasSize: CGSize
    var blend: CanvasBlend? = nil      // только предпросмотр: кадр между двумя состояниями под пальцем
    var slideClock: Bool = false       // только предпросмотр: часы уезжают вверх вместе со шторкой
    var fullIDs: Set<UUID> = []        // только редактор: рисунки, которые показываем целиком

    func makeUIView(context: Context) -> CanvasUIView {
        CanvasUIView()
    }

    func updateUIView(_ view: CanvasUIView, context: Context) {
        view.apply(layers: layers, background: background, state: state, transition: transition,
                   showClock: showClock, canvasSize: canvasSize, blend: blend, slideClock: slideClock, fullIDs: fullIDs)
    }
}

/// Направляющая невидимой сетки: появляется, когда двигаемый слой прилип к краю или центру холста либо другого слоя.
struct SnapGuide: Identifiable, Equatable {
    let vertical: Bool   // true: вертикальная линия x = pos, false: горизонтальная y = pos
    let pos: Double

    var id: String {
        let tag = vertical ? "v" : "h"
        return "\(tag)\(Int((pos * 2).rounded()))"
    }
}

private struct SnapResult {
    var dx: Double = 0
    var dy: Double = 0
    var guides: [SnapGuide] = []
    var keyX: Double?
    var keyY: Double?
}

// MARK: - Сцена с выделением, ручками растяжения, pinch и поворотом

struct CanvasStage: View {
    @ObservedObject var project: Project

    @State private var moveStart: Frame?
    @State private var handleStart: Frame?
    @State private var pinchStart: Frame?
    @State private var rotStart: Frame?
    @State private var guides: [SnapGuide] = []
    @State private var snapX: Double?
    @State private var snapY: Double?
    @State private var snapHaptic = UIImpactFeedbackGenerator(style: .light)
    @State private var liveStroke: [CGPoint] = []
    @State private var eraserSpot: CGPoint?

    private struct Handle: Identifiable {
        let sx: Double
        let sy: Double
        var id: String { "\(sx)_\(sy)" }
    }

    private let handles: [Handle] = [
        Handle(sx: -1, sy: -1), Handle(sx: 0, sy: -1), Handle(sx: 1, sy: -1),
        Handle(sx: -1, sy: 0), Handle(sx: 1, sy: 0),
        Handle(sx: -1, sy: 1), Handle(sx: 0, sy: 1), Handle(sx: 1, sy: 1),
    ]

    var body: some View {
        GeometryReader { geo in
            let size = project.canvasSize
            let scale = max(0.1, min(geo.size.width / size.width, geo.size.height / size.height))
            ZStack(alignment: .topLeading) {
                LayerCanvas(layers: project.layers, background: project.background, state: project.state,
                            transition: project.transitionDuration, showClock: project.showClock,
                            canvasSize: size,
                            fullIDs: Set([project.selectedID, project.drawingLayerID].compactMap { $0 }))
                    .frame(width: size.width, height: size.height)
                    .clipShape(RoundedRectangle(cornerRadius: 28))
                    .allowsHitTesting(false)

                if project.drawingLayerID == nil, let l = project.selectedLayer, l.visible {
                    selection(l, scale: scale)
                }

                if project.drawingLayerID != nil {
                    drawingOverlay(size: size)
                }

                ForEach(guides) { g in
                    guideLine(g, size: size, scale: scale)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .coordinateSpace(name: "canvas")
            .gesture(
                SpatialTapGesture(coordinateSpace: .named("canvas"))
                    .onEnded { v in
                        if project.drawingLayerID == nil { project.selectedID = hit(v.location) }
                    }
            )
            .simultaneousGesture(pinch)
            .simultaneousGesture(rotate)
            .scaleEffect(scale)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .padding(8)
    }

    // MARK: Кисть

    /// Слой поверх холста, пока включён режим кисти: ловит касания, показывает мазок по мере рисования
    /// и кладёт его в слой, когда палец отпущен. Ластик стирает мазки, которых коснулся палец.
    private func drawingOverlay(size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Color.white.opacity(0.001)
                .frame(width: size.width, height: size.height)

            if !project.eraser, !liveStroke.isEmpty {
                Path { p in
                    let pts = StrokeMath.polyline(liveStroke)
                    p.move(to: pts[0])
                    if pts.count < 2 {
                        p.addLine(to: pts[0])
                    } else {
                        for q in pts.dropFirst() { p.addLine(to: q) }
                    }
                }
                .stroke(project.brushColor.color,
                        style: StrokeStyle(lineWidth: CGFloat(project.brushWidth), lineCap: .round, lineJoin: .round))
                .allowsHitTesting(false)
            }

            if project.eraser, let c = eraserSpot {
                let r = eraserRadius
                Circle()
                    .stroke(Color.white.opacity(0.9), lineWidth: 1.5)
                    .background(Circle().fill(Color.white.opacity(0.12)))
                    .frame(width: r * 2, height: r * 2)
                    .position(c)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("canvas"))
                .onChanged { v in
                    let p = v.location
                    if project.eraser {
                        eraserSpot = p
                        project.erase(at: p, radius: eraserRadius)
                    } else if let last = liveStroke.last {
                        if hypot(p.x - last.x, p.y - last.y) >= 1.5 { liveStroke.append(p) }
                    } else {
                        liveStroke = [p]
                    }
                }
                .onEnded { _ in
                    if !project.eraser, !liveStroke.isEmpty { project.addStroke(canvasPoints: liveStroke) }
                    liveStroke = []
                    eraserSpot = nil
                }
        )
    }

    private var eraserRadius: CGFloat { max(12, CGFloat(project.brushWidth) * 1.2) }

    // MARK: Выделение

    @ViewBuilder
    private func selection(_ l: WLayer, scale: CGFloat) -> some View {
        let f = l.frame(project.state)
        let th = f.rotation * Double.pi / 180
        ZStack(alignment: .topLeading) {
            Rectangle()
                .stroke(Color.accentColor, lineWidth: 2 / scale)
                .frame(width: f.width, height: f.height)
                .background(Color.white.opacity(0.001))
                .rotationEffect(.degrees(f.rotation))
                .position(x: f.x, y: f.y)
                .gesture(moveGesture(l.id, scale: scale))

            ForEach(handles) { h in
                let cx = f.x + (h.sx * f.width / 2) * cos(th) - (h.sy * f.height / 2) * sin(th)
                let cy = f.y + (h.sx * f.width / 2) * sin(th) + (h.sy * f.height / 2) * cos(th)
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().stroke(Color.accentColor, lineWidth: 2 / scale))
                    .frame(width: 24 / scale, height: 24 / scale)
                    .position(x: cx, y: cy)
                    .gesture(handleGesture(l.id, h))
            }
        }
    }

    // MARK: Жесты

    private func moveGesture(_ id: UUID, scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas"))
            .onChanged { v in
                var fresh = false
                if moveStart == nil, let l = project.layers.first(where: { $0.id == id }) {
                    moveStart = l.frame(project.state)
                    fresh = true
                    snapHaptic.prepare()
                }
                guard var f = moveStart else { return }
                f.x += Double(v.translation.width)
                f.y += Double(v.translation.height)

                // невидимая сетка (как в CAPlayground): края и центр холста, края и центры других слоёв,
                // порог 12 pt на экране
                let r = snap(f, excluding: id, threshold: 12 / Double(scale))
                f.x += r.dx
                f.y += r.dy
                if guides != r.guides { guides = r.guides }

                // лёгкий тычок, когда слой прилип к новой линии. На старте жеста не бьём: слой мог уже стоять по центру
                if !fresh {
                    if (r.keyX != nil && r.keyX != snapX) || (r.keyY != nil && r.keyY != snapY) {
                        snapHaptic.impactOccurred()
                        snapHaptic.prepare()
                    }
                }
                snapX = r.keyX
                snapY = r.keyY

                project.setFrame(id, f)
            }
            .onEnded { _ in
                moveStart = nil
                guides = []
                snapX = nil
                snapY = nil
            }
    }

    private func snap(_ f: Frame, excluding id: UUID, threshold: Double) -> SnapResult {
        let size = project.canvasSize
        let W = Double(size.width)
        let H = Double(size.height)

        var xs: [Double] = [0, W / 2, W]
        var ys: [Double] = [0, H / 2, H]
        for l in project.layers where l.id != id && l.visible && !l.isHidden(on: project.state) {
            let o = l.frame(project.state)
            let e = Self.extent(o)
            xs += [o.x - e.hx, o.x, o.x + e.hx]
            ys += [o.y - e.hy, o.y, o.y + e.hy]
        }

        let me = Self.extent(f)
        let ax = Self.align(center: f.x, half: me.hx, targets: xs, threshold: threshold)
        let ay = Self.align(center: f.y, half: me.hy, targets: ys, threshold: threshold)

        var r = SnapResult()
        r.dx = ax.shift
        r.dy = ay.shift
        r.guides = ax.lines.map { SnapGuide(vertical: true, pos: $0) } + ay.lines.map { SnapGuide(vertical: false, pos: $0) }
        r.keyX = ax.lines.first
        r.keyY = ay.lines.first
        return r
    }

    /// Половина габарита слоя с учётом поворота: рамка, описанная вокруг повёрнутого прямоугольника.
    private static func extent(_ f: Frame) -> (hx: Double, hy: Double) {
        let t = f.rotation * Double.pi / 180
        let c = abs(cos(t))
        let s = abs(sin(t))
        return ((f.width * c + f.height * s) / 2, (f.width * s + f.height * c) / 2)
    }

    /// Ищет ближайшую линию для левого края, центра и правого края (или верха, середины, низа).
    /// Возвращает сдвиг, на который слой прилипает, и все линии, с которыми он после этого совпал.
    private static func align(center: Double, half: Double, targets: [Double],
                              threshold: Double) -> (shift: Double, lines: [Double]) {
        let edges = [center - half, center, center + half]
        var best: Double?
        for e in edges {
            for t in targets {
                let d = t - e
                guard abs(d) <= threshold else { continue }
                if let b = best {
                    if abs(d) < abs(b) { best = d }
                } else {
                    best = d
                }
            }
        }
        guard let shift = best else { return (0, []) }
        var lines: [Double] = []
        for e in edges {
            for t in targets where abs(t - (e + shift)) < 0.5 {
                if !lines.contains(where: { abs($0 - t) < 0.5 }) { lines.append(t) }
            }
        }
        return (shift, lines)
    }

    private func guideLine(_ g: SnapGuide, size: CGSize, scale: CGFloat) -> some View {
        Rectangle()
            .fill(Color(red: 0.27, green: 0.67, blue: 1.0))
            .frame(width: g.vertical ? 1.5 / scale : size.width,
                   height: g.vertical ? size.height : 1.5 / scale)
            .position(x: g.vertical ? CGFloat(g.pos) : size.width / 2,
                      y: g.vertical ? size.height / 2 : CGFloat(g.pos))
            .allowsHitTesting(false)
    }

    private func handleGesture(_ id: UUID, _ h: Handle) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("canvas"))
            .onChanged { v in
                guard let l = project.layers.first(where: { $0.id == id }) else { return }
                if handleStart == nil { handleStart = l.frame(project.state) }
                guard let s = handleStart else { return }
                let lock = l.lockAspect && h.sx != 0 && h.sy != 0
                project.setFrame(id, Self.resize(s, sx: h.sx, sy: h.sy, t: v.translation, lock: lock))
            }
            .onEnded { _ in handleStart = nil }
    }

    private var pinch: some Gesture {
        MagnificationGesture()
            .onChanged { v in
                guard project.drawingLayerID == nil, let id = project.selectedID, let l = project.selectedLayer else { return }
                if pinchStart == nil { pinchStart = l.frame(project.state) }
                guard var f = pinchStart else { return }
                f.width = max(10, f.width * Double(v))
                f.height = max(10, f.height * Double(v))
                project.setFrame(id, f)
            }
            .onEnded { _ in pinchStart = nil }
    }

    private var rotate: some Gesture {
        RotationGesture()
            .onChanged { a in
                guard project.drawingLayerID == nil, let id = project.selectedID, let l = project.selectedLayer else { return }
                if rotStart == nil { rotStart = l.frame(project.state) }
                guard var f = rotStart else { return }
                f.rotation += a.degrees
                project.setFrame(id, f)
            }
            .onEnded { _ in rotStart = nil }
    }

    /// Растяжение за ручку с учётом поворота слоя: противоположная сторона остаётся на месте.
    private static func resize(_ s: Frame, sx: Double, sy: Double, t: CGSize, lock: Bool) -> Frame {
        let th = s.rotation * Double.pi / 180
        let c = cos(th), sn = sin(th)
        let dx = Double(t.width), dy = Double(t.height)
        let dxl = dx * c + dy * sn
        let dyl = -dx * sn + dy * c

        var nw = s.width
        var nh = s.height
        if sx != 0 { nw = max(10, s.width + sx * dxl) }
        if sy != 0 { nh = max(10, s.height + sy * dyl) }
        if lock {
            let k = max(nw / s.width, nh / s.height)
            nw = s.width * k
            nh = s.height * k
        }

        var f = s
        f.width = nw
        f.height = nh
        let lx = sx * (nw - s.width) / 2
        let ly = sy * (nh - s.height) / 2
        f.x = s.x + lx * c - ly * sn
        f.y = s.y + lx * sn + ly * c
        return f
    }

    private func hit(_ p: CGPoint) -> UUID? {
        for l in project.zOrdered.reversed() where l.visible {
            // рисунок на весь холст не должен перехватывать каждое касание: он выбирается, только если попали по линии
            if l.kind == .drawing {
                if project.strokeHit(l, p) { return l.id }
                continue
            }
            let f = l.frame(project.state)
            let th = f.rotation * Double.pi / 180
            let dx = Double(p.x) - f.x
            let dy = Double(p.y) - f.y
            let lx = dx * cos(th) + dy * sin(th)
            let ly = -dx * sin(th) + dy * cos(th)
            if abs(lx) <= f.width / 2 && abs(ly) <= f.height / 2 { return l.id }
        }
        return nil
    }
}
