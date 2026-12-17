import SwiftUI

struct ViewerStart: Identifiable {
    let id = UUID()
    let index: Int
}

/// Сетка обоев в стиле профиля ТикТока: плитки 3 в ряд, внизу слева сердечко со счётчиком.
/// Тап открывает ленту на весь экран с этой карточки. Используется и для «опубликовано», и для «понравилось».
struct ProjectGridView: View {
    let metas: [ProjectMeta]
    let emptyIcon: String
    let emptyTitle: String
    let emptyHint: String

    @ObservedObject private var likes = LikeStore.shared
    @State private var covers: [UUID: UIImage] = [:]
    @State private var opened: ViewerStart?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        Group {
            if metas.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: emptyIcon)
                        .font(.system(size: 40))
                        .foregroundStyle(.secondary)
                    Text(emptyTitle)
                        .foregroundStyle(.secondary)
                    Text(emptyHint)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 30)
                .frame(maxWidth: .infinity, minHeight: 240)
            } else {
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(Array(metas.enumerated()), id: \.element.id) { i, m in
                        tile(m)
                            .onTapGesture { opened = ViewerStart(index: i) }
                    }
                }
            }
        }
        .task(id: metas.map(\.id)) {
            var map = covers
            for m in metas where map[m.id] == nil { map[m.id] = ProjectCover.load(m.id) }
            covers = map
        }
        .fullScreenCover(item: $opened) { v in
            ProjectFeedViewer(metas: metas, start: v.index) { opened = nil }
        }
    }

    private func tile(_ m: ProjectMeta) -> some View {
        Rectangle()
            .fill(Color(white: 0.12))
            .aspectRatio(0.66, contentMode: .fit)
            .overlay {
                if let img = covers[m.id] {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Accent.gradient
                }
            }
            .clipped()
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 36)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 3) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 10))
                    Text("\(likes.likeCount(m.id))")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(6)
            }
            .contentShape(Rectangle())
    }
}
