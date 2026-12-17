import SwiftUI
import WebKit
import AVFoundation

struct TendiesSettings: View {
    var body: some View {
        List {
            NavigationLink {
                FunSettings()
            } label: {
                Label("смифнявко", systemImage: "face.smiling")
            }
        }
        .navigationTitle("Настройки")
    }
}

private struct FunSettings: View {
    @AppStorage("fun.calc") private var calculator = false
    @AppStorage("fun.chess") private var chess = false
    @AppStorage("fun.konata") private var konata = false
    @AppStorage("fun.exam") private var exam = false
    @AppStorage("fun.bus") private var bus = false

    var body: some View {
        Form {
            Section {
                Toggle("Калькулятор", isOn: $calculator)
                Toggle("Шахматы", isOn: $chess)
                Toggle("Скример Конаты", isOn: $konata)
                Toggle("Ответы ЕГЭ", isOn: $exam)
                Toggle("Расписание автобусов", isOn: $bus)
            } footer: {
                Text("Включённые штуки появятся ниже. Скример запускается только вручную.")
            }
            if calculator || chess || konata || exam || bus {
                Section("Запустить") {
                    if calculator {
                        NavigationLink("Калькулятор") { LocalPage(name: "Calculator") }
                    }
                    if chess {
                        NavigationLink("Шахматы на двоих") { LocalPage(name: "Chess") }
                    }
                    if konata {
                        NavigationLink("Скример Конаты") { KonataPrank() }
                    }
                    if exam {
                        NavigationLink("Ответы ЕГЭ") { ExamJoke() }
                    }
                    if bus {
                        NavigationLink("Расписание автобусов") { BusJoke() }
                    }
                }
            }
        }
        .navigationTitle("смифнявко")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LocalPage: UIViewRepresentable {
    let name: String

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.isOpaque = false
        if let file = Bundle.main.url(forResource: name, withExtension: "html") {
            view.loadFileURL(file, allowingReadAccessTo: file)
        } else {
            view.loadHTMLString("<body style='background:black;color:white'>Нет файла \(name).html</body>", baseURL: nil)
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}

private struct KonataPrank: View {
    @State private var armed = false
    @State private var visible = false
    @State private var speaker = AVSpeechSynthesizer()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "speaker.wave.2.fill").font(.largeTitle)
            Text("Через 2–5 секунд появится Коната со звуком. Проверь громкость.")
                .multilineTextAlignment(.center)
            Button(armed ? "Отменить" : "Запустить скример") { armed.toggle() }
                .buttonStyle(.borderedProminent)
        }
        .padding()
        .navigationTitle("Скример")
        .task(id: armed) {
            guard armed else { return }
            do {
                try await Task.sleep(nanoseconds: UInt64.random(in: 2...5) * 1_000_000_000)
            } catch { return }
            guard armed, phase == .active else { return }
            armed = false
            visible = true
        }
        .onDisappear { armed = false }
        .onChange(of: phase) { value in
            if value != .active {
                armed = false
                visible = false
                speaker.stopSpeaking(at: .immediate)
            }
        }
        .fullScreenCover(isPresented: $visible) {
            ZStack(alignment: .bottom) {
                LocalPage(name: "Konata").ignoresSafeArea().allowsHitTesting(false)
                Button("Закрыть") { visible = false }
                    .buttonStyle(.borderedProminent).padding()
            }
            .onAppear {
                let shout = AVSpeechUtterance(string: "Бу! Попался!")
                shout.voice = AVSpeechSynthesisVoice(language: "ru-RU")
                shout.pitchMultiplier = 1.7
                shout.volume = 0.6
                speaker.speak(shout)
            }
            .onDisappear { speaker.stopSpeaking(at: .immediate) }
        }
    }
}

private struct ExamJoke: View {
    @State private var subject = "Математика"
    @State private var variant = 1
    @State private var answer = ""
    var body: some View {
        Form {
            Section("Шутка • вымышленные ответы") {
                Picker("Предмет", selection: $subject) {
                    Text("Математика").tag("Математика")
                    Text("Русский язык").tag("Русский язык")
                    Text("Информатика").tag("Информатика")
                }
                Stepper("Вариант №\(variant)", value: $variant, in: 1...99)
                Button("Получить ответы") {
                    let result: String
                    switch subject {
                    case "Математика": result = "x = 42. Если не сходится, поверни лист."
                    case "Русский язык": result = "Все запятые ставь там, где кончился воздух."
                    default: result = "Ответ в двоичной системе — 10 из 10."
                    }
                    answer = "\(subject) №\(variant)\n\n\(result)"
                }
            }
            if !answer.isEmpty { Text(answer) }
        }
        .navigationTitle("Ответы ЕГЭ")
    }
}

private struct BusJoke: View {
    private let routes = ["№ 404 • В никуда", "№ 42 • До Конаты", "№ 16 • Завод обоев"]
    @State private var route = 0
    var body: some View {
        Form {
            Section("Вымышленные рейсы • местное время") {
                Picker("Маршрут", selection: $route) {
                    ForEach(routes.indices, id: \.self) { i in Text(routes[i]).tag(i) }
                }.pickerStyle(.inline)
            }
            Section("Следующие отправления") {
                TimelineView(.everyMinute) { tick in
                    let step = [15, 10, 5][route]
                    let minute = Int(tick.date.timeIntervalSince1970 / 60)
                    VStack(spacing: 16) {
                        ForEach(1...4, id: \.self) { i in
                            let next = (minute / step + i) * step
                            HStack {
                                Text(Date(timeIntervalSince1970: Double(next * 60)), style: .time)
                                Spacer()
                                Text("через \(next - minute) мин").foregroundStyle(.secondary)
                            }
                        }
                    }.monospacedDigit()
                }
            }
        }
        .navigationTitle("Автобусы")
    }
}
