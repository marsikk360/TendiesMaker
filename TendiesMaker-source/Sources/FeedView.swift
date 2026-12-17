import SwiftUI
import UIKit

/// Вкладка «Смотреть»: вертикальная лента как в ТикТоке — свайп вверх/вниз между опубликованными обоями.
/// В каждой карточке — мини-айфон из предпросмотра: сначала сам крутит Блок → Разблок → AOD,
/// а стоит тронуть — можно пробовать самому (свайп вверх, шторка, кнопка сбоку).
/// Пока полностью локально: лента = проекты, которые ты опубликовал (экспорт → Опубликовать).
struct FeedView: View {
    @ObservedObject private var published = PublishStore.shared
    @StateObject private var pager = FeedState()
    @State private var metas: [ProjectMeta] = []

    var body: some View {
        ZStack {
            Color.black
            if metas.isEmpty {
                emptyState
            } else {
                VerticalFeed(metas: metas, state: pager)
            }
        }
        .ignoresSafeArea(edges: .top)
        .onAppear(perform: reload)
        .onChange(of: published.ids) { _ in reload() }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "rectangle.stack.badge.play")
                .font(.system(size: 40))
                .foregroundStyle(.white.opacity(0.6))
            Text("Лента пока пустая")
                .foregroundStyle(.white.opacity(0.6))
            Text("Открой проект → экспорт → Опубликовать")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.4))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func reload() {
        let fresh = published.publishedMetas()
        if fresh != metas { metas = fresh }
        let last = max(fresh.count - 1, 0)
        if pager.index > last { pager.index = last }
    }
}

/// Номер активной карточки и флаг «айфон сейчас ведёт шторку» — по нему лента не листает карточку.
final class FeedState: ObservableObject {
    @Published var index: Int
    var consuming = false

    init(index: Int = 0) { self.index = index }
}

enum ScreenInsets {
    static var top: CGFloat {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first(where: { $0.isKeyWindow })
        return window?.safeAreaInsets.top ?? 47
    }
}

/// Вертикальный пейджер на SwiftUI: страницы ровно по размеру экрана, листаются жестом.
/// Жест висит рядом с жестами айфона (simultaneous): свайп вверх по нижней половине экрана
/// блокировки забирает айфон (разблокировка), всё остальное — листает ленту.
struct VerticalFeed: View {
    let metas: [ProjectMeta]
    @ObservedObject var state: FeedState
    var topExtra: CGFloat = 0
    var bottomExtra: CGFloat = 0

    @State private var drag: CGFloat = 0
    @State private var paging = false

    private var visible: [Int] {
        guard !metas.isEmpty else { return [] }
        let i = min(max(state.index, 0), metas.count - 1)
        return Array(max(0, i - 1)...min(metas.count - 1, i + 1))
    }

    var body: some View {
        GeometryReader { geo in
            let H = geo.size.height
            ZStack {
                Color.black
                ForEach(visible, id: \.self) { i in
                    FeedCard(meta: metas[i], index: i, pager: state,
                             topExtra: topExtra, bottomExtra: bottomExtra)
                        .id(metas[i].id)
                        .frame(width: geo.size.width, height: H)
                        .offset(y: CGFloat(i - state.index) * H + drag)
                }
            }
            .frame(width: geo.size.width, height: H)
            .clipped()
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { v in
                        if state.consuming { return }
                        if !paging {
                            guard abs(v.translation.height) > abs(v.translation.width) else { return }
                            paging = true
                        }
                        let t = v.translation.height
                        let atTop = state.index == 0 && t > 0
                        let atEnd = state.index >= metas.count - 1 && t < 0
                        drag = (atTop || atEnd) ? t * 0.3 : t
                    }
                    .onEnded { v in
                        guard paging else { return }
                        paging = false
                        let t = v.translation.height
                        let p = v.predictedEndTranslation.height
                        var next = state.index
                        if (t < -H * 0.2 || p < -H * 0.5) && next < metas.count - 1 {
                            next += 1
                        } else if (t > H * 0.2 || p > H * 0.5) && next > 0 {
                            next -= 1
                        }
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.9)) {
                            state.index = next
                            drag = 0
                        }
                    }
            )
        }
    }
}

/// Лента с нужной карточки на весь экран (из профиля): та же лента + кнопка «закрыть».
struct ProjectFeedViewer: View {
    let metas: [ProjectMeta]
    let onClose: () -> Void
    @StateObject private var pager: FeedState

    init(metas: [ProjectMeta], start: Int, onClose: @escaping () -> Void) {
        self.metas = metas
        self.onClose = onClose
        _pager = StateObject(wrappedValue: FeedState(index: min(max(start, 0), max(metas.count - 1, 0))))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black
            VerticalFeed(metas: metas, state: pager, topExtra: 40, bottomExtra: 24)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.14), in: Circle())
            }
            .padding(.leading, 16)
            .padding(.top, ScreenInsets.top)
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
    }
}

/// Одна карточка ленты: мини-айфон с обоями проекта, подпись снизу, кнопки справа как в ТикТоке.
struct FeedCard: View {
    let meta: ProjectMeta
    let index: Int
    @ObservedObject var pager: FeedState
    var topExtra: CGFloat = 0
    var bottomExtra: CGFloat = 0

    private var isActive: Bool { pager.index == index }

    init(meta: ProjectMeta, index: Int, pager: FeedState, topExtra: CGFloat = 0, bottomExtra: CGFloat = 0) {
        self.meta = meta
        self.index = index
        _pager = ObservedObject(wrappedValue: pager)
        self.topExtra = topExtra
        self.bottomExtra = bottomExtra
    }

