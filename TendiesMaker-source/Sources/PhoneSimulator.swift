import SwiftUI
import UIKit

/// Состояние мини-айфона: что показано (Блок / Разблок / AOD), положение шторки, жесты и показ переходов.
/// Один контроллер на один айфон — им пользуются и полноэкранный предпросмотр, и карточки ленты.
final class PhoneController: ObservableObject {
    enum DragMode { case idle, unlock, pull, ignored }

    @Published var current: WState = .locked
    /// Положение шторки: 0 — опущена (экран блокировки), 1 — поднята (домашний экран).
    @Published var reveal: CGFloat = 0
    @Published var isDragging = false
    @Published var touring = false

    var dragMode: DragMode = .idle
    var busyUntil = Date.distantPast
    /// Вызывается синхронно, когда айфон забрал жест себе (разблокировка / шторка) и когда отпустил.
    /// Лента по нему не листает карточку, пока палец ведёт шторку.
    var onConsume: ((Bool) -> Void)?
    private var tourTask: Task<Void, Never>?

    /// Единая точка смены экрана: состояние обоев и положение шторки меняются вместе.
    func set(_ s: WState) {
        current = s
        withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) {
            reveal = s == .unlock ? 1 : 0
        }
    }

    /// Вернуть айфон на экран блокировки без анимации (карточка ленты ушла с экрана).
    func reset() {
        stopTour()
        dragMode = .idle
        isDragging = false
        onConsume?(false)
        current = .locked
        reveal = 0
    }

    /// Показать все переходы. `loop` — по кругу, пока не тронешь айфон (лента).
    func playTour(transition: Double, loop: Bool = false) {
        tourTask?.cancel()
        touring = true
        let wait = UInt64((transition + 1.3) * 1_000_000_000)
        let seq: [WState] = loop ? [.locked, .unlock, .sleep] : [.locked, .unlock, .sleep, .locked]
        tourTask = Task { @MainActor [weak self] in
            repeat {
                for s in seq {
                    if Task.isCancelled { return }
                    self?.set(s)
                    try? await Task.sleep(nanoseconds: wait)
                }
            } while loop && !Task.isCancelled
            self?.touring = false
        }
    }

    func stopTour() {
        tourTask?.cancel()
        tourTask = nil
        touring = false
    }

    func pressSideButton() {
        guard !isDragging else { return }
        stopTour()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        busyUntil = Date().addingTimeInterval(0.5)
        set(current == .sleep ? .locked : .sleep)
    }

    /// Отпустили: дотянули шторку до конца или вернули. Чтобы решить, хватает ли порога, смотрим
    /// и на пройденный путь (треть экрана), и на скорость броска.
    func finishDrag(predicted: CGFloat?, H: CGFloat) {
        let mode = dragMode
        dragMode = .idle
        guard mode == .unlock || mode == .pull else { return }
        onConsume?(false)

        isDragging = false
        busyUntil = Date().addingTimeInterval(0.5)

        var flick: CGFloat = 0
        if let p = predicted {
            flick = mode == .unlock ? -p / H : p / H
        }
        let done = mode == .unlock ? reveal : 1 - reveal
        let commit = done > 0.3 || flick > 0.5

        if mode == .unlock {
            set(commit ? .unlock : .locked)
        } else {
            set(commit ? .locked : .unlock)
        }
    }

    static func clamp(_ v: CGFloat) -> CGFloat { min(1, max(0, v)) }
}

/// Мини-айфон из предпросмотра: корпус, остров, шторка, домашний экран, кнопка AOD и жесты.
/// Сам подбирает масштаб под доступное место и по центру. Состояние — в `PhoneController`.
/// Экран блокировки — «шторка»: тянется пальцем вверх (разблокировка) и возвращается свайпом вниз
/// от верхнего края с домашнего экрана. AOD включается кнопкой сбоку корпуса.
struct PhoneSimulator: View {
    @ObservedObject var phone: PhoneController
    let layers: [WLayer]
    let background: RGBA
    let canvasSize: CGSize
    let transitionDuration: Double

    @GestureState private var touching = false

    private let bezel: CGFloat = 8
    private let sideGap: CGFloat = 16

