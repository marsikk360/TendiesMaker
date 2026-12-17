import SwiftUI
import UIKit
import QuartzCore

// MARK: - Штрих

/// Один мазок кисти. Точки лежат в «проектной» системе слоя (0…drawW × 0…drawH), поэтому рисунок
/// двигается, тянется и поворачивается как картинка. Точки плоским списком x0,y0,x1,y1… — JSON получается компактным.
struct Stroke: Codable, Equatable {
    var pts: [Double]
    var color: RGBA
    var width: Double

    var points: [CGPoint] {
        stride(from: 0, to: pts.count - 1, by: 2).map { CGPoint(x: pts[$0], y: pts[$0 + 1]) }
    }
}

enum StrokeMath {
    /// Сглаженная ломаная: квадратичные кривые через середины отрезков, на каждый кусок по 6 точек.
    /// По ней и считается длина, и рисуется частичная прорисовка, поэтому «дорисовка» идёт ровно по линии.
    static func polyline(_ pts: [CGPoint]) -> [CGPoint] {
        guard pts.count > 2 else { return pts }
        var out: [CGPoint] = [pts[0]]
        var start = pts[0]
        for i in 1..<(pts.count - 1) {
            let c = pts[i]
            let end = CGPoint(x: (c.x + pts[i + 1].x) / 2, y: (c.y + pts[i + 1].y) / 2)
            for k in 1...6 {
                let t = CGFloat(k) / 6
                let u = 1 - t
                out.append(CGPoint(x: u * u * start.x + 2 * u * t * c.x + t * t * end.x,
                                   y: u * u * start.y + 2 * u * t * c.y + t * t * end.y))
            }
            start = end
        }
        out.append(pts[pts.count - 1])
        return out
    }

    static func length(_ pts: [CGPoint]) -> CGFloat {
        guard pts.count > 1 else { return 0 }
        var sum: CGFloat = 0
        for i in 1..<pts.count { sum += hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y) }
        return sum
    }

    /// Начало ломаной длиной `len` (последняя точка — по линейной интерполяции).
    static func partial(_ pts: [CGPoint], length len: CGFloat) -> [CGPoint] {
        guard let first = pts.first else { return [] }
        guard len > 0, pts.count > 1 else { return [first] }
        var out = [first]
        var left = len
        for i in 1..<pts.count {
            let d = hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y)
            if d <= left {
                out.append(pts[i])
                left -= d
            } else {
                let t = d > 0 ? left / d : 0
                out.append(CGPoint(x: pts[i - 1].x + (pts[i].x - pts[i - 1].x) * t,
                                   y: pts[i - 1].y + (pts[i].y - pts[i - 1].y) * t))
                break
            }
        }
        return out
    }

    /// Расстояние от точки до ломаной (с учётом отрезков между точками, не только самих точек).
    static func distance(from p: CGPoint, to pts: [CGPoint]) -> CGFloat {
        guard let first = pts.first else { return .greatestFiniteMagnitude }
        if pts.count == 1 { return hypot(p.x - first.x, p.y - first.y) }
        var best = CGFloat.greatestFiniteMagnitude
        for i in 1..<pts.count {
            let a = pts[i - 1], b = pts[i]
            let dx = b.x - a.x, dy = b.y - a.y
            let l2 = dx * dx + dy * dy
            var t: CGFloat = l2 > 0 ? ((p.x - a.x) * dx + (p.y - a.y) * dy) / l2 : 0
            t = max(0, min(1, t))
            best = min(best, hypot(p.x - (a.x + dx * t), p.y - (a.y + dy * t)))
        }
        return best
    }
}

// MARK: - Отрисовка

