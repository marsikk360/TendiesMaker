import Foundation
import UIKit
import SwiftUI

/// Акцент по умолчанию: серый → белый (плейсхолдеры аватарок, баннера и обложек).
enum Accent {
    static let gradient = LinearGradient(colors: [Color(white: 0.36), Color(white: 0.82)],
                                         startPoint: .top, endPoint: .bottom)
    static let bannerGradient = LinearGradient(colors: [Color(white: 0.28), Color(white: 0.60), Color(white: 0.92)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// Локальный профиль автора: ник, аватар, баннер. Пока без серверов — всё хранится на
/// устройстве в Documents/Profile и используется в ленте «Смотреть».
final class ProfileStore: ObservableObject {
    static let shared = ProfileStore()

    @Published var nickname: String {
        didSet { UserDefaults.standard.set(nickname, forKey: Keys.nickname) }
    }
    @Published private(set) var avatar: UIImage?
    @Published private(set) var banner: UIImage?
    /// Подписка на автора в ленте. Пока локальная заглушка — под сервер станет списком подписок.
    @Published var isFollowing: Bool {
        didSet { UserDefaults.standard.set(isFollowing, forKey: Keys.following) }
    }

    private enum Keys {
        static let nickname = "profile.nickname"
        static let following = "profile.following"
    }

    private static var dir: URL {
        let d = Project.documents.appendingPathComponent("Profile", isDirectory: true)
        if !FileManager.default.fileExists(atPath: d.path) {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        return d
    }
    private static var avatarURL: URL { dir.appendingPathComponent("avatar.png") }
    private static var bannerURL: URL { dir.appendingPathComponent("banner.png") }

    private init() {
        nickname = UserDefaults.standard.string(forKey: Keys.nickname) ?? "Автор обоев"
        isFollowing = UserDefaults.standard.bool(forKey: Keys.following)
        avatar = UIImage(contentsOfFile: Self.avatarURL.path)
        banner = UIImage(contentsOfFile: Self.bannerURL.path)
    }

    func setAvatar(_ data: Data) {
        guard let (png, _) = Project.normalize(data, maxSide: 500) else { return }
        try? png.write(to: Self.avatarURL, options: .atomic)
        avatar = UIImage(data: png)
    }

    func setBanner(_ data: Data) {
        guard let (png, _) = Project.normalize(data, maxSide: 1200) else { return }
        try? png.write(to: Self.bannerURL, options: .atomic)
        banner = UIImage(data: png)
    }
}

/// Лайки в ленте «Смотреть». Локально: счётчик стартует с небольшого числа, которое не меняется
/// между запусками (считается от id проекта), лайк пользователя просто прибавляет к нему единицу.
final class LikeStore: ObservableObject {
    static let shared = LikeStore()

    private struct Entry: Codable { var liked: Bool; var count: Int; var likedAt: Date? }
    @Published private var entries: [String: Entry] = [:]

    private static var url: URL {
        let d = Project.documents.appendingPathComponent("Profile", isDirectory: true)
        if !FileManager.default.fileExists(atPath: d.path) {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        return d.appendingPathComponent("likes.json")
    }

    private init() {
        if let data = try? Data(contentsOf: Self.url),
           let dict = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = dict
        }
    }

    /// Стартовое число лайков: FNV-1a от байтов id, стабильно между запусками (Hasher() рандомится на каждый запуск).
    private func seed(for id: UUID) -> Int {
        var h: UInt32 = 2166136261
        withUnsafeBytes(of: id.uuid) { for b in $0 { h = (h ^ UInt32(b)) &* 16777619 } }
        return 3 + Int(h % 240)
    }

    func isLiked(_ id: UUID) -> Bool { entries[id.uuidString]?.liked ?? false }

    func likeCount(_ id: UUID) -> Int { entries[id.uuidString]?.count ?? seed(for: id) }

    /// Id лайкнутых проектов, свежие лайки первыми.
    func likedIDs() -> [UUID] {
        entries.compactMap { key, e -> (UUID, Date)? in
            guard e.liked, let id = UUID(uuidString: key) else { return nil }
            return (id, e.likedAt ?? .distantPast)
        }
        .sorted { $0.1 > $1.1 }
        .map { $0.0 }
    }

    /// Лайкнутые проекты, которые ещё существуют на устройстве, в порядке лайков.
    func likedMetas() -> [ProjectMeta] {
        let byID = Dictionary(ProjectStore.loadIndex().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return likedIDs().compactMap { byID[$0] }
    }

    func toggleLike(_ id: UUID) {
        let key = id.uuidString
        var e = entries[key] ?? Entry(liked: false, count: seed(for: id), likedAt: nil)
        if e.liked { e.count = max(seed(for: id), e.count - 1) } else { e.count += 1 }
        e.liked.toggle()
        e.likedAt = e.liked ? Date() : nil
        entries[key] = e
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: Self.url, options: .atomic)
    }
}

/// Локальная «публикация»: проект попадает в ленту «Смотреть» с описанием. Сервера пока нет —
/// всё лежит в Documents/Profile/published.json, потом это место заменится запросом на бэкенд.
struct PublishedInfo: Codable, Equatable {
    var description: String
    var date: Date
}

final class PublishStore: ObservableObject {
    static let shared = PublishStore()

    @Published private var items: [String: PublishedInfo] = [:]

    private static var url: URL {
        let d = Project.documents.appendingPathComponent("Profile", isDirectory: true)
        if !FileManager.default.fileExists(atPath: d.path) {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        return d.appendingPathComponent("published.json")
    }

    private init() {
        if let data = try? Data(contentsOf: Self.url),
           let dict = try? JSONDecoder().decode([String: PublishedInfo].self, from: data) {
            items = dict
        }
    }

    var ids: Set<UUID> { Set(items.keys.compactMap { UUID(uuidString: $0) }) }

    /// Опубликованные проекты, которые ещё есть на устройстве, свежие публикации первыми.
    func publishedMetas() -> [ProjectMeta] {
        let byID = Dictionary(ProjectStore.loadIndex().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return items.compactMap { key, info -> (ProjectMeta, Date)? in
            guard let id = UUID(uuidString: key), let m = byID[id] else { return nil }
            return (m, info.date)
        }
        .sorted { $0.1 > $1.1 }
        .map { $0.0 }
    }

    func isPublished(_ id: UUID) -> Bool { items[id.uuidString] != nil }

    func info(_ id: UUID) -> PublishedInfo? { items[id.uuidString] }

    func publish(_ id: UUID, description: String) {
        items[id.uuidString] = PublishedInfo(description: description, date: Date())
        save()
    }

    func unpublish(_ id: UUID) {
        items[id.uuidString] = nil
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: Self.url, options: .atomic)
    }
}