    @ObservedObject private var profile = ProfileStore.shared
    @ObservedObject private var likes = LikeStore.shared
    @ObservedObject private var publishStore = PublishStore.shared
    @StateObject private var phone = PhoneController()
    @State private var saved: SavedProject?
    @State private var likeBump = false
    @State private var busy = false
    @State private var errorText: String?
    @State private var shareItem: ShareItem?

    private let sideW: CGFloat = 68
    private let captionH: CGFloat = 112

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.black

                VStack(spacing: 0) {
                    Group {
                        if let saved {
                            PhoneSimulator(phone: phone, layers: saved.layers, background: saved.background,
                                           canvasSize: CGSize(width: saved.canvasW, height: saved.canvasH),
                                           transitionDuration: saved.transition)
                        } else {
                            ProgressView().tint(.white)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .padding(.top, ScreenInsets.top + 6 + topExtra)
                    .padding(.trailing, sideW)

                    captionColumn
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 16)
                        .padding(.trailing, sideW)
                        .frame(height: captionH, alignment: .top)
                        .padding(.bottom, bottomExtra)
                }

                sideColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 10)
                    .padding(.bottom, captionH + bottomExtra + 10)
            }
        }
        .clipped()
        .onAppear {
            load()
            phone.onConsume = { [weak pager] busy in pager?.consuming = busy }
            if isActive { startAutoplay() }
        }
        .onDisappear { phone.stopTour() }
        .onChange(of: isActive) { active in
            if active { startAutoplay() } else { phone.reset() }
        }
        .alert("Не удалось", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("ОК") { errorText = nil }
        } message: {
            Text(errorText ?? "")
        }
        .sheet(item: $shareItem) { item in ActivityView(items: [item.url]) }
    }

    // MARK: Подпись

    private var captionColumn: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("@\(profile.nickname)")
                .font(.subheadline.weight(.semibold))
            Text(meta.name)
                .font(.footnote.weight(.medium))
                .lineLimit(1)
            if let desc = publishStore.info(meta.id)?.description, !desc.isEmpty {
                Text(desc)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(3)
            }
        }
        .foregroundStyle(.white)
        .padding(.top, 10)
    }

    // MARK: Кнопки справа

    private var sideColumn: some View {
        VStack(spacing: 20) {
            authorButton
            likeButton
            downloadButton
        }
        .frame(width: 52)
    }

    /// Аватар автора с плюсиком «подписаться» снизу — как в ТикТоке. Подписка пока локальная.
    private var authorButton: some View {
        ZStack(alignment: .bottom) {
            Group {
                if let img = profile.avatar {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Accent.gradient
                        .overlay(Image(systemName: "person.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(.white.opacity(0.9)))
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(Circle())
            .overlay(Circle().stroke(.white, lineWidth: 1.5))

            Image(systemName: profile.isFollowing ? "checkmark" : "plus")
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(profile.isFollowing ? Color.white : Color.black)
                .frame(width: 22, height: 22)
                .background(Circle().fill(profile.isFollowing ? Color(white: 0.35) : Color.white))
                .offset(y: 11)
                .onTapGesture { profile.isFollowing.toggle() }
        }
        .padding(.bottom, 11)
        .animation(.easeInOut(duration: 0.2), value: profile.isFollowing)
    }

    /// Лайк отдельной кнопкой: сердце и счётчик под ним, тап переключает и подпрыгивает.
    private var likeButton: some View {
        let liked = likes.isLiked(meta.id)
        return VStack(spacing: 3) {
            Image(systemName: liked ? "heart.fill" : "heart")
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(liked ? Color.red : Color.white)
                .scaleEffect(likeBump ? 1.3 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.4), value: likeBump)
                .shadow(color: .black.opacity(0.35), radius: 3)
            Text("\(likes.likeCount(meta.id))")
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(.white)
        .contentShape(Rectangle())
        .onTapGesture(perform: toggleLike)
    }

    private var downloadButton: some View {
        VStack(spacing: 3) {
            ZStack {
                if busy {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "arrow.down.to.line")
                        .font(.system(size: 26, weight: .regular))
                        .shadow(color: .black.opacity(0.35), radius: 3)
                }
            }
            .frame(width: 40, height: 40)
            Text("Скачать").font(.caption2.weight(.semibold))
        }
        .foregroundStyle(.white)
        .contentShape(Rectangle())
        .onTapGesture(perform: download)
    }

    // MARK: Логика

    private func load() {
        guard saved == nil else { return }
        guard let data = try? Data(contentsOf: ProjectStore.jsonURL(meta.id)),
              let s = try? JSONDecoder().decode(SavedProject.self, from: data) else { return }
        saved = s
    }

    /// Сам крутит Блок → Разблок → AOD по кругу, пока не тронешь айфон.
    private func startAutoplay() {
        phone.playTour(transition: saved?.transition ?? 0.8, loop: true)
    }

    private func toggleLike() {
        LikeStore.shared.toggleLike(meta.id)
        likeBump = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { likeBump = false }
    }

    private func download() {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            let proj = Project(id: meta.id, name: meta.name)
            do {
                let url = try proj.exportTendies(named: meta.name)
                await MainActor.run { shareItem = ShareItem(url: url) }
            } catch {
                await MainActor.run { errorText = error.localizedDescription }
            }
        }
    }
}

private struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}
