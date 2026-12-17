import UIKit
import QuartzCore

/// Обложка проекта для главного экрана: кадр экрана блокировки (светлая тема, состояние «Заблокирован»).
enum ProjectCover {
    static func url(_ id: UUID) -> URL {
        ProjectStore.dir.appendingPathComponent("\(id.uuidString).cover.png")
    }

    static func write(id: UUID, saved s: SavedProject) {
        guard let data = png(s) else { return }
        try? data.write(to: url(id), options: .atomic)
    }

    /// Обложка из файла. Для проектов, сохранённых до появления обложек, строится один раз.
    static func load(_ id: UUID) -> UIImage? {
        if !FileManager.default.fileExists(atPath: url(id).path),
           let data = try? Data(contentsOf: ProjectStore.jsonURL(id)),
           let s = try? JSONDecoder().decode(SavedProject.self, from: data) {
            write(id: id, saved: s)
        }
        return UIImage(contentsOfFile: url(id).path)
    }

    private static func png(_ s: SavedProject) -> Data? {
        let W = CGFloat(s.canvasW), H = CGFloat(s.canvasH)
        guard W > 0, H > 0 else { return nil }
        let editingDark = s.editingDark ?? false
        let layers = editingDark ? (s.otherLayers ?? []) : s.layers
        let bg = editingDark ? (s.otherBackground ?? s.background) : s.background

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let root = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: W, height: H)
        root.backgroundColor = bg.cg
        root.masksToBounds = true

        let ordered = layers.filter { !$0.floating } + layers.filter { $0.floating }
        for l in ordered where l.visible {
            let f = l.frame(.locked)
            if f.opacity <= 0 { continue }
            let n = LayerFactory.make(l)
            if l.kind == .video, let d = l.videoFrames?.first, let img = UIImage(data: d) {
                n.contents = img.cgImage
            }
            n.bounds = CGRect(x: 0, y: 0, width: f.width, height: f.height)
            n.position = CGPoint(x: f.x, y: f.y)
            n.opacity = Float(f.opacity)
            n.transform = CATransform3DMakeRotation(CGFloat(f.rotation * Double.pi / 180), 0, 0, 1)
            if let d = n as? DrawingLayer {
                // на обложке рисунок виден целиком; displayIfNeeded рисует его сразу, а не на следующем кадре
                d.progress = 1
                d.setNeedsDisplay()
                d.displayIfNeeded()
            }
            root.addSublayer(n)
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 0.6
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: W, height: H), format: format)
        return renderer.pngData { ctx in root.render(in: ctx.cgContext) }
    }
}
