import SwiftUI
import PhotosUI

/// Вкладка «Профиль»: баннер, аватар и ник — локально, видно в ленте «Смотреть».
struct ProfileTabView: View {
    private enum ContentTab { case published, liked }

    @ObservedObject private var profile = ProfileStore.shared
    @ObservedObject private var likes = LikeStore.shared
    @ObservedObject private var publishStore = PublishStore.shared
    @State private var contentTab: ContentTab = .published
    @State private var bannerItem: PhotosPickerItem?
    @State private var avatarItem: PhotosPickerItem?
    @State private var nickDraft = ""
    @FocusState private var nickFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    bannerView
                        .overlay(alignment: .bottomLeading) {
                            avatarView
                                .padding(.leading, 20)
                                .offset(y: 36)
                        }
                        .padding(.bottom, 48)

                    TextField("Ник", text: $nickDraft)
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .submitLabel(.done)
                        .focused($nickFocused)
                        .onSubmit(commitNick)
                        .padding(.horizontal, 40)

                    Text("Локальный профиль — пока виден только в этом приложении")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)

                    statsRow
                        .padding(.top, 28)
                        .padding(.bottom, 20)

                    contentTabs

                    contentGrid
                        .id(contentTab)
                }
            }
            .navigationTitle("Профиль")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { nickDraft = profile.nickname }
            .onChange(of: nickFocused) { focused in
                if !focused { commitNick() }
            }
            .onChange(of: bannerItem) { item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) { profile.setBanner(data) }
                    bannerItem = nil
                }
            }
            .onChange(of: avatarItem) { item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) { profile.setAvatar(data) }
                    avatarItem = nil
                }
            }
        }
    }

    private var bannerView: some View {
        PhotosPicker(selection: $bannerItem, matching: .images) {
            ZStack {
                if let img = profile.banner {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Accent.bannerGradient
                }
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Image(systemName: "camera.fill")
                            .font(.caption)
                            .foregroundStyle(.white)
                            .padding(8)
                            .background(.black.opacity(0.45), in: Circle())
                            .padding(10)
                    }
                }
            }
        }
        .frame(height: 150)
        .frame(maxWidth: .infinity)
        .clipped()
    }

    private var avatarView: some View {
        PhotosPicker(selection: $avatarItem, matching: .images) {
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if let img = profile.avatar {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        Circle().fill(Accent.gradient)
                            .overlay(
                                Image(systemName: "person.fill")
                                    .font(.system(size: 30))
                                    .foregroundStyle(.white.opacity(0.9))
                            )
                    }
                }
                .frame(width: 84, height: 84)
                .clipShape(Circle())
                .overlay(Circle().stroke(Color(uiColor: .systemBackground), lineWidth: 3))

                Image(systemName: "pencil.circle.fill")
                    .font(.system(size: 22))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .blue)
            }
        }
    }

    /// Как в ТикТоке: сетка (опубликованное) и сердечко (понравилось), под активной иконкой полоска.
    private var contentTabs: some View {
        HStack(spacing: 0) {
            tabButton(.published, icon: "square.grid.3x3.fill", activeIcon: "square.grid.3x3.fill")
            tabButton(.liked, icon: "heart", activeIcon: "heart.fill")
        }
        .overlay(alignment: .bottom) { Divider() }
    }

    private func tabButton(_ tab: ContentTab, icon: String, activeIcon: String) -> some View {
        let on = contentTab == tab
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) { contentTab = tab }
        } label: {
            Image(systemName: on ? activeIcon : icon)
                .font(.system(size: 20))
                .foregroundStyle(on ? Color.primary : Color.secondary.opacity(0.55))
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(Color.primary)
                        .frame(height: 2)
                        .opacity(on ? 1 : 0)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var contentGrid: some View {
        switch contentTab {
        case .published:
            ProjectGridView(metas: publishStore.publishedMetas(),
                            emptyIcon: "square.grid.3x3",
                            emptyTitle: "Пока нет публикаций",
                            emptyHint: "Открой проект → экспорт → Опубликовать")
        case .liked:
            ProjectGridView(metas: likes.likedMetas(),
                            emptyIcon: "heart",
                            emptyTitle: "Пока ничего не лайкнуто",
                            emptyHint: "Лайкай обои в ленте «Смотреть»")
        }
    }

    private var statsRow: some View {
        let metas = publishStore.publishedMetas()
        let total = metas.reduce(0) { $0 + likes.likeCount($1.id) }
        return HStack(spacing: 36) {
            stat(value: metas.count, label: "публикаций")
            stat(value: total, label: "лайков")
        }
    }

    private func stat(value: Int, label: String) -> some View {
        VStack(spacing: 2) {
            Text("\(value)").font(.title3.weight(.bold))
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func commitNick() {
        let t = nickDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.nickname = t.isEmpty ? "Автор обоев" : t
        nickDraft = profile.nickname
    }
}