enum DrawingRender {
    /// Рисует штрихи в контексте с началом координат слева сверху. `progress` 0…1 — какая доля общей длины
    /// всех линий (по порядку мазков) уже нарисована.
    static func draw(_ strokes: [Stroke], design: CGSize, progress: Double, in ctx: CGContext, size: CGSize) {
        let p = max(0, min(1, progress))
        guard p > 0, !strokes.isEmpty, design.width > 0, design.height > 0 else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.scaleBy(x: size.width / design.width, y: size.height / design.height)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        let polys = strokes.map { StrokeMath.polyline($0.points) }
        // точка-«тык» не имеет длины: даём ей длину в толщину кисти, чтобы она тоже появлялась в свой черёд
        let lens: [CGFloat] = zip(polys, strokes).map { max(StrokeMath.length($0), CGFloat($1.width)) }
        let total = lens.reduce(0, +)
        var remaining = CGFloat(p) * total

        for (i, s) in strokes.enumerated() {
            if remaining <= 0 { break }
            let pts = polys[i]
            guard let first = pts.first else { continue }
            let take = min(lens[i], remaining)
            remaining -= lens[i]
            let shown = take >= lens[i] - 0.001 ? pts : StrokeMath.partial(pts, length: take)
            ctx.setStrokeColor(s.color.cg)
            ctx.setLineWidth(CGFloat(s.width))
            ctx.beginPath()
            ctx.move(to: first)
            if shown.count < 2 {
                ctx.addLine(to: first)
            } else {
                for q in shown.dropFirst() { ctx.addLine(to: q) }
            }
            ctx.strokePath()
        }
    }

    /// Готовая картинка рисунка целиком (для экспорта).
    static func image(_ strokes: [Stroke], design: CGSize, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        format.preferredRange = .standard   // обычный sRGB 8 бит, как у остальных картинок обоев
        return UIGraphicsImageRenderer(size: design, format: format).image { rc in
            draw(strokes, design: design, progress: 1, in: rc.cgContext, size: design)
        }
    }
}

/// Слой, который сам дорисовывает линии. `progress` — анимируемое свойство: Core Animation
/// перерисовывает слой на каждом кадре перехода, и рисунок появляется (или стирается) по линии.
final class DrawingLayer: CALayer {
    @NSManaged var progress: CGFloat

    var strokes: [Stroke] = []
    var designSize = CGSize(width: 1, height: 1)

    override class func needsDisplay(forKey key: String) -> Bool {
        key == "progress" || super.needsDisplay(forKey: key)
    }

    override init() {
        super.init()
        contentsScale = 3
        needsDisplayOnBoundsChange = true
    }