    private var dateText: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "EEEE, d MMMM"
        let s = f.string(from: Date())
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    var body: some View {
        GeometryReader { geo in
            let W = max(canvasSize.width, 1)
            let H = max(canvasSize.height, 1)
            let totalW = W + bezel * 2 + sideGap * 2
            let totalH = H + bezel * 2
            let scale = max(0.1, min(geo.size.width / totalW, geo.size.height / totalH))
            device(W: W, H: H)
                .scaleEffect(scale)
                .frame(width: totalW * scale, height: totalH * scale)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
                .onChange(of: touching) { active in
                    // жест оборвала система и onEnded не пришёл: дотягиваем шторку сами
                    if !active { phone.finishDrag(predicted: nil, H: H) }
                }
        }
    }

    // MARK: Корпус

    private func device(W: CGFloat, H: CGFloat) -> some View {
        HStack(spacing: 0) {
            Color.clear
                .frame(width: sideGap, height: H + bezel * 2)

            ZStack {
                RoundedRectangle(cornerRadius: 56, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.30), Color(white: 0.08)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                RoundedRectangle(cornerRadius: 56, style: .continuous)
                    .strokeBorder(Color.black, lineWidth: 3)
                phoneScreen(W: W, H: H)
            }
            .frame(width: W + bezel * 2, height: H + bezel * 2)

            sideButton(height: H + bezel * 2)
        }
    }

