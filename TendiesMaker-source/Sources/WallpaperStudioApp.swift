import SwiftUI
import UIKit

@main
struct WallpaperStudioApp: App {
    init() {
        // свои шрифты из файлов нужно зарегистрировать до первой отрисовки текста
        CustomFonts.registerAll()
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .preferredColorScheme(.dark)
                .onAppear {
                    _ = DeviceScreen.size
                    KeyboardDismiss.install()
                }
        }
    }
}

/// Корневые вкладки: Профиль слева, Проекты по центру (открывается по умолчанию, как и раньше),
/// Смотреть справа — лента обоев в стиле ТикТок.
struct RootTabView: View {
    private enum Tab { case profile, projects, feed }
    @State private var tab: Tab = .projects

    var body: some View {
        TabView(selection: $tab) {
            ProfileTabView()
                .tabItem { Label("Профиль", systemImage: "person.crop.circle") }
                .tag(Tab.profile)

            ProjectsListView()
                .tabItem { Label("Проекты", systemImage: "square.grid.2x2.fill") }
                .tag(Tab.projects)

            FeedView()
                .tabItem { Label("Смотреть", systemImage: "play.rectangle.fill") }
                .tag(Tab.feed)
        }
    }
}

// MARK: - Закрытие клавиатуры тапом мимо поля (везде в приложении, включая шторки)

/// Один распознаватель тапа на окне: тап по любому месту, кроме самого поля ввода, убирает клавиатуру.
/// cancelsTouchesInView = false — кнопки, слайдеры и жесты работают как раньше.
final class KeyboardDismiss: NSObject, UIGestureRecognizerDelegate {
    static let shared = KeyboardDismiss()
    private static var installedWindows = Set<ObjectIdentifier>()

    static func install() {
        attach(attempt: 0)
    }

    private static func attach(attempt: Int) {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        guard let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first else {
            if attempt < 10 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { attach(attempt: attempt + 1) }
            }
            return
        }
        guard installedWindows.insert(ObjectIdentifier(window)).inserted else { return }
        let tap = UITapGestureRecognizer(target: shared, action: #selector(KeyboardDismiss.handleTap))
        tap.cancelsTouchesInView = false
        tap.requiresExclusiveTouchType = false
        tap.delegate = shared
        window.addGestureRecognizer(tap)
    }

    @objc private func handleTap() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var v: UIView? = touch.view
        while let cur = v {
            if cur is UITextField || cur is UITextView { return false }
            v = cur.superview
        }
        return true
    }

    func gestureRecognizer(_ g: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