    /// Core Animation делает копию слоя для показа анимации: свои поля переносим вручную.
    override init(layer: Any) {
        super.init(layer: layer)
        if let l = layer as? DrawingLayer {
            strokes = l.strokes
            designSize = l.designSize
        }
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func draw(in ctx: CGContext) {
        let size = bounds.size
        guard size.width >= 1, size.height >= 1 else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        // у сырого CALayer контекст может быть и «снизу вверх», и «сверху вниз» — приводим к «сверху вниз»
        if ctx.ctm.d > 0 {
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        DrawingRender.draw(strokes, design: designSize, progress: Double(progress), in: ctx, size: size)
    }
}

// MARK: - Экспорт

enum DrawingExport {
    /// Рисунок для .tendies: PNG целиком, как картинка. CAML не умеет рисовать по линии, поэтому «прорисовка»
    /// по состояниям превращается в прозрачность (Блок 0 → Разблок 1): рисунок плавно проявляется.
    static func bake(_ l: WLayer) -> WLayer {
        guard l.kind == .drawing else { return l }
        let dw = max(1, l.drawW ?? l.width)
        let dh = max(1, l.drawH ?? l.height)
        // чтобы при растяжении рисунок не мылился: пикселей не меньше, чем 3 на точку экрана, но не больше 4096 по стороне
        var k = max(1, min(8, (l.width / dw) * 3, 4096 / max(dw, dh)))
        k = min(k, (12_000_000 / max(1, dw * dh)).squareRoot())   // не больше ~12 Мпикс, чтобы .tendies не раздувался
        var o = l
        o.kind = .image
        o.cornerRadius = 0
        o.imageData = DrawingRender.image(l.strokes ?? [], design: CGSize(width: dw, height: dh), scale: k).pngData()
        for s in [WState.locked, .unlock, .sleep] {
            var f = l.rawFrame(s)
            f.opacity *= f.reveal
            o.setFrame(f, in: s)
        }
        return o
    }
}

// MARK: - Проект: режим кисти

extension Project {
    var drawingLayer: WLayer? {
        guard let id = drawingLayerID else { return nil }
        return layers.first { $0.id == id }
    }

    // Преобразования «проектные координаты слоя ⇄ холст» (с учётом положения, размера и поворота).

    static func canvasPoint(_ f: Frame, _ dw: Double, _ dh: Double, _ p: CGPoint) -> CGPoint {
        let th = f.rotation * Double.pi / 180
        let lx = (Double(p.x) / dw - 0.5) * f.width
        let ly = (Double(p.y) / dh - 0.5) * f.height
        return CGPoint(x: f.x + lx * cos(th) - ly * sin(th), y: f.y + lx * sin(th) + ly * cos(th))
    }

    static func designPoint(_ f: Frame, _ dw: Double, _ dh: Double, _ c: CGPoint) -> CGPoint {
        let th = f.rotation * Double.pi / 180
        let dx = Double(c.x) - f.x
        let dy = Double(c.y) - f.y
        let lx = dx * cos(th) + dy * sin(th)
        let ly = -dx * sin(th) + dy * cos(th)
        return CGPoint(x: (lx / max(f.width, 0.001) + 0.5) * dw, y: (ly / max(f.height, 0.001) + 0.5) * dh)
    }

    private func designSize(_ l: WLayer) -> (w: Double, h: Double) {
        (max(1, l.drawW ?? l.width), max(1, l.drawH ?? l.height))
    }

    /// У слоя нет своих положений/размеров в других состояниях — тогда можно спокойно менять рамку.
    private func geometryIsShared(_ l: WLayer) -> Bool {
        l.overrides.values.allSatisfy { $0.x == nil && $0.y == nil && $0.width == nil && $0.height == nil && $0.rotation == nil }
    }

    /// Новый рисунок на весь холст и режим кисти. Рисунок виден на всех экранах (Блок, Разблок, AOD);
    /// «Прорисовку» (дорисовка по линии) можно включить отдельно в свойствах слоя.
    func beginDrawing() {
        let c = canvasSize
        var l = WLayer(name: "Рисунок", kind: .drawing, x: c.width / 2, y: c.height / 2, width: c.width, height: c.height)
        l.strokes = []
        l.drawW = Double(c.width)
        l.drawH = Double(c.height)
        l.floating = true
        l.lockAspect = true
        layers.append(l)
        selectedID = l.id
        drawingLayerID = l.id
        eraser = false
    }

    /// Дорисовать существующий рисунок: слой снова растягивается на весь холст (штрихи пересчитываются
    /// в координаты холста), чтобы можно было рисовать где угодно.
    func resumeDrawing(_ id: UUID) {
        guard let l = layers.first(where: { $0.id == id }), l.kind == .drawing else { return }
        expandToCanvas(id)
        selectedID = id
        drawingLayerID = id
        eraser = false
    }

    private func expandToCanvas(_ id: UUID) {
        guard let l = layers.first(where: { $0.id == id }), geometryIsShared(l) else { return }
        let W = Double(canvasSize.width), H = Double(canvasSize.height)
        let f = l.rawFrame(.locked)
        let (dw, dh) = designSize(l)
        if f.x == W / 2, f.y == H / 2, f.width == W, f.height == H, f.rotation == 0, dw == W, dh == H { return }
        let avg = (f.width / dw + f.height / dh) / 2
        var strokes = l.strokes ?? []
        for i in strokes.indices {
            var flat: [Double] = []
            flat.reserveCapacity(strokes[i].pts.count)
            for p in strokes[i].points {
                let c = Project.canvasPoint(f, dw, dh, p)
                flat.append(Double(c.x))
                flat.append(Double(c.y))
            }
            strokes[i].pts = flat
            strokes[i].width *= avg
        }
        update(id) {
            $0.strokes = strokes
            $0.drawW = W
            $0.drawH = H
            $0.x = W / 2
            $0.y = H / 2
            $0.width = W
            $0.height = H
            $0.rotation = 0
        }
    }

    /// Закончили рисовать: рамка слоя сжимается до рисунка, и дальше его двигают и тянут как картинку.
    func finishDrawing() {
        guard let id = drawingLayerID else { return }
        drawingLayerID = nil
        guard let l = layers.first(where: { $0.id == id }) else { return }
        guard let strokes = l.strokes, !strokes.isEmpty else {
            delete(id)
            return
        }
        guard geometryIsShared(l) else { return }

        var minX = Double.greatestFiniteMagnitude, minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
        for s in strokes {
            for p in s.points {
                minX = min(minX, Double(p.x)); maxX = max(maxX, Double(p.x))
                minY = min(minY, Double(p.y)); maxY = max(maxY, Double(p.y))
            }
        }
        guard minX <= maxX, minY <= maxY else { return }
        let pad = (strokes.map { $0.width }.max() ?? 1) / 2 + 2
        let x0 = minX - pad, y0 = minY - pad
        let nw = max(8, maxX - minX + pad * 2)
        let nh = max(8, maxY - minY + pad * 2)

        let f = l.rawFrame(.locked)
        let (dw, dh) = designSize(l)
        let center = Project.canvasPoint(f, dw, dh, CGPoint(x: x0 + nw / 2, y: y0 + nh / 2))
        let sx = f.width / dw
        let sy = f.height / dh

        var moved = strokes
        for i in moved.indices {
            var flat: [Double] = []
            flat.reserveCapacity(moved[i].pts.count)
            for p in moved[i].points {
                flat.append(Double(p.x) - x0)
                flat.append(Double(p.y) - y0)
            }
            moved[i].pts = flat
        }
        update(id) {
            $0.strokes = moved
            $0.drawW = nw
            $0.drawH = nh
            $0.x = Double(center.x)
            $0.y = Double(center.y)
            $0.width = nw * sx
            $0.height = nh * sy
        }
    }

    /// Мазок кистью: точки приходят в координатах холста, в слой уходят в его проектных координатах.
    func addStroke(canvasPoints: [CGPoint]) {
        guard let l = drawingLayer, !canvasPoints.isEmpty else { return }
        let f = l.frame(state)
        let (dw, dh) = designSize(l)
        let avg = max(0.0001, (f.width / dw + f.height / dh) / 2)
        var flat: [Double] = []
        var last: CGPoint?
        for c in canvasPoints {
            var p = Project.designPoint(f, dw, dh, c)
            p.x = min(max(p.x, 0), CGFloat(dw))
            p.y = min(max(p.y, 0), CGFloat(dh))
            if let q = last, hypot(p.x - q.x, p.y - q.y) < 0.5 { continue }
            flat.append(Double(p.x))
            flat.append(Double(p.y))
            last = p
        }
        guard !flat.isEmpty else { return }
        let stroke = Stroke(pts: flat, color: brushColor, width: brushWidth / avg)
        update(l.id) { $0.strokes = ($0.strokes ?? []) + [stroke] }
    }

    /// Ластик: убирает мазки, которых коснулись.
    func erase(at c: CGPoint, radius: CGFloat) {
        guard let l = drawingLayer, let strokes = l.strokes, !strokes.isEmpty else { return }
        let f = l.frame(state)
        let (dw, dh) = designSize(l)
        let avg = max(0.0001, (f.width / dw + f.height / dh) / 2)
        let p = Project.designPoint(f, dw, dh, c)
        let r = radius / CGFloat(avg)
        let kept = strokes.filter { s in
            StrokeMath.distance(from: p, to: s.points) > r + CGFloat(s.width) / 2
        }
        if kept.count != strokes.count { update(l.id) { $0.strokes = kept } }
    }

    func removeLastStroke() {
        guard let l = drawingLayer, var strokes = l.strokes, !strokes.isEmpty else { return }
        strokes.removeLast()
        update(l.id) { $0.strokes = strokes }
    }

    func clearStrokes(_ id: UUID) {
        update(id) { $0.strokes = [] }
    }

    /// Попал ли тап рядом с линией рисунка (иначе рисунок на весь холст перехватывал бы все касания).
    func strokeHit(_ l: WLayer, _ canvasPoint: CGPoint) -> Bool {
        guard let strokes = l.strokes, !strokes.isEmpty else { return false }
        let f = l.frame(state)
        let (dw, dh) = designSize(l)
        let avg = max(0.0001, (f.width / dw + f.height / dh) / 2)
        let p = Project.designPoint(f, dw, dh, canvasPoint)
        let slop = 14 / CGFloat(avg)
        return strokes.contains { StrokeMath.distance(from: p, to: $0.points) <= CGFloat($0.width) / 2 + slop }
    }
}

extension WLayer {
    /// Старые рисунки создавались с «прорисовкой» 0 на экране блокировки: на Блок и AOD их не было видно.
    var migratedDrawing: WLayer {
        guard kind == .drawing, drawReveal == 0, overrides.count == 1,
              let o = overrides[WState.unlock.rawValue], o.reveal == 1,
              o.x == nil, o.y == nil, o.width == nil, o.height == nil, o.rotation == nil, o.opacity == nil
        else { return self }
        var c = self
        c.drawReveal = nil
        c.overrides[WState.unlock.rawValue] = nil
        return c
    }
}

// MARK: - Панель кисти

/// Вертикальная панель кисти. По умолчанию справа; если зажать её и потянуть, можно перенести влево
/// (и обратно) — выбранная сторона запоминается. «Готово» необязательно: рисунок закрепляется сам,
/// когда выбираешь другой слой, открываешь предпросмотр, экспорт или выходишь из редактора.
struct DrawingToolbar: View {
    @ObservedObject var project: Project
    @Binding var onLeft: Bool
    @GestureState private var live: CGSize? = nil   // nil — панель не удерживают
    @State private var vShift: CGFloat = 0

    private let panelW: CGFloat = 56
    private let spring = Animation.spring(response: 0.35, dampingFraction: 0.82)

    var body: some View {
        let lifted = live != nil
        let drag = live ?? .zero
        panel
            .padding(8)
            .scaleEffect(lifted ? 1.06 : 1)
            .shadow(color: .black.opacity(lifted ? 0.45 : 0), radius: 12)
            .offset(x: drag.width, y: vShift + drag.height)
            .simultaneousGesture(hold)
            .animation(spring, value: lifted)
            .onChange(of: live != nil) { held in
                if held { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
            }
    }

    /// Зажал на 0.3 с — панель «взялась» и едет за пальцем; отпустил далеко на другой стороне — перескочила туда.
    private var hold: some Gesture {
        LongPressGesture(minimumDuration: 0.3)
            .sequenced(before: DragGesture(coordinateSpace: .global))
            .updating($live) { value, state, _ in
                if case .second(true, let d) = value { state = d?.translation ?? .zero }
            }
            .onEnded { value in
                var tx: CGFloat = 0, ty: CGFloat = 0
                if case .second(true, let d?) = value { tx = d.translation.width; ty = d.translation.height }
                withAnimation(spring) {
                    if onLeft ? tx > 60 : tx < -60 { onLeft.toggle() }
                    vShift = max(-120, min(120, vShift + ty))
                }
            }
    }

    private var panel: some View {
        VStack(spacing: 8) {
            toolButton("paintbrush.pointed.fill", on: !project.eraser) { project.eraser = false }
            toolButton("eraser.fill", on: project.eraser) { project.eraser = true }
            ColorPicker("Цвет", selection: $project.brushColor.color, supportsOpacity: false)
                .labelsHidden()
            Image(systemName: "circle.fill").font(.system(size: 14)).foregroundStyle(.secondary)
            Slider(value: $project.brushWidth, in: 1...40)
                .frame(width: 84)
                .rotationEffect(.degrees(-90))
                .frame(width: 30, height: 84)
            Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(.secondary)
            Button {
                project.removeLastStroke()
            } label: {
                Image(systemName: "arrow.uturn.backward").frame(width: 40, height: 32)
            }
            Button {
                project.finishDrawing()
            } label: {
                Image(systemName: "checkmark").fontWeight(.semibold).frame(width: 40, height: 32)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .frame(width: panelW)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func toolButton(_ icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundStyle(on ? Color.primary : Color.secondary)
                .frame(width: 40, height: 32)
                .background(on ? Color.primary.opacity(0.15) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