    /// Кнопка питания на правой грани корпуса: AOD включается и выключается ею.
    private func sideButton(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            Spacer()
                .frame(height: 190)
            Button {
                phone.pressSideButton()
            } label: {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.42), Color(white: 0.2)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: 6, height: 92)
                    .frame(width: sideGap, height: 120, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(SideButtonStyle())
            .accessibilityLabel("Боковая кнопка: AOD")
            Spacer(minLength: 0)
        }
        .frame(width: sideGap, height: height, alignment: .top)
    }

    // MARK: Экран

    private func phoneScreen(W: CGFloat, H: CGFloat) -> some View {
        let st = phone.current
        let reveal = phone.reveal
        let blend: CanvasBlend? = phone.isDragging
            ? CanvasBlend(from: .locked, to: .unlock, progress: Double(reveal))
            : nil

        return ZStack(alignment: .topLeading) {
            LayerCanvas(layers: layers, background: background, state: st,
                        transition: transitionDuration, showClock: true,
                        canvasSize: CGSize(width: W, height: H),
                        blend: blend, slideClock: true)
                .frame(width: W, height: H)

            // домашний экран: иконки поверх обоев, проявляются по мере подъёма шторки
            homeScreen(W: W, H: H)
                .opacity(Double(reveal))
                .scaleEffect(1.06 - 0.06 * reveal)

            // шторка экрана блокировки: едет за пальцем, в AOD скрыта
            lockOverlay(W: W, H: H)
                .opacity(st == .sleep ? 0 : 1)
                .animation(.easeInOut(duration: 0.35), value: st)
                .offset(y: -reveal * H)

            // AOD: экран чуть темнее (в CAPlayground там яркость 0.7)
            Color.black
                .opacity(st == .sleep ? 0.3 : 0)
                .frame(width: W, height: H)
                .animation(.easeInOut(duration: 0.5), value: st)
                .allowsHitTesting(false)

            statusBar(W: W, reveal: reveal)
                .opacity(st == .sleep ? 0 : 1)
                .animation(.easeInOut(duration: 0.35), value: st)

            dynamicIsland(W: W)

            // индикатор «домой»
            Capsule()
                .fill(Color.white.opacity(st == .sleep ? 0 : 0.9))
                .frame(width: 140, height: 5)
                .position(x: W / 2, y: H - 10)
                .animation(.easeInOut(duration: 0.35), value: st)
        }
        .frame(width: W, height: H, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 48, style: .continuous))
        .contentShape(Rectangle())
        .gesture(swipe(H: H))
        .onTapGesture {
            if phone.current == .sleep {
                phone.stopTour()
                phone.set(.locked)
            }
        }
    }

    private func dynamicIsland(W: CGFloat) -> some View {
        Capsule()
            .fill(Color.black)
            .frame(width: 124, height: 36)
            .position(x: W / 2, y: 30)
            .allowsHitTesting(false)
    }

    private func statusBar(W: CGFloat, reveal: CGFloat) -> some View {
        HStack {
            Text("9:41")
                .font(.system(size: 16, weight: .semibold))
                .padding(.leading, 34)
                .opacity(Double(reveal))
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "cellularbars")
                Image(systemName: "wifi")
                Image(systemName: "battery.100")
            }
            .font(.system(size: 14, weight: .semibold))
            .padding(.trailing, 28)
        }
        .foregroundColor(.white)
        .frame(width: W, height: 30)
        .position(x: W / 2, y: 28)
        .allowsHitTesting(false)
    }

    private func lockOverlay(W: CGFloat, H: CGFloat) -> some View {
        ZStack {
            Text(dateText)
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(.white.opacity(0.85))
                .position(x: W / 2, y: H * 0.11 - 2)

            circleButton("flashlight.off.fill")
                .position(x: 56, y: H - 62)
            circleButton("camera.fill")
                .position(x: W - 56, y: H - 62)

            Text("Проведите вверх, чтобы разблокировать")
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.7))
                .position(x: W / 2, y: H - 30)
        }
        .frame(width: W, height: H)
        .allowsHitTesting(false)
    }

    private func circleButton(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 20))
            .foregroundColor(.white)
            .frame(width: 50, height: 50)
            .background(Circle().fill(Color.black.opacity(0.35)))
    }

    private func homeScreen(W: CGFloat, H: CGFloat) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 4)
        return ZStack(alignment: .top) {
            LazyVGrid(columns: columns, spacing: 22) {
                ForEach(0..<20, id: \.self) { i in
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color(hue: Double(i) / 20, saturation: 0.55, brightness: 0.92))
                            .frame(width: 60, height: 60)
                        Capsule()
                            .fill(Color.white.opacity(0.85))
                            .frame(width: 34, height: 5)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 70)

            VStack {
                Spacer()
                HStack(spacing: 18) {
                    ForEach(0..<4, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color(hue: Double(i) / 4 + 0.1, saturation: 0.6, brightness: 0.95))
                            .frame(width: 60, height: 60)
                    }
                }
                .padding(.vertical, 14)
                .padding(.horizontal, 16)
                .background(
                    RoundedRectangle(cornerRadius: 32, style: .continuous)
                        .fill(Color.white.opacity(0.22))
                )
                .padding(.bottom, 28)
            }
        }
        .frame(width: W, height: H)
        .allowsHitTesting(false)
    }

    // MARK: Жесты

    /// Свайп вверх с нижней половины экрана блокировки — разблокировка.
    /// Свайп вниз от верхнего края домашнего экрана — шторка опускается обратно.
    /// Всё остальное айфон не берёт — в ленте такой свайп листает карточку.
    private func swipe(H: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .updating($touching) { _, state, _ in
                state = true
            }
            .onChanged { v in
                if phone.dragMode == .idle {
                    guard Date() >= phone.busyUntil else {
                        phone.dragMode = .ignored
                        return
                    }
                    let y0 = v.startLocation.y
                    let dy = v.translation.height
                    if phone.current == .locked && y0 > H * 0.5 && dy < 0 {
                        phone.dragMode = .unlock
                    } else if phone.current == .unlock && y0 < H * 0.3 && dy > 0 {
                        phone.dragMode = .pull
                    } else {
                        phone.dragMode = .ignored
                        return
                    }
                    phone.stopTour()
                    phone.isDragging = true
                    phone.onConsume?(true)
                }
                switch phone.dragMode {
                case .unlock:
                    phone.reveal = PhoneController.clamp(-v.translation.height / H)
                case .pull:
                    phone.reveal = PhoneController.clamp(1 - v.translation.height / H)
                default:
                    break
                }
            }
            .onEnded { v in
                phone.finishDrag(predicted: v.predictedEndTranslation.height, H: H)
            }
    }
}

/// Кнопка сбоку чуть вжимается при нажатии, как настоящая.
private struct SideButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .offset(x: configuration.isPressed ? -2 : 0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}
