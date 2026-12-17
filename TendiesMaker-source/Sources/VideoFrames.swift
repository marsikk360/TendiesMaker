import AVFoundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Видео из фотопикера: копия файла во временную папку.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("pick-\(UUID().uuidString).mov")
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: received.file, to: dest)
            return PickedMovie(url: dest)
        }
    }
}

enum VideoError: LocalizedError {
    case empty

    var errorDescription: String? {
        switch self {
        case .empty: return "Не удалось прочитать видео."
        }
    }
}

/// Видео превращается в последовательность кадров: PosterBoard играет её как покадровую анимацию слоя.
/// Размер файла растёт с количеством кадров, поэтому есть потолки: длительность, число кадров, размер кадра.
enum VideoFrames {
    static let maxSeconds = 6.0
    /// 24 кадра в секунду для коротких роликов; потолок maxFrames сам снижает частоту у длинных
    /// (6 секунд = 120 кадров = 20 в секунду). Если на устройстве не хватает памяти, уменьшай maxFrames.
    static let framesPerSecond = 24.0
    static let maxFrames = 120
    static let maxSide: CGFloat = 480

    struct Result {
        let frames: [Data]
        let duration: Double
        let aspect: Double
    }

    static func extract(from url: URL) async throws -> Result {
        let asset = AVURLAsset(url: url)
        let total = try await asset.load(.duration).seconds
        guard total.isFinite, total > 0 else { throw VideoError.empty }

        let clip = min(total, maxSeconds)
        let count = max(2, min(maxFrames, Int((clip * framesPerSecond).rounded())))

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxSide, height: maxSide)
        // Без этого генератор по умолчанию отдаёт ближайший ключевой кадр: на обычном ролике это один кадр
        // на много запрошенных моментов, и движение идёт рывками. Нужен ровно тот кадр, что на своём месте.
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        var frames: [Data] = []
        var aspect = 1.0
        for i in 0..<count {
            let time = CMTime(seconds: clip * Double(i) / Double(count), preferredTimescale: 600)
            let (image, _) = try await generator.image(at: time)
            if i == 0 { aspect = Double(image.width) / Double(max(1, image.height)) }
            if let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.7) {
                frames.append(data)
            }
        }
        guard frames.count >= 2 else { throw VideoError.empty }
        return Result(frames: frames, duration: clip, aspect: aspect)
    }
}
